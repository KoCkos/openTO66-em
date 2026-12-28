/// Klima kumandası: ana ekran ve iklim ekranı aynı durumu paylaşır.
///
///  * Aç/kapat tek dokunuştur; gönderim sürerken ikinci komut gitmez.
///  * Klima açıkken sıcaklık değişirse, kullanıcı durunca TEK komutla uygulanır.
///  * Uykudaki araç ilk komuta yanıt vermeyebilir. Aynı dokunuşta, aynı hedefle
///    sınırlı sayıda yeniden gönderilir (en çok [maxSends] kez, dokunuştan
///    sonraki [sendWindow] içinde) ve kullanıcı bunu durdurabilir. Klima komutu
///    mutlak bir hedef olduğu için yinelemek zararsızdır; diğer araç komutları
///    böyle yinelenmez.
///  * Sonuçtan sonra durum (salt okunur) birkaç kez yeniden okunur; araç komutu
///    geç uygulayabilir.
///  * 15 dakikadan uzun süre seçiliyse açma isteği bir sürdürme oturumu kurar
///    (bkz. `climate/`); kapatma isteği oturumu komuttan önce bitirir.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cloud/api_client.dart';
import '../cloud/climate_grpc.dart';
import '../cloud/cloud_providers.dart';
import '../cloud/models.dart';
import '../cloud/unit_convert.dart';
import '../climate/climate_engine.dart';
import '../climate/climate_providers.dart';
import '../climate/climate_sessions.dart';
import '../climate/climate_store.dart';
import '../core/app_config.dart';
import '../diag/diag_log.dart';
import 'ui_providers.dart';
import 'ui_utils.dart';

@immutable
class ClimateControlState {
  const ClimateControlState({
    this.target = 21,
    this.reported,
    this.requested,
    this.sending = false,
    this.waking = false,
    this.wakingFor,
    this.failureId = 0,
    this.notice,
    this.noticeId = 0,
  });

  /// Hedef sıcaklık (°C, tam sayı).
  final double target;

  /// Aracın bildirdiği son durum (`null` → bilinmiyor).
  final bool? reported;

  /// Gönderilen ama araçta henüz görünmeyen istek.
  final bool? requested;

  /// Komut oturumu sürüyor (uyandırma dâhil).
  final bool sending;

  /// Araç yanıt vermedi ya da uykuda görünüyor; bu aşamada düğme durdurur.
  final bool waking;

  /// Uyandırma sürerken istenen durum.
  final bool? wakingFor;

  /// Uyandırma aşamasına geçmiş bir istek başarısız olunca artar.
  final int failureId;

  /// Kullanıcıya bir kez gösterilecek mesaj; [noticeId] artınca yenidir.
  final String? notice;
  final int noticeId;

  /// Düğmenin göstereceği durum: istek varsa o, yoksa aracın bildirdiği.
  bool get on => wakingFor ?? requested ?? reported ?? false;

  /// Düğmeye basılabilir mi: boştayken komut, uyandırırken durdurma.
  bool get canTap => !sending || waking;

  /// İstek gönderildi, araç henüz uygulamadı.
  bool get pending => requested != null && requested != reported;

  String get label {
    if (waking) return 'Araç uyandırılıyor…';
    if (sending) return 'Gönderiliyor…';
    if (pending) return requested! ? 'Açılıyor…' : 'Kapanıyor…';
    if (reported == null) return 'Durum yok';
    return reported! ? 'Açık' : 'Kapalı';
  }

  ClimateControlState _with({
    double? target,
    bool? Function()? reported,
    bool? Function()? requested,
    bool? sending,
    bool? waking,
    bool? Function()? wakingFor,
    bool failure = false,
    String? notice,
  }) => ClimateControlState(
    target: target ?? this.target,
    reported: reported == null ? this.reported : reported(),
    requested: requested == null ? this.requested : requested(),
    sending: sending ?? this.sending,
    waking: waking ?? this.waking,
    wakingFor: wakingFor == null ? this.wakingFor : wakingFor(),
    failureId: failure ? failureId + 1 : failureId,
    notice: notice ?? this.notice,
    noticeId: notice == null ? noticeId : noticeId + 1,
  );
}

/// Saat (testte sahte saat verilir).
final climateClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Araç başına, yanıt alınan son klima komutunun zamanı.
final _answeredProvider = Provider<Map<String, DateTime>>((ref) => {});

/// Tek bir isteğin (bir dokunuş) gönderim durumu.
class _Run {
  _Run(this.vin, this.activate, this.startedAt, {required this.afterRecent});

  final String vin;
  final DateTime startedAt;

  /// Yakın zamanda yanıt alınmış başka bir klima komutu vardı.
  final bool afterRecent;

  /// İstenen durum; uyandırma sürerken saatten değiştirilebilir.
  bool activate;
  int sends = 0;
  bool inFlight = false;
  bool waking = false;
  Timer? guard;
  bool stopped = false;
  bool retriedFailed = false;

  /// Araç, komut akışı sonuçlanmadan istenen durumu bildirdi.
  bool seen = false;
  bool finished = false;

  /// Bu isteğin oturum işlemi; bitince (varsa) oturum kimliği.
  Future<String?>? session;

  /// Süre uzatılamadıysa sonuç mesajının yerine gösterilir.
  String? sessionNotice;

  /// Saate erken yanıt: sonuç ya da uyandırma aşaması.
  final reply = Completer<bool>();
  late final Future<void> done;
  Timer? pause;
  Completer<void>? resume;

  void answer(bool ok) {
    if (!reply.isCompleted) reply.complete(ok);
  }

  void wake() {
    pause?.cancel();
    pause = null;
    final r = resume;
    resume = null;
    r?.complete();
  }
}

/// Gönderilmiş bir isteğin araçta uygulanıp uygulanmadığının takibi. Yalnızca
/// durum okunur; denemeler bittikten sonra da sürer.
class _Track {
  _Track(this.run, this.target);

  final _Run run;

  /// Denemeler bittiğindeki hedef; sürerken güncel hedef geçerlidir.
  double target;

  /// Araç istekten önce de bu durumu bildiriyordu; aradan başka bir durum
  /// geçmeden kanıt sayılmaz.
  bool stale = false;
  Timer? timer;

  /// Denemeler bittiyse takibin sonu.
  DateTime? until;
  bool lastRead = false;
}

final climateControlProvider =
    StateNotifierProvider<ClimateControlController, ClimateControlState>((ref) {
      // Araç değişince eski aracın isteği taşınmaz.
      ref.watch(selectedVehicleProvider.select((v) => v?.vin));
      return ClimateControlController(ref);
    });

class ClimateControlController extends StateNotifier<ClimateControlState> {
  ClimateControlController(this._ref) : super(const ClimateControlState()) {
    _ref.listen<AsyncValue<ClimateStatus>>(climateStatusProvider, (_, next) {
      // Yenilenirken ya da hatada eski değer durur; yeni bilgi sayılmaz.
      if (!next.isLoading && !next.hasError) _onStatus(next.valueOrNull);
    }, fireImmediately: true);
  }

  /// Sıcaklık ayarı durduktan sonra komuta kadar beklenen süre.
  static const Duration applyDelay = Duration(milliseconds: 1200);

  /// Araç bu sürede isteği bildirmezse gerçek duruma dönülür. Uyuyan araç
  /// sonucu yaklaşık 4 dakikada bildirebilir.
  static const Duration requestTimeout = Duration(minutes: 5);

  /// Araç uyanık görünürken sonuç bu sürede gelmezse uyandırma aşaması başlar.
  static const Duration wakeAfter = Duration(seconds: 8);

  /// Uyandırma başlar başlamaz gelen dokunuş durdurma sayılmaz (çift dokunuş).
  static const Duration doubleTapGuard = Duration(milliseconds: 1500);

  /// Sonuç gelene kadar klima durumu ve araç verisi bu aralıkla yeniden okunur
  /// (salt okunur). Klima, komutun yanıtı gelmeden açılırsa da görülür.
  static const Duration wakePoll = Duration(seconds: 15);

  /// Denemeler sonuçsuz bitince ya da durdurulunca takibin süresi.
  static const Duration followFor = Duration(minutes: 5);

  /// Araç verisi bundan eskiyse araç uyuyor olabilir (yalnızca yazıyı belirler).
  static const Duration staleAfter = Duration(minutes: 10);

  /// Bir dokunuşta en çok gönderim.
  static const int maxSends = ClimateLimits.maxSends;

  /// Dokunuştan bu kadar sonra yeni gönderim başlatılmaz.
  static const Duration sendWindow = ClimateLimits.sendWindow;

  /// Yeniden göndermeden önceki bekleme.
  static const Duration retryDelay = ClimateLimits.retryDelay;

  /// Araç, bu süre içinde yanıtlanmış bir komuttan sonrakini reddedebilir;
  /// hemen yinelemek işe yaramaz.
  static const Duration cooldown = ClimateLimits.cooldown;

  /// Otomatik taraf gönderim yapıyorsa en çok bu kadar beklenir.
  static const Duration lockWait = Duration(minutes: 2);
  static const String busyNotice =
      'Önceki klima komutu hâlâ sürüyor. Birkaç dakika sonra yeniden deneyin.';

  static const String wakingNotice =
      'Araç uykuda olabilir. Uyandırılıyor, birkaç dakika sürebilir; '
      'tekrar basmanıza gerek yok.';
  static const String stoppedNotice =
      'Yeniden denemeler durduruldu. Gönderilmiş komut yine de uygulanabilir; '
      'uygulanırsa burada görünür.';
  static const String rejectedNotice =
      'Araç klima komutunu şimdi uygulamadı. Önceki klima komutundan sonra '
      'birkaç dakika geçmesi gerekebilir; biraz sonra yeniden deneyin.';
  static const String unreachableNotice =
      'Araca ulaşılamadı; derin uykuda ya da şebeke dışında olabilir. Komut '
      'yine de gecikmeli uygulanabilir; klima 5 dakika daha izleniyor, durum '
      'değişirse burada görünür.';
  static const String unconfirmedNotice =
      'Araç komutu aldı ama klimanın durumu değişmedi. Birkaç dakika sonra '
      'yeniden deneyin.';

  /// İlk ikisi, saatten gelen istekle arka planda açılan uygulamaya iOS'un
  /// verdiği süreye (yaklaşık 30 sn) sığar.
  static const List<Duration> _recheck = [
    Duration(seconds: 8),
    Duration(seconds: 18),
    Duration(seconds: 30),
    Duration(seconds: 75),
    Duration(seconds: 150),
    Duration(seconds: 270),
  ];

  final Ref _ref;
  Timer? _apply;
  Timer? _expire;
  _Run? _run;
  _Track? _track;

  /// Yoldaki komutun akışı; ikinci komut bunun bitmesini bekler.
  Future<void>? _open;
  final List<Timer> _checks = [];
  bool _seeded = false;

  void _onStatus(ClimateStatus? s) {
    if (!mounted || s == null || !s.available) return;
    var target = state.target;
    final t = s.temperatureC;
    // Kullanıcı ayarlamaya başlamadıysa aracın hedefini göster.
    if (t != null && !_seeded && _apply == null) {
      _seeded = true;
      target = _clamp(t);
    }
    final sessions = _ref.read(climateSessionsProvider);
    final vin = _ref.read(selectedVehicleProvider)?.vin;
    if (sessions != null && vin != null && s.activate != null) {
      unawaited(sessions.observed(vehicleKeyFor(vin), s.activate!));
    }
    final done = state.requested != null && s.activate == state.requested;
    if (done) _cancelChecks();
    state = state._with(
      target: target,
      reported: () => s.activate,
      requested: done ? () => null : null,
    );
    _checkTrack(s);
  }

  bool _matches(ClimateStatus? s, bool activate, double target) {
    if (s == null || !s.available || s.activate != activate) return false;
    final t = s.temperatureC;
    return !activate || t == null || t.round() == target.round();
  }

  void _checkTrack(ClimateStatus s) {
    final track = _track;
    if (track == null) return;
    final run = track.run;
    final target = run.finished ? track.target : state.target;
    if (!_matches(s, run.activate, target)) {
      track.stale = false;
      return;
    }
    if (track.stale) return;
    _endTrack();
    run.seen = true;
    if (run.activate) _sessionAccepted(run, seen: true);
    _log('araç istenen durumu bildirdi (${_elapsed(run)})');
    state = state._with(
      sending: false,
      waking: false,
      wakingFor: () => null,
      requested: () => null,
      notice: run.activate ? 'Klima açıldı.' : 'Klima kapandı.',
    );
    run.answer(true);
    run.wake();
  }

  void _beginTrack(_Run run) {
    _endTrack();
    final track = _track = _Track(run, state.target);
    _markStale();
    track.timer = Timer.periodic(wakePoll, (_) => _tick(track));
  }

  /// İstek başlarken ya da değişince: araç bunu zaten bildiriyor muydu.
  void _markStale() {
    final track = _track;
    if (track == null || track.run.finished) return;
    final now = _ref.exists(climateStatusProvider)
        ? _ref.read(climateStatusProvider).valueOrNull
        : null;
    track.stale = _matches(now, track.run.activate, state.target);
  }

  void _tick(_Track track) {
    if (track.lastRead) {
      _log('takip bitti: araç istenen durumu bildirmedi');
      return _endTrack();
    }
    final until = track.until;
    // Uygulama askıdan geç dönse bile durum son bir kez okunur.
    track.lastRead =
        until != null && !_ref.read(climateClockProvider)().isBefore(until);
    unawaited(_readStatus());
    // Özeti gösteren ekran yoksa (saatten açılan uygulama) okunmaz.
    if (_ref.exists(vehicleSummaryProvider)) {
      _ref.invalidate(vehicleSummaryProvider);
    }
  }

  void _endTrack() {
    _track?.timer?.cancel();
    _track = null;
  }

  /// Uygulama öne geldi: klima bu arada açılmış ya da kapanmış olabilir.
  void onResumed() => unawaited(_readStatus());

  static double _clamp(double v) => v
      .clamp(RouteShareConfig.minTempC, RouteShareConfig.maxTempC)
      .roundToDouble();

  /// Klimayı aç/kapat. Uyandırma sürerken yeniden denemeyi durdurur.
  Future<void> toggle() {
    if (state.waking) {
      if (!(_run?.guard?.isActive ?? false)) stop();
      return Future<void>.value();
    }
    return _start(!state.on, tap: true)?.done ?? Future<void>.value();
  }

  /// Hedefi değiştirir; klima açıksa kısa süre sonra uygular.
  void setTarget(double v) {
    final t = _clamp(v);
    if (t == state.target) return;
    _seeded = true;
    state = state._with(target: t);
    _markStale();
    if (_ref.read(climateSessionsProvider) case final sessions?) {
      unawaited(sessions.setTarget(t));
    }
    // Uyandırma sürerken sıradaki gönderim yeni hedefi kullanır.
    if (!state.on || state.waking) return;
    _apply?.cancel();
    _apply = Timer(applyDelay, () {
      _apply = null;
      _start(true, tap: false);
    });
  }

  void nudge(int delta) => setTarget(state.target + delta);

  /// Saatten gelen istek: hedefi ve durumu birlikte uygular. Sonuç belli
  /// olunca ya da uyandırma aşamasına geçilince döner; komut gönderilemediyse
  /// `false`.
  Future<bool> request({required bool on, required double target}) {
    final running = _run;
    if (state.waking && running != null) {
      // İkinci komut gitmez; sıradaki gönderim yeni isteği kullanır.
      final changed = running.activate != on;
      running.activate = on;
      _seeded = true;
      state = state._with(target: _clamp(target), wakingFor: () => on);
      if (!on || changed) _sessionIntent(running);
      _markStale();
      return Future<bool>.value(true);
    }
    if (state.sending) return Future<bool>.value(false);
    _seeded = true;
    state = state._with(target: _clamp(target));
    return _start(on, tap: true)?.reply.future ?? Future<bool>.value(false);
  }

  /// Uyandırmayı durdurur: başka gönderim yapılmaz. Yoldaki komutun akışı
  /// sonuna kadar okunur.
  void stop() {
    final run = _run;
    if (run == null || !state.waking) return;
    run.stopped = true;
    if (run.activate) _sessionRemove(run, 'yeniden deneme durduruldu');
    _log('kullanıcı durdurdu (${_elapsed(run)})');
    state = state._with(
      sending: run.inFlight,
      waking: false,
      wakingFor: () => null,
      notice: stoppedNotice,
    );
    run.wake();
  }

  /// Açma: seçili süreye göre oturum kurulur. Kapatma: oturum hemen biter.
  void _sessionIntent(_Run run) {
    final sessions = _ref.read(climateSessionsProvider);
    if (sessions == null) return;
    run.sessionNotice = null;
    if (!run.activate) {
      run.session = sessions.turnOff().then<String?>((_) => null);
    } else {
      run.session = sessions.begin(vehicleKeyFor(run.vin), state.target).then((
        r,
      ) {
        run.sessionNotice = r.notice;
        return r.id;
      });
    }
  }

  void _withSession(
    _Run run,
    Future<void> Function(ClimateSessions sessions, String id) job,
  ) {
    final sessions = _ref.read(climateSessionsProvider);
    final session = run.session;
    if (sessions == null || session == null) return;
    unawaited(
      session.then((id) async {
        if (id != null) await job(sessions, id);
      }),
    );
  }

  void _sessionAccepted(_Run run, {bool seen = false}) =>
      _withSession(run, (s, id) => s.accept(id, seen: seen));

  void _sessionRemove(_Run run, String why) =>
      _withSession(run, (s, id) => s.remove(id, why));

  /// [tap]: kullanıcının aç/kapat isteği; `false` ise yalnızca sıcaklık
  /// uygulanıyor ve oturum olduğu gibi kalır.
  _Run? _start(bool activate, {required bool tap}) {
    if (!mounted || state.sending) return null;
    final vin = _ref.read(selectedVehicleProvider)?.vin;
    if (vin == null) return null;
    _apply?.cancel();
    _apply = null;
    _seeded = true;
    final now = _ref.read(climateClockProvider)();
    final last = _ref.read(_answeredProvider)[vin];
    final run = _run = _Run(
      vin,
      activate,
      now,
      afterRecent: last != null && now.difference(last) < cooldown,
    );
    state = state._with(sending: true);
    if (tap || !activate) _sessionIntent(run);
    _beginTrack(run);
    run.done = _drive(run);
    return run;
  }

  Future<void> _drive(_Run run) async {
    Timer? slow;
    if (_looksAsleep()) {
      _enterWaking(run);
    } else {
      slow = Timer(wakeAfter, () => _enterWaking(run));
    }
    var ok = false;
    try {
      ok = await _attempts(run);
    } finally {
      slow?.cancel();
      run.guard?.cancel();
      run.finished = true;
      run.answer(ok);
    }
  }

  /// Bellekteki araç verisinden tahmin; istek atmaz. Yanlış olabilir, yalnızca
  /// ilk yazıyı belirler.
  bool _looksAsleep() {
    final summary = _ref.exists(vehicleSummaryProvider)
        ? _ref.read(vehicleSummaryProvider).valueOrNull
        : null;
    final at = DateTime.tryParse(summary?.lastSyncAt ?? '');
    final age = at == null
        ? null
        : _ref.read(climateClockProvider)().difference(at);
    final deep =
        summary?.vehicleStatus != null &&
        summary?.vehicleStatus == friendlyVehicleStatus('VehStat_DeepSleep');
    final asleep = deep || (age != null && age > staleAfter);
    if (summary == null || (age == null && !deep)) {
      _log('araç verisi yok, uyku durumu bilinmiyor');
    } else {
      _log(
        '${age == null ? 'araç derin uykuda' : 'araç verisi ${age.inMinutes} dk önce'}'
        '${asleep ? ', uyuyor olabilir' : ''}',
      );
    }
    return asleep;
  }

  /// Bu istek hâlâ geçerli mi.
  bool _current(_Run run) =>
      mounted &&
      identical(_run, run) &&
      _ref.read(selectedVehicleProvider)?.vin == run.vin;

  /// Yeni gönderim yapılabilir mi.
  bool _alive(_Run run) => !run.stopped && !run.seen && _current(run);

  Duration _age(_Run run) =>
      _ref.read(climateClockProvider)().difference(run.startedAt);

  String _elapsed(_Run run) => '${_age(run).inSeconds} sn';

  static void _log(String line) => DiagLog.instance.add('KLİMA', line);

  void _enterWaking(_Run run) {
    if (run.waking || !_alive(run)) return;
    run.waking = true;
    run.guard = Timer(doubleTapGuard, () {});
    _log('uyandırma aşaması (${_elapsed(run)})');
    state = state._with(
      waking: true,
      wakingFor: () => run.activate,
      notice: wakingNotice,
    );
    run.answer(true);
  }

  Future<bool> _attempts(_Run run) async {
    // Kapatmada oturum, komut gitmeden silinmiş olmalı.
    if (run.session case final session?) await session;
    ClimateRelease? release;
    if (_ref.read(climateSendLockProvider) case final lock?) {
      try {
        release = await lock.acquire(lockWait);
        if (release == null) return _fail(run, busyNotice);
      } on Object catch (e) {
        _log('gönderim kilidi kurulamadı: ${e.runtimeType}');
      }
    }
    try {
      return await _sendLoop(run);
    } finally {
      await release?.call();
    }
  }

  Future<bool> _sendLoop(_Run run) async {
    var verdict = unreachableNotice;
    // Bir önceki isteğin akışı sürüyorsa kesilmez, bitmesi beklenir.
    if (_open case final open?) {
      _log('önceki komutun bitmesi bekleniyor');
      await open;
    }
    while (_alive(run) && run.sends < maxSends) {
      if (run.sends > 0 && _age(run) >= sendWindow) {
        _log('süre doldu (${_elapsed(run)}), yeniden gönderilmiyor');
        break;
      }
      run.sends++;
      final activate = run.activate;
      final target = state.target;
      if (run.sends > 1) _log('deneme ${run.sends}/$maxSends');
      ClimateCommandOutcome outcome;
      try {
        run.inFlight = true;
        final reply = _ref
            .read(climateServiceProvider)
            .sendCommand(run.vin, activate, target);
        final open = _open = reply.then<void>((_) {}, onError: (_) {});
        unawaited(
          open.then((_) {
            if (identical(_open, open)) _open = null;
          }),
        );
        outcome = await reply;
      } on ClimateConnectException catch (e) {
        run.inFlight = false;
        // İlk gönderimde bağlantı yoksa yineleme de yok.
        if (run.sends == 1) return _fail(run, friendlyError(e));
        if (run.sends >= maxSends || !await _wait(run)) break;
        continue;
      } catch (e) {
        run.inFlight = false;
        return _fail(
          run,
          e is ClimateException || e is ApiException
              ? friendlyError(e)
              : 'Klima komutu gönderilemedi. Lütfen yeniden deneyin.',
        );
      }
      run.inFlight = false;
      if (run.seen && mounted && outcome != ClimateCommandOutcome.noAnswer) {
        _answered(run);
      }
      if (run.seen) return true;
      if (!_current(run)) return false;

      switch (outcome) {
        case ClimateCommandOutcome.completed || ClimateCommandOutcome.accepted:
          _answered(run);
          return _succeed(run, activate, target);
        case ClimateCommandOutcome.failed:
          _answered(run);
          verdict = rejectedNotice;
          if (run.stopped ||
              run.afterRecent ||
              !run.waking ||
              run.retriedFailed) {
            return _fail(run, verdict);
          }
          run.retriedFailed = true;
          _log('araç uygulamadı; uyanıyor olabilir, bir kez daha denenecek');
        case ClimateCommandOutcome.noAnswer:
          verdict = unreachableNotice;
      }
      if (!_alive(run)) break;
      if (await _alreadyApplied(run)) {
        return _succeed(run, run.activate, state.target, seen: true);
      }
      _enterWaking(run);
      if (run.sends >= maxSends || !await _wait(run)) break;
    }
    return _fail(run, verdict);
  }

  /// Yanıtsız komuttan sonra araç istenen durumu zaten bildiriyor mu.
  Future<bool> _alreadyApplied(_Run run) async {
    if (!_alive(run)) return false;
    try {
      final s = await _ref.read(climateServiceProvider).fetchStatus(run.vin);
      if (!_alive(run)) return false;
      final match = _matches(s, run.activate, state.target);
      _log(
        match
            ? 'araç istenen durumu bildiriyor'
            : 'araç istenen durumu henüz bildirmiyor',
      );
      return match;
    } catch (_) {
      return false;
    }
  }

  /// Yeniden göndermeden önce bekler; vazgeçilmesi gerekiyorsa `false`.
  Future<bool> _wait(_Run run) async {
    if (!_alive(run)) return false;
    final resume = run.resume = Completer<void>();
    run.pause = Timer(retryDelay, run.wake);
    await resume.future;
    return _alive(run);
  }

  void _answered(_Run run) =>
      _ref.read(_answeredProvider)[run.vin] = _ref.read(climateClockProvider)();

  bool _succeed(_Run run, bool activate, double target, {bool seen = false}) {
    if (run.seen) return true;
    if (!_current(run)) return false;
    _endTrack();
    if (activate) _sessionAccepted(run, seen: seen);
    _log('tamamlandı: ${run.sends} gönderim, ${_elapsed(run)}');
    state = state._with(
      sending: false,
      waking: false,
      wakingFor: () => null,
      reported: seen ? () => activate : null,
      requested: () => activate,
      notice: activate && run.sessionNotice != null
          ? run.sessionNotice
          : seen
          ? (activate ? 'Klima açıldı.' : 'Klima kapandı.')
          : activate
          ? 'Klima ${target.round()}° için açılıyor.'
          : 'Klima kapatılıyor.',
    );
    _scheduleChecks();
    if (seen) unawaited(_readStatus());
    // Gönderim sürerken istek değiştiyse son hâli de uygulanır.
    final wanted = run.activate;
    if (!run.stopped &&
        (wanted != activate || (activate && state.target != target))) {
      _apply = Timer(applyDelay, () {
        _apply = null;
        _start(wanted, tap: wanted != activate);
      });
    }
    return true;
  }

  bool _fail(_Run run, String message) {
    if (run.seen) return true;
    if (!_current(run)) return false;
    if (run.activate && !run.stopped) {
      if (message == unreachableNotice) {
        _withSession(run, (s, id) => s.unresolved(id));
      } else {
        _sessionRemove(run, 'açma isteği sonuçsuz');
      }
    }
    // Komut yola çıktıysa araç onu sonradan uygulayabilir: takip sürer.
    final track = _track;
    if (message == unreachableNotice || run.stopped) {
      track
        ?..target = state.target
        ..until = _ref.read(climateClockProvider)().add(followFor);
    } else {
      _endTrack();
    }
    if (run.stopped) {
      // Durdurma mesajı zaten gösterildi.
      state = state._with(sending: false);
      return false;
    }
    _log('vazgeçildi: ${run.sends} gönderim, ${_elapsed(run)}');
    state = state._with(
      sending: false,
      waking: false,
      wakingFor: () => null,
      failure: run.waking,
      notice: message,
    );
    return false;
  }

  void _scheduleChecks() {
    _cancelChecks();
    for (final d in _recheck) {
      _checks.add(Timer(d, _readStatus));
    }
    _expire = Timer(requestTimeout, _expireRequest);
  }

  /// Süre doldu: karar vermeden önce durum son bir kez okunur (uygulama
  /// askıdayken klima açılmış olabilir).
  Future<void> _expireRequest() async {
    await _readStatus();
    if (!mounted || state.requested == null || state.sending) return;
    _log('komut kabul edildi ama durum değişmedi');
    state = state._with(requested: () => null, notice: unconfirmedNotice);
  }

  /// Okunamazsa bir sonraki okuma beklenir; hata fırlatmaz.
  Future<void> _readStatus() async {
    _ref.invalidate(climateStatusProvider);
    try {
      // Ekran çizilmezken Riverpod yeniden okumayı erteler; saatten istenen
      // klimanın sonucu gecikmesin diye hemen okunur.
      await _ref.read(climateStatusProvider.future);
    } catch (_) {
      // Durum okunamadı; günlüğe servis yazar.
    }
  }

  void _cancelChecks() {
    for (final t in _checks) {
      t.cancel();
    }
    _checks.clear();
    _expire?.cancel();
    _expire = null;
  }

  @override
  void dispose() {
    final run = _run;
    _run = null;
    run?.guard?.cancel();
    _endTrack();
    run?.wake();
    run?.answer(false);
    _apply?.cancel();
    _cancelChecks();
    super.dispose();
  }
}
