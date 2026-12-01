/// The focus timer started from a suggestion, and the session events it
/// logs.
library;

import '../log/app_state.dart';
import '../log/events.dart';
import '../models/activity.dart';
import '../time_zones.dart';

/// Minutes added by **Extend**.
const int extendStepMin = 15;

/// Length of **Start just 10 min**.
const int justStartMin = 10;

/// Pomodoro rhythm: focus, then a short break, repeated.
const int pomodoroFocusMin = 25;
const int pomodoroBreakMin = 5;

/// Shown for a session logged without a title.
const String untitledSession = 'Focus session';

/// One Pomodoro phase.
final class PomodoroPhase {
  const PomodoroPhase({
    required this.rest,
    required this.round,
    required this.end,
  });

  /// True during a break.
  final bool rest;

  /// 1-based focus round this phase belongs to.
  final int round;

  /// When the phase ends (never after the session end).
  final DateTime end;
}

/// A countdown from [start] for [plannedMin] plus any extensions.
final class FocusTimer {
  FocusTimer({
    required DateTime start,
    required this.plannedMin,
    this.extendedMin = 0,
    this.pomodoro = false,
  }) : start = utcInstant(start) {
    if (plannedMin < 0 || extendedMin < 0) {
      throw ArgumentError('Focus durations must be ≥ 0');
    }
  }

  final DateTime start;
  final int plannedMin;
  final int extendedMin;

  /// Alternate [pomodoroFocusMin] of focus with [pomodoroBreakMin] breaks.
  final bool pomodoro;

  int get totalMin => plannedMin + extendedMin;

  DateTime get end => start.add(Duration(minutes: totalMin));

  Duration elapsed(DateTime now) {
    final d = now.difference(start);
    return d.isNegative ? Duration.zero : d;
  }

  Duration remaining(DateTime now) {
    final d = end.difference(now);
    return d.isNegative ? Duration.zero : d;
  }

  bool isOver(DateTime now) => !now.isBefore(end);

  FocusTimer extend([int minutes = extendStepMin]) => FocusTimer(
    start: start,
    plannedMin: plannedMin,
    extendedMin: extendedMin + minutes,
    pomodoro: pomodoro,
  );

  /// The Pomodoro phase at [now]; null when off or the timer is over.
  PomodoroPhase? phaseAt(DateTime now) {
    if (!pomodoro || isOver(now)) return null;
    const cycle = Duration(minutes: pomodoroFocusMin + pomodoroBreakMin);
    final e = elapsed(now);
    final round = e.inMicroseconds ~/ cycle.inMicroseconds;
    final cycleStart = start.add(cycle * round);
    final focusEnd = cycleStart.add(const Duration(minutes: pomodoroFocusMin));
    final rest = !now.isBefore(focusEnd);
    final phaseEnd = rest ? cycleStart.add(cycle) : focusEnd;
    return PomodoroPhase(
      rest: rest,
      round: round + 1,
      end: phaseEnd.isAfter(end) ? end : phaseEnd,
    );
  }
}

/// A running focus session: what it is for and its timer.
final class FocusRun {
  const FocusRun({
    required this.sessionId,
    required this.activityId,
    required this.categoryId,
    required this.title,
    required this.timer,
    this.projectId,
  });

  /// Starts [activity] now for [plannedMin] (its planned time, or
  /// [justStartMin]).
  factory FocusRun.start({
    required String sessionId,
    required Activity activity,
    required int plannedMin,
    required DateTime now,
    bool pomodoro = false,
  }) => FocusRun(
    sessionId: sessionId,
    activityId: activity.id,
    categoryId: activity.categoryId,
    title: activity.title,
    timer: FocusTimer(start: now, plannedMin: plannedMin, pomodoro: pomodoro),
    projectId: activity.projectId,
  );

  /// Continues a session found in the log, e.g. after the app restarted.
  /// Extensions are not logged, so the timer restarts from the planned time.
  factory FocusRun.resume(ActiveSession s, {bool pomodoro = false}) => FocusRun(
    sessionId: s.sessionId,
    activityId: s.activityId,
    categoryId: s.categoryId,
    title: s.title ?? untitledSession,
    timer: FocusTimer(
      start: s.start,
      plannedMin: s.plannedMin,
      pomodoro: pomodoro,
    ),
    projectId: s.projectId,
  );

  final String sessionId;
  final String activityId;
  final String categoryId;
  final String title;
  final FocusTimer timer;

  /// The activity's project; null: none.
  final String? projectId;

  FocusRun extend([int minutes = extendStepMin]) => FocusRun(
    sessionId: sessionId,
    activityId: activityId,
    categoryId: categoryId,
    title: title,
    timer: timer.extend(minutes),
    projectId: projectId,
  );

  /// The event that opens the session in the log.
  SessionStarted get started => SessionStarted(
    sessionId: sessionId,
    activityId: activityId,
    categoryId: categoryId,
    plannedMin: timer.plannedMin,
    start: timer.start,
    title: title,
    projectId: projectId,
  );

  /// **Done**: the session counts from its start to [now], capped at the
  /// timer's end (time after it ran out, e.g. with the app in the
  /// background, is not counted).
  SessionCompleted done(DateTime now, {String? note}) => SessionCompleted(
    sessionId: sessionId,
    activityId: activityId,
    categoryId: categoryId,
    start: timer.start,
    end: _endAt(now),
    note: _clean(note),
    projectId: projectId,
  );

  /// **Abandon**: same span rules as [done].
  SessionAbandoned abandon(DateTime now, {String? note}) => SessionAbandoned(
    sessionId: sessionId,
    activityId: activityId,
    categoryId: categoryId,
    start: timer.start,
    end: _endAt(now),
    note: _clean(note),
    projectId: projectId,
  );

  DateTime _endAt(DateTime now) {
    final t = utcInstant(now);
    if (t.isBefore(timer.start)) return timer.start;
    return t.isAfter(timer.end) ? timer.end : t;
  }

  static String? _clean(String? note) {
    final t = note?.trim();
    return t == null || t.isEmpty ? null : t;
  }
}

/// The most recently started session still running on [deviceId], if any.
ActiveSession? activeSessionOn(AppState state, String deviceId) {
  ActiveSession? latest;
  for (final s in state.activeSessions.values) {
    if (s.device != deviceId) continue;
    if (latest == null || s.start.isAfter(latest.start)) latest = s;
  }
  return latest;
}
