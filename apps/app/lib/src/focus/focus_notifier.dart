import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

/// Id of the ongoing focus-timer notification.
const int focusNotificationId = 2;

/// Id of the "time's up" alert scheduled at the timer's end.
const int focusEndNotificationId = 3;

/// Payload of the focus notifications: tapping one opens the timer.
const String focusPayload = 'focus';

/// Keeps the user aware of a running focus session outside the app.
abstract interface class FocusNotifier {
  /// Shows (or updates) the ongoing countdown for [run] and schedules an
  /// alert at its end.
  Future<void> show(FocusRun run);

  /// Removes the countdown and the end alert.
  Future<void> cancel();
}

/// No notification: on Linux the app window shows the timer.
final class NoFocusNotifier implements FocusNotifier {
  const NoFocusNotifier();

  @override
  Future<void> show(FocusRun run) async {}

  @override
  Future<void> cancel() async {}
}

/// Android: an ongoing notification with a system countdown (it keeps
/// ticking without the app), and a scheduled alert when time is up. The
/// plugin is initialised once by the brief notifier, which routes taps on
/// [focusPayload] to the timer.
final class LocalFocusNotifier implements FocusNotifier {
  LocalFocusNotifier([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<void> show(FocusRun run) async {
    final end = run.timer.end;
    await _plugin.show(
      id: focusNotificationId,
      title: run.title,
      body: 'Focus until ${_clock(end)}',
      payload: focusPayload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'focus',
          'Focus timer',
          channelDescription: 'The running focus session',
          icon: 'ic_notification',
          importance: Importance.low,
          priority: Priority.low,
          category: AndroidNotificationCategory.stopwatch,
          ongoing: true,
          autoCancel: false,
          onlyAlertOnce: true,
          showWhen: true,
          when: end.millisecondsSinceEpoch,
          usesChronometer: true,
          chronometerCountDown: true,
        ),
      ),
    );
    final exact = await _android?.canScheduleExactNotifications() ?? false;
    await _plugin.zonedSchedule(
      id: focusEndNotificationId,
      scheduledDate: tz.TZDateTime.from(end, tz.UTC),
      title: "Time's up: ${run.title}",
      body: 'Done, extend 15 min or abandon?',
      payload: focusPayload,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'focus-end',
          'Focus timer end',
          channelDescription: 'When a focus session is over',
          icon: 'ic_notification',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.alarm,
        ),
      ),
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  @override
  Future<void> cancel() async {
    await _plugin.cancel(id: focusNotificationId);
    await _plugin.cancel(id: focusEndNotificationId);
  }

  static String _clock(DateTime instant) {
    final l = instant.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.hour)}:${two(l.minute)}';
  }
}
