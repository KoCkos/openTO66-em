/// Siri ve Kestirmeler'den gelen istekleri uygular ve söylenecek cümleyi üretir
/// (docs/SIRI.md). Arayüz yoktur; sağlayıcılar uygulamadakilerle aynıdır.
///
/// Kurallar: onaylanmamış bir şey "oldu" diye söylenmez; 15 dakikadan eski
/// bilginin yaşı söylenir; [deadline] geçtikten sonra araca bir şey
/// gönderilmez; araç komutu yinelenmez; eşleştirme ve anahtar kurulumu
/// buradan başlatılmaz. Cümlelerde plaka ve şasi numarası yoktur.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../ble/ble.dart';
import '../ble/smart_access_providers.dart';
import '../charging/charge_estimator.dart';
import '../charging/charging_providers.dart';
import '../cloud/api_client.dart';
import '../cloud/cloud_providers.dart';
import '../cloud/models.dart';
import '../cloud/vin_service.dart';
import '../core/app_config.dart';
import '../core/api_profile.dart';
import '../diag/diag_log.dart';
import '../offline/offline_vault.dart';
import '../ui/appearance/appearance_providers.dart';
import '../ui/car_pose.dart';
import '../ui/climate_control.dart';
import '../ui/offline_access.dart';
import '../ui/quick_command.dart';
import '../ui/ui_providers.dart';
import '../ui/vehicle_link.dart';
import '../ui/walk_away.dart';

/// Eylem adları; `ios/Runner/SiriIntents.swift` ile aynı olmalıdır.
abstract final class SiriAction {
  static const klimaAc = 'klimaAc';
  static const klimaKapat = 'klimaKapat';
  static const bataryaDurumu = 'bataryaDurumu';
  static const sarjBitisi = 'sarjBitisi';
  static const kilitle = 'kilitle';
  static const kilitAc = 'kilitAc';
  static const bagajAc = 'bagajAc';
  static const bagajKapat = 'bagajKapat';
  static const aracCalistir = 'aracCalistir';
  static const aracDurumu = 'aracDurumu';

  static const all = [
    klimaAc,
    klimaKapat,
    bataryaDurumu,
    sarjBitisi,
    kilitle,
    kilitAc,
    bagajAc,
    bagajKapat,
    aracCalistir,
    aracDurumu,
  ];
}

@immutable
class SiriReply {
  const SiriReply(this.ok, this.speech);

  const SiriReply.fail(this.speech) : ok = false;

  final bool ok;
  final String speech;

  Map<String, Object> toMap() => {'ok': ok, 'speech': speech};
}

final siriActionsProvider = Provider<SiriActions>(SiriActions.new);

class SiriActions {
  SiriActions(this._ref);

  final Ref _ref;

  /// Bundan eski bilginin yaşı söylenir.
  static const Duration oldAfter = Duration(minutes: 15);

  /// Aynı klima komutu bu süre içinde sonuçlandıysa yeniden gönderilmez.
  static const Duration repeatWindow = Duration(minutes: 10);

  /// Araç klima durumunu yaklaşık 4 dakikada bildirebilir. Bundan yeni bir
  /// kayıt, araç tersini söylese de yineleme sayılır.
  static const Duration reportDelay = Duration(minutes: 5);

  /// Komuttan önce en az bu kadar süre kalmalı: aracın yanıtı için beklenen
  /// süre (5 sn) son süreden önce bitsin.
  static const Duration commandReserve = Duration(seconds: 6);

  /// Cevabın Siri'ye yetişmesi için ayrılan pay.
  static const Duration _margin = Duration(milliseconds: 500);

  /// Son sonuçlanan klima komutu: `zaman|açık|sıcaklık`.
  static const climateRecordKey = 'siri.klima';

  static const noApi = 'Uygulamayı açıp API dosyasını ekleyin.';
  static const signedOut = 'Uygulamayı açıp giriş yapın.';
  static const noVehicle = 'Uygulamayı açıp aracınızı seçin.';
  static const noPairing =
      'Bu telefon araca henüz bağlanmamış. Uygulamayı açıp dijital anahtarı '
      'kurun ve araca bir kez bağlanın.';
  static const noKey =
      'Bu telefonda dijital anahtar yok. Uygulamayı açıp kurun.';
  static const unreachable =
      'Araca ulaşamadım. Yakınında olup yeniden deneyin.';
  static const uncertain =
      'Araçtan onay alınamadı. Gerçekleşip gerçekleşmediğini araçtan kontrol '
      'edin.';
  static const asleep =
      'Araç uykuda görünüyor. Komut gönderildi; bir iki dakika sonra yeniden '
      'söyleyin.';
  static const climateOnSent =
      'Klima komutu az önce gönderildi, araç uyguluyor.';
  static const climateOffSent =
      'Klima kapatma komutu az önce gönderildi, araç uyguluyor.';
  static const tooLate = 'Süre yetmedi, komut gönderilmedi. Yeniden söyleyin.';
  static const noData =
      'Araç bilgisi alınamadı. İnternet bağlantısını kontrol edip yeniden '
      'deneyin.';

  DateTime _now() => _ref.read(clockProvider)();

  Duration _left(DateTime deadline) {
    final d = deadline.difference(_now()) - _margin;
    return d.isNegative ? Duration.zero : d;
  }

  Future<T> _within<T>(Future<T> f, DateTime deadline, [Duration? most]) {
    final left = _left(deadline);
    return f.timeout(most != null && most < left ? most : left);
  }

  /// Hiç hata fırlatmaz.
  Future<SiriReply> run(
    String action, {
    int? temperature,
    required DateTime deadline,
  }) async {
    final started = _now();
    SiriReply reply;
    try {
      reply = await _run(action, temperature, deadline);
    } on TimeoutException {
      reply = const SiriReply.fail(
        'Zamanında yanıt alınamadı. Uygulamadan kontrol edin.',
      );
    } on ApiAuthException {
      reply = const SiriReply.fail(
        'Oturumun süresi dolmuş. Uygulamayı açıp yeniden giriş yapın.',
      );
    } catch (_) {
      reply = const SiriReply.fail(
        'İşlem yapılamadı. Uygulamayı açıp deneyin.',
      );
    }
    DiagLog.instance.add(
      'SİRİ',
      '${SiriAction.all.contains(action) ? action : 'bilinmeyen'}: '
          '${reply.ok ? 'tamam' : 'olmadı'}, '
          '${_now().difference(started).inSeconds} sn',
    );
    return reply;
  }

  Future<SiriReply> _run(String action, int? temperature, DateTime deadline) {
    if (!SiriAction.all.contains(action)) {
      return Future.value(const SiriReply.fail('Bu işlem tanınmıyor.'));
    }
    return _withVehicle(deadline, (entry) {
      return switch (action) {
        SiriAction.klimaAc => _climate(entry, true, temperature, deadline),
        SiriAction.klimaKapat => _climate(entry, false, null, deadline),
        SiriAction.bataryaDurumu => _battery(entry, deadline),
        SiriAction.sarjBitisi => _chargeEnd(entry, deadline),
        SiriAction.aracDurumu => _status(entry, deadline),
        SiriAction.kilitle => _command(CarCommand.doorClose, deadline),
        SiriAction.kilitAc => _command(CarCommand.doorOpen, deadline),
        SiriAction.bagajAc => _command(CarCommand.etgOpen, deadline),
        SiriAction.bagajKapat => _command(CarCommand.etgClose, deadline),
        _ => _command(CarCommand.carStart, deadline),
      };
    });
  }

  /// API dosyası, oturum ve araç seçimi.
  Future<SiriReply> _withVehicle(
    DateTime deadline,
    Future<SiriReply> Function(VinEntry) job,
  ) async {
    if (ApiProfile.active == null) return const SiriReply.fail(noApi);
    if (!_ref.read(authControllerProvider).isAuthenticated) {
      final status = _ref.read(authControllerProvider).status;
      if (status != AuthStatus.unauthenticated) {
        await _within(
          _ref.read(authControllerProvider.notifier).restore(),
          deadline,
          const Duration(seconds: 6),
        );
      }
      if (!_ref.read(authControllerProvider).isAuthenticated) {
        return const SiriReply.fail(signedOut);
      }
    }
    var entry = _ref.read(selectedVehicleProvider);
    if (entry == null) {
      final found =
          await _within(
            _ref.read(offlineAccessProvider).storedVehicle(),
            deadline,
          ) ??
          _ref
              .read(lastVehicleProvider)
              .pick(
                await _within(
                  _ref.read(vinListsProvider.future),
                  deadline,
                  const Duration(seconds: 6),
                ),
              );
      entry = _ref.read(selectedVehicleProvider);
      if (entry == null) {
        if (found == null) return const SiriReply.fail(noVehicle);
        _ref.read(selectedVehicleProvider.notifier).state = entry = found;
      }
    }
    return job(entry);
  }

  // ------------------------------------------------------------------ klima

  Future<SiriReply> _climate(
    VinEntry entry,
    bool on,
    int? temperature,
    DateTime deadline,
  ) async {
    ClimateStatus? car;
    try {
      car = await _within(
        _ref.read(climateServiceProvider).fetchStatus(entry.vin),
        deadline,
        const Duration(seconds: 5),
      );
      if (car?.available == false) car = null;
    } on Exception {
      car = null; // Durum okunamadı; komut yine denenir.
    }
    final existed = _ref.exists(climateControlProvider);
    final control = _ref.read(climateControlProvider.notifier);
    var state = _ref.read(climateControlProvider);
    var target = state.target;
    if (temperature != null) {
      target = temperature.toDouble();
    } else if ((!existed || state.reported == null) &&
        car?.temperatureC != null) {
      target = car!.temperatureC!;
    }
    target = target
        .clamp(RouteShareConfig.minTempC, RouteShareConfig.maxTempC)
        .roundToDouble();

    final already = SiriReply(
      true,
      on ? 'Klima zaten açık.' : 'Klima zaten kapalı.',
    );
    // Uygulamadan verilmiş ters bir istek bekliyorsa yineleme sayılmaz.
    final opposite =
        (state.requested != null && state.requested != on) ||
        (state.waking && state.on != on);
    if (!opposite) {
      final temp = car?.temperatureC;
      final otherTarget = on && temp != null && temp.round() != target.round();
      if (car?.activate == on && (temperature == null || !otherTarget)) {
        return already;
      }
      final age = _sentAgo(on, target);
      final reported = car?.activate;
      final contradicted = reported != null && (reported != on || otherTarget);
      if (age != null && (!contradicted || age < reportDelay)) {
        return SiriReply(true, on ? climateOnSent : climateOffSent);
      }
    }
    if (state.sending && !state.waking) {
      return const SiriReply.fail(
        'Başka bir klima komutu gönderiliyor. Birazdan yeniden söyleyin.',
      );
    }
    if (_left(deadline) < const Duration(seconds: 2)) {
      return const SiriReply.fail(tooLate);
    }

    const failed = SiriReply.fail(
      'Klima komutu uygulanamadı. Biraz sonra yeniden söyleyin ya da '
      'uygulamadan kontrol edin.',
    );
    final bool sent;
    try {
      sent = await _within(control.request(on: on, target: target), deadline);
    } on TimeoutException {
      return const SiriReply.fail(
        'Klima komutunun sonucu henüz belli değil. Biraz sonra yeniden '
        'söyleyin.',
      );
    }
    if (!sent) return failed;
    state = await _settled(deadline);
    if (state.sending || state.waking) {
      return const SiriReply(true, asleep);
    }
    final degrees = target.round();
    final String speech;
    if (state.requested == on) {
      speech = on
          ? 'Klima $degrees derece için açılıyor.'
          : 'Klima kapatılıyor.';
    } else if (state.reported == on) {
      speech = on ? 'Klima $degrees derece için açık.' : 'Klima kapalı.';
    } else {
      return failed;
    }
    await _ref
        .read(sharedPreferencesProvider)
        ?.setString(
          climateRecordKey,
          '${_now().millisecondsSinceEpoch}|${on ? 1 : 0}|$degrees',
        );
    _forgetOnChange(on, target);
    return SiriReply(true, speech);
  }

  ProviderSubscription<ClimateControlState>? _record;

  /// Uygulamadan sonradan başka bir istek verilirse ya da araç tersini
  /// bildirmeye başlarsa kayıt geçersizdir.
  void _forgetOnChange(bool on, double target) {
    _record?.close();
    _record = _ref.listen<ClimateControlState>(climateControlProvider, (
      before,
      s,
    ) {
      final other =
          (s.requested != null && s.requested != on) ||
          (s.waking && s.on != on) ||
          (before?.reported == on && s.reported == !on) ||
          (on && before?.target == target && s.target != target);
      if (other) {
        unawaited(
          _ref.read(sharedPreferencesProvider)?.remove(climateRecordKey),
        );
      }
    });
  }

  /// Uyandırma sürerken sonuç gelirse onu bekler; en geç son süreye kadar.
  Future<ClimateControlState> _settled(DateTime deadline) async {
    bool busy(ClimateControlState s) => s.sending || s.waking;
    if (busy(_ref.read(climateControlProvider))) {
      final done = Completer<void>();
      final sub = _ref.listen<ClimateControlState>(climateControlProvider, (
        _,
        s,
      ) {
        if (!busy(s) && !done.isCompleted) done.complete();
      });
      try {
        await _within(done.future, deadline);
      } on TimeoutException {
        // Araç henüz yanıtlamadı.
      } finally {
        sub.close();
      }
    }
    return _ref.read(climateControlProvider);
  }

  /// Aynı komut tekrar penceresinde sonuçlandıysa üzerinden geçen süre.
  Duration? _sentAgo(bool on, double target) {
    final parts = _ref
        .read(sharedPreferencesProvider)
        ?.getString(climateRecordKey)
        ?.split('|');
    if (parts == null || parts.length != 3) return null;
    final at = int.tryParse(parts[0]);
    if (at == null ||
        parts[1] != (on ? '1' : '0') ||
        (on && parts[2] != '${target.round()}')) {
      return null;
    }
    final age = _now().difference(DateTime.fromMillisecondsSinceEpoch(at));
    return !age.isNegative && age < repeatWindow ? age : null;
  }

  // ------------------------------------------------------------------ bilgi

  /// Sunucudaki güncel özet; alınamazsa `null`.
  Future<VehicleSummary?> _summary(VinEntry entry, DateTime deadline) async {
    try {
      final s = await _within(
        _ref.read(vehicleServiceProvider).fetchSummary(entry),
        deadline,
        const Duration(seconds: 10),
      );
      unawaited(
        _ref.read(offlineAccessProvider).onSummary(entry, s).catchError((_) {}),
      );
      return s;
    } on ApiAuthException {
      rethrow;
    } on Exception {
      return null;
    }
  }

  Future<SiriReply> _battery(VinEntry entry, DateTime deadline) async {
    final s = await _summary(entry, deadline);
    var percent = s?.batteryPercent;
    var range = s?.range;
    var at = s == null ? null : _dataTime(s);
    if (percent == null && range == null) {
      final accountId = _ref.read(accountIdProvider);
      final LastKnownEnergy? last = accountId == null
          ? null
          : await _within(
              _ref.read(offlineVaultProvider).readEnergy(accountId, entry.vin),
              deadline,
            );
      if (last == null) return const SiriReply.fail(noData);
      percent = last.percent;
      range = last.range;
      at = last.at;
    }
    final parts = [
      if (percent != null) 'Batarya yüzde $percent',
      if (range != null) 'menzil ${_distance(range)}',
    ];
    if (parts.isEmpty) return const SiriReply.fail(noData);
    final text = parts.join(', ');
    return SiriReply(
      true,
      '${text[0].toUpperCase()}${text.substring(1)}.${_age(at)}',
    );
  }

  Future<SiriReply> _chargeEnd(VinEntry entry, DateTime deadline) async {
    final s = await _summary(entry, deadline);
    if (s == null) return const SiriReply.fail(noData);
    final prefs = _ref.read(chargingPrefsProvider);
    final snap = ChargeEstimator.analyze(
      summary: s,
      samples: _ref.read(chargeSessionStoreProvider).samples,
      now: _now(),
      targetPercent: prefs.targetPercent,
      pricePerKwh: prefs.pricePerKwh,
      dcPricePerKwh: prefs.dcPricePerKwh,
      acKw: prefs.acKw,
    );
    final age = _age(_dataTime(s));
    if (!snap.isActive) {
      return SiriReply(true, 'Araç şu anda şarj olmuyor.$age');
    }
    final soc = snap.soc;
    if (soc != null && soc >= snap.targetPercent) {
      return SiriReply(
        true,
        'Batarya yüzde $soc. Yüzde ${snap.targetPercent} hedefine ulaşılmış.'
        '$age',
      );
    }
    final eta = snap.eta;
    if (eta == null) {
      return SiriReply(
        true,
        'Araç şarj oluyor, bitiş saati henüz hesaplanamadı.$age',
      );
    }
    return SiriReply(
      true,
      'Yüzde ${snap.targetPercent} hedefi için tahmini bitiş '
      '${_clockText(eta.finishAt)}.$age',
    );
  }

  Future<SiriReply> _status(VinEntry entry, DateTime deadline) async {
    final parts = <String>[];
    // Kilit durumu yalnızca Bluetooth bağlantısı varken bilinir.
    if (_ref.exists(smartAccessControllerProvider)) {
      final status = _ref.read(smartAccessControllerProvider).lastStatus;
      final lock = status?.status.vehLockState;
      if (lock == 1 || lock == 2) {
        parts.add(
          'Araç ${lock == 1 ? 'kilitli' : 'kilitli değil'}.'
          '${_age(status!.receivedAt)}',
        );
      }
    }
    final known = parts.isNotEmpty;
    final s = await _summary(entry, deadline);
    if (s != null) {
      final inside = s.insideTemp;
      final battery = s.batteryTemperature;
      final values = [
        if (inside != null) 'İç sıcaklık ${_degrees(inside)}.',
        if (battery != null) 'Batarya sıcaklığı ${_degrees(battery)}.',
      ];
      if (values.isNotEmpty) {
        final age = _age(_dataTime(s));
        parts.add('${values.join(' ')}$age');
      }
    }
    if (parts.isEmpty) return const SiriReply.fail(noData);
    if (!known) parts.add('Kilit durumu bilinmiyor.');
    return SiriReply(true, parts.join(' '));
  }

  static DateTime? _dataTime(VehicleSummary s) =>
      DateTime.tryParse(s.lastSyncAt ?? '') ?? s.fetchedAt;

  String _age(DateTime? at) {
    if (at == null) return ' Bilginin ne zamandan kaldığı bilinmiyor.';
    final d = _now().difference(at);
    if (d <= oldAfter) return '';
    final text = d.inHours < 1
        ? '${d.inMinutes} dakika'
        : d.inDays < 1
        ? '${d.inHours} saat'
        : '${d.inDays} gün';
    return ' Bu bilgi $text önceki.';
  }

  String _clockText(DateTime at) {
    final local = at.toLocal();
    final now = _now().toLocal();
    final days = DateTime.utc(
      local.year,
      local.month,
      local.day,
    ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    final time =
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
    return switch (days) {
      0 => 'saat $time',
      1 => 'yarın saat $time',
      _ => '$days gün sonra saat $time',
    };
  }

  static String _distance(UnitValue v) =>
      '${v.value.round()} ${v.unit == 'mi' ? 'mil' : 'kilometre'}';

  static String _degrees(UnitValue v) =>
      '${v.value.round()} ${v.unit == '°F' ? 'fahrenhayt' : 'derece'}';

  // -------------------------------------------------------------- Bluetooth

  Future<SiriReply> _command(int command, DateTime deadline) async {
    if (_ref.exists(quickCommandProvider) &&
        _ref.read(quickCommandProvider).busy) {
      return const SiriReply.fail('Önceki işlem sürüyor. Biraz bekleyin.');
    }
    final controller = _ref.read(smartAccessControllerProvider);
    final link = _ref.read(vehicleLinkProvider.notifier);
    try {
      if (controller.state != SmartAccessState.ready) {
        final problem = await _connect(link, deadline);
        if (problem != null) return SiriReply.fail(problem);
      }
      if (_left(deadline) < commandReserve) {
        return const SiriReply.fail(tooLate);
      }
      final sentAt = _now();
      try {
        await _within(
          controller.sendCommand(
            command,
            approval: const CommandApproval(
              userConfirmed: true,
              safeConditionConfirmed: true,
            ),
          ),
          deadline,
        );
      } on CommandRejectedException catch (e) {
        return SiriReply.fail('${commandErrorText(e)} Komut gönderilmedi.');
      } catch (_) {
        return const SiriReply.fail(uncertain);
      }
      _ref.read(carPoseProvider.notifier).applyConfirmed(command);
      return SiriReply(
        true,
        await _done(controller, command, sentAt, deadline),
      );
    } finally {
      await _releaseIfBackground(link);
    }
  }

  /// Yalnızca bu telefonun daha önce bağlandığı araca bağlanır. Olmazsa
  /// söylenecek cümleyi döndürür.
  Future<String?> _connect(
    VehicleLinkController link,
    DateTime deadline,
  ) async {
    final vin = _ref.read(selectedVehicleProvider)?.vin;
    final accountId = _ref.read(accountIdProvider);
    if (vin == null || accountId == null) return signedOut;
    final car = await _within(
      _ref.read(offlineVaultProvider).readPairedCar(accountId, vin),
      deadline,
    );
    if (car == null) return noPairing;
    final bonded = await _within(
      _ref.read(bleBondedProvider)(car.name ?? ''),
      deadline,
    );
    if (bonded == false) return noPairing;

    final most = _left(deadline) - commandReserve;
    if (most <= Duration.zero) return tooLate;
    final connecting = link.connect();
    final bool ok;
    try {
      ok = await connecting.timeout(most);
    } on TimeoutException {
      // Geç kurulan bağlantı yalnızca bırakılır; komut gönderilmez.
      unawaited(
        connecting.then((_) => _releaseIfBackground(link), onError: (_) {}),
      );
      return unreachable;
    }
    if (ok) return null;
    final state = _ref.read(vehicleLinkProvider);
    if (state.needsSetup) return noKey;
    final error = state.error;
    return error != null && error.startsWith('Bluetooth') ? error : unreachable;
  }

  /// Kilit durumu araçtan gelirse onu, gelmezse yalnızca onayı söyler.
  Future<String> _done(
    SmartAccessController controller,
    int command,
    DateTime sentAt,
    DateTime deadline,
  ) async {
    final want = switch (command) {
      CarCommand.doorClose => 1,
      CarCommand.doorOpen => 2,
      _ => null,
    };
    if (want != null) {
      bool matches(VerifiedCarStatus? s) =>
          s != null &&
          s.status.vehLockState == want &&
          !s.receivedAt.isBefore(sentAt);
      var seen = matches(controller.lastStatus);
      if (!seen) {
        try {
          await _within(
            controller.statusStream.firstWhere(matches),
            deadline,
            const Duration(seconds: 2),
          );
          seen = true;
        } catch (_) {
          // Durum gelmedi.
        }
      }
      if (seen) return want == 1 ? 'Araç kilitlendi.' : 'Kilit açıldı.';
    }
    final name = switch (command) {
      CarCommand.doorClose => 'Kilitleme',
      CarCommand.doorOpen => 'Kilit açma',
      CarCommand.etgOpen => 'Bagaj açma',
      CarCommand.etgClose => 'Bagaj kapatma',
      _ => 'Çalıştırma',
    };
    return '$name komutunu araç onayladı.';
  }

  /// Uygulama ekranda değilse bağlantı bırakılır; otomatik kilit bağlantıyı
  /// tutuyorsa dokunulmaz.
  Future<void> _releaseIfBackground(VehicleLinkController link) async {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive) {
      return;
    }
    if (_ref.read(linkOwnerProvider)()) return;
    if (!link.mounted) return;
    try {
      await link.release().timeout(const Duration(seconds: 2));
    } catch (_) {
      // Bağlantı motor kapanınca da düşer.
    }
  }
}
