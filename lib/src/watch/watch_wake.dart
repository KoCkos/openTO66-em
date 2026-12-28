/// Saat ve Siri işleri için ekransız çalışma.
///
/// Uygulama ekran açmadan başlayabilir: saatten istek geldiğinde
/// (`ios/Runner/WatchInbox.swift`, Android'de `WatchInbox.kt`) ve arka plan
/// yenilemesinde. Arayüz yoktur; sağlayıcılar arayüzdekiyle aynı bağlantılarla
/// kurulur.
library;

import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../main.dart' show buildWiringOverrides;
import '../climate/climate_entry.dart';
import '../auth/auth_controller.dart';
import '../core/api_profile.dart';
import '../diag/diag_platform.dart';
import '../siri/siri_actions.dart';
import '../siri/siri_bridge.dart';
import '../ui/appearance/appearance_providers.dart';
import '../ui/watch_sync.dart';
import 'watch_providers.dart';

/// API dosyası eklenmemişse `null`: sunucu bilinmez, oturum da kullanılamaz.
Future<ProviderContainer?> _open(
  List<Override> overrides, {
  bool siri = false,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  // Dosya, uygulama ekrandayken değişmiş olabilir; her açılışta yeniden okunur.
  await prefs.reload();
  ApiProfile.active = ApiProfileStore(prefs).load();
  // Siri'ye API dosyası yokken de cevap verilir.
  if (ApiProfile.active == null && !siri) return null;
  final container = ProviderContainer(
    overrides: <Override>[
      ...buildWiringOverrides(),
      sharedPreferencesProvider.overrideWithValue(prefs),
      ...buildClimateOverrides(prefs),
      ...overrides,
    ],
  );
  if (siri) {
    unawaited(attachSiriBridge(container.read(siriActionsProvider)));
    if (ApiProfile.active == null) return null;
  }
  await container.read(authControllerProvider.notifier).restore();
  return container;
}

/// Saatten gelen istekleri işler. Motoru native taraf kapatır.
///
/// Ekransız motor tektir: saat motoru Siri isteğini, Siri motoru da saati
/// dinler; ikisi aynı anda Bluetooth'u ve oturumu kullanmaz.
Future<void> runWatchWake({List<Override> overrides = const []}) async {
  final container = await _open(overrides, siri: true);
  await container?.read(watchSyncProvider).start();
}

/// Siri ya da Kestirmeler isteği için ekransız çalışma.
Future<void> runSiriWake({List<Override> overrides = const []}) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  await startDiagnostics();
  await runWatchWake(overrides: overrides);
}

Future<bool> _watchPaired(List<Override> overrides) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final probe = ProviderContainer(overrides: overrides);
  try {
    return (await probe.read(watchTransportProvider).getCapabilities()).paired;
  } finally {
    probe.dispose();
  }
}

/// Güncel araç verisini eşli saate yollar ki kadrandaki pil yüzdesi, iki uygulama
/// da açılmadan tazelensin. Olmazsa sonraki yenilemeye kalır.
Future<void> refreshWatchInBackground({
  List<Override> overrides = const [],
}) async {
  ProviderContainer? container;
  try {
    // Android periyodik işi saati olmayan telefonlarda da çalışır; onlarda
    // oturum açılmaz ve buluta gidilmez.
    if (defaultTargetPlatform == TargetPlatform.android &&
        !await _watchPaired(overrides)) {
      return;
    }
    container = await _open(overrides);
    // iOS arka plan yenilemesine toplam yaklaşık 30 sn verir.
    await container
        ?.read(watchSyncProvider)
        .pushOnce()
        .timeout(const Duration(seconds: 12));
  } on Object {
    // İçerik loglanmaz.
  } finally {
    container?.dispose();
  }
}
