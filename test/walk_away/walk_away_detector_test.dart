import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/car_status.dart';
import 'package:opento66/src/ble/walk_away_detector.dart';

CarStatus status({int lock = 2, int door = 0, int trunk = 0}) =>
    CarStatus.fromBytes(
      Uint8List(15)
        ..[2] = lock
        ..[3] = door
        ..[7] = trunk,
    );

class Env {
  DateTime now = DateTime(2026);
  late final d = WalkAwayDetector(clock: () => now);

  /// Aynı sinyalden [n] örnek; istenen işleri döndürür.
  List<WalkAwayAction> feed(int rssi, [int n = 8, bool busy = false]) {
    final actions = <WalkAwayAction>[];
    for (var i = 0; i < n; i++) {
      now = now.add(const Duration(seconds: 1));
      final a = d.onSample(rssi, busy: busy);
      if (a != null) actions.add(a);
    }
    return actions;
  }

  void wait(int seconds) => now = now.add(Duration(seconds: seconds));
}

/// Bağlı, araç açık, telefon yakında.
Env armed() {
  final e = Env();
  e.d.onConnected();
  e.d.onStatus(status());
  expect(e.feed(-55), isEmpty);
  expect(e.d.armed, isTrue);
  return e;
}

void main() {
  test('yakınken kurulur, uzaklaşınca bir kez kilitler', () {
    final e = armed();
    expect(e.feed(-90, 30), [WalkAwayAction.lock]);
    expect(e.d.onCommandDone(sent: true), isNull);
    expect(e.d.onStatus(status(lock: 1)), WalkAwayAction.locked);
    expect(e.feed(-90, 30), isEmpty);
  });

  test('uzaktan açılınca hemen kilitlemez', () {
    final e = Env();
    e.d.onConnected();
    e.d.onStatus(status());
    expect(e.feed(-90, 40), isEmpty);
    expect(e.d.armed, isFalse);
  });

  test('vücudun araya girmesi (10 dB düşüş) tetiklemez', () {
    final e = Env();
    e.d.onConnected();
    e.d.onStatus(status());
    e.feed(-72);
    expect(e.d.armed, isTrue);
    expect(e.feed(-82, 40), isEmpty);
    expect(e.feed(-83, 40), isEmpty); // uzak eşiğin altında ama düşüş 11 dB
  });

  test('tek tük zayıf örnek ve geçersiz değerler yok sayılır', () {
    final e = armed();
    expect(e.feed(-95, 2), isEmpty);
    expect(e.feed(-55), isEmpty);
    for (final bad in [0, 127, 12]) {
      expect(e.feed(bad, 20), isEmpty);
    }
    expect(e.d.median, -55);
  });

  test('hassasiyet uzak eşiğini değiştirir', () {
    final e = armed()..d.sensitivity = WalkAwaySensitivity.far;
    expect(e.feed(-85, 20), isEmpty);
    e.d.sensitivity = WalkAwaySensitivity.near;
    expect(e.feed(-85, 20), [WalkAwayAction.lock]);
  });

  for (final open in [status(door: 1), status(trunk: 1)]) {
    test('kapı/bagaj açıkken kilitlemez, bir kez uyarır', () {
      final e = armed();
      e.d.onStatus(open);
      expect(e.feed(-90, 40), [WalkAwayAction.doorOpen]);
    });
  }

  test('elle kilitlenince döngü biter; açılınca yakınlık yeniden gerekir', () {
    final e = armed();
    expect(e.d.onStatus(status(lock: 1)), isNull);
    expect(e.feed(-90, 20), isEmpty);
    e.d.onStatus(status());
    expect(e.feed(-90, 20), isEmpty);
    e.feed(-55);
    expect(e.feed(-90, 20), [WalkAwayAction.lock]);
  });

  test('kullanıcının komutu sürerken gönderilmez', () {
    final e = armed();
    expect(e.feed(-90, 20, true), isEmpty);
    expect(e.feed(-90, 2), [WalkAwayAction.lock]);
  });

  test('doğrulanamayan komut bir kez uyarır, yinelenmez', () {
    final e = armed();
    e.feed(-90, 20);
    e.d.onCommandDone(sent: true);
    e.wait(4);
    expect(e.d.tick(), isNull);
    e.wait(2);
    expect(e.d.tick(), WalkAwayAction.unconfirmed);
    expect(e.d.tick(), isNull);
    expect(e.feed(-90, 30), isEmpty);
    // Araç hâlâ açık ve telefon yeniden yakında: yeni bir uzaklaşma.
    e.feed(-55);
    expect(e.feed(-90, 20), [WalkAwayAction.lock]);
  });

  test('gönderilemeyen komut ve beklerken kopma uyarılır', () {
    var e = armed();
    e.feed(-90, 20);
    expect(e.d.onCommandDone(sent: false), WalkAwayAction.notSent);
    e = armed();
    e.feed(-90, 20);
    expect(e.d.onLinkLost(), WalkAwayAction.unconfirmed);
  });

  test('zayıflarken kopma, 3 dakikada dönülmezse uyarılır', () {
    final e = armed();
    e.feed(-80, 5);
    expect(e.d.onLinkLost(), isNull);
    e.wait(179);
    expect(e.d.tick(), isNull);
    e.wait(2);
    expect(e.d.tick(), WalkAwayAction.linkLost);
    expect(e.d.tick(), isNull);
  });

  test('güçlü sinyalde kopma uyarılmaz', () {
    final e = armed();
    expect(e.d.onLinkLost(), isNull);
    e.wait(40);
    expect(e.d.tick(), isNull);
  });

  test('30 sn içinde dönülürse uyarılmaz ve kurulu kalır', () {
    final e = armed();
    e.feed(-80, 5);
    e.d.onLinkLost();
    e.wait(10);
    e.d.onConnected();
    e.d.onStatus(status());
    e.wait(60);
    expect(e.d.tick(), isNull);
    expect(e.feed(-90, 20), [WalkAwayAction.lock]);
  });

  test('geç dönülürse yakınlık yeniden gerekir', () {
    final e = armed();
    e.d.onLinkLost();
    e.wait(45);
    e.d.onConnected();
    e.d.onStatus(status());
    expect(e.feed(-90, 20), isEmpty);
  });

  test('hızlı düşen sinyalde iki ölçüm yeter', () {
    // Ortanca üçüncü örnekte düşer; olağan karar beşinci örnektedir.
    final e = armed();
    expect(e.feed(-92, 3), isEmpty);
    expect(e.feed(-94, 1), [WalkAwayAction.lock]);
  });

  test('kopunca 3 dakika içinde dönülürse kilit gönderilir', () {
    final e = armed();
    e.feed(-80, 5);
    e.d.onLinkLost();
    expect(e.d.seekingCar, isTrue);
    e.wait(150);
    e.d.onConnected();
    e.d.onStatus(status());
    expect(e.feed(-80, 3), [WalkAwayAction.lock]);
    expect(e.d.seekingCar, isFalse);
  });

  test('dönüldüğünde yakınsa ya da kilitliyse gönderilmez', () {
    for (final (lock, rssi) in [(2, -55), (1, -80)]) {
      final e = armed();
      e.feed(-80, 5);
      e.d.onLinkLost();
      e.wait(100);
      e.d.onConnected();
      e.d.onStatus(status(lock: lock));
      expect(e.feed(rssi, 10), isEmpty);
      e.wait(300);
      expect(e.d.tick(), isNull);
    }
  });

  test('açık kapı 2 dakika içinde kapanırsa bir kez kilitler', () {
    final e = armed();
    e.d.onStatus(status(door: 1));
    expect(e.feed(-90, 20), [WalkAwayAction.doorOpen]);
    e.d.onStatus(status());
    expect(e.feed(-90, 20), [WalkAwayAction.lock]);
  });

  test('kapı geç kapanırsa gönderilmez', () {
    final e = armed();
    e.d.onStatus(status(door: 1));
    e.feed(-90, 20);
    e.wait(121);
    expect(e.d.tick(), isNull);
    e.d.onStatus(status());
    expect(e.feed(-90, 20), isEmpty);
  });

  test('ölçümden eşikler: aralık korunur, küçük fark reddedilir', () {
    expect(SignalThresholds.fromMeasurement(-61, -86), (near: -69, far: -80));
    expect(SignalThresholds.fromMeasurement(-61, -74), isNull);
    final t = SignalThresholds.fromMeasurement(-61, -75)!;
    expect(t.near - t.far, SignalThresholds.minGap);
    expect(SignalThresholds.fromMeasurement(-20, -60), (near: -45, far: -55));
    expect(SignalThresholds.of(WalkAwaySensitivity.medium).armNear, -72);
  });
}
