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
import 'package:opento66/src/theme/app_theme.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/auto_connect_host.dart';
import 'package:opento66/src/ui/walk_away.dart';
import 'package:opento66/src/ui/walk_away_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../background/support/fakes.dart';
import '../ui/support/link_fakes.dart';

class FakeService extends WalkAwayServiceBridge {
  bool running = false;
  int starts = 0;
  VoidCallback? stopButton;

  @override
  Future<bool> start(VoidCallback onStop) async {
    starts++;
    stopButton = onStop;
    return running = true;
  }

  @override
  Future<void> stop() async => running = false;

  String? text;
  bool locked = true;
  int lockQueries = 0;

  @override
  Future<void> update(String value) async => text = value;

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

Future<SharedPreferences> prefs(bool on) async {
  SharedPreferences.setMockInitialValues({WalkAwaySetting.enabledKey: on});
  return SharedPreferences.getInstance();
}

void main() {
  late LinkEnv env;
  late FakeService service;
  late FakeNotifier notifier;
  late SharedPreferences stored;

  Future<void> setUpEnv(bool on) async {
    env = LinkEnv();
    service = FakeService();
    notifier = FakeNotifier();
    stored = await prefs(on);
  }

  /// Bağlanır, yakında kurulur ve uygulamayı arka plana alır.
  void drive(void Function(FakeAsync async, WalkAwayRuntime r) body) {
    fakeAsync((async) {
      final start = DateTime(2026);
      final c = ProviderContainer(
        overrides: [
          ...env.overrides,
          clockProvider.overrideWithValue(() => start.add(async.elapsed)),
          sharedPreferencesProvider.overrideWithValue(stored),
          notifierProvider.overrideWithValue(notifier),
          walkAwayServiceProvider.overrideWithValue(service),
        ],
      );
      final runtime = c.read(walkAwayRuntimeProvider);
      env.controller.emit(SmartAccessState.ready);
      env.controller.emitStatus(status(2));
      async.elapse(const Duration(seconds: 15));
      runtime.setBackground(true);
      body(async, runtime);
      c.dispose();
    });
  }

  void walkAway(FakeAsync async) {
    env.controller.signal = -92;
    // Komut gider gitmez durur; doğrulama süresi henüz işlemesin.
    for (var i = 0; i < 40 && env.controller.commands.isEmpty; i++) {
      async.elapse(const Duration(milliseconds: 500));
    }
  }

  test(
    'arka planda bağlantı tutulur, tek komut gider, sonra bırakılır',
    () async {
      await setUpEnv(true);
      drive((async, runtime) {
        expect(runtime.keepsLink, isTrue);
        expect(service.running, isTrue);
        walkAway(async);
        expect(env.controller.commands, [CarCommand.doorClose]);
        env.controller.emitStatus(status(1));
        async.elapse(const Duration(seconds: 20));
        expect(env.controller.commands, [CarCommand.doorClose]);
        expect(notifier.shown.single.title, 'Araç kilitlendi');
        expect(notifier.shown.single.silent, isTrue);
        expect(runtime.keepsLink, isFalse);
        expect(service.running, isFalse);
        expect(env.controller.current, SmartAccessState.disconnected);
      });
    },
  );

  test('kilit görülmezse bir kez uyarılır, komut yinelenmez', () async {
    await setUpEnv(true);
    drive((async, runtime) {
      walkAway(async);
      async.elapse(const Duration(seconds: 30));
      expect(env.controller.commands, [CarCommand.doorClose]);
      expect(notifier.shown.single.title, 'Kilitlenme doğrulanamadı');
      expect(service.running, isTrue);
    });
  });

  test('reddedilen komut bildirilir', () async {
    await setUpEnv(true);
    env.controller.commandError = const CommandRejectedException(
      CommandRejection.featureFlagDisabled,
      'kapalı',
    );
    drive((async, runtime) {
      walkAway(async);
      expect(notifier.shown.single.title, 'Araç kilitlenmedi');
    });
  });

  test('araç durumu iletileri de örnek aldırır', () async {
    await setUpEnv(true);
    drive((async, runtime) {
      final reads = env.controller.signalReads;
      async.elapse(const Duration(seconds: 3));
      env.controller.emitStatus(status(2));
      async.flushMicrotasks();
      expect(env.controller.signalReads, greaterThan(reads));
    });
  });

  test('zayıflarken kopma uyarılır ve servis bırakılır', () async {
    await setUpEnv(true);
    drive((async, runtime) {
      env.controller.signal = -80;
      async.elapse(const Duration(seconds: 8));
      env.controller.linkWasLost = true;
      env.controller.emit(SmartAccessState.disconnected);
      expect(service.running, isTrue);
      async.elapse(const Duration(minutes: 3, seconds: 5));
      expect(notifier.shown.single.title, 'Kilitlenmeden bağlantı koptu');
      expect(service.running, isFalse);
      expect(env.controller.commands, isEmpty);
    });
  });

  test('"Durdur" bağlantıyı bırakır', () async {
    await setUpEnv(true);
    drive((async, runtime) {
      service.stopButton!();
      async.flushMicrotasks();
      expect(service.running, isFalse);
      expect(env.controller.current, SmartAccessState.disconnected);
      expect(env.controller.commands, isEmpty);
    });
  });

  test('kapalıyken hiçbir şey yapılmaz', () async {
    await setUpEnv(false);
    drive((async, runtime) {
      walkAway(async);
      expect(runtime.keepsLink, isFalse);
      expect(service.starts, 0);
      expect(env.controller.signalReads, 0);
      expect(env.controller.commands, isEmpty);
      expect(notifier.shown, isEmpty);
      expect(env.controller.current, SmartAccessState.ready);
    });
  });

  for (final (on, lock, kept) in [
    (false, 2, false),
    (true, 2, true),
    (true, 1, false),
  ]) {
    testWidgets('arka plana geçiş: özellik $on, kilit $lock', (tester) async {
      await setUpEnv(on);
      final c = ProviderContainer(
        overrides: [
          ...env.overrides,
          sharedPreferencesProvider.overrideWithValue(stored),
          notifierProvider.overrideWithValue(notifier),
          walkAwayServiceProvider.overrideWithValue(service),
        ],
      );
      env.controller.current = SmartAccessState.ready;
      env.controller.lastStatus = status(lock);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const WalkAwayHost(child: AutoConnectHost(child: SizedBox())),
        ),
      );
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump();
      expect(
        env.controller.current,
        kept ? SmartAccessState.ready : SmartAccessState.disconnected,
      );
      // Arka planda çerçeve çizilmez: sökmeden önce geri dönülür.
      for (final s in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });
  }

  testWidgets('ayar: onay ister, izin ister, hassasiyet saklanır', (
    tester,
  ) async {
    await setUpEnv(false);
    tester.view.physicalSize = const Size(800, 2400);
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
          theme: AppTheme.dark(),
          home: const AutoLockScreen(),
        ),
      ),
    );
    expect(find.byKey(const Key('walk_away_sensitivity')), findsNothing);
    final walk = find.byKey(const Key('auto_walk_row_switch'));

    await tester.tap(walk);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(stored.getBool(WalkAwaySetting.enabledKey), isFalse);

    await tester.tap(walk);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aç'));
    await tester.pumpAndSettle();
    expect(stored.getBool(WalkAwaySetting.enabledKey), isTrue);
    expect(notifier.permissionRequests, 1);

    await tester.tap(find.text('Uzak'));
    await tester.pumpAndSettle();
    expect(stored.getString(WalkAwaySetting.sensitivityKey), 'far');
    expect(find.textContaining('kaydırılıp kapatılırsa'), findsOneWidget);
  });

  test('manifest, servis ve Info.plist tanımları yerinde', () {
    final m = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(m, contains('FOREGROUND_SERVICE_CONNECTED_DEVICE'));
    expect(m, contains('android:name=".WalkAwayService"'));
    expect(m, contains('android:foregroundServiceType="connectedDevice"'));
    expect(
      File('ios/Runner/Info.plist').readAsStringSync(),
      contains('<string>bluetooth-central</string>'),
    );
  });

  test('kilit açma yalnız yaklaşma kararından gider', () {
    final src = File('lib/src/ui/walk_away.dart').readAsStringSync();
    expect('CarCommand.doorOpen'.allMatches(src), hasLength(1));
    expect('unlock: true'.allMatches(src), hasLength(1));
  });
}
