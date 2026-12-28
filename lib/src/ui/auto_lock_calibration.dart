/// "Mesafeyi ayarla": aracın yanında ve uzaktayken sinyal ölçülür, eşikler bu
/// iki ortancadan çıkar. Ölçüm sürerken hiçbir otomatik komut gönderilmez.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/ble.dart';
import '../ble/signal_thresholds.dart';
import '../ble/smart_access_providers.dart';
import '../diag/diag_log.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_dialog.dart';
import '../widgets/note_card.dart';
import 'ui_utils.dart';
import 'vehicle_link.dart';
import 'walk_away.dart';

enum _Step { near, away, done, failed }

class AutoLockCalibrationScreen extends ConsumerStatefulWidget {
  const AutoLockCalibrationScreen({super.key});

  /// Ölçüm başlamadan telefonu cebe koymak için tanınan saniye.
  static const int countdown = 3;
  static const int samples = 10;

  /// Bağlantı koptuysa bu kadar örnek de yeter.
  static const int minSamples = 5;

  /// Ölçümün en uzun süresi (saniye).
  static const int timeout = 15;

  @override
  ConsumerState<AutoLockCalibrationScreen> createState() =>
      _AutoLockCalibrationScreenState();
}

class _AutoLockCalibrationScreenState
    extends ConsumerState<AutoLockCalibrationScreen> {
  _Step _step = _Step.near;
  Timer? _timer;
  WalkAwayRuntime? _runtime;
  final List<int> _values = <int>[];
  int _wait = 0;
  int _elapsed = 0;
  int? _signal;
  int? _nearby;
  int? _away;
  ({int near, int far})? _result;
  String? _problem;
  bool _reading = false;

  bool get _measuring => _timer != null;

  bool get _connected {
    final state = ref.read(smartAccessControllerProvider).state;
    return state == SmartAccessState.ready ||
        state == SmartAccessState.commandInFlight;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final runtime = ref.read(walkAwayRuntimeProvider)..beginCalibration();
      _runtime = runtime;
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    final runtime = _runtime;
    // Ağaç sökülürken sağlayıcılara dokunulmaz.
    if (runtime != null) scheduleMicrotask(runtime.endCalibration);
    super.dispose();
  }

  void _start() {
    setState(() {
      _problem = null;
      _values.clear();
      _signal = null;
      _wait = AutoLockCalibrationScreen.countdown;
      _elapsed = 0;
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  Future<void> _tick() async {
    if (_wait > 0) {
      setState(() => _wait--);
      return;
    }
    _elapsed++;
    if (_connected && !_reading) {
      _reading = true;
      try {
        final rssi = await ref.read(smartAccessControllerProvider).readSignal();
        if (rssi < 0 && _measuring) {
          _values.add(rssi);
          _signal = rssi;
        }
      } catch (_) {
        // Okunamayan örnek atlanır.
      } finally {
        _reading = false;
      }
    }
    if (!mounted || !_measuring) return;
    final lost = !_connected;
    if (_values.length >= AutoLockCalibrationScreen.samples ||
        _elapsed >= AutoLockCalibrationScreen.timeout ||
        (lost && _values.length >= AutoLockCalibrationScreen.minSamples)) {
      _finishStep();
    } else {
      setState(() {});
    }
  }

  void _finishStep() {
    _timer?.cancel();
    _timer = null;
    unawaited(HapticFeedback.heavyImpact());
    setState(() {
      if (_values.length < AutoLockCalibrationScreen.minSamples) {
        _problem =
            'Araçtan yeterli sinyal alınamadı. Biraz daha yakında durup '
            'yeniden deneyin.';
        return;
      }
      final median = SignalWindow.median(_values);
      if (_step == _Step.near) {
        _nearby = median;
        _step = _Step.away;
        return;
      }
      _away = median;
      _result = SignalThresholds.fromMeasurement(_nearby!, median);
      final result = _result;
      DiagLog.instance.add(
        'OTOMATİK',
        'mesafe ölçümü: yanında $_nearby, uzakta $median, '
            '${result == null ? 'fark yetersiz' : 'eşik yakın ${result.near}, uzak ${result.far}'}',
      );
      if (result == null) {
        _step = _Step.failed;
        return;
      }
      ref.read(walkAwayProvider.notifier).setCalibration(result);
      _step = _Step.done;
    });
  }

  void _restart() {
    setState(() {
      _step = _Step.near;
      _problem = null;
      _values.clear();
      _signal = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final link = ref.watch(vehicleLinkProvider);
    final connected = link.connected || _connected;
    final signal = _signal;

    final text = switch (_step) {
      _Step.near =>
        'Aracın yanında durun. Başla\'ya dokunup telefonu her zaman '
            'taşıdığınız yere koyun; yaklaşık 15 saniye bekleyin.',
      _Step.away =>
        'Yaklaşık 10–15 adım uzaklaşın. Orada Başla\'ya dokunun ve telefonu '
            'yine aynı yere koyun.',
      _Step.done =>
        'Ayar kaydedildi. Yanında $_nearby, uzakta $_away ölçüldü; yakın '
            'eşiği ${_result?.near}, uzak eşiği ${_result?.far}.',
      _Step.failed =>
        'İki ölçüm arasındaki fark yetersiz (yanında $_nearby, uzakta '
            '$_away; en az ${SignalThresholds.minDifference} gerekir). Daha '
            'uzağa gidip yeniden deneyin.',
    };

    return ScreenScaffold(
      title: 'Mesafeyi ayarla',
      children: [
        NoteCard(text: text),
        const SizedBox(height: 12),
        if (_step == _Step.near || _step == _Step.away) ...[
          Text(
            _wait > 0 && _measuring
                ? 'Telefonu yerine koyun: $_wait'
                : _measuring
                ? 'Ölçülüyor: ${_values.length}/${AutoLockCalibrationScreen.samples}'
                : connected
                ? 'Hazır'
                : 'Araca bağlı değil',
            textAlign: TextAlign.center,
            style: t.rowTitle,
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            key: const Key('calibration_progress'),
            value: _values.length / AutoLockCalibrationScreen.samples,
            color: t.blue,
            backgroundColor: t.fill,
          ),
          const SizedBox(height: 12),
          Text(
            signal == null ? 'Sinyal: —' : 'Sinyal: −${-signal}',
            textAlign: TextAlign.center,
            style: t.rowTitle,
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            key: const Key('calibration_signal'),
            value: signal == null ? 0 : ((signal + 100) / 60).clamp(0.0, 1.0),
            color: t.green,
            backgroundColor: t.fill,
          ),
          if (_problem != null) ...[
            const SizedBox(height: 12),
            NoteCard(text: _problem!),
          ],
          const SizedBox(height: 16),
          if (!connected && !_measuring)
            GlassDialogButton(
              key: const Key('calibration_connect'),
              primary: true,
              label: link.busy ? 'Bağlanılıyor' : 'Bağlan',
              onPressed: link.busy
                  ? null
                  : () => ref.read(vehicleLinkProvider.notifier).connect(),
            )
          else
            GlassDialogButton(
              key: const Key('calibration_start'),
              primary: true,
              label: 'Başla',
              onPressed: _measuring ? null : _start,
            ),
        ] else
          GlassDialogButton(
            key: const Key('calibration_close'),
            primary: true,
            label: _step == _Step.done ? 'Tamam' : 'Yeniden dene',
            onPressed: _step == _Step.done
                ? () => Navigator.of(context).maybePop()
                : _restart,
          ),
      ],
    );
  }
}
