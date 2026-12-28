// Uygulama kapalıyken süren şarj, duraklama, DC türünün korunması ve iki fiyat.

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/charging/charge_estimator.dart';
import 'package:opento66/src/charging/charge_models.dart';
import 'package:opento66/src/charging/charge_session_store.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/charge_fixtures.dart';

ChargeSample _at(
  num minutes, {
  required double kwh,
  double? odometer,
  bool charging = true,
}) => ChargeSample(
  at: t0.add(Duration(minutes: minutes.toInt())),
  soc: (kwh / 80 * 100).round(),
  energyKwh: kwh,
  charging: charging,
  chargeModeRaw: charging ? 'CHRGMODE_CHARGE' : 'CHRGMODE_STANDBY',
  odometerKm: odometer,
);

ChargeSnapshot _analyze(
  List<ChargeSample> samples, {
  double? price,
  double? dcPrice,
  int acKw = 11,
}) {
  final last = samples.last;
  return ChargeEstimator.analyze(
    summary: VehicleSummary(
      vehicleKey: 'k',
      name: 'Test',
      batteryPercent: last.soc,
      batteryEnergyKwh: last.energyKwh,
      isCharging: last.charging,
      chargeModeRaw: last.chargeModeRaw,
      lastSyncAt: last.at.toIso8601String(),
      fetchedAt: last.at,
    ),
    samples: samples,
    now: last.at,
    pricePerKwh: price,
    dcPricePerKwh: dcPrice,
    acKw: acKw,
  );
}

void main() {
  group('uygulama kapalıyken süren şarj', () {
    test('eklenen enerji sıfırlanmaz, oturum bölünmez', () {
      final store = ChargeSessionStore()
        ..add(_at(0, kwh: 30, odometer: 500))
        ..add(_at(3, kwh: 30.5, odometer: 500))
        // 2 saat kapalı, 11 kW ile sürmüş.
        ..add(_at(123, kwh: 52.5, odometer: 500));
      expect(store.sessions, isEmpty);
      final totals = ChargeEstimator.totals(store.currentRun.samples);
      expect(totals.addedKwh, closeTo(22.5, 0.01));
      expect(totals.elapsed, const Duration(minutes: 123));
    });

    test(
      'araç yürüdüyse, enerji artmadıysa ya da çok uzunsa ayrı oturumdur',
      () {
        ChargeSample a() => _at(3, kwh: 30.5, odometer: 500);
        expect(
          ChargeRun.continues(a(), _at(123, kwh: 52.5, odometer: 512)),
          isFalse,
        );
        expect(
          ChargeRun.continues(a(), _at(123, kwh: 30.5, odometer: 500)),
          isFalse,
        );
        expect(
          ChargeRun.continues(a(), _at(13 * 60, kwh: 79, odometer: 500)),
          isFalse,
        );
        expect(
          ChargeRun.continues(a(), _at(123, kwh: 52.5, charging: false)),
          isFalse,
        );
      },
    );

    test('arada şarj dışı örnek varsa birleşmez', () {
      final store = ChargeSessionStore()
        ..add(_at(0, kwh: 30))
        ..add(_at(6, kwh: 31))
        ..add(_at(40, kwh: 31, charging: false))
        ..add(_at(100, kwh: 40));
      expect(store.sessions, hasLength(1));
      expect(store.currentRun.samples, hasLength(1));
    });

    test('toplam mesafe kaydedilip geri okunur', () {
      final s = ChargeSample.fromJson(
        _at(0, kwh: 30, odometer: 500.4).toJson(),
      );
      expect(s!.odometerKm, 500.4);
    });
  });

  group('duraklama', () {
    final charge = [
      for (var i = 0; i <= 10; i++) _at(i * 3, kwh: 30 + i * 0.5),
    ];

    test('kısa kesinti gösterilmez', () {
      final s = _analyze([...charge, _at(33, kwh: 35, charging: false)]);
      expect(s.paused, isFalse);
      expect(s.isActive, isTrue);
      expect(s.powerKw, isNotNull);
    });

    test('5 dakikadır şarj yoksa duraklar: güç ve bitiş saati yazılmaz', () {
      final s = _analyze([...charge, _at(35, kwh: 35, charging: false)]);
      expect(s.paused, isTrue);
      expect(s.isCharging, isTrue, reason: 'oturum henüz kapanmadı');
      expect(s.isActive, isFalse);
      expect(s.measuring, isFalse);
      expect(s.powerKw, isNull);
      expect(s.eta, isNull);
      expect(s.totals.addedKwh, closeTo(5, 0.01));
    });
  });

  group('AC ve DC fiyatı', () {
    // 60 kW ile başlayıp 7 kW'a düşen hızlı şarj.
    final taper = [
      for (var i = 0; i <= 5; i++) _at(i * 3, kwh: 30 + i * 3),
      for (var i = 1; i <= 14; i++) _at(15 + i * 3, kwh: 45 + i * 0.35),
    ];
    final ac = linearCharge(kw: 11, count: 15);

    test('güç düşse de DC kalır ve DC fiyatı uygulanır', () {
      final s = _analyze(taper, price: 5, dcPrice: 12);
      expect(s.powerKw, lessThan(ChargeEstimator.acLimitKw(11)));
      expect(s.type, ChargeType.dc);
      expect(s.totals.cost, closeTo(s.totals.addedKwh! * 12, 0.01));
    });

    test('AC kendi fiyatını kullanır', () {
      final s = _analyze(ac, price: 5, dcPrice: 12);
      expect(s.type, ChargeType.ac);
      expect(s.totals.cost, closeTo(s.totals.addedKwh! * 5, 0.01));
    });

    test('22 kW AC seçilince 20 kW AC sayılır: fiyat ve kalan süre', () {
      final fast = linearCharge(kw: 20, count: 10);
      expect(_analyze(fast, price: 5, dcPrice: 12).type, ChargeType.dc);
      final s = _analyze(fast, price: 5, dcPrice: 12, acKw: 22);
      expect(s.type, ChargeType.ac);
      expect(s.totals.cost, closeTo(s.totals.addedKwh! * 5, 0.01));
      expect(s.eta!.to80, isNull, reason: 'AC doğrusal, yavaşlama yok');
      // Gerçek hızlı şarj 22 seçiliyken de DC kalır.
      expect(_analyze(taper, acKw: 22).type, ChargeType.dc);
    });

    test('biten oturumun türü seçilen AC gücüne göre yazılır', () async {
      SharedPreferences.setMockInitialValues({'charging.acKw': 22});
      final store = ChargeSessionStore(
        prefs: await SharedPreferences.getInstance(),
      );
      for (final s in linearCharge(kw: 20, count: 10)) {
        store.add(s);
      }
      store.add(_at(120, kwh: 39, charging: false));
      expect(store.sessions.single.type, ChargeType.ac);
    });

    test('tek fiyat girildiyse her şarjda o geçerli', () {
      expect(
        _analyze(taper, price: 5).totals.cost,
        closeTo(_analyze(taper).totals.addedKwh! * 5, 0.01),
      );
      expect(
        ChargeEstimator.priceFor(ChargeType.unknown, price: 5, dcPrice: 12),
        isNull,
      );
      expect(ChargeEstimator.priceFor(ChargeType.unknown, price: 5), 5);
    });
  });
}
