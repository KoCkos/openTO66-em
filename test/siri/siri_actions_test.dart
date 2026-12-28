import 'dart:async';

// fake_async, flutter_test ile birlikte gelir.
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/ble/ble.dart';
import 'package:opento66/src/charging/charging_providers.dart';
import 'package:opento66/src/cloud/climate_grpc.dart';
import 'package:opento66/src/cloud/climate_service.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vehicle_service.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/core/app_config.dart';
import 'package:opento66/src/offline/offline_vault.dart';
import 'package:opento66/src/siri/siri_actions.dart';
import 'package:opento66/src/siri/siri_bridge.dart';
import 'package:opento66/src/ui/appearance/appearance_providers.dart';
import 'package:opento66/src/ui/climate_control.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/support/link_fakes.dart';

class _Auth extends StateNotifier<AuthState> implements AuthController {
  _Auth(super.state);

  @override
  Future<void> restore() async {}

  @override
  Future<String?> validAccessToken() async => 'sentetik';

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Climate implements ClimateService {
  ClimateStatus status = const ClimateStatus(
    available: true,
    activate: false,
    temperatureC: 21,
  );
  ClimateCommandOutcome outcome = ClimateCommandOutcome.completed;
  Duration delay = Duration.zero;
  final sent = <(bool, double)>[];

  @override
  Future<ClimateStatus> fetchStatus(String vin) async => status;

  @override
  Future<ClimateCommandOutcome> sendCommand(
    String vin,
    bool activate,
    double tempC,
  ) async {
    sent.add((activate, tempC));
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return outcome;
  }
}

class _Vehicle implements VehicleService {
  VehicleSummary? summary;

  @override
  Future<VehicleSummary> fetchSummary(VinEntry entry) async =>
      summary ?? (throw Exception('çevrimdışı'));

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Env {
  _Env(this.prefs, {AuthStatus status = AuthStatus.authenticated})
    : auth = _Auth(AuthState(status: status));

  static Future<_Env> create({
    AuthStatus status = AuthStatus.authenticated,
  }) async {
    SharedPreferences.setMockInitialValues({});
    return _Env(await SharedPreferences.getInstance(), status: status);
  }

  final SharedPreferences prefs;
  final _Auth auth;
  final link = LinkEnv()..bonded = null;
  final climate = _Climate();
  final vehicle = _Vehicle();
  DateTime Function() clock = DateTime.now;

  late final ProviderContainer container = () {
    final c = ProviderContainer(
      overrides: [
        ...link.overrides,
        authControllerProvider.overrideWith((ref) => auth),
        sharedPreferencesProvider.overrideWithValue(prefs),
        climateServiceProvider.overrideWithValue(climate),
        vehicleServiceProvider.overrideWithValue(vehicle),
        clockProvider.overrideWithValue(() => clock()),
        climateClockProvider.overrideWithValue(() => clock()),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }();

  Future<SiriReply> run(String action, {int? temperature, Duration? within}) =>
      container
          .read(siriActionsProvider)
          .run(
            action,
            temperature: temperature,
            deadline: clock().add(within ?? const Duration(seconds: 20)),
          );

  Future<void> pair() => link.vault.savePairedCar(
    kLinkAccountId,
    kLinkVin,
    const PairedCar(deviceId: 'sentetik-cihaz', name: 'sentetik'),
    session: link.vault.session,
  );

  Future<void> record(Duration ago, {bool on = true, int degrees = 22}) =>
      prefs.setString(
        SiriActions.climateRecordKey,
        '${clock().subtract(ago).millisecondsSinceEpoch}|${on ? 1 : 0}|'
        '$degrees',
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ön koşullar', () {
    test('API dosyası yoksa söylenir, komut gitmez', () async {
      final profile = ApiProfile.active;
      ApiProfile.active = null;
      addTearDown(() => ApiProfile.active = profile);
      final env = await _Env.create();
      for (final a in SiriAction.all) {
        final r = await env.run(a);
        expect((r.ok, r.speech), (false, SiriActions.noApi), reason: a);
      }
      expect(env.climate.sent, isEmpty);
      expect(env.link.controller.commands, isEmpty);
    });

    test('oturum yoksa söylenir', () async {
      final env = await _Env.create(status: AuthStatus.unauthenticated);
      final r = await env.run(SiriAction.kilitAc);
      expect(r.speech, SiriActions.signedOut);
      expect(env.link.controller.commands, isEmpty);
    });

    test('tanınmayan eylem', () async {
      final env = await _Env.create();
      expect((await env.run('baska')).ok, isFalse);
    });
  });

  group('klima', () {
    test('açar, sıcaklığı söyler ve kaydeder', () async {
      final env = await _Env.create();
      final r = await env.run(SiriAction.klimaAc, temperature: 22);
      expect(r.speech, 'Klima 22 derece için açılıyor.');
      expect(env.climate.sent, [(true, 22.0)]);
      expect(env.prefs.getString(SiriActions.climateRecordKey), isNotNull);
    });

    test('sıcaklık verilmezse aracın hedefi kullanılır', () async {
      final env = await _Env.create();
      await env.run(SiriAction.klimaAc);
      expect(env.climate.sent, [(true, 21.0)]);
    });

    test('araç zaten açık bildiriyorsa gönderilmez', () async {
      final env = await _Env.create();
      env.climate.status = const ClimateStatus(
        available: true,
        activate: true,
        temperatureC: 22,
      );
      final r = await env.run(SiriAction.klimaAc, temperature: 22);
      expect(r.speech, 'Klima zaten açık.');
      expect(env.climate.sent, isEmpty);
    });

    test('araç kapalı bildiriyorsa kapatma gönderilmez', () async {
      final env = await _Env.create();
      final r = await env.run(SiriAction.klimaKapat);
      expect(r.speech, 'Klima zaten kapalı.');
      expect(env.climate.sent, isEmpty);
    });

    test('3 dakikalık kayıt: araç kapalı dese de ikinci kez gitmez', () async {
      final env = await _Env.create();
      await env.record(const Duration(minutes: 3));
      final r = await env.run(SiriAction.klimaAc, temperature: 22);
      expect(r.speech, SiriActions.climateOnSent);
      expect(env.climate.sent, isEmpty);
    });

    test('6 dakikalık kayıt ve araç kapalı: gönderilir', () async {
      final env = await _Env.create();
      await env.record(const Duration(minutes: 6));
      await env.run(SiriAction.klimaAc, temperature: 22);
      expect(env.climate.sent, [(true, 22.0)]);
    });

    test('6 dakikalık kayıt, araç bir şey bildirmiyor: gitmez', () async {
      final env = await _Env.create();
      env.climate.status = const ClimateStatus(available: false);
      await env.record(const Duration(minutes: 6));
      final r = await env.run(SiriAction.klimaAc, temperature: 22);
      expect(r.speech, SiriActions.climateOnSent);
      expect(env.climate.sent, isEmpty);
    });

    test('Siri açtı, uygulamadan kapatıldı, Siri yine açar', () async {
      final env = await _Env.create();
      await env.run(SiriAction.klimaAc, temperature: 22);
      final control = env.container.read(climateControlProvider.notifier);
      expect(await control.request(on: false, target: 22), isTrue);
      final r = await env.run(SiriAction.klimaAc, temperature: 22);
      expect(r.speech, 'Klima 22 derece için açılıyor.');
      expect(env.climate.sent.map((c) => c.$1), [true, false, true]);
    });

    test('gönderilemezse başarı söylenmez', () async {
      final env = await _Env.create();
      env.climate.outcome = ClimateCommandOutcome.failed;
      final r = await env.run(SiriAction.klimaAc, temperature: 22);
      expect(r.ok, isFalse);
      expect(env.prefs.getString(SiriActions.climateRecordKey), isNull);
    });

    test('son süreye kadar yanıt yoksa uykuda denir', () async {
      final env = await _Env.create();
      final start = DateTime(2026, 6, 1, 8);
      fakeAsync((async) {
        env.clock = () => start.add(async.elapsed);
        env.climate
          ..outcome = ClimateCommandOutcome.noAnswer
          ..delay = const Duration(seconds: 60);
        SiriReply? reply;
        env.run(SiriAction.klimaAc).then((r) => reply = r);
        async.elapse(const Duration(seconds: 20));
        expect(reply?.speech, SiriActions.asleep);
        env.container.dispose();
        async.elapse(const Duration(minutes: 10));
        expect(env.climate.sent, hasLength(1));
      });
    });

    test('saatler sonra uyanan uygulama yeni komut göndermez', () async {
      final env = await _Env.create();
      final start = DateTime(2026, 6, 1, 8);
      fakeAsync((async) {
        var asleepFor = Duration.zero;
        env.clock = () => start.add(async.elapsed + asleepFor);
        env.climate.outcome = ClimateCommandOutcome.noAnswer;
        env.run(SiriAction.klimaAc);
        async.elapse(const Duration(seconds: 1));
        expect(env.climate.sent, hasLength(1));
        asleepFor = const Duration(hours: 5);
        async.elapse(const Duration(minutes: 10));
        expect(env.climate.sent, hasLength(1));
      });
    });
  });

  group('bilgi', () {
    UnitValue unit(double v, String u) => UnitValue(value: v, unit: u, raw: v);

    test('batarya ve eski bilginin yaşı', () async {
      final env = await _Env.create();
      env.vehicle.summary = VehicleSummary(
        vehicleKey: 'k',
        name: 'Test',
        batteryPercent: 62,
        range: unit(240, 'km'),
        lastSyncAt: DateTime.now()
            .subtract(const Duration(hours: 3, minutes: 5))
            .toIso8601String(),
      );
      final r = await env.run(SiriAction.bataryaDurumu);
      expect(
        r.speech,
        'Batarya yüzde 62, menzil 240 kilometre. Bu bilgi 3 saat önceki.',
      );
    });

    test('hiç bilgi yoksa uydurulmaz', () async {
      final env = await _Env.create();
      for (final a in [
        SiriAction.bataryaDurumu,
        SiriAction.sarjBitisi,
        SiriAction.aracDurumu,
      ]) {
        final r = await env.run(a);
        expect((r.ok, r.speech), (false, SiriActions.noData), reason: a);
      }
    });

    test('şarj olmuyorsa söylenir', () async {
      final env = await _Env.create();
      env.vehicle.summary = VehicleSummary(
        vehicleKey: 'k',
        name: 'Test',
        batteryPercent: 50,
        lastSyncAt: DateTime.now().toIso8601String(),
      );
      final r = await env.run(SiriAction.sarjBitisi);
      expect(r.speech, 'Araç şu anda şarj olmuyor.');
    });

    test('araç durumu: bağlantı yoksa kilit bilinmiyor', () async {
      final env = await _Env.create();
      env.vehicle.summary = VehicleSummary(
        vehicleKey: 'k',
        name: 'Test',
        insideTemp: unit(18, '°C'),
        batteryTemperature: unit(15, '°C'),
        lastSyncAt: DateTime.now().toIso8601String(),
      );
      final r = await env.run(SiriAction.aracDurumu);
      expect(
        r.speech,
        'İç sıcaklık 18 derece. Batarya sıcaklığı 15 derece. '
        'Kilit durumu bilinmiyor.',
      );
    });
  });

  group('Bluetooth', () {
    test('daha önce bağlanılmamış araçta eşleştirme başlamaz', () async {
      final env = await _Env.create();
      final r = await env.run(SiriAction.kilitle);
      expect(r.speech, SiriActions.noPairing);
      expect(env.link.controller.connects, 0);
    });

    test('her komut bir kez gider, yalnızca onay söylenir', () async {
      const cases = {
        SiriAction.kilitle: (CarCommand.doorClose, 'Kilitleme'),
        SiriAction.kilitAc: (CarCommand.doorOpen, 'Kilit açma'),
        SiriAction.bagajAc: (CarCommand.etgOpen, 'Bagaj açma'),
        SiriAction.bagajKapat: (CarCommand.etgClose, 'Bagaj kapatma'),
        SiriAction.aracCalistir: (CarCommand.carStart, 'Çalıştırma'),
      };
      for (final MapEntry(key: action, value: (code, name)) in cases.entries) {
        final env = await _Env.create();
        await env.pair();
        final r = await env.run(action);
        expect(r.speech, '$name komutunu araç onayladı.', reason: action);
        expect(env.link.controller.commands, [code]);
        // Ekranda olmayan uygulama bağlantıyı bırakır.
        expect(env.link.controller.state, isNot(SmartAccessState.ready));
      }
    });

    test('belirsiz sonuç yinelenmez', () async {
      final env = await _Env.create();
      await env.pair();
      env.link.controller.commandError = const CommandFailedException('x');
      final r = await env.run(SiriAction.kilitAc);
      expect(r.speech, SiriActions.uncertain);
      expect(env.link.controller.commands, hasLength(1));
    });

    test('araç yakında değil', () async {
      final env = await _Env.create();
      await env.pair();
      env.link.controller.connectError = const BleTransportException('uzak');
      final r = await env.run(SiriAction.kilitle);
      expect(r.speech, SiriActions.unreachable);
      expect(env.link.controller.commands, isEmpty);
    });

    test('süre yetmiyorsa bağlanılmaz', () async {
      final env = await _Env.create();
      await env.pair();
      final r = await env.run(
        SiriAction.kilitAc,
        within: const Duration(seconds: 5),
      );
      expect(r.speech, SiriActions.tooLate);
      expect(env.link.controller.connects, 0);
    });

    test('geç kurulan bağlantıda komut gönderilmez', () async {
      final env = await _Env.create();
      final start = DateTime(2026, 6, 1, 8);
      fakeAsync((async) {
        env.clock = () => start.add(async.elapsed);
        // Kasa yazma sırası sahte saatin içinde kurulmalı.
        env.pair();
        async.flushMicrotasks();
        final gate = env.link.controller.connectGate = Completer<void>();
        SiriReply? reply;
        env.run(SiriAction.kilitAc).then((r) => reply = r);
        async.elapse(const Duration(seconds: 21));
        expect(reply?.speech, SiriActions.unreachable);
        gate.complete();
        async.elapse(const Duration(minutes: 1));
        expect(env.link.controller.commands, isEmpty);
      });
    });
  });

  test('köprü: run isteğine {ok, speech} döner', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(siriChannel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(siriChannel, null));
    final env = await _Env.create(status: AuthStatus.unauthenticated);
    await attachSiriBridge(env.container.read(siriActionsProvider));
    expect(calls, ['ready']);

    Future<Object?> invoke(Object? args) async {
      final done = Completer<ByteData?>();
      await messenger.handlePlatformMessage(
        siriChannel.name,
        siriChannel.codec.encodeMethodCall(MethodCall('run', args)),
        done.complete,
      );
      return siriChannel.codec.decodeEnvelope((await done.future)!);
    }

    expect(
      await invoke({
        'action': 'kilitle',
        'deadline': DateTime.now().millisecondsSinceEpoch + 20000,
      }),
      {'ok': false, 'speech': SiriActions.signedOut},
    );
    expect(await invoke(null), {'ok': false, 'speech': 'İstek anlaşılamadı.'});
  });
}
