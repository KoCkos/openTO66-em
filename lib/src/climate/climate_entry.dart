/// Klima oturumu ve planlarının kurulumu: uygulama içi sağlayıcılar ve alarmla
/// (uygulama kapalıyken) çalışan giriş noktaları.
library;

import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../auth/auth_lock.dart';
import '../auth/token_endpoint.dart';
import '../auth/token_store.dart';
import '../background/background_auth.dart';
import '../cloud/cloud_providers.dart';
import '../core/api_profile.dart';
import '../core/feature_flags.dart';
import '../diag/diag_log.dart';
import '../notifications/climate_reminders.dart';
import '../notifications/notification_providers.dart';
import '../notifications/notifier.dart';
import 'climate_cloud.dart';
import 'climate_engine.dart';
import 'climate_model.dart';
import 'climate_platform.dart';
import 'climate_providers.dart';
import 'climate_runner.dart';
import 'climate_sessions.dart';
import 'climate_store.dart';

/// WorkManager iş adı.
const String kClimateTaskName = 'opento66.climate';

const String _durationKey = 'climate.duration';

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<Directory> climateDirectory() async => Directory(
  '${(await getApplicationSupportDirectory()).path}'
  '${Platform.pathSeparator}climate',
);

void climateLog(String line) => DiagLog.instance.add('KLİMA PLAN', line);

/// Uygulama açılışında (Android): alarm eklentisini hazırlar.
Future<void> initializeClimateAlarms() async {
  if (!_android) return;
  try {
    await AndroidAlarmManager.initialize();
  } on Object catch (e) {
    climateLog('alarm eklentisi başlatılamadı: ${e.runtimeType}');
  }
}

/// Uygulamanın (ve saatten uyanan ekransız uygulamanın) sağlayıcıları.
List<Override> buildClimateOverrides(SharedPreferences prefs) => [
  climateSendLockProvider.overrideWithValue(
    FileClimateLock(climateDirectory, 'send'),
  ),
  climateSessionsProvider.overrideWith((ref) => _appSessions(ref, prefs)),
];

ClimateSessions _appSessions(Ref ref, SharedPreferences prefs) {
  final store = FileClimateStore(climateDirectory, log: climateLog);
  final notifier = ref.read(notifierProvider);
  ClimateSessions build(
    ClimatePlatform platform, [
    Future<void> Function()? tick,
  ]) => ClimateSessions(
    store: store,
    platform: platform,
    readDuration: () => ClimateDuration.parse(prefs.getString(_durationKey)),
    writeDuration: (d) async {
      await prefs.setString(_durationKey, d.name);
    },
    log: climateLog,
    tick: tick,
  );

  if (_android) {
    return build(
      AndroidClimatePlatform(
        notifier: notifier,
        callback: climateAlarmCallback,
      ),
    );
  }

  late final ClimateRunner runner;
  late final ClimateSessions sessions;
  final platform = ForegroundClimatePlatform(
    reminders: ClimateReminders(),
    onDue: () async {
      await runner.tick();
      await sessions.refresh();
    },
  );
  runner = ClimateRunner(
    store: store,
    tickLock: FileClimateLock(climateDirectory, 'tick'),
    sendLock: FileClimateLock(climateDirectory, 'send'),
    open: cloudClimateOpener(
      token: () async {
        final t = await ref.read(cloudAccessTokenProvider)();
        if (t == null) throw const ClimateGone(ClimateEnd.noSession);
        return t;
      },
      flags: () => ref.read(featureFlagsProvider),
    ),
    platform: platform,
    notify: (c) async {
      await notifier.initialize();
      await notifier.show(c);
    },
    log: climateLog,
    foregroundSince: () => platform.foregroundSince,
    enabled: () => ref.read(featureFlagsProvider).climateCommand,
  );
  ref.onDispose(platform.dispose);
  sessions = build(platform, () => runner.tick());
  sessions.lifecycle = platform.foreground;
  return sessions;
}

/// Alarm çalınca, uygulama kapalı olsa da ayrı bir izolatta çalışır.
@pragma('vm:entry-point')
Future<void> climateAlarmCallback(int id) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  // Alarm izolatı gönderim bitmeden uyutulabilir: aynı tur WorkManager işi
  // olarak da sıraya konur; iş, tur bitene kadar uygulamayı ayakta tutar.
  // Turlar kilitle sıralandığı için komut iki kez gönderilmez.
  try {
    await Workmanager().registerOneOffTask(
      '$kClimateTaskName.$id',
      kClimateTaskName,
      existingWorkPolicy: ExistingWorkPolicy.append,
    );
  } on Object {
    // Kurulamazsa tur yine aşağıda çalışır.
  }
  await runClimateHeadless(alarmId: id);
}

/// Ekransız tek tur (alarm ya da WorkManager işi).
Future<void> runClimateHeadless({
  int? alarmId,
  Duration wait = const Duration(seconds: 90),
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final endpoint = HttpTokenEndpoint();
  try {
    final support = await getApplicationSupportDirectory();
    await DiagLog.instance.attachBackground(Directory('${support.path}/diag'));
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    ApiProfile.active = ApiProfileStore(prefs).load(log: false);
    final store = FileClimateStore(climateDirectory, log: climateLog);
    if (alarmId != null) await _logDelay(store, alarmId);
    final notifier = LocalNotifier();
    await notifier.initialize();
    final auth = BackgroundAuth(
      store: SecureTokenStore(),
      endpoint: endpoint,
      lock: FileAuthLock.lazy(getApplicationSupportDirectory),
    );
    final platform = AndroidClimatePlatform(
      notifier: notifier,
      callback: climateAlarmCallback,
    );
    climateLog(
      'alarm izni ${await platform.canSchedule() ? 'var' : 'yok'}, '
      'tur başlıyor',
    );
    await ClimateRunner(
      store: store,
      tickLock: FileClimateLock(climateDirectory, 'tick'),
      sendLock: FileClimateLock(climateDirectory, 'send'),
      open: cloudClimateOpener(
        token: () async {
          final r = await auth.acquire();
          if (r.ok) return r.accessToken!;
          if (r.status == BackgroundAuthStatus.unavailable) {
            throw const FileSystemException('oturum yenilenemedi');
          }
          throw const ClimateGone(ClimateEnd.noSession);
        },
      ),
      platform: platform,
      notify: notifier.show,
      log: climateLog,
    ).tick(wait: wait);
  } on Object catch (e) {
    climateLog('tur çalışmadı: ${e.runtimeType}');
  } finally {
    endpoint.close();
    await DiagLog.instance.flush();
  }
}

Future<void> _logDelay(ClimateStore store, int id) async {
  final due = alarmTimes(await store.read())[id];
  climateLog(
    due == null
        ? 'alarm $id: bekleyen iş yok'
        : 'alarm $id gecikmesi '
              '${DateTime.now().difference(due).inSeconds} sn',
  );
}
