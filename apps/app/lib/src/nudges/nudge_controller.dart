import 'package:flutter/foundation.dart';
import 'package:sasa_core/sasa_core.dart';

import '../data_controller.dart';
import '../today_controller.dart';

/// Today's nudges and what the user does with them: snooze to the next free
/// block, or dismiss for the period. Decisions are core's; this logs them
/// and reloads the state.
final class NudgeController extends ChangeNotifier {
  NudgeController({
    required this.data,
    required this.today,
    required this.clock,
  });

  final DataController data;
  final TodayController today;
  final Clock clock;

  bool _busy = false;
  String? _error;

  bool get busy => _busy;

  /// The last action that could not be saved.
  String? get error => _error;

  /// Nudges to show on Today: due, or snoozed until later today.
  List<NudgeCheck> get open {
    final config = data.config;
    if (config == null) return const [];
    return [
      for (final c in checkNudges(
        config,
        state: data.snapshot?.state ?? AppState.empty,
        now: clock.now(),
        zone: today.zone,
      ))
        if (c.status == NudgeStatus.due || c.status == NudgeStatus.snoozed) c,
    ];
  }

  /// The paper nudges that take from the reading queue name.
  PaperRecord? get paperToRead =>
      nextPaper(data.snapshot?.state ?? AppState.empty);

  /// Where a snooze now would end: the next free block today, or an hour
  /// later when free until the end of the day (see [snoozeTarget]). Null
  /// when the calendar did not load or no free time is left.
  DateTime? get snoozeUntil {
    final view = today.today;
    if (view == null || !view.freeKnown) return null;
    return snoozeTarget(view.free, clock.now());
  }

  /// Snoozes [nudge] to [snoozeUntil]; false when there is none.
  Future<bool> snooze(Nudge nudge) async {
    final until = snoozeUntil;
    if (until == null) return false;
    return _log(NudgeSnoozed(nudgeId: nudge.id, until: until));
  }

  /// Dismisses [nudge] for its current day or week.
  Future<bool> dismiss(Nudge nudge) => _log(NudgeDismissed(nudgeId: nudge.id));

  Future<bool> _log(EventPayload p) async {
    final log = data.log;
    if (log == null) {
      _error = 'No synced folder is open.';
      notifyListeners();
      return false;
    }
    _busy = true;
    notifyListeners();
    try {
      await log.append(p);
      _error = null;
      await data.reload();
      return true;
    } on Exception catch (e) {
      _error = 'Not saved: $e';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
