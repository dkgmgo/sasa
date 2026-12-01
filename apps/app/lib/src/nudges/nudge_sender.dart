import 'package:flutter/foundation.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

import 'nudge_notifier.dart';

/// The tick's nudge step: posts each nudge due to fire (core decides which)
/// and logs it as fired. A nudge whose notification failed is not logged,
/// so the next tick tries again. Returns the ids sent.
Future<List<String>> sendDueNudges({
  required AppConfig config,
  required AppState state,
  required EventLog log,
  required NudgeNotifier notifier,
  required Clock clock,
  required tz.Location zone,
}) async {
  final sent = <String>[];
  final due = nudgesToFire(config, state: state, now: clock.now(), zone: zone);
  final paper = nextPaper(state);
  for (final c in due) {
    final (title, body) = nudgeNotification(c, paper: paper);
    try {
      await notifier.show(nudgeId: c.nudge.id, title: title, body: body);
    } on Exception catch (e) {
      debugPrint('Nudge not shown: ${e.runtimeType}');
      continue;
    }
    await log.append(NudgeFired(nudgeId: c.nudge.id));
    sent.add(c.nudge.id);
  }
  return sent;
}
