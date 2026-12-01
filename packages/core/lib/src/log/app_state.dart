import '../json.dart';
import '../models/energy.dart';
import '../models/focus_session.dart';
import '../models/paper.dart';
import 'events.dart';
import 'log_event.dart';

/// A focus session that has started and not ended yet.
final class ActiveSession {
  const ActiveSession({
    required this.sessionId,
    required this.activityId,
    required this.categoryId,
    required this.plannedMin,
    required this.start,
    required this.device,
    this.title,
    this.projectId,
  });

  final String sessionId;
  final String activityId;
  final String categoryId;
  final int plannedMin;
  final DateTime start;

  /// Device the session runs on.
  final String device;

  /// Null for sessions started before titles were logged.
  final String? title;

  /// Null: no project, or started before projects were logged.
  final String? projectId;

  @override
  bool operator ==(Object other) =>
      other is ActiveSession &&
      other.sessionId == sessionId &&
      other.activityId == activityId &&
      other.categoryId == categoryId &&
      other.plannedMin == plannedMin &&
      other.start == start &&
      other.device == device &&
      other.title == title &&
      other.projectId == projectId;

  @override
  int get hashCode => Object.hash(
    sessionId,
    activityId,
    categoryId,
    plannedMin,
    start,
    device,
    title,
    projectId,
  );
}

/// A suggestion that was shown or skipped, at [at].
final class SuggestionRecord {
  const SuggestionRecord(this.at, this.activityId, this.categoryId);

  final DateTime at;
  final String activityId;
  final String categoryId;

  @override
  bool operator ==(Object other) =>
      other is SuggestionRecord &&
      other.at == at &&
      other.activityId == activityId &&
      other.categoryId == categoryId;

  @override
  int get hashCode => Object.hash(at, activityId, categoryId);
}

/// What happened to one nudge most recently.
final class NudgeState {
  const NudgeState({this.lastFired, this.lastDismissed, this.snoozedUntil});

  final DateTime? lastFired;
  final DateTime? lastDismissed;
  final DateTime? snoozedUntil;

  NudgeState _with({DateTime? fired, DateTime? dismissed, DateTime? snoozed}) =>
      NudgeState(
        lastFired: fired ?? lastFired,
        lastDismissed: dismissed ?? lastDismissed,
        snoozedUntil: snoozed ?? snoozedUntil,
      );

  @override
  bool operator ==(Object other) =>
      other is NudgeState &&
      other.lastFired == lastFired &&
      other.lastDismissed == lastDismissed &&
      other.snoozedUntil == snoozedUntil;

  @override
  int get hashCode => Object.hash(lastFired, lastDismissed, snoozedUntil);

  @override
  String toString() =>
      'NudgeState(fired $lastFired, dismissed $lastDismissed, '
      'snoozed $snoozedUntil)';
}

/// A paper in the reading queue.
final class PaperRecord {
  const PaperRecord({
    required this.paperId,
    required this.info,
    required this.source,
    required this.status,
    required this.addedAt,
    this.statusChangedAt,
    this.note,
  });

  final String paperId;

  /// Title, authors, identifiers… as logged when it was added.
  final PaperInfo info;
  final String source;
  final PaperStatus status;
  final DateTime addedAt;
  final DateTime? statusChangedAt;
  final String? note;

  String get title => info.title;
  String? get doi => info.doi;
  String? get arxivId => info.arxivId;

  PaperRecord _with({
    PaperStatus? status,
    DateTime? statusChangedAt,
    String? note,
    bool clearNote = false,
  }) => PaperRecord(
    paperId: paperId,
    info: info,
    source: source,
    status: status ?? this.status,
    addedAt: addedAt,
    statusChangedAt: statusChangedAt ?? this.statusChangedAt,
    note: clearNote ? null : note ?? this.note,
  );

  PaperRecord _apply(EventPayload p, DateTime at) => switch (p) {
    PaperStatusChanged() => _with(
      status: p.status,
      statusChangedAt: at,
      note: p.note,
    ),
    PaperNoteChanged(:final note) =>
      note.trim().isEmpty ? _with(clearNote: true) : _with(note: note),
    _ => this,
  };

  @override
  bool operator ==(Object other) =>
      other is PaperRecord &&
      other.paperId == paperId &&
      other.info == info &&
      other.source == source &&
      other.status == status &&
      other.addedAt == addedAt &&
      other.statusChangedAt == statusChangedAt &&
      other.note == note;

  @override
  int get hashCode => Object.hash(
    paperId,
    info,
    source,
    status,
    addedAt,
    statusChangedAt,
    note,
  );

  @override
  String toString() => 'PaperRecord($paperId, ${status.name})';
}

/// A deadline on the radar.
final class DeadlineRecord {
  const DeadlineRecord({
    required this.deadlineId,
    required this.title,
    required this.due,
    required this.hoursLeft,
    required this.categoryId,
    required this.done,
    required this.updatedAt,
  });

  final String deadlineId;
  final String title;
  final DateTime due;
  final double hoursLeft;
  final String categoryId;
  final bool done;

  /// Time of the last event that changed it.
  final DateTime updatedAt;

  DeadlineRecord _update(DeadlineUpdated u, DateTime at) => DeadlineRecord(
    deadlineId: deadlineId,
    title: u.title ?? title,
    due: u.due?.toUtc() ?? due,
    hoursLeft: u.hoursLeft ?? hoursLeft,
    categoryId: u.categoryId ?? categoryId,
    done: u.done ?? done,
    updatedAt: at,
  );

  @override
  bool operator ==(Object other) =>
      other is DeadlineRecord &&
      other.deadlineId == deadlineId &&
      other.title == title &&
      other.due == due &&
      other.hoursLeft == hoursLeft &&
      other.categoryId == categoryId &&
      other.done == done &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
    deadlineId,
    title,
    due,
    hoursLeft,
    categoryId,
    done,
    updatedAt,
  );
}

/// An energy check-in.
final class EnergyRecord {
  const EnergyRecord(this.at, this.energy);

  final DateTime at;
  final Energy energy;

  @override
  bool operator ==(Object other) =>
      other is EnergyRecord && other.at == at && other.energy == energy;

  @override
  int get hashCode => Object.hash(at, energy);

  @override
  String toString() => 'EnergyRecord($at, ${energy.name})';
}

/// Called for an event the fold could not apply: a newer schema version or
/// bad data for a known type.
typedef SkippedEventHandler = void Function(LogEvent event, Object error);

/// Everything the app knows from the merged device logs.
///
/// Built by [AppState.fold]; immutable.
final class AppState {
  AppState._({
    required List<FocusSession> sessions,
    required Map<String, ActiveSession> activeSessions,
    required List<SuggestionRecord> shown,
    required List<SuggestionRecord> skips,
    required Map<String, NudgeState> nudges,
    required Map<String, DateTime> teachingPrepared,
    required Map<String, PaperRecord> papers,
    required Set<String> dismissedPapers,
    required Map<String, DeadlineRecord> deadlines,
    required List<EnergyRecord> energy,
    required Map<String, Set<String>> reports,
    required this.eventCount,
    required this.lastEventAt,
  }) : sessions = List.unmodifiable(sessions),
       activeSessions = Map.unmodifiable(activeSessions),
       shown = List.unmodifiable(shown),
       skips = List.unmodifiable(skips),
       nudges = Map.unmodifiable(nudges),
       _teachingPrepared = Map.unmodifiable(teachingPrepared),
       papers = Map.unmodifiable(papers),
       dismissedPapers = Set.unmodifiable(dismissedPapers),
       deadlines = Map.unmodifiable(deadlines),
       energy = List.unmodifiable(energy),
       reports = Map.unmodifiable({
         for (final e in reports.entries)
           e.key: Set<String>.unmodifiable(e.value),
       });

  /// State of an empty log.
  static final AppState empty = AppState.fold(const []);

  /// Folds [events] into a state.
  ///
  /// Events are de-duplicated by id and applied in [LogEvent] order (ts, then
  /// device, then id), so the result never depends on the order of [events]
  /// or on which device folds them. Unknown types are ignored; newer versions
  /// and bad data are reported to [onSkipped] and ignored.
  factory AppState.fold(
    Iterable<LogEvent> events, {
    SkippedEventHandler? onSkipped,
  }) {
    final byId = <String, LogEvent>{};
    for (final e in events) {
      // Same id ⇒ same event (a duplicate from a sync conflict copy).
      byId.putIfAbsent(e.id, () => e);
    }
    final ordered = byId.values.toList()..sort();
    final f = _Folder();
    for (final e in ordered) {
      final EventPayload p;
      try {
        p = decodePayload(e);
      } on Object catch (err) {
        if (err is! FormatException && err is! UnsupportedEventVersion) {
          rethrow;
        }
        onSkipped?.call(e, err);
        continue;
      }
      f.apply(e, p);
    }
    return f.build(ordered.length, ordered.isEmpty ? null : ordered.last.ts);
  }

  /// Ended sessions (completed and abandoned), by start time.
  final List<FocusSession> sessions;

  /// Sessions started and not yet ended, by session id.
  final Map<String, ActiveSession> activeSessions;

  /// Every shown suggestion, oldest first.
  final List<SuggestionRecord> shown;

  /// Every skipped suggestion, oldest first.
  final List<SuggestionRecord> skips;

  /// Per nudge id.
  final Map<String, NudgeState> nudges;

  /// Prepared teaching occurrences, keyed by [_teachingKey].
  final Map<String, DateTime> _teachingPrepared;

  /// Reading queue, by paper id.
  final Map<String, PaperRecord> papers;

  /// Ids of papers turned down in triage or removed from the queue (and
  /// not added again since).
  final Set<String> dismissedPapers;

  /// Deadlines, by id.
  final Map<String, DeadlineRecord> deadlines;

  /// Energy check-ins, oldest first.
  final List<EnergyRecord> energy;

  /// Number of distinct events seen (applied or not).
  final int eventCount;

  /// Timestamp of the newest event.
  final DateTime? lastEventAt;

  /// Devices that produced each week's report, by week (`2026-W45`).
  final Map<String, Set<String>> reports;

  /// Whether [device] already produced the report of [week].
  bool reportGenerated(String week, String device) =>
      reports[week]?.contains(device) ?? false;

  EnergyRecord? get latestEnergy => energy.isEmpty ? null : energy.last;

  /// Number of skips of [activityId] at or after [since].
  int skipsOf(String activityId, {required DateTime since}) => skips
      .where((s) => s.activityId == activityId && !s.at.isBefore(since))
      .length;

  /// Whether the occurrence of [eventUid] starting at [eventStart] was
  /// marked as prepared.
  bool isTeachingPrepared(String eventUid, DateTime eventStart) =>
      _teachingPrepared.containsKey(_teachingKey(eventUid, eventStart));

  @override
  bool operator ==(Object other) =>
      other is AppState &&
      other.eventCount == eventCount &&
      other.lastEventAt == lastEventAt &&
      listEquals(other.sessions, sessions) &&
      _mapEquals(other.activeSessions, activeSessions) &&
      listEquals(other.shown, shown) &&
      listEquals(other.skips, skips) &&
      _mapEquals(other.nudges, nudges) &&
      _mapEquals(other._teachingPrepared, _teachingPrepared) &&
      _mapEquals(other.papers, papers) &&
      _setEquals(other.dismissedPapers, dismissedPapers) &&
      _mapEquals(other.deadlines, deadlines) &&
      listEquals(other.energy, energy) &&
      _mapEquals(other.reports, reports, _setEquals<String>);

  @override
  int get hashCode => Object.hash(
    eventCount,
    lastEventAt,
    sessions.length,
    skips.length,
    papers.length,
  );

  @override
  String toString() =>
      'AppState($eventCount events, ${sessions.length} sessions, '
      '${activeSessions.length} active, ${skips.length} skips)';
}

String _teachingKey(String uid, DateTime start) =>
    '$uid@${start.toUtc().toIso8601String()}';

bool _mapEquals<K, V>(Map<K, V> a, Map<K, V> b, [bool Function(V, V)? equals]) {
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    if (!b.containsKey(e.key)) return false;
    final other = b[e.key] as V;
    if (!(equals?.call(e.value, other) ?? other == e.value)) return false;
  }
  return true;
}

bool _setEquals<T>(Set<T> a, Set<T> b) =>
    a.length == b.length && a.containsAll(b);

/// Mutable accumulator behind [AppState.fold].
final class _Folder {
  final sessions = <String, FocusSession>{};
  final active = <String, ActiveSession>{};
  final shown = <SuggestionRecord>[];
  final skips = <SuggestionRecord>[];
  final nudges = <String, NudgeState>{};
  final teaching = <String, DateTime>{};
  final papers = <String, PaperRecord>{};
  final dismissedPapers = <String>{};
  final deadlines = <String, DeadlineRecord>{};
  final energy = <EnergyRecord>[];
  final reports = <String, Set<String>>{};

  // Changes that arrived (in ts order) before the record they change, e.g.
  // from a device whose clock is behind. Applied, in order, when the record
  // appears, as if they happened then.
  final pendingPaper = <String, List<EventPayload>>{};
  final pendingDeadline = <String, List<DeadlineUpdated>>{};

  void apply(LogEvent e, EventPayload p) {
    final at = e.ts;
    switch (p) {
      case SessionStarted():
        // An end already seen (skewed clocks) wins over a late start.
        if (sessions.containsKey(p.sessionId)) return;
        active.putIfAbsent(
          p.sessionId,
          () => ActiveSession(
            sessionId: p.sessionId,
            activityId: p.activityId,
            categoryId: p.categoryId,
            plannedMin: p.plannedMin,
            start: p.start,
            device: e.device,
            title: p.title,
            projectId: p.projectId,
          ),
        );
      case SessionEnded():
        final started = active.remove(p.sessionId);
        sessions.putIfAbsent(
          p.sessionId,
          () => FocusSession(
            id: p.sessionId,
            activityId: p.activityId,
            categoryId: p.categoryId,
            start: p.start,
            end: p.end,
            completed: p is SessionCompleted,
            note: p.note,
            projectId: p.projectId ?? started?.projectId,
          ),
        );
      case SuggestionShown():
        shown.add(SuggestionRecord(at, p.activityId, p.categoryId));
      case SuggestionSkipped():
        skips.add(SuggestionRecord(at, p.activityId, p.categoryId));
      case NudgeFired():
        nudges[p.nudgeId] = _nudge(p.nudgeId)._with(fired: at);
      case NudgeDismissed():
        nudges[p.nudgeId] = _nudge(p.nudgeId)._with(dismissed: at);
      case NudgeSnoozed():
        nudges[p.nudgeId] = _nudge(p.nudgeId)._with(snoozed: p.until);
      case TeachingPrepared():
        teaching.putIfAbsent(_teachingKey(p.eventUid, p.eventStart), () => at);
      case PaperAdded():
        if (papers.containsKey(p.paperId)) return;
        dismissedPapers.remove(p.paperId);
        var record = PaperRecord(
          paperId: p.paperId,
          info: p.info,
          source: p.source,
          status: PaperStatus.toRead,
          addedAt: at,
        );
        for (final c
            in pendingPaper.remove(p.paperId) ?? const <EventPayload>[]) {
          record = record._apply(c, at);
        }
        papers[p.paperId] = record;
      case PaperStatusChanged(:final paperId):
        _changePaper(paperId, p, at);
      case PaperNoteChanged(:final paperId):
        _changePaper(paperId, p, at);
      case PaperDismissed():
        papers.remove(p.paperId);
        pendingPaper.remove(p.paperId);
        dismissedPapers.add(p.paperId);
      case DeadlineAdded():
        if (deadlines.containsKey(p.deadlineId)) return;
        var record = DeadlineRecord(
          deadlineId: p.deadlineId,
          title: p.title,
          due: p.due,
          hoursLeft: p.hoursLeft,
          categoryId: p.categoryId,
          done: false,
          updatedAt: at,
        );
        for (final u
            in pendingDeadline.remove(p.deadlineId) ??
                const <DeadlineUpdated>[]) {
          record = record._update(u, at);
        }
        deadlines[p.deadlineId] = record;
      case DeadlineUpdated():
        final record = deadlines[p.deadlineId];
        if (record == null) {
          (pendingDeadline[p.deadlineId] ??= []).add(p);
        } else {
          deadlines[p.deadlineId] = record._update(p, at);
        }
      case EnergyCheckin():
        energy.add(EnergyRecord(at, p.energy));
      case ReportGenerated():
        (reports[p.week] ??= {}).add(e.device);
      case UnknownEvent():
        break;
    }
  }

  void _changePaper(String id, EventPayload change, DateTime at) {
    final record = papers[id];
    if (record == null) {
      (pendingPaper[id] ??= []).add(change);
    } else {
      papers[id] = record._apply(change, at);
    }
  }

  NudgeState _nudge(String id) => nudges[id] ?? const NudgeState();

  AppState build(int count, DateTime? last) => AppState._(
    sessions: sessions.values.toList()
      ..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.id.compareTo(b.id);
      }),
    activeSessions: active,
    shown: shown,
    skips: skips,
    nudges: nudges,
    teachingPrepared: teaching,
    papers: papers,
    dismissedPapers: dismissedPapers,
    deadlines: deadlines,
    energy: energy,
    reports: reports,
    eventCount: count,
    lastEventAt: last,
  );
}
