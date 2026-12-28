/// Alarm ve bildirim uyarlamaları.
///
/// Android: her iş için sabit kimlikli kesin alarm. iOS: arka planda komut
/// gönderilemez; hatırlatma kurulur, oturum yalnızca uygulama açıkken yürür.
library;

import 'dart:async';

import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../notifications/climate_reminders.dart';
import '../notifications/notification_content.dart';
import '../notifications/notifier.dart';
import 'climate_engine.dart';
import 'climate_model.dart';
import 'climate_runner.dart';

/// Sabit alarm kimlikleri.
const int kClimateSessionAlarm = 7100;
const int kClimatePlanAlarm = 7200;

/// Kurulacak alarmlar: kimlik → zaman.
Map<int, DateTime> alarmTimes(ClimateData data) => {
  if (data.session case final s?) kClimateSessionAlarm: s.nextAt,
  for (final p in data.armed) kClimatePlanAlarm + p.slot: p.nextAt!,
};

/// Sürdürülen oturum varsa kalıcı bildirim.
NotificationContent? ongoingFor(ClimateData data) {
  final s = data.session;
  if (s == null || !s.duration.extended) return null;
  return climateOngoing(
    '${sessionUntilText(s)} · ${s.target.round()}°',
    opening: s.phase == ClimatePhase.start,
  );
}

class AndroidClimatePlatform implements ClimatePlatform {
  AndroidClimatePlatform({
    required this.notifier,
    required this.callback,
    this.clock = DateTime.now,
  });

  final AppNotifier notifier;

  /// Alarm çalınca ayrı izolatta çalışan üst düzey işlev.
  final Function callback;
  final DateTime Function() clock;

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      FlutterLocalNotificationsPlugin()
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();

  @override
  Future<bool> canSchedule() async {
    try {
      return await _android?.canScheduleExactNotifications() ?? true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> requestScheduling() async {
    await _android?.requestExactAlarmsPermission();
  }

  @override
  Future<void> sync(ClimateData data) async {
    final wanted = alarmTimes(data);
    final soonest = clock().add(const Duration(seconds: 2));
    for (final id in [
      kClimateSessionAlarm,
      for (var i = 0; i < kMaxClimatePlans; i++) kClimatePlanAlarm + i,
    ]) {
      final at = wanted[id];
      if (at == null) {
        await AndroidAlarmManager.cancel(id);
      } else {
        await AndroidAlarmManager.oneShotAt(
          at.isAfter(soonest) ? at : soonest,
          id,
          callback,
          alarmClock: true,
          wakeup: true,
          exact: true,
          rescheduleOnReboot: true,
        );
      }
    }
    final ongoing = ongoingFor(data);
    await notifier.initialize();
    if (ongoing == null) {
      await notifier.cancel(kClimateOngoingId);
    } else {
      await notifier.show(ongoing);
    }
  }
}

/// iOS hatırlatmaları: zamanları ve metinleri.
List<(DateTime, NotificationContent)> remindersFor(
  ClimateData data,
  DateTime now,
) {
  final out = <(DateTime, NotificationContent)>[];
  final s = data.session;
  if (s != null && s.duration.extended) {
    final check = s.lastSentAt.add(ClimateLimits.firstCheck);
    final at = check.isAfter(now) ? check : s.nextAt;
    if (at.isAfter(now) && at.isBefore(s.deadline)) {
      out.add((at, climateResumeReminder()));
    }
  }
  for (final p in data.armed) {
    var at = p.nextAt!;
    for (var i = 0; i < (p.once ? 1 : 7); i++) {
      if (at.isAfter(now)) out.add((at, climatePlanReminder()));
      at = p.nextAfter(at);
    }
  }
  out.sort((a, b) => a.$1.compareTo(b.$1));
  return out.take(kMaxClimateReminders).toList();
}

class ForegroundClimatePlatform implements ClimatePlatform {
  ForegroundClimatePlatform({
    required this.reminders,
    required this.onDue,
    this.clock = DateTime.now,
  });

  final ClimateReminders reminders;
  final Future<void> Function() onDue;
  final DateTime Function() clock;
  Timer? _timer;
  DateTime? _since;

  /// Uygulama ne zamandır önde; arkadayken çok ileri bir zaman.
  DateTime get foregroundSince => _since ?? DateTime(9999);

  void foreground(bool active) {
    if (!active) {
      _since = null;
    } else {
      _since ??= clock();
    }
  }

  @override
  Future<bool> canSchedule() async => true;

  @override
  Future<void> requestScheduling() async {}

  @override
  Future<void> sync(ClimateData data) async {
    _timer?.cancel();
    final times = alarmTimes(data).values.toList()..sort();
    if (times.isNotEmpty) {
      final wait = times.first.difference(clock());
      _timer = Timer(
        wait > const Duration(seconds: 10) ? wait : const Duration(seconds: 10),
        // Arkadayken yürütülmez: hatırlatma gösterilir, oturum durur.
        () {
          if (_since != null) unawaited(onDue());
        },
      );
    }
    await reminders.replace(remindersFor(data, clock()));
  }

  void dispose() => _timer?.cancel();
}
