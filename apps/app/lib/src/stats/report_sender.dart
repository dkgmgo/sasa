import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

/// Payload prefix of the weekly report notification: `stats:2026-W45`
/// opens the Stats screen on that week.
const String statsPayloadPrefix = 'stats:';

/// The week named by a notification [payload], or null when it is not a
/// report notification.
IsoWeek? weekOfStatsPayload(String? payload) {
  if (payload == null || !payload.startsWith(statsPayloadPrefix)) return null;
  try {
    return IsoWeek.parse(payload.substring(statsPayloadPrefix.length));
  } on FormatException {
    return null;
  }
}

/// Id of the weekly report notification (the brief uses 1, the focus
/// timer 2 and 3, nudges 1000 and up).
const int reportNotificationId = 4;

/// Shows the "your week" notification.
abstract interface class ReportNotifier {
  Future<void> show({
    required IsoWeek week,
    required String title,
    required String body,
  });
}

/// Android: a notification on the "Weekly report" channel; tapping it
/// opens the Stats screen on [week]. The plugin is initialised by the
/// brief notifier, which routes the tap.
final class LocalReportNotifier implements ReportNotifier {
  LocalReportNotifier([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  @override
  Future<void> show({
    required IsoWeek week,
    required String title,
    required String body,
  }) => _plugin.show(
    id: reportNotificationId,
    title: title,
    body: body,
    payload: '$statsPayloadPrefix$week',
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'report',
        'Weekly report',
        channelDescription: 'Where your time went, on Sunday evening',
        icon: 'ic_notification',
        category: AndroidNotificationCategory.recommendation,
        styleInformation: BigTextStyleInformation(body),
      ),
    ),
  );
}

/// The tick's report step: when the weekly report is due on this device
/// (core decides), saves it to `reports/` unless another device already
/// did, notifies, and logs it as generated. A failed notification is not
/// logged, so the next tick tries again. Returns the week reported.
///
/// [source] null (or failing) leaves planned time unknown.
Future<IsoWeek?> sendWeeklyReport({
  required AppConfig config,
  required AppState state,
  required SasaFolder folder,
  required EventLog log,
  required CalendarSource? source,
  required ReportNotifier notifier,
  required Clock clock,
  required tz.Location zone,
}) async {
  final week = weeklyReportDue(
    state: state,
    deviceId: log.deviceId,
    now: clock.now(),
    zone: zone,
  );
  if (week == null) return null;
  final (start, end) = week.bounds(zone);
  List<CalEvent>? events;
  if (source != null) {
    try {
      events = await source
          .events(start, end)
          .timeout(const Duration(seconds: 30));
    } on Exception catch (e) {
      debugPrint('Report without the calendar: ${e.runtimeType}');
    }
  }
  var tasks = const <TaskItem>[];
  if (source != null &&
      weekNeedsTasks(config: config, state: state, week: week, zone: zone)) {
    try {
      tasks = await source.tasks().timeout(const Duration(seconds: 30));
    } on Exception catch (e) {
      debugPrint('Report without the tasks: ${e.runtimeType}');
    }
  }
  final stats = computeWeeklyStats(
    config: config,
    state: state,
    events: events,
    tasks: tasks,
    week: week,
    now: clock.now(),
    zone: zone,
  );
  await folder.saveReport(
    week,
    renderWeeklyReport(stats, zone: zone),
    overwrite: false,
  );
  final (title, body) = weeklyReportNotification(stats);
  try {
    await notifier.show(week: week, title: title, body: body);
  } on Exception catch (e) {
    debugPrint('Report not shown: ${e.runtimeType}');
    return null;
  }
  await log.append(ReportGenerated(week: '$week'));
  return week;
}
