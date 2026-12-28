/// Android emülatöründe klima süresi ve zamanlamayı sahte araçla denemek için.
///
///   flutter run -t test_driver/klima_zamanlama.dart \
///     --dart-define=API_ORNEK="$(base64 -w0 docs/api-ornek.json)"
///
/// Uygulama gerçektir; oturum, araç ve saat sahtedir, klima komutu ağa çıkmaz.
/// Sahte zaman 30 kat hızlı akar: aracın 15 dakikası 30 saniye, 1 saatlik süre
/// 2 dakikadır. Alarmlar gerçek alarmdır ve uygulama son uygulamalardan
/// kaydırılıp kapatıldıktan sonra da çalar. İzlemek için:
///
///   adb logcat | grep KLIMA-DENEME
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opento66/main.dart' as app;
import 'package:opento66/src/auth/auth_controller.dart';
import 'package:opento66/src/auth/auth_models.dart';
import 'package:opento66/src/auth/token_store.dart';
import 'package:opento66/src/climate/climate_entry.dart';
import 'package:opento66/src/climate/climate_model.dart';
import 'package:opento66/src/climate/climate_platform.dart';
import 'package:opento66/src/climate/climate_providers.dart';
import 'package:opento66/src/climate/climate_runner.dart';
import 'package:opento66/src/climate/climate_sessions.dart';
import 'package:opento66/src/climate/climate_store.dart';
import 'package:opento66/src/cloud/api_client.dart';
import 'package:opento66/src/cloud/climate_grpc.dart';
import 'package:opento66/src/cloud/climate_service.dart';
import 'package:opento66/src/cloud/cloud_providers.dart';
import 'package:opento66/src/cloud/models.dart';
import 'package:opento66/src/cloud/vin_service.dart';
import 'package:opento66/src/core/api_profile.dart';
import 'package:opento66/src/notifications/notifier.dart';
import 'package:opento66/src/ui/climate_control.dart';
import 'package:opento66/src/ui/ui_providers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sampleApi = String.fromEnvironment('API_ORNEK');
const int _scale = 30;
const String _vin = 'TESTVIN0000000001';

void _say(String line) => debugPrint('KLIMA-DENEME $line');

Future<File> _file(String name) async =>
    File('${(await getApplicationSupportDirectory()).path}/$name');

/// Sahte saat; başlangıcı dosyada durur ki alarm izolatı da aynısını kullansın.
class _Clock {
  _Clock(this.anchor);

  final DateTime anchor;

  static Future<_Clock> load({bool reset = false}) async {
    final file = await _file('klima-deneme-saat.txt');
    if (reset || !await file.exists()) {
      await file.writeAsString('${DateTime.now().millisecondsSinceEpoch}');
    }
    return _Clock(
      DateTime.fromMillisecondsSinceEpoch(int.parse(await file.readAsString())),
    );
  }

  DateTime now() => anchor.add(DateTime.now().difference(anchor) * _scale);

  DateTime real(DateTime fake) => anchor.add(
    Duration(microseconds: fake.difference(anchor).inMicroseconds ~/ _scale),
  );
}

/// Açıldıktan 15 (sahte) dakika sonra kendiliğinden kapanan araç.
class _Car implements ClimateVehicle, ClimateService {
  _Car(this.clock, this.engine);

  final _Clock clock;
  final String engine;

  Future<bool> get _on async {
    final file = await _file('klima-deneme-arac.txt');
    if (!await file.exists()) return false;
    final until = int.tryParse(await file.readAsString()) ?? 0;
    return clock.now().millisecondsSinceEpoch < until;
  }

  Future<ClimateCommandOutcome> _command(bool activate, double target) async {
    final until = activate
        ? clock.now().add(const Duration(minutes: 15)).millisecondsSinceEpoch
        : 0;
    await (await _file('klima-deneme-arac.txt'))
        .writeAsString('$until', flush: true);
    _say(
      '$engine: komut ${activate ? 'AÇ ${target.round()}°' : 'KAPAT'} '
      '(sahte saat ${clockText(clock.now())})',
    );
    return ClimateCommandOutcome.completed;
  }

  @override
  Future<ClimateStatus> status() async =>
      ClimateStatus(available: true, activate: await _on, temperatureC: 21);

  @override
  Future<VehicleCheck> check() async =>
      VehicleCheck(battery: 72, status: 'Uykuda', syncedAt: clock.now());

  @override
  Future<ClimateCommandOutcome> send(bool activate, double target) =>
      _command(activate, target);

  @override
  Future<void> close() async {}

  @override
  Future<ClimateStatus> fetchStatus(String vin) => status();

  @override
  Future<ClimateCommandOutcome> sendCommand(
    String vin,
    bool activate,
    double tempC,
  ) => _command(activate, tempC);
}

/// Sahte zamanları gerçek alarm zamanına çevirir.
class _Scaled implements ClimatePlatform {
  _Scaled(this.clock, this.inner);

  final _Clock clock;
  final ClimatePlatform inner;

  @override
  Future<bool> canSchedule() => inner.canSchedule();

  @override
  Future<void> requestScheduling() => inner.requestScheduling();

  @override
  Future<void> sync(ClimateData data) {
    final s = data.session;
    return inner.sync(
      data.withSession(s?.copyWith(nextAt: clock.real(s.nextAt))).withPlans([
        for (final p in data.plans)
          p.nextAt == null ? p : p.copyWith(nextAt: clock.real(p.nextAt!)),
      ]),
    );
  }
}

_Scaled _platform(_Clock clock, AppNotifier notifier) => _Scaled(
  clock,
  AndroidClimatePlatform(notifier: notifier, callback: testClimateAlarm),
);

@pragma('vm:entry-point')
Future<void> testClimateAlarm(int id) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final clock = await _Clock.load();
  _say('alarm $id çaldı (sahte saat ${clockText(clock.now())})');
  final notifier = LocalNotifier();
  await notifier.initialize();
  await ClimateRunner(
    store: FileClimateStore(climateDirectory),
    tickLock: FileClimateLock(climateDirectory, 'tick'),
    sendLock: FileClimateLock(climateDirectory, 'send'),
    open: (_) async => _Car(clock, 'alarm'),
    platform: _platform(clock, notifier),
    notify: notifier.show,
    clock: clock.now,
    log: _say,
  ).tick();
}

String _token() {
  String part(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'sub': 'sentetik-kimlik'})}.x';
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  await ApiProfileStore(prefs)
      .save(ApiProfile.parse(utf8.decode(base64Decode(_sampleApi))));
  final clock = await _Clock.load(reset: true);
  final store = FileClimateStore(climateDirectory, log: _say);
  final car = _Car(clock, 'uygulama');
  // Temiz başlangıç: eski deneme planları yerine 10 sahte dakika sonrasına
  // tek seferlik, 30 dakikalık bir plan.
  final first = clock.now().add(const Duration(minutes: 11));
  await store.update(
    (_) => ClimateData(
      vehicleKey: vehicleKeyFor(_vin),
      plans: [
        ClimatePlan(
          slot: 0,
          vehicleKey: vehicleKeyFor(_vin),
          hour: first.hour,
          minute: first.minute,
          duration: ClimateDuration.m30,
          nextAt: DateTime(
            first.year,
            first.month,
            first.day,
            first.hour,
            first.minute,
          ),
        ),
      ],
    ),
  );
  _say(
    'plan ${clockText(first)} için kuruldu (yaklaşık 20 sn sonra). '
    'Uygulamayı şimdi son uygulamalardan kapatabilirsiniz.',
  );

  await app.runOpenTo66(
    overrides: [
      tokenStoreProvider.overrideWithValue(
        InMemoryTokenStore(
          TokenSet(
            accessToken: _token(),
            expiresAt: DateTime.now().add(const Duration(days: 1)),
          ),
        ),
      ),
      apiClientProvider.overrideWithValue(
        ApiClient(
          tokenProvider: () async => 'sentetik',
          httpClient: MockClient((_) async => http.Response('', 503)),
        ),
      ),
      vinListsProvider.overrideWith(
        (ref) async => VinLists(
          ownedVins: [VinEntry(vin: _vin, name: 'Test')],
          friendVins: const [],
        ),
      ),
      vehicleSummaryProvider.overrideWith(
        (ref) async => VehicleSummary(
          vehicleKey: vehicleKeyFor(_vin),
          name: 'Test',
          batteryPercent: 72,
          fetchedAt: DateTime.now(),
        ),
      ),
      climateServiceProvider.overrideWithValue(car),
      climateClockProvider.overrideWithValue(DateTime.now),
      climateSessionsProvider.overrideWith((ref) {
        final notifier = LocalNotifier();
        return ClimateSessions(
          store: store,
          platform: _platform(clock, notifier),
          readDuration: () =>
              ClimateDuration.parse(prefs.getString('climate.duration')),
          writeDuration: (d) async {
            await prefs.setString('climate.duration', d.name);
          },
          clock: clock.now,
          log: _say,
        );
      }),
    ],
  );
}
