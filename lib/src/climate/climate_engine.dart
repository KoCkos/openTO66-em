/// Sürdürme oturumunun kararları (saf Dart, saat dışarıdan verilir).
///
/// Buradan komut gönderilmez; yalnızca sıradaki işe karar verilir.
library;

import 'climate_model.dart';

/// Gönderim sınırları; düğme ([ClimateControlController]) de bunları kullanır.
abstract final class ClimateLimits {
  /// Bir turda en çok gönderim.
  static const int maxSends = 3;

  /// Turun başından bu kadar sonra yeni gönderim başlatılmaz.
  static const Duration sendWindow = Duration(minutes: 4);
  static const Duration retryDelay = Duration(seconds: 5);

  /// Araç, bu süre içinde yanıtlanmış bir komuttan sonrakini reddedebilir.
  static const Duration cooldown = Duration(minutes: 10);

  /// Aracın klimayı kendiliğinden kapattığı süre.
  static const Duration carStops = Duration(minutes: 15);

  /// Klima açılmış mı diye bakış; açık görülürse sonraki erken kapanma "biri
  /// kapattı" sayılır.
  static const Duration seeOn = Duration(minutes: 5);

  /// Aracın kendi kapatmasından hemen önceki bakış ve ayrımın sınırı.
  static const Duration beforeStop = Duration(seconds: 75);
  static const Duration stopMargin = Duration(seconds: 30);

  /// Aracın kendi kapatmasının görüleceği bakış.
  static const Duration firstCheck = Duration(minutes: 15, seconds: 30);

  /// İlk bakıştan sonra sık bakılan süre ve aralıklar.
  static const Duration closeWatch = Duration(minutes: 10);
  static const Duration closeEvery = Duration(minutes: 2);
  static const Duration laterEvery = Duration(minutes: 5);

  /// Süre dolmasına bundan az kaldıysa yeniden açılmaz.
  static const Duration minRemaining = Duration(minutes: 2);

  /// Sonuçsuz turdan sonra bekleme ve en çok tur.
  static const Duration roundDelay = Duration(minutes: 3);
  static const int maxRounds = 3;

  /// Bundan geç gelen alarm planı başlatmaz.
  static const Duration planLate = Duration(minutes: 10);

  /// Süre dolduktan bu kadar sonra artık komut gönderilmez.
  static const Duration stopLate = Duration(minutes: 10);
  static const Duration stopRetryLate = Duration(minutes: 20);

  /// Bakış bu kadar gecikirse (telefon kapalıydı vb.) oturum bırakılır.
  static const Duration stale = Duration(minutes: 20);
}

/// Aracın bildirdiği klima durumu.
enum CarClimate { on, off, unknown }

/// Oturumun neden bittiği.
enum ClimateEnd {
  done('süre doldu'),
  turnedOff('klima araçtan ya da başka yerden kapatıldı'),
  cancelled('kullanıcı bitirdi'),
  lowBattery('batarya %20 altında'),
  inUse('araç kullanımda'),
  failed('araca ulaşılamadı ya da komut uygulanmadı'),
  offFailed('kapatma komutu uygulanmadı'),
  unverified('klima durumu doğrulanamadı'),
  late('telefon zamanında kontrol edemedi'),
  planLate('plan saati 10 dakikadan fazla geçti'),
  clockChanged('telefonun saati geri alındı'),
  background('uygulama arka plandaydı'),
  noSession('oturum kapalı'),
  noVehicle('araç bulunamadı'),
  disabled('klima komutu kapalı'),
  noPermission('alarm izni yok');

  const ClimateEnd(this.text);

  final String text;
}

enum ClimateAction { wait, read, start, stop, finish }

class ClimateStep {
  const ClimateStep(this.action, this.session, {this.end, required this.why});

  final ClimateAction action;

  /// Güncellenmiş oturum ([ClimateAction.wait] için `nextAt` sıradaki bakıştır).
  final ClimateSession session;
  final ClimateEnd? end;
  final String why;
}

DateTime _earlier(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

/// Sıradaki iş. [car] verilmemişse ve gerekliyse [ClimateAction.read] döner.
///
/// [foregroundSince] yalnızca arka planda komut gönderilemeyen sistemde (iOS)
/// verilir: bakış zamanı uygulama öndeyken gelmediyse kendiliğinden açılmaz.
ClimateStep decide(
  ClimateSession s,
  DateTime now, {
  CarClimate? car,
  DateTime? foregroundSince,
}) {
  ClimateStep wait(ClimateSession session, DateTime at, String why) =>
      ClimateStep(ClimateAction.wait, session.copyWith(nextAt: at), why: why);
  ClimateStep finish(ClimateEnd end) =>
      ClimateStep(ClimateAction.finish, s, end: end, why: end.text);
  ClimateStep read() =>
      ClimateStep(ClimateAction.read, s, why: 'durum okunacak');
  final missed = foregroundSince != null && foregroundSince.isAfter(s.nextAt);
  ClimateStep start(ClimateSession session, String why) => missed
      ? finish(ClimateEnd.background)
      : ClimateStep(ClimateAction.start, session, why: why);

  if (s.startedAt.difference(now) > const Duration(minutes: 2)) {
    return finish(ClimateEnd.clockChanged);
  }
  final planAt = s.planAt;
  if (planAt != null && now.difference(planAt) > ClimateLimits.planLate) {
    return finish(ClimateEnd.planLate);
  }
  final deadline = s.deadline;
  var since = now.difference(s.lastSentAt);

  if (s.phase == ClimatePhase.stop || !now.isBefore(deadline)) {
    // 15 dakikada araç kendisi kapatır: kapatma komutu gönderilmez.
    if (!s.duration.extended) return finish(ClimateEnd.done);
    final limit = s.phase == ClimatePhase.stop
        ? ClimateLimits.stopRetryLate
        : ClimateLimits.stopLate;
    if (now.difference(deadline) >= limit) return finish(ClimateEnd.late);
    if (s.phase == ClimatePhase.stop && now.isBefore(s.nextAt)) {
      return wait(s, s.nextAt, 'kapatma yeniden denenecek');
    }
    if (car == null) return read();
    if (car == CarClimate.on) {
      return missed
          ? finish(ClimateEnd.background)
          : ClimateStep(
              ClimateAction.stop,
              s.phase == ClimatePhase.stop
                  ? s
                  : s.copyWith(phase: ClimatePhase.stop, failures: 0),
              why: 'süre doldu, klima açık',
            );
    }
    if (car == CarClimate.off &&
        (s.phase == ClimatePhase.stop ||
            s.onSeen ||
            since >= ClimateLimits.cooldown)) {
      return finish(ClimateEnd.done);
    }
    // Yeni gönderilmiş komut henüz görünmüyor olabilir.
    final again = now.add(ClimateLimits.closeEvery);
    return again.difference(deadline) >= limit
        ? finish(ClimateEnd.unverified)
        : wait(s, again, 'süre doldu, durum henüz belli değil');
  }

  if (foregroundSince == null &&
      now.difference(s.nextAt) > ClimateLimits.stale) {
    return finish(ClimateEnd.late);
  }

  if (s.phase == ClimatePhase.start) {
    if (now.isBefore(s.nextAt)) return wait(s, s.nextAt, 'yeniden denenecek');
    if (s.failures > 0 &&
        deadline.difference(now) < ClimateLimits.minRemaining) {
      return finish(ClimateEnd.done);
    }
    if (car == null) return read();
    if (car == CarClimate.on && s.failures > 0) {
      return wait(
        s.copyWith(phase: ClimatePhase.watch, onSeen: true, failures: 0),
        _earlier(now.add(ClimateLimits.closeEvery), deadline),
        'klima açık görünüyor',
      );
    }
    return start(s, s.failures == 0 ? 'plan başlıyor' : 'yeniden deneme');
  }

  var session = s;
  if (since < const Duration(minutes: -2)) {
    final moved = s.copyWith(lastSentAt: now, stopMayComeAt: stopFrom(now));
    session = moved.copyWith(nextAt: _nextLook(moved, now));
    since = Duration.zero;
  }
  final checkAt = session.lastSentAt.add(ClimateLimits.firstCheck);
  if (car == null) {
    return now.isBefore(session.nextAt)
        ? wait(
            session,
            _earlier(session.nextAt, deadline),
            'araca süre tanınıyor',
          )
        : read();
  }
  if (car == CarClimate.off && _turnedOff(session, now)) {
    return finish(ClimateEnd.turnedOff);
  }
  // Aracın kendi kapatma zamanından önce hiçbir durumda yeniden açılmaz.
  if (now.isBefore(checkAt)) {
    return wait(
      car == CarClimate.on ? session.copyWith(onSeen: true) : session,
      _earlier(_nextLook(session, now), deadline),
      switch (car) {
        CarClimate.on => 'klima açık',
        CarClimate.off => 'kapalı, henüz erken',
        CarClimate.unknown => 'durum okunamadı',
      },
    );
  }
  if (car != CarClimate.off) {
    final on = car == CarClimate.on;
    final every = since < ClimateLimits.firstCheck + ClimateLimits.closeWatch
        ? ClimateLimits.closeEvery
        : ClimateLimits.laterEvery;
    return wait(
      on ? session.copyWith(onSeen: true) : session,
      _earlier(now.add(every), deadline),
      on ? 'klima açık' : 'durum okunamadı',
    );
  }
  if (deadline.difference(now) < ClimateLimits.minRemaining) {
    return finish(ClimateEnd.done);
  }
  return start(
    session.copyWith(phase: ClimatePhase.start, failures: 0, nextAt: now),
    'klima kendiliğinden kapandı',
  );
}

/// [sentAt] anında gönderilen komut için aracın kendi kapatma zamanı.
DateTime stopFrom(DateTime sentAt) => sentAt.add(ClimateLimits.carStops);

/// Aracın klimayı kendiliğinden kapatabileceği en erken zaman. Komut birkaç kez
/// gönderildiyse araç ilkinden saymış olabilir ([ClimateSession.stopMayComeAt]).
DateTime stopDue(ClimateSession s) {
  final own = stopFrom(s.lastSentAt);
  final old = s.stopMayComeAt;
  return old == null ? own : _earlier(old, own);
}

/// Aracın durumuna sıradaki bakış.
DateTime _nextLook(ClimateSession s, DateTime now) {
  for (final at in [
    s.lastSentAt.add(ClimateLimits.seeOn),
    stopDue(s).subtract(ClimateLimits.beforeStop),
  ]) {
    if (at.isAfter(now)) return at;
  }
  return s.lastSentAt.add(ClimateLimits.firstCheck);
}

/// Açık görüldükten sonra, araç kendisi kapatmadan önce kapandıysa biri
/// kapatmıştır: bir daha açılmaz.
bool _turnedOff(ClimateSession s, DateTime now) =>
    s.onSeen && now.isBefore(stopDue(s).subtract(ClimateLimits.stopMargin));

/// Uygulamada okunan durum: komut gönderilmez, yalnızca "açık görüldü" yazılır
/// ya da elle kapatma fark edilir (`null` → oturum biter).
ClimateSession? observe(ClimateSession s, CarClimate car, DateTime now) {
  if (s.phase != ClimatePhase.watch) return s;
  if (car == CarClimate.on) return s.copyWith(onSeen: true);
  if (car == CarClimate.off && _turnedOff(s, now)) return null;
  return s;
}

/// Araç açma komutunu kabul etti (ya da açık olduğu görüldü).
ClimateSession accepted(ClimateSession s, DateTime now) {
  final old = s.stopMayComeAt;
  final next = s.copyWith(
    phase: ClimatePhase.watch,
    lastSentAt: now,
    onSeen: false,
    failures: 0,
    clearPlanAt: true,
    // Araç, komutun kabulünden değil ilk gönderiminden saymış olabilir.
    stopMayComeAt: old != null && old.isAfter(now)
        ? old
        : stopFrom(_earlier(s.lastSentAt, now)),
  );
  return next.copyWith(nextAt: _earlier(_nextLook(next, now), s.deadline));
}

/// Yeni oturum; varsa eskisinin yerine geçer, iki oturum olmaz. [lastOnAt]
/// aracın 15 dakikasını hâlâ sayıyor olabileceği önceki komuttur.
ClimateSession newSession({
  required DateTime now,
  required String vehicleKey,
  required double target,
  required ClimateDuration duration,
  DateTime? lastOnAt,
  DateTime? planAt,
}) {
  final old = lastOnAt?.add(ClimateLimits.carStops);
  return ClimateSession(
    id: '${now.microsecondsSinceEpoch}',
    vehicleKey: vehicleKey,
    target: target,
    duration: duration,
    startedAt: now,
    lastSentAt: now,
    nextAt: planAt == null ? now.add(ClimateLimits.seeOn) : now,
    phase: planAt == null ? ClimatePhase.watch : ClimatePhase.start,
    announce: planAt != null,
    planAt: planAt,
    stopMayComeAt: old != null && old.isAfter(now) ? old : null,
  );
}

enum PlanSkip {
  late('saati 10 dakikadan fazla geçti'),
  otherVehicle('başka araç seçili'),
  replaced('aynı anda başka bir plan vardı'),
  background('uygulama açık değildi');

  const PlanSkip(this.text);

  final String text;
}

class PlanResult {
  const PlanResult(this.data, [this.skipped = const [], this.started]);

  final ClimateData data;
  final List<(ClimatePlan, PlanSkip)> skipped;
  final ClimatePlan? started;
}

/// Zamanı gelen planları işler. Çalışma zamanı komuttan ÖNCE tüketilir; aynı
/// zaman ikinci kez başlatılamaz.
PlanResult runPlans(
  ClimateData data,
  DateTime now, {
  DateTime? foregroundSince,
}) {
  final due = [
    for (final p in data.plans)
      if (p.enabled &&
          p.nextAt != null &&
          !p.nextAt!.isAfter(now.add(const Duration(seconds: 30))))
        p,
  ]..sort((a, b) => a.nextAt!.compareTo(b.nextAt!));
  if (due.isEmpty) return PlanResult(data);

  final plans = [...data.plans];
  final skipped = <(ClimatePlan, PlanSkip)>[];
  (ClimatePlan, DateTime)? chosen;
  for (final p in due) {
    final at = p.nextAt!;
    plans[plans.indexWhere((x) => x.slot == p.slot)] = p.once
        ? p.copyWith(enabled: false, clearNextAt: true)
        : p.copyWith(nextAt: p.nextAfter(at.isAfter(now) ? at : now));
    if (p.vehicleKey != data.vehicleKey) {
      skipped.add((p, PlanSkip.otherVehicle));
    } else if (now.difference(at) > ClimateLimits.planLate) {
      skipped.add((p, PlanSkip.late));
    } else if (foregroundSince != null && foregroundSince.isAfter(at)) {
      skipped.add((p, PlanSkip.background));
    } else {
      if (chosen case (final old, _)) skipped.add((old, PlanSkip.replaced));
      chosen = (p, at);
    }
  }
  var next = data.withPlans(plans);
  if (chosen case (final p, final at)) {
    next = next.withSession(
      newSession(
        now: now,
        vehicleKey: p.vehicleKey,
        target: p.target,
        duration: p.duration,
        lastOnAt: data.lastOnAt,
        planAt: at,
      ),
    );
  }
  return PlanResult(next, skipped, chosen?.$1);
}
