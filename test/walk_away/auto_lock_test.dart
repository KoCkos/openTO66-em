// fake_async, flutter_test ile birlikte gelir.
// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/ble/ble.dart';
import 'package:opento66/src/charging/charging_providers.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/notifications/notification_providers.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/auto_lock_calibration.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:opento66/src/ui/vehicle_link.dart';
import 'package:opento66/src/ui/walk_away.dart';
import 'package:opento66/src/ui/walk_away_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../background/support/fakes.dart';
import '../ui/support/link_fakes.dart';

class FakeService extends WalkAwayServiceBridge {
  bool running = false;
  bool locked = false;
  int lockQueries = 0;
  String? text;
  VoidCallback? stopButton;

  @override
  Future<bool> start(VoidCallback onStop) async {
    stopButton = onStop;
    return running = true;
  }

  @override
  Future<void> update(String value) async => text = value;

  @override
  Future<void> stop() async => running = false;

  @override
  Future<bool> deviceLocked() async {
    lockQueries++;
    return locked;
  }
}

VerifiedCarStatus status(int lock) => VerifiedCarStatus(
  status: CarStatus.fromBytes(Uint8List(15)..[2] = lock),
  counter: 1,
  receivedAt: DateTime(2026),
);

void main() {
  late LinkEnv env;
  late FakeService service;
  late FakeNotifier notifier;
  late SharedPreferences stored;
  var paired = true;

  Future<void> setUpEnv(Map<String, Object> values, {bool car = true}) async {
    env = LinkEnv()
      ..bonded = true
      ..certificate = () async => Uint8List(247);
    service = FakeService();
    notifier = FakeNotifier();
    SharedPreferences.setMockInitialValues(values);
    stored = await SharedPreferences.getInstance();
    paired = car;
  }

  const approach = <String, Object>{WalkAwaySetting.approachKey: true};

  late FakeAsync async;
  late ProviderContainer container;
  late WalkAwayRuntime runtime;

  /// [lock] durumundaki araca bağlanır ve uygulamayı arka plana alır.
  void drive(void Function() body, {int lock = 1}) {
    fakeAsync((a) {
      async = a;
      final start = DateTime(2026);
      container = ProviderContainer(
        overrides: [
          ...env.overrides,
          clockProvider.overrideWithValue(() => start.add(a.elapsed)),
          sharedPreferencesProvider.overrideWithValue(stored),
          notifierProvider.overrideWithValue(notifier),
          walkAwayServiceProvider.overrideWithValue(service),
        ],
      );
      // Kasa sahte zamanın içinde kurulur.
      if (paired) {
        env.vault.savePairedCar(
          kLinkAccountId,
          kLinkVin,
          const PairedCar(deviceId: 'car-1', name: 'Test aracı'),
          session: env.vault.session,
        );
        a.flushMicrotasks();
      }
      runtime = container.read(walkAwayRuntimeProvider);
      env.controller.emit(SmartAccessState.ready);
      env.controller.emitStatus(status(lock));
      a.elapse(const Duration(seconds: 2));
      runtime.setBackground(true);
      a.flushMicrotasks();
      body();
      container.dispose();
    });
  }

  /// Her saniye araç durumu gelir.
  void stay(int rssi, int seconds, {int lock = 1}) {
    env.controller.signal = rssi;
    for (var i = 0; i < seconds; i++) {
      env.controller.emitStatus(status(lock));
      async.elapse(const Duration(seconds: 1));
    }
  }

  void comeBack() {
    stay(-90, 8);
    stay(-58, 6);
  }

  test('yaklaşınca tek komut, kapı açılmazsa tek yeniden kilit', () async {
    await setUpEnv(approach);
    drive(() {
      expect(service.text, 'Araca bağlı. Yaklaşınca açılacak.');
      comeBack();
      expect(env.controller.commands, [CarCommand.doorOpen]);
      stay(-58, 3, lock: 2);
      expect(notifier.shown.last.title, 'Kilit açıldı');
      stay(-58, 58, lock: 2);
      expect(env.controller.commands, [
        CarCommand.doorOpen,
        CarCommand.doorClose,
      ]);
      stay(-58, 5);
      expect(
        notifier.shown.last.body,
        'Kapı açılmadığı için araç yeniden kilitlendi.',
      );
      stay(-58, 30);
      expect(env.controller.commands, hasLength(2));
      expect(runtime.status.value.events, hasLength(2));
      expect(stored.getInt(WalkAwayRuntime.unlockAtKey), isNotNull);
    });
  });

  test('yanında duran telefon hiç açmaz', () async {
    await setUpEnv(approach);
    drive(() {
      stay(-55, 80);
      expect(env.controller.commands, isEmpty);
    });
  });

  test('telefon kilitliyse açılmaz, kilidi açılınca açılır', () async {
    await setUpEnv(approach);
    service.locked = true;
    drive(() {
      comeBack();
      expect(env.controller.commands, isEmpty);
      expect(service.lockQueries, greaterThan(0));
      service.locked = false;
      stay(-58, 2);
      expect(env.controller.commands, [CarCommand.doorOpen]);
    });
  });

  test('"kilitliyken de aç" seçiliyse telefona sorulmaz', () async {
    await setUpEnv({...approach, WalkAwaySetting.whenLockedKey: true});
    service.locked = true;
    drive(() {
      comeBack();
      expect(env.controller.commands, [CarCommand.doorOpen]);
      expect(service.lockQueries, 0);
    });
  });

  test('kullanıcının komutu uzaklaşma kanıtını siler', () async {
    await setUpEnv(approach);
    drive(() {
      stay(-90, 8);
      env.controller.emit(SmartAccessState.commandInFlight);
      async.flushMicrotasks();
      env.controller.emit(SmartAccessState.ready);
      stay(-58, 30);
      expect(env.controller.commands, isEmpty);
    });
  });

  test('kilitli araca 90 sn sonra bağlantı bırakılır, sonra aralıklı '
      'beklenir', () async {
    await setUpEnv(approach);
    drive(() {
      stay(-76, 88);
      expect(env.controller.current, SmartAccessState.ready);
      stay(-76, 4);
      expect(env.controller.current, SmartAccessState.disconnected);
      async.elapse(const Duration(seconds: 100));
      expect(env.transport.waitCalls, 0);
      expect(service.running, isTrue);
      expect(service.text, 'Araç bekleniyor. Yaklaşınca açılacak.');
      async.elapse(const Duration(seconds: 30));
      expect(env.transport.waitedFor, ['car-1']);

      // Bulunur: olağan el sıkışma, eşleştirme yok.
      env.transport.waitGate!.complete();
      env.transport.waitGate = null;
      async.flushMicrotasks();
      expect(env.controller.deviceIds, ['car-1']);
      expect(env.controller.current, SmartAccessState.ready);

      // İkinci bırakışta ara 5 dakikadır.
      stay(-76, 95);
      expect(env.controller.current, SmartAccessState.disconnected);
      async.elapse(const Duration(minutes: 4));
      expect(env.transport.waitCalls, 1);
      async.elapse(const Duration(minutes: 2));
      expect(env.transport.waitCalls, 2);
      expect(env.controller.commands, isEmpty);
    });
  });

  test('yaklaşılırken boşta süresi baştan başlar', () async {
    await setUpEnv(approach);
    drive(() {
      stay(-90, 60);
      stay(-78, 60);
      expect(env.controller.current, SmartAccessState.ready);
      stay(-78, 40);
      expect(env.controller.current, SmartAccessState.disconnected);
      expect(env.controller.commands, isEmpty);
    });
  });

  group('bekleme hemen iptal edilir', () {
    for (final (name, act) in <(String, void Function(ProviderContainer))>[
      (
        'bağlantıyı kes',
        (c) => c.read(vehicleLinkProvider.notifier).disconnect(),
      ),
      ('bağlan', (c) => c.read(vehicleLinkProvider.notifier).connect()),
      (
        'ayar kapanır',
        (c) => c.read(walkAwayProvider.notifier).setApproach(false),
      ),
      (
        'bildirimde Durdur',
        (c) => c.read(walkAwayRuntimeProvider).stopByUser(),
      ),
      (
        'araç değişir',
        (c) => c.read(selectedVehicleProvider.notifier).state = null,
      ),
    ]) {
      test(name, () async {
        await setUpEnv(approach);
        drive(() {
          env.controller.linkWasLost = true;
          env.controller.emit(SmartAccessState.disconnected);
          async.flushMicrotasks();
          final link = container.read(vehicleLinkProvider.notifier);
          expect(link.waiting, isTrue);
          final before = env.transport.disconnectCalls;
          act(container);
          async.flushMicrotasks();
          expect(env.transport.disconnectCalls, greaterThan(before));
          expect(env.controller.commands, isEmpty);
        });
      });
    }
  });

  test('eşleşmemiş ya da hiç bağlanılmamış araç beklenmez', () async {
    for (final known in [true, false]) {
      await setUpEnv(approach, car: known);
      env.bonded = false;
      drive(() {
        env.controller.linkWasLost = true;
        env.controller.emit(SmartAccessState.disconnected);
        async.elapse(const Duration(seconds: 30));
        expect(env.transport.waitCalls, 0);
      });
    }
  });

  test('zayıflarken kopan bağlantı bulununca kilit gönderilir', () async {
    await setUpEnv({WalkAwaySetting.enabledKey: true});
    drive(() {
      stay(-55, 8, lock: 2);
      stay(-80, 5, lock: 2);
      env.controller.linkWasLost = true;
      env.controller.emit(SmartAccessState.disconnected);
      async.elapse(const Duration(seconds: 5));
      expect(env.transport.waitCalls, 1);
      env.transport.waitGate!.complete();
      env.transport.waitGate = null;
      async.flushMicrotasks();
      env.controller.linkWasLost = false;
      stay(-80, 6, lock: 2);
      expect(env.controller.commands, [CarCommand.doorClose]);
    }, lock: 2);
  });

  test('mesafe ölçülürken komut gitmez', () async {
    await setUpEnv({...approach, WalkAwaySetting.enabledKey: true});
    drive(() {
      runtime.beginCalibration();
      comeBack();
      stay(-55, 6, lock: 2);
      stay(-95, 20, lock: 2);
      expect(env.controller.commands, isEmpty);
      runtime.endCalibration();
      stay(-95, 10, lock: 2);
      expect(env.controller.commands, isEmpty);
    });
  });

  test('iki anahtar kapalıyken hiçbir şey yapılmaz', () async {
    await setUpEnv(const {});
    drive(() {
      comeBack();
      env.controller.linkWasLost = true;
      env.controller.emit(SmartAccessState.disconnected);
      async.elapse(const Duration(minutes: 10));
      expect(env.transport.waitCalls, 0);
      expect(env.controller.signalReads, 0);
      expect(env.controller.commands, isEmpty);
      expect(service.running, isFalse);
      expect(notifier.shown, isEmpty);
    });
  });

  Widget app(Widget home) => ProviderScope(
    overrides: [
      ...env.overrides,
      sharedPreferencesProvider.overrideWithValue(stored),
      notifierProvider.overrideWithValue(notifier),
      walkAwayServiceProvider.overrideWithValue(service),
    ],
    child: MaterialApp(theme: AppTheme.dark(), home: home),
  );

  for (final dark in [true, false]) {
    testWidgets('ekran dar ve büyük yazıda taşmaz (koyu: $dark)', (
      tester,
    ) async {
      await setUpEnv({...approach, WalkAwaySetting.enabledKey: true});
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...env.overrides,
            sharedPreferencesProvider.overrideWithValue(stored),
            notifierProvider.overrideWithValue(notifier),
            walkAwayServiceProvider.overrideWithValue(service),
          ],
          child: MaterialApp(
            theme: dark ? AppTheme.dark() : AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const AutoLockScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('auto_approach_row_switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('auto_approach_row_switch')));
      await tester.pumpAndSettle();
      expect(find.text('Cebimdeyken de aç'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(
        find.text('Yalnızca telefonun kilidi açıkken'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yalnızca telefonun kilidi açıkken'));
      await tester.pumpAndSettle();
      expect(stored.getBool(WalkAwaySetting.approachKey), isTrue);
      expect(stored.getBool(WalkAwaySetting.whenLockedKey), isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('mesafe ölçümü eşikleri saklar, küçük farkta yineletir', (
    tester,
  ) async {
    await setUpEnv(approach);
    env.controller.current = SmartAccessState.ready;
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(const AutoLockCalibrationScreen()));
    await tester.pump();

    Future<void> measure(int rssi) async {
      env.controller.signal = rssi;
      await tester.tap(find.byKey(const Key('calibration_start')));
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    await measure(-61);
    await measure(-70);
    expect(find.textContaining('fark yetersiz'), findsOneWidget);
    expect(stored.getInt(WalkAwaySetting.nearKey), isNull);
    await tester.tap(find.byKey(const Key('calibration_close')));
    await tester.pump();

    await measure(-61);
    await measure(-86);
    expect(stored.getInt(WalkAwaySetting.nearKey), -69);
    expect(stored.getInt(WalkAwaySetting.farKey), -80);
    expect(tester.takeException(), isNull);
    expect(env.controller.commands, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  test('servis bildirimi, kilit sorgusu ve iOS tanımı', () {
    const dir = 'android/app/src/main';
    final manifest = File('$dir/AndroidManifest.xml').readAsStringSync();
    expect(
      manifest,
      contains(RegExp(r'WalkAwayService"[^>]*stopWithTask="false"')),
    );
    final service = File('$dir/kotlin/dev/opento66/app/WalkAwayService.kt')
        .readAsStringSync();
    expect(service, contains('Otomatik kilit durdu, uygulamayı açın'));
    expect(service, contains('override fun onTaskRemoved'));
    final activity = File('$dir/kotlin/dev/opento66/app/MainActivity.kt')
        .readAsStringSync();
    for (final method in ['start', 'stop', 'update', 'isDeviceLocked']) {
      expect(activity, contains('"$method" ->'));
    }
    expect(activity, contains('isDeviceLocked'));
    expect(
      File('ios/Runner/BluetoothAccessPlugin.swift').readAsStringSync(),
      contains('isProtectedDataAvailable'),
    );
  });
}
