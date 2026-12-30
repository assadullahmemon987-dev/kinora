import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import '../platform.dart';
import 'api.dart';
import 'i18n.dart';
import 'school.dart';

/// Reminders on Android phones before each class. They are set on the phone itself, so they
/// also come when Kinora is closed or there is no internet. The timetable is read again
/// each time the app opens. Windows and the website offer "Add to calendar" instead.
class Reminders {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static const choices = [0, 10, 30, 60];

  static bool get supported => isAndroidApp;

  /// Minutes before the class; 0 means no reminders.
  static Future<int> minutesBefore() async => (await SharedPreferences.getInstance()).getInt('reminderMinutes') ?? 10;

  static Future<void> setMinutesBefore(int m) async {
    await (await SharedPreferences.getInstance()).setInt('reminderMinutes', m);
    if (m > 0) await _android?.requestNotificationsPermission();
    await sync();
  }

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  static Future<void> _init() async {
    if (_ready) return;
    await _plugin.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings('ic_notification')));
    _ready = true;
  }

  static Future<bool> askPermission() async {
    if (!supported) return false;
    await _init();
    return await _android?.requestNotificationsPermission() ?? false;
  }

  /// Every class this device knows: the teacher's own, and the one the student logs in to.
  static Future<List<ClassAccess>> _classes() async {
    final student = await StudentLogin.load();
    return [
      for (final c in await SavedClass.load()) ClassAccess.teacher(c),
      if (student != null) ClassAccess.student(student),
    ];
  }

  static Future<void>? _running;

  /// Reads all timetables and sets the reminders again. Keeps the old ones when offline.
  static Future<void> sync() async {
    if (!supported) return;
    await _running;
    _running = _sync().catchError((_) {});
    await _running;
  }

  static Future<void> _sync() async {
    await _init();
    final before = await minutesBefore();
    final all = <({String title, List<ClassTime> items})>[];
    if (before > 0) {
      for (final a in await _classes()) {
        try {
          all.add(await KinoraApi.schedule(a));
        } on KinoraException {
          return;
        }
      }
    }
    await _plugin.cancelAllPendingNotifications();
    if (before == 0) return;
    final mode = await _android?.canScheduleExactNotifications() ?? false
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
    final now = DateTime.now().toUtc();
    var id = 1;
    for (final c in all) {
      for (final item in c.items) {
        // Look a little ahead, so a class whose reminder time has just passed is set for next week.
        for (final start in item.nextStarts(now.add(Duration(minutes: before)), notStarted: true)) {
          await _plugin.zonedSchedule(
            id: id++,
            title: c.title,
            body: tr('Your class starts at {0}.', [formatTime(start.toLocal())]),
            scheduledDate: tz.TZDateTime.from(start.subtract(Duration(minutes: before)), tz.UTC),
            notificationDetails: NotificationDetails(
              android: AndroidNotificationDetails('class_reminders', tr('Class reminders'),
                  importance: Importance.high, priority: Priority.high, category: AndroidNotificationCategory.reminder),
            ),
            androidScheduleMode: mode,
            matchDateTimeComponents: item.date == null ? DateTimeComponents.dayOfWeekAndTime : null,
          );
        }
      }
    }
  }
}
