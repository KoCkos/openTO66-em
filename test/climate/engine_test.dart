import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/climate/climate_engine.dart';
import 'package:opento66/src/climate/climate_model.dart';
import 'package:opento66/src/climate/climate_platform.dart';

final _t0 = DateTime(2027, 1, 4, 7);

DateTime _at(num minutes) =>
    _t0.add(Duration(milliseconds: (minutes * 60000).round()));

ClimateSession _s({
  ClimateDuration d = ClimateDuration.h1,
  ClimatePhase phase = ClimatePhase.watch,
  num sent = 0,
  num? next,
  bool onSeen = false,
  int failures = 0,
  num? planAt,
  num? mayStop,
}) => ClimateSession(
  id: '1',
  vehicleKey: 'k',
  target: 22,
  duration: d,
  startedAt: _t0,
  lastSentAt: _at(sent),
  nextAt: _at(next ?? sent + 15.5),
  phase: phase,
  onSeen: onSeen,
  failures: failures,
  planAt: planAt == null ? null : _at(planAt),
  stopMayComeAt: mayStop == null ? null : _at(mayStop),
);

const _on = CarClimate.on;
const _off = CarClimate.off;
const _unknown = CarClimate.unknown;

void main() {
  // (ad, oturum, şimdi, durum, beklenen iş, bitiş nedeni, sıradaki bakış)
  final table =
      <
        (
          String,
          ClimateSession,
          num,
          CarClimate?,
          ClimateAction,
          ClimateEnd?,
          num?,
        )
      >[
        ('erken: bekle', _s(), 5, null, ClimateAction.wait, null, 15.5),
        ('5. dk bakışı', _s(next: 5), 5, _on, ClimateAction.wait, null, 13.75),
        (
          '14. dk bakışı',
          _s(next: 13.75),
          13.75,
          _on,
          ClimateAction.wait,
          null,
          15.5,
        ),
        (
          '14. dakikada kapalı, açık görülmüştü: biri kapattı',
          _s(next: 13.75, onSeen: true),
          13.75,
          _off,
          ClimateAction.finish,
          ClimateEnd.turnedOff,
          null,
        ),
        (
          '15,5 dk kapalı, açık görülmüştü: araç kapattı, aç',
          _s(onSeen: true),
          15.5,
          _off,
          ClimateAction.start,
          null,
          null,
        ),
        ('15,4 dk: bekle', _s(), 15.4, null, ClimateAction.wait, null, 15.5),
        ('15,5 dk: oku', _s(), 15.5, null, ClimateAction.read, null, null),
        ('açık: 2 dk sonra', _s(), 15.5, _on, ClimateAction.wait, null, 17.5),
        (
          'okunamadı: 2 dk sonra',
          _s(),
          15.5,
          _unknown,
          ClimateAction.wait,
          null,
          17.5,
        ),
        (
          '25,4 dk açık: hâlâ 2 dk',
          _s(next: 25.4),
          25.4,
          _on,
          ClimateAction.wait,
          null,
          27.4,
        ),
        (
          '25,5 dk açık: 5 dk',
          _s(next: 25.5),
          25.5,
          _on,
          ClimateAction.wait,
          null,
          30.5,
        ),
        (
          'kapalı: yeniden aç',
          _s(),
          15.5,
          _off,
          ClimateAction.start,
          null,
          null,
        ),
        (
          '10 dk kapalı, açık görülmedi: henüz açma',
          _s(next: 10),
          10,
          _off,
          ClimateAction.wait,
          null,
          13.75,
        ),
        (
          '9,9 dk kapalı, açık görülmedi: bekle',
          _s(next: 9.9),
          9.9,
          _off,
          ClimateAction.wait,
          null,
          13.75,
        ),
        (
          '9,9 dk kapalı, açık görüldü: biri kapattı',
          _s(next: 9.9, onSeen: true),
          9.9,
          _off,
          ClimateAction.finish,
          ClimateEnd.turnedOff,
          null,
        ),
        (
          'önceki komutun süresi dolmuş olabilir',
          _s(next: 9.9, onSeen: true, mayStop: 8),
          9.9,
          _off,
          ClimateAction.wait,
          null,
          15.5,
        ),
        (
          '2 dk kalmışken açılır',
          _s(d: ClimateDuration.m30, sent: 12.5, next: 28),
          28,
          _off,
          ClimateAction.start,
          null,
          null,
        ),
        (
          '2 dakikadan az kaldıysa açılmaz',
          _s(d: ClimateDuration.m30, sent: 12.5, next: 28.1),
          28.1,
          _off,
          ClimateAction.finish,
          ClimateEnd.done,
          null,
        ),
        (
          'süre doldu: durum oku',
          _s(sent: 46.5, next: 60),
          60,
          null,
          ClimateAction.read,
          null,
          null,
        ),
        (
          'süre doldu, açık: kapat',
          _s(sent: 46.5, next: 60),
          60,
          _on,
          ClimateAction.stop,
          null,
          null,
        ),
        (
          'süre doldu, kapalı: bitti',
          _s(sent: 46.5, next: 60),
          60,
          _off,
          ClimateAction.finish,
          ClimateEnd.done,
          null,
        ),
        (
          'yeni komut henüz görünmüyor: bekle',
          _s(sent: 57, next: 60),
          60,
          _off,
          ClimateAction.wait,
          null,
          62,
        ),
        (
          'süre sonunda hâlâ belirsiz: bırak',
          _s(sent: 57, next: 68),
          68,
          _unknown,
          ClimateAction.finish,
          ClimateEnd.unverified,
          null,
        ),
        (
          'süre sonundan 10 dk sonra komut yok',
          _s(sent: 46.5, next: 60),
          70,
          _on,
          ClimateAction.finish,
          ClimateEnd.late,
          null,
        ),
        (
          'yeniden başlatma, bitiş geçmiş',
          _s(),
          600,
          null,
          ClimateAction.finish,
          ClimateEnd.late,
          null,
        ),
        (
          'kapatma yeniden denemesi bekler',
          _s(phase: ClimatePhase.stop, sent: 46.5, next: 63, failures: 1),
          61,
          null,
          ClimateAction.wait,
          null,
          63,
        ),
        (
          'kapatma yeniden',
          _s(phase: ClimatePhase.stop, sent: 46.5, next: 63, failures: 1),
          63,
          _on,
          ClimateAction.stop,
          null,
          null,
        ),
        (
          'bakış 20 dk gecikti: sürer',
          _s(d: ClimateDuration.h2),
          35.5,
          null,
          ClimateAction.read,
          null,
          null,
        ),
        (
          'bakış 20 dakikadan fazla gecikti',
          _s(d: ClimateDuration.h2),
          36,
          null,
          ClimateAction.finish,
          ClimateEnd.late,
          null,
        ),
        (
          'saat ileri atladı',
          _s(),
          24 * 60,
          null,
          ClimateAction.finish,
          ClimateEnd.late,
          null,
        ),
        (
          'saat geri alındı',
          _s(),
          -60,
          null,
          ClimateAction.finish,
          ClimateEnd.clockChanged,
          null,
        ),
        (
          'saat son komuttan geriye: yeniden say',
          _s(sent: 30, next: 45.5),
          20,
          null,
          ClimateAction.wait,
          null,
          25,
        ),
        (
          'plan zamanında',
          _s(phase: ClimatePhase.start, planAt: 0, next: 0),
          0,
          _off,
          ClimateAction.start,
          null,
          null,
        ),
        (
          'plan 10 dk geç',
          _s(phase: ClimatePhase.start, planAt: 0, next: 0),
          10,
          _off,
          ClimateAction.start,
          null,
          null,
        ),
        (
          'plan 10 dakikadan geç',
          _s(phase: ClimatePhase.start, planAt: 0, next: 0),
          10.1,
          null,
          ClimateAction.finish,
          ClimateEnd.planLate,
          null,
        ),
        (
          'yeniden deneme zamanı gelmedi',
          _s(phase: ClimatePhase.start, next: 18.5, failures: 1),
          17,
          null,
          ClimateAction.wait,
          null,
          18.5,
        ),
        (
          'yeniden denemede klima açık çıktı',
          _s(phase: ClimatePhase.start, next: 18.5, failures: 1),
          18.5,
          _on,
          ClimateAction.wait,
          null,
          20.5,
        ),
        (
          'yeniden denemede kapalı',
          _s(phase: ClimatePhase.start, next: 18.5, failures: 1),
          18.5,
          _off,
          ClimateAction.start,
          null,
          null,
        ),
        (
          '15 dakikalıkta kapatma yok',
          _s(d: ClimateDuration.m15, phase: ClimatePhase.start, next: 15),
          15,
          _on,
          ClimateAction.finish,
          ClimateEnd.done,
          null,
        ),
      ];

  for (final (name, session, now, car, action, end, next) in table) {
    test(name, () {
      final step = decide(session, _at(now), car: car);
      expect(step.action, action, reason: step.why);
      expect(step.end, end);
      if (next != null) expect(step.session.nextAt, _at(next));
    });
  }

  test('iOS: bakış zamanı arkadayken geldiyse açma/kapatma yok', () {
    for (final (now, car) in [(20.0, _off), (60.0, _on)]) {
      final step = decide(
        _s(sent: now == 60 ? 46.5 : 0, next: now == 60 ? 60 : 15.5),
        _at(now),
        car: car,
        foregroundSince: _at(now + 0.1),
      );
      expect(step.end, ClimateEnd.background);
    }
  });

  test('uygulamada okunan durum: açık görülür, erken kapatma bitirir', () {
    final seen = observe(_s(), _on, _at(3))!;
    expect(seen.onSeen, isTrue);
    expect(observe(seen, _off, _at(9)), isNull);
    expect(observe(seen, _off, _at(12)), isNull);
    expect(observe(seen, _off, _at(14.6)), isNotNull);
    // Araç daha önceki bir komuttan sayıyor olabilir.
    expect(observe(_s(onSeen: true, mayStop: 8), _off, _at(9)), isNotNull);
    expect(observe(_s(), _off, _at(3)), isNotNull);
    final starting = _s(phase: ClimatePhase.start);
    expect(observe(starting, _on, _at(1)), same(starting));
  });

  test('yeni oturum: önceki komutun 15 dakikası hatırlanır', () {
    final s = newSession(
      now: _at(12),
      vehicleKey: 'k',
      target: 22,
      duration: ClimateDuration.h1,
      lastOnAt: _t0,
    );
    expect(s.stopMayComeAt, _at(15));
  });

  group('plan zamanı', () {
    ClimatePlan p(Set<int> days, {int h = 0, int m = 5}) =>
        ClimatePlan(slot: 0, vehicleKey: 'k', hour: h, minute: m, days: days);

    test('gece yarısı ve hafta günü', () {
      // 4 Ocak 2027 Pazartesi.
      final late = DateTime(2027, 1, 4, 23, 59);
      expect(p({}).nextAfter(late), DateTime(2027, 1, 5, 0, 5));
      expect(p({1}).nextAfter(late), DateTime(2027, 1, 11, 0, 5));
      expect(p({7}).nextAfter(late), DateTime(2027, 1, 10, 0, 5));
      expect(
        p({1}).nextAfter(DateTime(2027, 1, 4)),
        DateTime(2027, 1, 4, 0, 5),
      );
      // Tam o anda bir sonraki alınır.
      expect(
        p({1}).nextAfter(DateTime(2027, 1, 4, 0, 5)),
        DateTime(2027, 1, 11, 0, 5),
      );
      expect(
        p({}, h: 7, m: 30).nextAfter(DateTime(2027, 12, 31, 8)),
        DateTime(2028, 1, 1, 7, 30),
      );
    });

    test('bir kez çalışan plan kendini kapatır', () {
      final data = ClimateData(
        vehicleKey: 'k',
        plans: [p({}).copyWith(nextAt: _t0)],
      );
      final r = runPlans(data, _t0);
      expect(r.started, isNotNull);
      expect(r.data.plans.single.enabled, isFalse);
      expect(r.data.plans.single.nextAt, isNull);
      expect(runPlans(r.data, _t0).started, isNull);
    });
  });

  test('metinler', () {
    String to(int h, int m) => clockTo(DateTime(2027, 1, 4, h, m));
    expect(to(14, 45), "14:45'e");
    expect(to(14, 30), "14:30'a");
    expect(to(14, 40), "14:40'a");
    expect(to(14, 20), "14:20'ye");
    expect(to(14, 6), "14:06'ya");
    expect(to(14, 0), "14:00'e");
    expect(to(0, 0), "00:00'a");
    final now = DateTime(2027, 1, 4, 20);
    expect(nextRunText(DateTime(2027, 1, 5, 7, 30), now), 'Yarın 07:30');
    expect(nextRunText(DateTime(2027, 1, 8, 7, 30), now), 'Cum 07:30');
    expect(
      sessionUntilText(_s(d: ClimateDuration.untilOff)),
      'siz kapatana kadar, en geç 13:00',
    );
  });

  test('alarm kimlikleri sabit; kalıcı bildirim yalnız süreli oturumda', () {
    final data = ClimateData(
      vehicleKey: 'k',
      session: _s(),
      plans: [
        ClimatePlan(
          slot: 3,
          vehicleKey: 'k',
          hour: 7,
          minute: 30,
          nextAt: _at(30),
        ),
      ],
    );
    expect(alarmTimes(data), {
      kClimateSessionAlarm: _at(15.5),
      kClimatePlanAlarm + 3: _at(30),
    });
    expect(ongoingFor(data)!.body, "08:00'e kadar · 22°");
    expect(ongoingFor(data)!.ongoing, isTrue);
    expect(ongoingFor(data.withSession(_s(d: ClimateDuration.m15))), isNull);
    expect(remindersFor(data, _t0).map((r) => r.$1), [_at(15.5), _at(30)]);
  });
}
