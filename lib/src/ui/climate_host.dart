/// Klima oturumunu uygulamanın durumuna bağlar: araç seçimi, çıkış, öne gelme
/// ve açılışta alarmların yeniden kurulması.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../climate/climate_providers.dart';
import '../climate/climate_sessions.dart';
import '../notifications/notification_content.dart';
import '../notifications/notification_providers.dart';
import 'ui_providers.dart';

class ClimateHost extends ConsumerStatefulWidget {
  const ClimateHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ClimateHost> createState() => _ClimateHostState();
}

class _ClimateHostState extends ConsumerState<ClimateHost> {
  AppLifecycleListener? _lifecycle;
  Timer? _poll;
  ClimateSessions? _sessions;

  @override
  void initState() {
    super.initState();
    final sessions = _sessions = ref.read(climateSessionsProvider);
    if (sessions == null) return;
    _lifecycle = AppLifecycleListener(
      onShow: () {
        unawaited(sessions.resumed());
        _startPoll();
      },
      onHide: () {
        sessions.paused();
        _poll?.cancel();
        _poll = null;
      },
    );
    ref.listenManual(selectedVehicleProvider, (_, entry) {
      if (entry != null) {
        unawaited(sessions.vehicleSelected(entry.vehicleKey));
      }
    });
    ref.listenManual(authControllerProvider.select((a) => a.status), (_, s) {
      if (s == AuthStatus.unauthenticated) unawaited(sessions.signedOut());
    });
    _startPoll();
    Future<void>.microtask(_bootstrap);
  }

  /// Oturumu alarm izolatı değiştirebilir: süre yazısı tazelenir.
  void _startPoll() {
    _poll ??= Timer.periodic(const Duration(seconds: 30), (_) {
      if (_sessions?.data.session != null) unawaited(_sessions!.refresh());
    });
  }

  Future<void> _bootstrap() async {
    if (!mounted) return;
    try {
      // Bildirimler açıksa dokunma işleyicisini MonitorLifecycleHost kurar.
      if (!ref.read(notificationPrefsProvider).enabled) {
        final notifier = ref.read(notifierProvider);
        final nav = ref.read(notificationNavigatorProvider);
        await notifier.initialize(onTap: nav.handlePayload);
        final launch = await notifier.launchPayload();
        if (mounted && launch == NotifyTarget.climate.payload) {
          nav.handlePayload(launch);
        }
      }
    } on Object {
      // Bildirim eklentisi yoksa oturum yine çalışır.
    }
    if (mounted) await _sessions?.resync();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
