import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/approach_detector.dart';
import 'package:opento66/src/ble/car_status.dart';
import 'package:opento66/src/ble/signal_thresholds.dart';

CarStatus car({int lock = 1, int door = 0}) => CarStatus.fromBytes(
  Uint8List(15)
    ..[2] = lock
    ..[3] = door,
);

/// Hazır eşikler: yakın ≥ −70, uzak < −82.
class Env {
  Env() {
    d.onConnected();
    d.onStatus(car());
  }

  DateTime now = DateTime(2026);
  late final d = ApproachDetector(clock: () => now);

  void wait(int seconds) => now = now.add(Duration(seconds: seconds));

  /// Her saniye bir durum iletisi ve bir örnek; ilk istenen işi döndürür.
  ApproachAction? feed(
    int rssi, [
    int n = 6,
    bool busy = false,
    int? lock = 1,
  ]) {
    for (var i = 0; i < n; i++) {
      wait(1);
      if (lock != null) d.onStatus(car(lock: lock));
      final a = d.onSample(rssi, busy: busy);
      if (a != null) return a;
    }
    return null;
  }

  /// Uzaklaşır ve döner: açma istenir.
  void leaveAndReturn() {
    feed(-90);
    expect(feed(-60), ApproachAction.unlock);
  }

  /// Açma gönderilir ve araç açık görünür.
  void unlock() {
    leaveAndReturn();
    d.beginUnlock();
    d.onCommandDone(sent: true);
    wait(1);
    expect(d.onStatus(car(lock: 2)), ApproachAction.unlocked);
  }

  void drop(int seconds, {bool afterOwnLock = false}) {
    d.onLinkLost(afterOwnLock: afterOwnLock);
    wait(seconds);
    d.onConnected();
    d.onStatus(car());
  }
}

void main() {
  test('uzaklaşıp dönünce bir kez açılır', () {
    final e = Env()..leaveAndReturn();
    expect(e.d.awayAt, isNotNull);
    e.d.beginUnlock();
    expect(e.d.awayAt, isNull);
    expect(e.feed(-60, 30), isNull);
  });

  group('koşullardan biri eksikse açılmaz', () {
    test('uzaklaşma kanıtı yok: yanında kilitlemek açmaz', () {
      final e = Env();
      expect(e.feed(-55, 60), isNull);
      // Vücudun araya girmesi uzak eşiğine inmez.
      expect(e.feed(-75, 20), isNull);
      expect(e.feed(-55, 20), isNull);
    });

    test('araç durumu kilitli değil', () {
      final e = Env();
      e.d.onStatus(car(lock: 2));
      expect(e.feed(-90, 6, false, 2), isNull);
      expect(e.feed(-60, 6, false, 2), isNull);
    });

    test('araç durumu eski', () {
      final e = Env()..feed(-90);
      e.wait(10);
      expect(e.feed(-60, 8, false, null), isNull);
      expect(e.d.waitingFor, 'araç durumu eski');
    });

    test('telefon yakın değil', () {
      final e = Env()..feed(-95);
      expect(e.feed(-75, 30), isNull);
    });

    test('sinyal yeterince yükselmedi', () {
      final e = Env();
      e.d.thresholds = const SignalThresholds(
        armNear: -78,
        approachNear: -78,
        far: -82,
      );
      e.feed(-84);
      expect(e.feed(-77, 20), isNull);
      expect(e.feed(-70, 6), ApproachAction.unlock);
    });

    test('tek yakın ölçüm yetmez', () {
      final e = Env()..feed(-90);
      expect(e.feed(-60, 2), isNull);
    });

    test('komut yürürken', () {
      final e = Env()..feed(-90);
      expect(e.feed(-60, 10, true), isNull);
      expect(e.feed(-60, 1), ApproachAction.unlock);
    });

    test('son otomatik açmadan 2 dakika geçmedi', () {
      final e = Env();
      e.d.lastUnlockAt = e.now;
      e.feed(-90);
      expect(e.feed(-60, 10), isNull);
      e.wait(120);
      expect(e.feed(-60, 1), ApproachAction.unlock);
    });

    test('kanıttan sonra elle komut verildi', () {
      final e = Env()..feed(-90);
      e.d.onUserAction();
      expect(e.feed(-60, 30), isNull);
    });

    test('araç kullanıldı: açılıp yanında kilitlendi', () {
      final e = Env()..feed(-90);
      e.d.onStatus(car(lock: 2));
      expect(e.feed(-60, 30), isNull);
    });
  });

  test('güçlü sinyalde kopup dönmek kanıt değildir', () {
    final e = Env()..feed(-60);
    e.drop(600);
    expect(e.feed(-60, 30), isNull);
  });

  test('zayıflarken kopup 60 sn sonra dönünce yakındaysa açılır', () {
    final e = Env()..feed(-60);
    e.feed(-80);
    e.drop(61);
    expect(e.feed(-60, 4), ApproachAction.unlock);
  });

  test('zayıflarken kopup 60 sn dolmadan dönmek kanıt değildir', () {
    final e = Env()..feed(-60);
    e.feed(-80);
    e.drop(40);
    expect(e.feed(-60, 30), isNull);
  });

  test('kendi kilitlememizden sonraki kopma sayılır', () {
    final e = Env()..feed(-60);
    e.drop(61, afterOwnLock: true);
    expect(e.feed(-60, 4), ApproachAction.unlock);
  });

  test('kilitlendikten sonraki 20 sn içinde sinyal sıçrarsa açılmaz', () {
    final e = Env();
    e.d.onStatus(car(lock: 2));
    e.d.onStatus(car());
    expect(e.feed(-90, 5), isNull);
    expect(e.feed(-60, 10), isNull);
    expect(e.d.waitingFor, 'araç yeni kilitlendi');
    expect(e.feed(-60, 10), ApproachAction.unlock);
  });

  group('uzun beklemeden sonra gelen bağlantı', () {
    Env waited(Duration time) {
      final e = Env();
      e.d.onReleased();
      e.wait(time.inSeconds);
      e.d.onConnected();
      e.d.onWaited(time);
      e.d.onStatus(car());
      return e;
    }

    test('sinyal yükselirse açılır', () {
      final e = waited(const Duration(minutes: 3));
      expect(e.feed(-78, 3), isNull);
      expect(e.feed(-60), ApproachAction.unlock);
    });

    test('baştan yakındaysa açılmaz: uyuyan araç da görünmez', () {
      final e = waited(const Duration(minutes: 3));
      expect(e.feed(-60, 30), isNull);
    });

    test('kısa bekleme kanıt değildir', () {
      final e = waited(const Duration(seconds: 60));
      expect(e.feed(-78, 3), isNull);
      expect(e.feed(-60, 30), isNull);
    });
  });

  test('dalgalanan güçlü sinyal ve eşik çevresi açmaz', () {
    final e = Env();
    for (var i = 0; i < 40; i++) {
      expect(e.feed(i.isEven ? -66 : -74, 1), isNull);
    }
    for (var i = 0; i < 40; i++) {
      expect(e.feed(i % 3 == 0 ? -90 : -68, 1), isNull);
    }
  });

  test('evde menzilde: uzakta durdukça açılmaz', () {
    final e = Env()..feed(-60);
    e.feed(-88, 300);
    expect(e.d.awayAt, isNotNull);
    expect(e.feed(-76, 300), isNull);
  });

  test('yeniden başlayan motorda kanıt yoktur', () {
    final e = Env();
    expect(e.d.awayAt, isNull);
    expect(e.feed(-60, 30), isNull);
  });

  test('kapı açılmazsa 60 sn sonra bir kez yeniden kilitlenir', () {
    final e = Env()..unlock();
    expect(e.feed(-60, 59, false, 2), isNull);
    expect(e.d.tick(), isNull);
    e.wait(2);
    e.d.onStatus(car(lock: 2));
    expect(e.d.tick(), ApproachAction.relock);
    expect(e.d.tick(), isNull);
    e.d.onCommandDone(sent: true);
    expect(e.d.onStatus(car()), ApproachAction.relocked);
    // Yeniden açmak için yeni bir uzaklaşma gerekir.
    e.wait(600);
    expect(e.feed(-60, 30), isNull);
  });

  group('üst üste boşa açma', () {
    // Açılır, kapı açılmaz, 60 sn sonra yeniden kilitlenir; araya süre girer.
    void idleRound(Env e) {
      e.unlock();
      e.wait(60);
      e.d.onStatus(car(lock: 2));
      expect(e.d.tick(), ApproachAction.relock);
      e.d.onCommandDone(sent: true);
      expect(e.d.onStatus(car()), ApproachAction.relocked);
      e.wait(180);
    }

    test('iki kezden sonra duraklar, uygulama açılınca sürer', () {
      final e = Env();
      idleRound(e);
      expect(e.d.paused, isFalse);
      idleRound(e);
      expect(e.d.paused, isTrue);
      e.feed(-90);
      expect(e.feed(-60, 60), isNull);
      expect(e.d.waitingFor, contains('duraklatıldı'));
      e.d.allowAgain();
      e.leaveAndReturn();
    });

    test('kapı açılırsa sayaç sıfırlanır', () {
      final e = Env();
      idleRound(e);
      e.unlock();
      expect(e.d.onStatus(car(lock: 2, door: 1)), ApproachAction.doorOpened);
      e.d.onStatus(car());
      e.wait(180);
      idleRound(e);
      expect(e.d.paused, isFalse);
    });

    test('kullanıcının komutu duraklamayı kaldırır', () {
      final e = Env();
      idleRound(e);
      idleRound(e);
      e.d.onUserAction();
      e.leaveAndReturn();
    });
  });

  test('kapı açılınca yeniden kilitlenmez', () {
    final e = Env()..unlock();
    expect(e.d.onStatus(car(lock: 2, door: 1)), ApproachAction.doorOpened);
    e.d.onStatus(car(lock: 2));
    e.wait(120);
    expect(e.d.tick(), isNull);
  });

  test('yeniden kilitleme kapalıysa beklenmez', () {
    final e = Env()..d.relockEnabled = false;
    e.unlock();
    e.wait(120);
    expect(e.d.tick(), isNull);
  });

  test('açık araçla bağlantı koparsa uyarılır', () {
    final e = Env()..unlock();
    expect(e.d.onLinkLost(), ApproachAction.linkLost);
    e.wait(120);
    expect(e.d.tick(), isNull);
  });

  test('gönderilemeyen ve doğrulanamayan açma yinelenmez', () {
    var e = Env()..leaveAndReturn();
    e.d.beginUnlock();
    expect(e.d.onCommandDone(sent: false), ApproachAction.notSent);
    e = Env()..leaveAndReturn();
    e.d.beginUnlock();
    e.d.onCommandDone(sent: true);
    e.wait(6);
    expect(e.d.tick(), ApproachAction.unconfirmed);
    expect(e.feed(-60, 30), isNull);
  });
}
