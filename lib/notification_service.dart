import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter_timezone/flutter_timezone.dart';

class NotificationService {
  static final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  static Future<void> init() async {
    if (_initialized || kIsWeb) return;
    tz.initializeTimeZones();
    final timeZoneInfo = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(timeZoneInfo.identifier));

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidSettings);
    await _notifications.initialize(settings: initSettings);

    final androidImpl = _notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidImpl?.requestNotificationsPermission();
    await androidImpl?.requestExactAlarmsPermission();
    _initialized = true;
  }

  static tz.TZDateTime _nextInstanceOfTime(int hour, int minute) {
    final now = tz.TZDateTime.now(tz.local);
    var scheduled = tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    if (scheduled.isBefore(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }
    return scheduled;
  }

  static Future<void> _scheduleDaily({
    required int id,
    required String title,
    required String body,
    required int hour,
    required int minute,
  }) async {
    await _notifications.zonedSchedule(
      id: id,
      title: title,
      body: body,
      scheduledDate: _nextInstanceOfTime(hour, minute),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'ai_meal_reminders',
          'AI Meal Recommendations',
          channelDescription: 'Daily AI meal reminders tailored to your health conditions',
          importance: Importance.max,
          priority: Priority.high,
          styleInformation: BigTextStyleInformation(body),
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

  static Future<void> scheduleAiMealReminders({
    required bool enabled,
    required String breakfast,
    required String lunch,
    required String snack,
    required String dinner, int bHour = 8, int bMin = 30, int lHour = 13, int lMin = 0, int sHour = 17, int sMin = 0, int dHour = 20, int dMin = 30,
  }) async {
    if (kIsWeb) return; await init();
    if (!enabled) {
      await cancelAll();
      return;
    }
    await _scheduleDaily(id: 101, title: 'Breakfast Recommendation', body: breakfast, hour: bHour, minute: bMin);
    await _scheduleDaily(id: 102, title: 'Lunch Recommendation', body: lunch, hour: lHour, minute: lMin);
    await _scheduleDaily(id: 103, title: 'Healthy Snack Recommendation', body: snack, hour: sHour, minute: sMin);
    await _scheduleDaily(id: 104, title: 'Dinner Recommendation', body: dinner, hour: dHour, minute: dMin);
  }

  static Future<void> cancelAll() async {
    if (kIsWeb) return; await init();
    await _notifications.cancelAll();
  }
}


