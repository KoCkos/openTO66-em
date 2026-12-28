/// Uygulama AÇIKKEN yapılan özet yenilemesinde olay motorunu çalıştırır
/// (spec §3). Olayların tek kaynağı [MonitorEngine]'dir; arka plan turu uygulama
/// ön plandayken atlanır, böylece aynı olay iki kez üretilmez.
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../ble/car_status.dart';
import '../charging/charge_models.dart';
import '../cloud/models.dart';
import '../notifications/notification_content.dart';
import '../notifications/notification_prefs.dart';
import '../notifications/notifier.dart';
import 'live_charge_service.dart';
import 'monitor_engine.dart';
import 'monitor_pipeline.dart';
import 'monitor_state_store.dart';

class ForegroundMonitor {
  ForegroundMonitor({
    required this._prefs,
    required this._notifier,
    required this._otaCount,
    required this._live,
    DateTime Function()? clock,
    this.otaEvery = const Duration(hours: 1),
  }) : _clock = clock ?? DateTime.now;

  final SharedPreferences _prefs;
  final AppNotifier Function() _notifier;
  final Future<int?> Function() _otaCount;
  final LiveChargeService _live;
  final DateTime Function() _clock;
  final Duration otaEvery;

  /// Bağlantı yokken bundan eski bir okumayla açık cam/kapı uyarısı verilmez.
  static const openingsMaxAge = Duration(minutes: 15);

  /// Aynı açıklık için yeniden uyarmadan önce beklenen süre.
  static const openingsRepeatAfter = Duration(minutes: 30);

  MonitorPipeline? _pipeline;
  bool _charging = false;

  /// Son özette şarj sürüyor muydu (uygulama arka plana inerken canlı takip için).
  bool get charging => _charging;

  MonitorPipeline get _p => _pipeline ??= MonitorPipeline(
    prefs: _prefs,
    notifier: _notifier(),
    clock: _clock,
  );

  /// [samples]: özetin örneği dahil güncel depo içeriği.
  Future<PipelineResult?> onSummary(
    VehicleSummary summary,
    List<ChargeSample> samples,
  ) async {
    final np = NotificationPrefs.read(_prefs);
    if (!np.enabled) return null;
    final st = await MonitorStateStore(_prefs).load();
    final now = _clock();
    final lastOta = st.otaCheckedAtMs;
    int? ota;
    if (np.isOn(VehicleEventType.otaAvailable) &&
        (lastOta == null ||
            now.difference(DateTime.fromMillisecondsSinceEpoch(lastOta)) >=
                otaEvery)) {
      try {
        ota = await _otaCount();
      } on Exception {
        ota = null; // OTA opsiyonel
      }
    }
    final r = await _p.process(
      summary: summary,
      samples: samples,
      otaCount: ota,
    );
    _charging = r.snapshot?.isCharging ?? false;
    return r;
  }

  /// Uygulama arka plana inerken şarj sürüyorsa canlı takibi başlatır
  /// (Android; ön plandan hemen sonra başlatma en güvenilir yoldur) ve son
  /// okumada açık cam/kapı varsa uyarır.
  ///
  /// [openings] Bluetooth'tan okunan son özettir; uygulama kapalıyken araç
  /// okunmaz. [linked]: arka plana inerken bağlantı açık mıydı.
  Future<void> onAppBackgrounded({
    CarOpenings? openings,
    bool linked = false,
  }) async {
    final np = NotificationPrefs.read(_prefs);
    if (!np.enabled) return;
    if (np.liveCharge && _charging) {
      await _live.ensureRunning();
    }
    if (openings != null) await _warnLeftOpen(np, openings, linked);
  }

  Future<void> _warnLeftOpen(
    NotificationPrefs np,
    CarOpenings openings,
    bool linked,
  ) async {
    const type = VehicleEventType.leftOpen;
    if (!openings.anyOpen) {
      // Kapatılmış: eski uyarı kalmasın, sonraki açıklık yeniden bildirilsin.
      if (_prefs.containsKey(NotifyKeys.leftOpen)) {
        await _prefs.remove(NotifyKeys.leftOpen);
        await _cancel(1000 + type.index);
      }
      return;
    }
    if (!np.isOn(type)) return;
    final now = _clock();
    if (!linked && now.difference(openings.at) > openingsMaxAge) return;

    final what = [
      for (final w in openings.windows) w.label,
      ...openings.doors,
    ].join(',');
    final last = _prefs.getString(NotifyKeys.leftOpen)?.split('|');
    if (last != null && last.length == 2 && last[1] == what) {
      final at = int.tryParse(last[0]);
      if (at != null &&
          now.difference(DateTime.fromMillisecondsSinceEpoch(at)) <
              openingsRepeatAfter) {
        return;
      }
    }
    // Önce kaydedilir: paused ve detached art arda gelse de tek bildirim.
    await _prefs.setString(
      NotifyKeys.leftOpen,
      '${now.millisecondsSinceEpoch}|$what',
    );
    try {
      await _notifier().show(
        openingsContent(openings, silent: np.quiet.silentFor(type, now)),
      );
    } on Exception {
      // Bildirim gösterilemedi (izin yok vb.).
    }
  }

  Future<void> _cancel(int id) async {
    try {
      await _notifier().cancel(id);
    } on Exception {
      // En iyi çaba.
    }
  }

  Future<void> onLogout() async {
    await MonitorStateStore(_prefs).clear();
    await _prefs.remove(NotifyKeys.vehicleKey);
    await _prefs.remove(NotifyKeys.leftOpen);
    await _live.stop();
    await _cancel(kLiveNotificationId);
    await _cancel(1000 + VehicleEventType.leftOpen.index);
    _charging = false;
  }
}
