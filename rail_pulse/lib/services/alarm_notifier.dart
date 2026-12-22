import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import 'alarm_service.dart';

/// Rings alarms through the phone's own alarm and notification system.
abstract class AlarmNotifier {
  /// Android and iOS; null elsewhere.
  static AlarmNotifier? forPlatform() =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)
          ? _PhoneNotifier()
          : null;

  /// Whether alarms may be shown; asks the user the first time.
  Future<bool> requestPermission();

  /// Schedules or moves [alarm]. False when it may ring a few minutes late.
  Future<bool> schedule(StationAlarm alarm, DateTime at);

  Future<void> cancel(int id);
}

class _PhoneNotifier implements AlarmNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _ready;

  Future<void> _init() => _ready ??= _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_train'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<bool> requestPermission() async {
    await _init();
    final android = _android;
    if (android != null) {
      if (!(await android.requestNotificationsPermission() ?? true)) return false;
      // Android 12+ asks separately for alarms that ring at the exact minute.
      if (!(await android.canScheduleExactNotifications() ?? true)) {
        await android.requestExactAlarmsPermission();
      }
      return true;
    }
    return await _plugin
            .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, sound: true) ??
        false;
  }

  @override
  Future<bool> schedule(StationAlarm alarm, DateTime at) async {
    await _init();
    final exact = await _android?.canScheduleExactNotifications() ?? true;
    await _plugin.zonedSchedule(
      id: alarm.id,
      title: alarm.title,
      body: alarm.body,
      scheduledDate: tz.TZDateTime.from(at, tz.UTC),
      androidScheduleMode: exact ? AndroidScheduleMode.alarmClock : AndroidScheduleMode.inexactAllowWhileIdle,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'station_alarm',
          'Station alarms',
          channelDescription: 'Rings before your train reaches your station',
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.alarm,
          visibility: NotificationVisibility.public,
          // The phone's alarm tone at alarm volume, repeated until dismissed.
          sound: const UriAndroidNotificationSound('content://settings/system/alarm_alert'),
          audioAttributesUsage: AudioAttributesUsage.alarm,
          additionalFlags: Int32List.fromList(const [4]), // FLAG_INSISTENT
          vibrationPattern: Int64List.fromList(const [0, 800, 400, 800, 400, 800]),
        ),
        iOS: const DarwinNotificationDetails(presentSound: true),
      ),
    );
    return exact;
  }

  @override
  Future<void> cancel(int id) async {
    await _init();
    await _plugin.cancel(id: id);
  }
}
