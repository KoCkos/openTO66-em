/// İleri tarihli klima hatırlatmaları (iOS). Yalnızca bildirim gösterir.
library;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import 'notification_content.dart';

const int _firstId = 7300;

/// iOS en çok 64 bekleyen bildirim tutar.
const int kMaxClimateReminders = 30;

class ClimateReminders {
  ClimateReminders([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  /// Öncekilerin hepsini siler, verilenleri kurar.
  Future<void> replace(List<(DateTime, NotificationContent)> list) async {
    for (var i = 0; i < kMaxClimateReminders; i++) {
      await _plugin.cancel(id: _firstId + i);
    }
    for (var i = 0; i < list.length && i < kMaxClimateReminders; i++) {
      final (at, c) = list[i];
      await _plugin.zonedSchedule(
        id: _firstId + i,
        title: c.title,
        body: c.body,
        // Mutlak an verilir; saat dilimi veritabanı gerekmez.
        scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
        notificationDetails: const NotificationDetails(
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: c.payload,
      );
    }
  }
}
