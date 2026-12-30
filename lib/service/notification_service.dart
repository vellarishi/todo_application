
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  static final FlutterLocalNotificationsPlugin notifications =
      FlutterLocalNotificationsPlugin();

  static Future<void> initialize() async {
    try {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));

      const androidSettings =
          AndroidInitializationSettings('@mipmap/ic_launcher');

      const settings = InitializationSettings(
        android: androidSettings,
      );

      await notifications.initialize(settings: settings);
      debugPrint('NOTIFICATION SERVICE INITIALIZED');
    } catch (e) {
      debugPrint('NOTIFICATION INITIALIZATION ERROR: $e');
    }
  }

  static Future<bool> requestPermission() async {
    try {
      final androidPlugin = notifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();

      if (androidPlugin == null) return false;

      final notificationGranted =
          await androidPlugin.requestNotificationsPermission() ?? false;

      debugPrint('NOTIFICATION PERMISSION: $notificationGranted');

      final exactAlarmGranted =
          await androidPlugin.requestExactAlarmsPermission() ?? false;

      debugPrint('EXACT ALARM PERMISSION: $exactAlarmGranted');

      return notificationGranted && exactAlarmGranted;
    } catch (e) {
      debugPrint('PERMISSION ERROR: $e');
      return false;
    }
  }

  static Future<void> showTestNotification() async {
    try {
      const androidDetails = AndroidNotificationDetails(
        'todo_test_channel',
        'Todo Test Notifications',
        channelDescription: 'Test notification channel',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
      );

      const details = NotificationDetails(android: androidDetails);

      await notifications.show(
        id: 999,
        title: 'Todo Application Test',
        body: 'Your notification is working!',
        notificationDetails: details,
      );

      debugPrint('TEST NOTIFICATION SENT');
    } catch (e) {
      debugPrint('TEST NOTIFICATION ERROR: $e');
    }
  }

  static Future<void> scheduleReminder({
    required int id,
    required String title,
    required String body,
    required DateTime reminderTime,
  }) async {
    try {
      final now = tz.TZDateTime.now(tz.local);
      final scheduledTime =
          tz.TZDateTime.from(reminderTime, tz.local);

      debugPrint('CURRENT TIME: $now');
      debugPrint('REMINDER TIME: $scheduledTime');

      if (!scheduledTime.isAfter(now)) {
        debugPrint('REMINDER TIME IS IN THE PAST');
        return;
      }

      const androidDetails = AndroidNotificationDetails(
        'todo_reminder_channel',
        'Todo Reminders',
        channelDescription: 'Notifications for Todo task reminders',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
      );

      const details = NotificationDetails(android: androidDetails);

      await notifications.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: scheduledTime,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );

      debugPrint('EXACT REMINDER SCHEDULED SUCCESSFULLY');
    } catch (e) {
      debugPrint('NOTIFICATION ERROR: $e');
    }
  }

  static Future<void> cancelReminder(int id) async {
    try {
      await notifications.cancel(id: id);
      debugPrint('REMINDER CANCELLED: $id');
    } catch (e) {
      debugPrint('CANCEL REMINDER ERROR: $e');
    }
  }
}
