/// Time spent triaging the feed inbox, logged as news/veille: a session
/// runs from the first accept or dismiss to the last one, plus a short
/// tail for the last item read.
library;

import '../log/app_state.dart';
import '../log/events.dart';
import '../models/category.dart';
import '../time_zones.dart';

/// Category that triage time counts towards.
const String triageCategoryId = 'news';

/// Activity id of triage sessions, so stats can tell them apart.
const String triageActivityId = 'feed-triage';

/// A longer pause between two decisions ends the session.
const Duration triageIdleGap = Duration(minutes: 5);

/// Added after the last decision: reading the item decided on.
const Duration triageTail = Duration(seconds: 30);

/// Shorter sessions (one or two quick decisions) are not logged.
const Duration triageMinLength = Duration(minutes: 1);

/// Decisions so far: the first and the latest.
final class TriageSpan {
  TriageSpan({required DateTime start, required DateTime last})
    : start = utcInstant(start),
      last = utcInstant(last) {
    if (this.last.isBefore(this.start)) {
      throw ArgumentError('Triage span ends before it starts');
    }
  }

  final DateTime start;
  final DateTime last;

  @override
  bool operator ==(Object other) =>
      other is TriageSpan && other.start == start && other.last == last;

  @override
  int get hashCode => Object.hash(start, last);

  @override
  String toString() => 'TriageSpan($start – $last)';
}

/// The result of one decision: the span now open and, when the pause
/// before it was too long, the span it closed.
final class TriageStep {
  const TriageStep({required this.open, this.closed});

  final TriageSpan open;
  final TriageSpan? closed;
}

/// Records an accept or dismiss at [now] in [open] (null: none yet).
TriageStep triageDecision(TriageSpan? open, DateTime now) {
  final t = utcInstant(now);
  if (open == null) {
    return TriageStep(
      open: TriageSpan(start: t, last: t),
    );
  }
  if (!t.isAfter(open.last)) return TriageStep(open: open);
  if (t.difference(open.last) > triageIdleGap) {
    return TriageStep(
      open: TriageSpan(start: t, last: t),
      closed: open,
    );
  }
  return TriageStep(
    open: TriageSpan(start: open.start, last: t),
  );
}

/// The session to log for [span], or null when it should not be logged:
/// shorter than [triageMinLength], no [triageCategoryId] category in
/// [categories], or overlapping a focus session of [state] (ended, or
/// running within its planned length), which would count time twice.
SessionCompleted? triageSession(
  TriageSpan span, {
  required Iterable<Category> categories,
  required AppState state,
  required String sessionId,
}) {
  final start = span.start;
  final end = span.last.add(triageTail);
  if (end.difference(start) < triageMinLength) return null;
  if (!categories.any((c) => c.id == triageCategoryId)) return null;
  bool overlaps(DateTime s, DateTime e) => s.isBefore(end) && e.isAfter(start);
  for (final f in state.sessions) {
    if (overlaps(f.start, f.end)) return null;
  }
  for (final a in state.activeSessions.values) {
    if (overlaps(a.start, a.start.add(Duration(minutes: a.plannedMin)))) {
      return null;
    }
  }
  return SessionCompleted(
    sessionId: sessionId,
    activityId: triageActivityId,
    categoryId: triageCategoryId,
    start: start,
    end: end,
  );
}
