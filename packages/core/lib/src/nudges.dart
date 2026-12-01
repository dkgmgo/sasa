/// Recurring nudges ("Read a paper"): whether one is satisfied, due, fired
/// or snoozed, judged from the event log.
///
/// A nudge is judged over its period (the local day or ISO week): it is
/// satisfied by at least `minMinutes` of focus time in its category in that
/// period. On a scheduled day, from its window start, an unsatisfied nudge
/// is due: offered by the suggester and notified once by the tick. It can be
/// dismissed for the period or snoozed to the next free block, which brings
/// exactly one more notification.
library;

import 'package:timezone/timezone.dart' as tz;

import 'config/app_config.dart';
import 'display.dart';
import 'log/app_state.dart';
import 'models/free_block.dart';
import 'models/local_time.dart';
import 'models/nudge.dart';
import 'reading/reading_queue.dart';
import 'time_zones.dart';

/// How long after the end of the snooze a missed reminder may still be
/// sent (the device was asleep): later, it would only nag.
const Duration nudgeSnoozeLateLimit = Duration(hours: 2);

/// Where a nudge stands at one instant.
enum NudgeStatus {
  /// Not scheduled on this weekday.
  offToday,

  /// Enough time in its category this period.
  satisfied,

  /// Scheduled today, window not started yet.
  upcoming,

  /// Dismissed for the current period.
  dismissed,

  /// Snoozed until later today.
  snoozed,

  /// Window started, not satisfied: suggested, and notified once.
  due,
}

/// A nudge judged at [now]: its status and the numbers behind it.
final class NudgeCheck {
  const NudgeCheck({
    required this.nudge,
    required this.status,
    required this.now,
    required this.doneMin,
    required this.periodStart,
    required this.periodEnd,
    required this.windowStart,
    required this.windowEnd,
    this.lastFired,
    this.snoozedUntil,
  });

  final Nudge nudge;
  final NudgeStatus status;
  final DateTime now;

  /// Focus minutes in the nudge's category so far this period.
  final int doneMin;

  /// The day or week the nudge is judged over, as UTC instants
  /// (`[periodStart, periodEnd)`).
  final DateTime periodStart;
  final DateTime periodEnd;

  /// Today's window, as UTC instants.
  final DateTime windowStart;
  final DateTime windowEnd;

  /// When its notification was last posted, on any device.
  final DateTime? lastFired;

  /// Set while [status] is [NudgeStatus.snoozed] or after a snooze ended.
  final DateTime? snoozedUntil;

  /// Minutes still needed to satisfy it.
  int get leftMin {
    final left = nudge.minMinutes - doneMin;
    return left < 0 ? 0 : left;
  }

  bool get satisfied => doneMin >= nudge.minMinutes;
  bool get isDue => status == NudgeStatus.due;

  @override
  String toString() => 'NudgeCheck(${nudge.id}, ${status.name}, $doneMin min)';
}

DateTime _localMidnight(tz.TZDateTime l, tz.Location zone, int dayOffset) =>
    utcInstant(tz.TZDateTime(zone, l.year, l.month, l.day + dayOffset));

DateTime _localAt(tz.TZDateTime l, tz.Location zone, LocalTime t) =>
    utcInstant(tz.TZDateTime(zone, l.year, l.month, l.day, t.hour, t.minute));

/// Minutes of ended focus sessions (completed or abandoned: both are time
/// spent) in [categoryId] that fall inside `[from, to)`.
int categoryMinutes(
  AppState state,
  String categoryId,
  DateTime from,
  DateTime to,
) {
  var total = Duration.zero;
  for (final s in state.sessions) {
    if (s.categoryId != categoryId) continue;
    final start = s.start.isAfter(from) ? s.start : from;
    final end = s.end.isBefore(to) ? s.end : to;
    if (end.isAfter(start)) total += end.difference(start);
  }
  return total.inMinutes;
}

/// Judges [nudge] at [now] in [zone] from the folded log [state].
///
/// Day and week boundaries are local midnights, so a 23- or 25-hour day
/// (daylight-saving change) is judged as one day.
NudgeCheck checkNudge(
  Nudge nudge, {
  required AppState state,
  required DateTime now,
  required tz.Location zone,
}) {
  final at = utcInstant(now);
  final l = tz.TZDateTime.from(at, zone);
  final (periodStart, periodEnd) = switch (nudge.schedule.period) {
    SchedulePeriod.day => (
      _localMidnight(l, zone, 0),
      _localMidnight(l, zone, 1),
    ),
    SchedulePeriod.week => (
      _localMidnight(l, zone, 1 - l.weekday),
      _localMidnight(l, zone, 8 - l.weekday),
    ),
  };
  final windowStart = _localAt(l, zone, nudge.window.start);
  final windowEnd = nudge.window.end.hour == 24
      ? _localMidnight(l, zone, 1)
      : _localAt(l, zone, nudge.window.end);
  final done = categoryMinutes(state, nudge.categoryId, periodStart, at);
  final s = state.nudges[nudge.id];

  final NudgeStatus status;
  if (!nudge.schedule.weekdays.contains(l.weekday)) {
    status = NudgeStatus.offToday;
  } else if (done >= nudge.minMinutes) {
    status = NudgeStatus.satisfied;
  } else if (at.isBefore(windowStart)) {
    status = NudgeStatus.upcoming;
  } else if (s?.lastDismissed case final d? when !d.isBefore(periodStart)) {
    status = NudgeStatus.dismissed;
  } else if (s?.snoozedUntil case final u? when u.isAfter(at)) {
    status = NudgeStatus.snoozed;
  } else {
    status = NudgeStatus.due;
  }
  return NudgeCheck(
    nudge: nudge,
    status: status,
    now: at,
    doneMin: done,
    periodStart: periodStart,
    periodEnd: periodEnd,
    windowStart: windowStart,
    windowEnd: windowEnd,
    lastFired: s?.lastFired,
    snoozedUntil: s?.snoozedUntil,
  );
}

/// Every configured nudge whose category exists, judged at [now].
List<NudgeCheck> checkNudges(
  AppConfig config, {
  required AppState state,
  required DateTime now,
  required tz.Location zone,
}) => [
  for (final n in config.nudges)
    if (config.categoryById(n.categoryId) != null)
      checkNudge(n, state: state, now: now, zone: zone),
];

/// Whether [nudge] has enough time in its category this period.
bool isNudgeSatisfied(
  Nudge nudge, {
  required AppState state,
  required DateTime now,
  required tz.Location zone,
}) => checkNudge(nudge, state: state, now: now, zone: zone).satisfied;

/// Whether the tick should post [c]'s notification now.
///
/// Only a due nudge fires, and only once for each reason:
/// - its window: while inside today's window, if it has not fired since the
///   window started (a window missed entirely, e.g. phone off, stays
///   silent: the nudge is still suggested and in the brief);
/// - the end of a snooze: within [nudgeSnoozeLateLimit] after it, if it has
///   not fired since.
bool shouldFire(NudgeCheck c) {
  if (!c.isDue) return false;
  final fired = c.lastFired;
  final inWindow = c.now.isBefore(c.windowEnd);
  if (inWindow && (fired == null || fired.isBefore(c.windowStart))) {
    return true;
  }
  final until = c.snoozedUntil;
  return until != null &&
      until.isAfter(c.windowStart) &&
      !until.isAfter(c.now) &&
      c.now.isBefore(until.add(nudgeSnoozeLateLimit)) &&
      (fired == null || fired.isBefore(until));
}

/// The nudges whose notification the tick should post now; the tick logs a
/// `nudge.fired` for each one it shows.
List<NudgeCheck> nudgesToFire(
  AppConfig config, {
  required AppState state,
  required DateTime now,
  required tz.Location zone,
}) => [
  for (final c in checkNudges(config, state: state, now: now, zone: zone))
    if (shouldFire(c)) c,
];

/// When there is no later free block today, a snooze lasts this long.
const Duration nudgeSnoozeFallback = Duration(hours: 1);

/// When a nudge snoozed at [now] comes back: the start of the next free
/// block of the day in [blocks] (one that starts after [now]). When none
/// starts later (e.g. free until the end of the day),
/// [nudgeSnoozeFallback] later, if that is still inside a free block. Null
/// when no free time is left: dismiss it instead.
DateTime? snoozeTarget(Iterable<FreeBlock> blocks, DateTime now) {
  final at = utcInstant(now);
  DateTime? best;
  for (final b in blocks) {
    if (b.start.isAfter(at) && (best == null || b.start.isBefore(best))) {
      best = b.start;
    }
  }
  if (best != null) return best;
  final later = at.add(nudgeSnoozeFallback);
  for (final b in blocks) {
    if (!b.start.isAfter(later) && b.end.isAfter(later)) return later;
  }
  return null;
}

/// The schedule and rule of [n] in one line:
/// `Weekdays · 09:00–11:00 · 30 min a day`.
String describeNudge(Nudge n) {
  final days = n.schedule.weekdays.toList()..sort();
  final String when;
  if (days.length == 7) {
    when = 'Every day';
  } else if (days.length == 5 &&
      days.first == DateTime.monday &&
      days.last == DateTime.friday) {
    when = 'Weekdays';
  } else {
    when = days.map(weekdayShort).join(', ');
  }
  final per = switch (n.schedule.period) {
    SchedulePeriod.day => 'a day',
    SchedulePeriod.week => 'a week',
  };
  return '$when · ${n.window} · ${formatMinutes(n.minMinutes)} $per';
}

/// "today" or "this week".
String nudgePeriodText(Nudge nudge) => switch (nudge.schedule.period) {
  SchedulePeriod.day => 'today',
  SchedulePeriod.week => 'this week',
};

/// One line on where [c] stands, e.g. `10 min of 30 min today` or
/// `Snoozed until 14:00`.
String describeNudgeCheck(NudgeCheck c, tz.Location zone) {
  final n = c.nudge;
  final progress =
      '${formatMinutes(c.doneMin)} of ${formatMinutes(n.minMinutes)} '
      '${nudgePeriodText(n)}';
  return switch (c.status) {
    NudgeStatus.offToday => 'Not today',
    NudgeStatus.satisfied => 'Done $progress',
    NudgeStatus.upcoming => 'From ${n.window.start} · $progress',
    NudgeStatus.dismissed => 'Dismissed · $progress',
    NudgeStatus.snoozed =>
      'Snoozed until ${formatClock(c.snoozedUntil!, zone)} · $progress',
    NudgeStatus.due => 'Not done yet · $progress',
  };
}

/// Title and body of [c]'s notification, e.g. `Read a paper` /
/// `Not done yet today: 30 min would do it.`
///
/// A nudge that takes papers from the queue names [paper] (the next one)
/// first: `Next: “Attention Is All You Need”. Not done yet today: …`.
(String, String) nudgeNotification(NudgeCheck c, {PaperRecord? paper}) {
  final n = c.nudge;
  final period = nudgePeriodText(n);
  final next = n.paperQueue && paper != null
      ? 'Next: “${shortTitle(paper.title)}”. '
      : '';
  final progress = c.doneMin == 0
      ? 'Not done yet $period: ${formatMinutes(n.minMinutes)} would do it.'
      : '${formatMinutes(c.doneMin)} so far $period: '
            '${formatMinutes(c.leftMin)} more would do it.';
  return (n.title, '$next$progress');
}
