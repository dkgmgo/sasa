import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../brief/brief_notifier.dart';

/// Shows a nudge's notification. Tapping it opens Today.
abstract interface class NudgeNotifier {
  /// Shows [title] / [body] for the nudge [nudgeId], replacing an earlier
  /// notification of the same nudge.
  Future<void> show({
    required String nudgeId,
    required String title,
    required String body,
  });
}

/// Notification ids of nudges start here (the brief and the focus timer use
/// small ids).
const int nudgeNotificationBase = 1000;

/// A stable notification id for the nudge [nudgeId] (FNV-1a of its id), so
/// a nudge's second notification replaces its first.
int nudgeNotificationId(String nudgeId) {
  var h = 0x811c9dc5;
  for (final unit in nudgeId.codeUnits) {
    h = ((h ^ unit) * 0x01000193) & 0xffffffff;
  }
  return nudgeNotificationBase + h % 1000000;
}

/// Android: a plain notification on the "Nudges" channel. The plugin is
/// initialised by the brief notifier, which routes taps on [briefPayload]
/// to Today.
final class LocalNudgeNotifier implements NudgeNotifier {
  LocalNudgeNotifier([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  @override
  Future<void> show({
    required String nudgeId,
    required String title,
    required String body,
  }) => _plugin.show(
    id: nudgeNotificationId(nudgeId),
    title: title,
    body: body,
    payload: briefPayload,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        'nudges',
        'Nudges',
        channelDescription: 'Recurring reminders, once per window',
        icon: 'ic_notification',
        category: AndroidNotificationCategory.reminder,
        styleInformation: BigTextStyleInformation(body),
      ),
    ),
  );
}
