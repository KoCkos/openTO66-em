import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/climate/climate_engine.dart';
import 'package:opento66/src/climate/climate_model.dart';
import 'package:opento66/src/climate/climate_platform.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/climate_grpc.dart';

import 'support.dart';

const _failed = ClimateCommandOutcome.failed;
const _silent = ClimateCommandOutcome.noAnswer;

Future<void> _minutes(Rig r, num m) =>
    r.runFor(Duration(seconds: (m * 60).round()));

/// Süresi dolan ilk bakışa kadar ilerletir ve bir tur çalıştırır.
Future<void> _atCheck(Rig r) async {
  final due = r.session!.lastSentAt.add(ClimateLimits.firstCheck);
  // Aradaki bakışlar (5. ve 14. dakika) komut göndermez.
  while (r.session!.nextAt.isBefore(due)) {
    r.clock.now = r.session!.nextAt;
    await r.runner.tick();
  }
  r.clock.now = r.session!.nextAt;
  await r.runner.tick();
}

void main() {
  test('1 saat: araç 15 dakikada kapatır; komut sayısı ve zamanları', () async {
    final r = Rig();
    final start = r.clock.now;
    await r.tap();
    await _minutes(r, 180);
    expect(r.commands(start), ['+0.0', '+15.5', '+31.0', '+46.5', '-60.0']);
    expect(r.session, isNull);
    expect(r.car.on, isFalse);
    expect(r.platform.last.session, isNull);
    expect(r.notes, isEmpty);
  });

  test('30 dk ve 2 saat; bitince bir daha komut yok', () async {
    for (final (d, count) in [
      (ClimateDuration.m30, 3),
      (ClimateDuration.h2, 9),
    ]) {
      final r = Rig();
      await r.tap(d);
      await _minutes(r, 600);
      expect(r.car.sent, hasLength(count), reason: d.name);
      expect(r.car.sent.last.$2, isFalse, reason: d.name);
      expect(r.session, isNull);
    }
  });

  test('ben kapatana kadar: 6 saatte güvenlik sınırı', () async {
    final r = Rig();
    final start = r.clock.now;
    await r.tap(ClimateDuration.untilOff);
    await _minutes(r, 12 * 60);
    expect(r.session, isNull);
    final last = r.car.sent.last;
    expect(
      last.$1.difference(start),
      lessThanOrEqualTo(const Duration(hours: 6, minutes: 1)),
    );
    expect(r.car.on, isFalse);
  });

  test('FAILED: 3 dakika arayla en çok 3 tur, sonra bildirim', () async {
    final r = Rig();
    final start = r.clock.now;
    await r.tap();
    r.car.outcomes.addAll([_failed, _failed, _failed]);
    await _minutes(r, 90);
    expect(r.commands(start), ['+0.0', '+15.5', '+18.5', '+21.5']);
    expect(r.session, isNull);
    expect(r.notes.single.body, contains(ClimateEnd.failed.text));
  });

  test('FAILED sonrası ikinci tur tutarsa süre sürer', () async {
    final r = Rig();
    await r.tap();
    r.car.outcomes.add(_failed);
    await _minutes(r, 19);
    expect(r.car.sent, hasLength(3));
    expect(r.session!.failures, 0);
    expect(r.session!.phase, ClimatePhase.watch);
  });

  test('yanıtsız: turda en çok 3 gönderim, en çok 3 tur', () async {
    final r = Rig();
    await r.tap();
    r.car.outcomes.addAll(List.filled(20, _silent));
    await _minutes(r, 120);
    expect(r.car.sent, hasLength(1 + 9));
    expect(r.session, isNull);
  });

  test('yanıtsız ama durum açık: başarı sayılır, yinelenmez', () async {
    final r = Rig();
    await r.tap();
    r.car.outcomes.add(_silent);
    r.car.onSend = () async =>
        r.car.onUntil = r.clock.now.add(const Duration(minutes: 15));
    await _atCheck(r);
    expect(r.car.sent, hasLength(2));
    expect(r.session!.onSeen, isTrue);
  });

  test('gönderim süresi 4 dakikayı geçince yenisi başlamaz', () async {
    final r = Rig();
    await r.tap();
    r.car.outcomes.addAll([_silent, _silent, _silent]);
    r.car.onSend = () async => r.clock.advance(const Duration(minutes: 5));
    await _atCheck(r);
    expect(r.car.sent, hasLength(2));
    expect(r.session!.failures, 1);
  });

  test('erken kapalı okunursa (açık görüldükten sonra) geri açılmaz', () async {
    final r = Rig();
    await r.tap();
    await r.sessions.observed('k', true);
    r.clock.advance(const Duration(minutes: 7));
    await r.sessions.observed('k', false);
    expect(r.session, isNull);
    await _minutes(r, 90);
    expect(r.car.sent, hasLength(1));
  });

  test('açık hiç görülmediyse 10 dakikadan önce kapalı beklenir', () async {
    final r = Rig();
    await r.tap();
    await r.sessions.observed('k', false);
    expect(r.session, isNotNull);
  });

  test('batarya %20 altında: açılmaz, bildirilir', () async {
    final r = Rig();
    await r.tap();
    r.car.battery = 19;
    await _minutes(r, 90);
    expect(r.car.sent, hasLength(1));
    expect(r.session, isNull);
    expect(r.notes.single.body, contains('batarya'));
  });

  test('batarya sınırı: %20, şarjda ya da bilinmiyorsa açılır', () async {
    for (final (battery, charging) in [(20, false), (5, true), (null, false)]) {
      final r = Rig();
      await r.tap();
      r.car
        ..battery = battery
        ..charging = charging;
      await _atCheck(r);
      expect(r.car.sent, hasLength(2), reason: '$battery $charging');
    }
  });

  test('araç kullanımda: komut yok; eski veride durum sayılmaz', () async {
    for (final s in ['Sürüşte', 'Sürüşe hazırlanıyor']) {
      final r = Rig();
      await r.tap();
      r.car.driveStatus = s;
      await _minutes(r, 90);
      expect(r.car.sent, hasLength(1), reason: s);
      expect(r.session, isNull, reason: s);
      expect(r.notes.single.body, contains(ClimateEnd.inUse.text));
    }
    final r = Rig();
    await r.tap();
    r.car
      ..driveStatus = 'Sürüşte'
      ..syncAge = const Duration(hours: 2);
    await _atCheck(r);
    expect(r.car.sent, hasLength(2));
  });

  test('uzaktan klima yüzünden "açık" görünen araçta süre sürer', () async {
    for (final s in ['Açık', 'Hazır']) {
      final r = Rig();
      final start = r.clock.now;
      await r.tap();
      r.car.driveStatus = s;
      await _minutes(r, 180);
      expect(r.commands(start), ['+0.0', '+15.5', '+31.0', '+46.5', '-60.0']);
    }
  });

  test('yeniden açıldıktan sonra elle kapatılırsa geri açılmaz', () async {
    // Her turun 6. ve 12. dakikasında, uygulama kapalıyken.
    for (final minute in [6, 12, 15.5 + 6, 15.5 + 12, 31 + 6, 31 + 12]) {
      final r = Rig();
      await r.tap();
      await _minutes(r, minute);
      final before = r.car.sent.length;
      r.car.onUntil = null;
      await _minutes(r, 180);
      expect(r.car.sent, hasLength(before), reason: '$minute');
      expect(r.session, isNull, reason: '$minute');
    }
  });

  test('açıkken seçilen süre o andan başlar', () async {
    final r = Rig();
    final start = r.clock.now;
    await r.tap(ClimateDuration.m15);
    expect(r.session, isNull);
    await _minutes(r, 8);
    await r.sessions.chooseDuration(
      ClimateDuration.h1,
      vehicleKey: 'k',
      target: 22,
      climateOn: true,
    );
    await _minutes(r, 180);
    // 08. dakikadan 1 saat: 68. dakikada kapanır.
    expect(r.commands(start), [
      '+0.0',
      '+15.5',
      '+31.0',
      '+46.5',
      '+62.0',
      '-68.0',
    ]);
    expect(r.session, isNull);
  });

  test('süren oturum uzatılır, kısaltılır, 15 dk ile biter', () async {
    final r = Rig();
    final start = r.clock.now;
    await r.tap(ClimateDuration.m30);
    await _minutes(r, 20);
    await r.sessions.chooseDuration(ClimateDuration.h1, vehicleKey: 'k');
    expect(
      r.session!.deadline.difference(start).inSeconds,
      closeTo(80 * 60, 1),
    );
    await _minutes(r, 180);
    expect(r.commands(start).last, '-80.0');

    final q = Rig();
    await q.tap();
    await _minutes(q, 5);
    await q.sessions.chooseDuration(ClimateDuration.m15, vehicleKey: 'k');
    expect(q.session, isNull);
    await _minutes(q, 90);
    expect(q.car.sent, hasLength(1));
  });

  test('başka yerden açılmış klimada süre seçilirse sürdürülür', () async {
    final r = Rig()..duration = ClimateDuration.m15;
    r.car.onUntil = r.clock.now.add(const Duration(minutes: 6));
    await r.sessions.chooseDuration(
      ClimateDuration.h1,
      vehicleKey: 'k',
      target: 22,
      climateOn: true,
    );
    await _minutes(r, 40);
    expect(r.session, isNotNull);
    expect(r.car.sent, isNotEmpty);
  });

  test('klima kapalıyken süre seçmek oturum kurmaz', () async {
    final r = Rig();
    await r.sessions.chooseDuration(ClimateDuration.h2, vehicleKey: 'k');
    expect(r.duration, ClimateDuration.h2);
    expect(r.session, isNull);
    await _minutes(r, 60);
    expect(r.car.sent, isEmpty);
  });

  test('açılmamış planın bildirimi "açılıyor" der', () async {
    final r = Rig();
    await r.tap();
    final data = r.store.data;
    expect(ongoingFor(data)!.title, 'Klima açık tutuluyor');
    final opening = data.session!.copyWith(phase: ClimatePhase.start);
    expect(ongoingFor(data.withSession(opening))!.title, 'Klima açılıyor');
  });

  test('birkaç gönderimden sonra araç ilkinden sayarsa süre sürer', () async {
    final r = Rig();
    await r.tap();
    // İlk gönderim yanıtsız kalıyor ama uygulanıyor; sonuç 3 dk geç geliyor.
    r.car.outcomes.addAll([_silent, ClimateCommandOutcome.accepted]);
    var first = true;
    r.car.onSend = () async {
      if (first) {
        first = false;
        r.car.onUntil = r.clock.now.add(const Duration(minutes: 15));
        r.clock.advance(const Duration(minutes: 3));
        r.car.unreadable = true;
      } else {
        r.car.unreadable = false;
      }
    };
    await _minutes(r, 45);
    expect(r.session, isNotNull);
    expect(r.car.sent.length, greaterThanOrEqualTo(4));
  });

  test('süre dolunca araçta biri varsa kapatma da gönderilmez', () async {
    final r = Rig();
    await r.tap(ClimateDuration.m30);
    await _minutes(r, 29);
    r.car.driveStatus = 'Sürüşte';
    await _minutes(r, 30);
    expect(r.car.sent.map((c) => c.$2), [true, true]);
    expect(r.session, isNull);
  });

  test('araç özeti okunamazsa yine açılır', () async {
    final r = Rig();
    await r.tap();
    r.car.checkFails = true;
    await _atCheck(r);
    expect(r.car.sent, hasLength(2));
    expect(r.logs, contains(startsWith('araç özeti okunamadı')));
  });

  test('durum okunamazsa komut gönderilmez; süre sonunda biter', () async {
    final r = Rig();
    await r.tap(ClimateDuration.m30);
    r.car.unreadable = true;
    await _minutes(r, 90);
    expect(r.car.sent, hasLength(1));
    expect(r.session, isNull);
  });

  test('araca erişilemezse komut yok', () async {
    final r = Rig();
    await r.tap(ClimateDuration.m30);
    r.unreachable = true;
    await _minutes(r, 90);
    expect(r.car.sent, hasLength(1));
    expect(r.session, isNull);
  });

  test('çıkış, araç yok, bayrak kapalı, başka araç: komutsuz biter', () async {
    for (final end in [ClimateEnd.noSession, ClimateEnd.noVehicle]) {
      final r = Rig()..gone = end;
      await r.tap();
      await _minutes(r, 90);
      expect(r.car.sent, hasLength(1), reason: end.name);
      expect(r.session, isNull);
    }
    final off = Rig()..enabled = false;
    await off.tap();
    await off.runner.tick();
    expect(off.session, isNull);
    final other = Rig();
    await other.tap();
    await other.store.update((d) => d.withVehicle('baska'));
    await _minutes(other, 90);
    expect(other.car.sent, hasLength(1));
    expect(other.session, isNull);
  });

  test('oturum reddi: biter, yinelenmez', () async {
    final r = Rig();
    await r.tap();
    r.car.outcomes.add(const ApiAuthException());
    await _minutes(r, 90);
    expect(r.car.sent, hasLength(2));
    expect(r.session, isNull);
  });

  test('bağlantı kurulamazsa tur sayılır, hemen yinelenmez', () async {
    final r = Rig();
    await r.tap();
    r.car.outcomes.add(const ClimateConnectException());
    await _atCheck(r);
    expect(r.car.sent, hasLength(2));
    expect(r.session!.failures, 1);
  });

  test('telefon süre bitiminden sonra açılırsa komut yok', () async {
    final r = Rig();
    await r.tap();
    r.clock.advance(const Duration(hours: 3));
    await r.runner.tick();
    expect(r.car.sent, hasLength(1));
    expect(r.session, isNull);
  });

  test('bakış çok gecikirse oturum bırakılır', () async {
    final r = Rig();
    await r.tap(ClimateDuration.h2);
    r.clock.advance(const Duration(minutes: 50));
    await r.runner.tick();
    expect(r.car.sent, hasLength(1));
    expect(r.session, isNull);
  });

  test('kullanıcı gönderim sırasında bitirirse yinelenmez', () async {
    final r = Rig();
    await r.tap();
    r.car.outcomes.addAll([_silent, _silent, _silent]);
    r.car.onSend = () async => r.sessions.cancel('test');
    await _atCheck(r);
    expect(r.car.sent, hasLength(2));
    expect(r.session, isNull);
  });

  test('düğme gönderirken otomatik taraf atlar ve sonra bakar', () async {
    final r = Rig();
    await r.tap();
    final release = await r.sendLock.acquire(Duration.zero);
    await _atCheck(r);
    expect(r.car.sent, hasLength(1));
    expect(
      r.session!.nextAt.difference(r.clock.now),
      lessThanOrEqualTo(ClimateLimits.closeEvery),
    );
    await release!();
    await _atCheck(r);
    expect(r.car.sent, hasLength(2));
  });

  test('sıcaklık değişirse yeniden açma yeni hedefle', () async {
    final r = Rig();
    await r.tap();
    await r.sessions.setTarget(25);
    await _atCheck(r);
    expect(r.car.sent.last.$3, 25);
  });

  test('iOS: bakış arkadayken geçtiyse kendiliğinden açılmaz', () async {
    final r = Rig()..ios = true;
    await r.tap();
    r.clock.advance(const Duration(minutes: 20));
    r.foregroundSince = r.clock.now;
    await r.runner.tick();
    expect(r.car.sent, hasLength(1));
    expect(r.session, isNull);
  });

  test('iOS: uygulama açık kaldıysa sürdürür', () async {
    final r = Rig()..ios = true;
    await r.tap(ClimateDuration.m30);
    await _minutes(r, 40);
    expect(r.car.sent, hasLength(3));
  });

  group('planlar', () {
    ClimatePlan plan(
      DateTime at, {
      int slot = 0,
      Set<int> days = const {},
      ClimateDuration duration = ClimateDuration.m15,
      String key = 'k',
      double target = 23,
    }) => ClimatePlan(
      slot: slot,
      vehicleKey: key,
      hour: at.hour,
      minute: at.minute,
      days: days,
      duration: duration,
      target: target,
      label: 'gizli ad',
    );

    Future<Rig> rig(List<ClimatePlan> Function(DateTime at) build) async {
      final r = Rig(start: DateTime(2027, 1, 4, 7, 0));
      for (final p in build(DateTime(2027, 1, 4, 7, 30))) {
        await r.sessions.savePlan(p);
      }
      return r;
    }

    test('15 dakikalık tek seferlik plan: tek komut, kapanır', () async {
      final r = await rig((at) => [plan(at)]);
      await _minutes(r, 24 * 60 * 3);
      expect(r.car.sent, hasLength(1));
      expect(r.car.sent.single.$1, DateTime(2027, 1, 4, 7, 30));
      expect(r.store.data.plans.single.enabled, isFalse);
      expect(r.session, isNull);
      expect(r.notes.single.title, 'Zamanlanmış klima açıldı');
      expect(r.logs.join(), isNot(contains('gizli ad')));
    });

    test('haftalık plan her seçili günde bir kez', () async {
      final r = await rig(
        (at) => [
          plan(at, days: {1, 3}),
        ],
      );
      await _minutes(r, 24 * 60 * 8);
      expect(r.car.sent.map((c) => c.$1.day), [4, 6, 11]);
    });

    test('süreli plan sürdürülür ve kapatılır', () async {
      final r = await rig((at) => [plan(at, duration: ClimateDuration.m30)]);
      await _minutes(r, 90);
      expect(r.car.sent.map((c) => c.$2), [true, true, false]);
      expect(r.session, isNull);
    });

    test('10 dakika sınırı: 10 dk gecikme çalışır, sonrası atlanır', () async {
      for (final (late, count) in [(10, 1), (11, 0)]) {
        final r = await rig((at) => [plan(at)]);
        r.clock.now = DateTime(2027, 1, 4, 7, 30 + late);
        await r.runner.tick();
        expect(r.car.sent, hasLength(count), reason: '$late');
        if (count == 0) {
          expect(r.notes.single.title, 'Zamanlanmış klima açılmadı');
        }
      }
    });

    test('aynı zaman iki kez gönderilmez', () async {
      final r = await rig(
        (at) => [
          plan(at, days: {1}),
        ],
      );
      r.clock.now = DateTime(2027, 1, 4, 7, 30);
      // Gönderim yarıda kalır (uygulama öldü).
      r.car.outcomes.add(StateError('x'));
      await r.runner.tick();
      await r.runner.tick();
      expect(r.car.sent, hasLength(1));
      expect(r.store.data.plans.single.nextAt, DateTime(2027, 1, 11, 7, 30));
    });

    test('koşul uymazsa plan açılmaz, neden bildirilir', () async {
      final r = await rig((at) => [plan(at)]);
      r.car.battery = 10;
      await _minutes(r, 60);
      expect(r.car.sent, isEmpty);
      expect(r.notes.single.body, contains('batarya'));
    });

    test('plan 3 tur sonuçsuz kalırsa bildirilir', () async {
      final r = await rig((at) => [plan(at)]);
      r.car.outcomes.addAll([_failed, _failed, _failed]);
      await _minutes(r, 60);
      expect(r.car.sent, hasLength(3));
      expect(r.notes.single.title, 'Zamanlanmış klima açılmadı');
    });

    test('süren oturumun yerine geçer; iki oturum olmaz', () async {
      final r = await rig((at) => [plan(at, duration: ClimateDuration.m30)]);
      r.clock.now = DateTime(2027, 1, 4, 7, 20);
      await r.tap(ClimateDuration.h2);
      final old = r.session!.id;
      await _minutes(r, 11);
      expect(r.session!.id, isNot(old));
      expect(r.session!.duration, ClimateDuration.m30);
      expect(r.session!.target, 23);
      await _minutes(r, 120);
      expect(r.session, isNull);
      expect(r.car.sent.last.$2, isFalse);
      expect(r.car.on, isFalse);
    });

    test('aynı anda iki plan: tek komut', () async {
      final r = await rig((at) => [plan(at), plan(at, slot: 1, target: 25)]);
      await _minutes(r, 40);
      expect(r.car.sent, hasLength(1));
    });

    test('başka aracın planı çalışmaz', () async {
      final r = await rig((at) => [plan(at, key: 'baska')]);
      r.clock.now = DateTime(2027, 1, 4, 7, 30);
      await r.runner.tick();
      expect(r.car.sent, isEmpty);
      expect(r.platform.last.armed, isEmpty);
    });

    test(
      'çıkışta planlar durur; araç seçilince geçmiş zaman atlanır',
      () async {
        final r = await rig((at) => [plan(at)]);
        await r.sessions.signedOut();
        expect(r.store.data.armed, isEmpty);
        r.clock.now = DateTime(2027, 1, 4, 7, 35);
        await r.sessions.vehicleSelected('k');
        await r.runner.tick();
        expect(r.car.sent, isEmpty);
        expect(r.store.data.plans.single.enabled, isFalse);
      },
    );
  });
}
