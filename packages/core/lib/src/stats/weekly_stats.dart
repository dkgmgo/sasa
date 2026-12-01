/// Where a week's time went: planned (calendar), actual (focus sessions)
/// and target per category, actual and target per project, sessions per
/// day, nudges kept or missed and papers read.
library;

import 'package:timezone/timezone.dart' as tz;

import '../categoriser.dart';
import '../config/app_config.dart';
import '../log/app_state.dart';
import '../log/events.dart';
import '../models/cal_event.dart';
import '../models/category.dart';
import '../models/focus_session.dart';
import '../models/nudge.dart';
import '../models/project.dart';
import '../models/task_item.dart';
import '../nudges.dart';
import '../suggester/suggester.dart' show taskUidOfActivity;
import '../time_zones.dart';
import 'iso_week.dart';

/// One category's week.
final class CategoryStats {
  const CategoryStats({
    required this.categoryId,
    required this.category,
    required this.plannedMin,
    required this.actualMin,
    required this.sessions,
  });

  final String categoryId;

  /// Null when the category was deleted since its sessions were logged.
  final Category? category;

  /// Minutes of calendar events in this category.
  final int plannedMin;

  /// Minutes of ended focus sessions in this category.
  final int actualMin;

  /// Number of those sessions (counted on the day they started).
  final int sessions;

  /// The category's name, or its id when it was deleted.
  String get name => category?.name ?? categoryId;

  /// Weekly target from the configuration (0: none).
  int get targetMin => category?.weeklyTargetMin ?? 0;

  /// [actualMin] / [targetMin]; null without a target.
  double? get progress => targetMin == 0 ? null : actualMin / targetMin;
}

/// One project's week; [projectId] null is the time of no project.
final class ProjectStats {
  const ProjectStats({
    required this.projectId,
    required this.project,
    required this.actualMin,
    required this.sessions,
  });

  /// Null: time without a project.
  final String? projectId;

  /// Null when the project was deleted, or for [projectId] null.
  final Project? project;

  /// Minutes of ended focus sessions of this project.
  final int actualMin;

  /// Number of those sessions (counted on the day they started).
  final int sessions;

  /// The project's name, its id when it was deleted, or `No project`.
  String get name => project?.name ?? projectId ?? 'No project';

  /// The project's weekly time (0: none, and none while on hold).
  int get targetMin => switch (project) {
    final p? when !p.onHold => p.targetMin,
    _ => 0,
  };

  /// [actualMin] / [targetMin]; null without a target.
  double? get progress => targetMin == 0 ? null : actualMin / targetMin;
}

/// One local day of the week.
final class DayStats {
  DayStats({
    required this.date,
    required this.sessions,
    required Map<String, int> minutes,
  }) : minutes = Map.unmodifiable(minutes);

  /// The local date (UTC midnight).
  final DateTime date;

  /// Sessions that started this day.
  final int sessions;

  /// Focus minutes this day, by category id (categories with none left out).
  final Map<String, int> minutes;

  int get totalMin => minutes.values.fold(0, (a, b) => a + b);
}

/// How one period of a nudge went.
enum NudgeOutcome {
  /// Enough time in its category.
  kept,

  /// The period ended without enough time (dismissed included).
  missed,

  /// The period is still running and not satisfied yet.
  open,
}

/// One day (daily nudge) or the week (weekly nudge).
final class NudgePeriod {
  const NudgePeriod({
    required this.date,
    required this.start,
    required this.end,
    required this.doneMin,
    required this.outcome,
  });

  /// Local date of the day, or the week's Monday (UTC midnight).
  final DateTime date;

  /// `[start, end)` as UTC instants.
  final DateTime start;
  final DateTime end;
  final int doneMin;
  final NudgeOutcome outcome;
}

/// A nudge over the week: one period per scheduled day that has begun
/// (daily nudges), or one for the week (weekly nudges).
final class NudgeStats {
  NudgeStats(this.nudge, List<NudgePeriod> periods)
    : periods = List.unmodifiable(periods);

  final Nudge nudge;
  final List<NudgePeriod> periods;

  int _count(NudgeOutcome o) => periods.where((p) => p.outcome == o).length;
  int get kept => _count(NudgeOutcome.kept);
  int get missed => _count(NudgeOutcome.missed);
  int get open => _count(NudgeOutcome.open);
}

/// Everything the Stats screen and the weekly report show.
final class WeeklyStats {
  WeeklyStats({
    required this.week,
    required this.start,
    required this.end,
    required this.now,
    required this.plannedKnown,
    required List<CategoryStats> categories,
    required List<ProjectStats> projects,
    required this.unclassifiedPlannedMin,
    required List<DayStats> days,
    required List<NudgeStats> nudges,
    required List<PaperRecord> papersRead,
  }) : categories = List.unmodifiable(categories),
       projects = List.unmodifiable(projects),
       days = List.unmodifiable(days),
       nudges = List.unmodifiable(nudges),
       papersRead = List.unmodifiable(papersRead);

  final IsoWeek week;

  /// `[start, end)`: local midnights of the Monday and the next Monday.
  final DateTime start;
  final DateTime end;

  /// When the stats were computed.
  final DateTime now;

  /// False when the calendar could not be loaded: planned time is unknown.
  final bool plannedKnown;

  /// Configured categories in their order, then deleted ones that still
  /// have sessions this week.
  final List<CategoryStats> categories;

  /// Configured projects in their order (on-hold ones only with time),
  /// then deleted ones with time, then the time of no project, if any.
  /// Together they cover all sessions. Empty when there is no project to
  /// show.
  final List<ProjectStats> projects;

  /// Minutes of timed events no rule matched.
  final int unclassifiedPlannedMin;

  /// Monday to Sunday.
  final List<DayStats> days;

  /// Configured nudges whose category exists.
  final List<NudgeStats> nudges;

  /// Papers whose status was set to read during the week.
  final List<PaperRecord> papersRead;

  /// True once the week is over.
  bool get isComplete => !now.isBefore(end);

  int get plannedMin => categories.fold(0, (a, c) => a + c.plannedMin);
  int get actualMin => categories.fold(0, (a, c) => a + c.actualMin);
  int get targetMin => categories.fold(0, (a, c) => a + c.targetMin);
  int get sessions => categories.fold(0, (a, c) => a + c.sessions);
  int get nudgesKept => nudges.fold(0, (a, n) => a + n.kept);
  int get nudgesMissed => nudges.fold(0, (a, n) => a + n.missed);
  int get nudgesOpen => nudges.fold(0, (a, n) => a + n.open);
}

/// Computes the stats of [week] in [zone] at [now].
///
/// - Planned: timed calendar [events] (all-day ones are left out), clipped
///   to the week and categorised by the rules; overlapping events of one
///   category count once. [events] null means the calendar could not be
///   loaded.
/// - Actual: ended focus sessions (completed or abandoned) from [state],
///   clipped to the week; a session across midnight is split between days.
/// - Target: each category's weekly target.
/// - Projects: actual from the project logged with each session, against
///   the project's weekly time (not the calendar). Sessions logged before
///   projects were (no project) on a task take the project of the rule
///   that classifies the task in [tasks], when it is there.
/// - Nudges: judged per period as the nudges themselves are (at least
///   `minMinutes` in the category), with today and the current week open
///   until they end. Nudges are taken from the current configuration.
WeeklyStats computeWeeklyStats({
  required AppConfig config,
  required AppState state,
  required Iterable<CalEvent>? events,
  Iterable<TaskItem> tasks = const [],
  required IsoWeek week,
  required DateTime now,
  required tz.Location zone,
}) {
  final at = utcInstant(now);
  final (start, end) = week.bounds(zone);
  final dayBounds = [
    for (var d = 1; d <= 8; d++)
      utcInstant(
        tz.TZDateTime(
          zone,
          week.monday.year,
          week.monday.month,
          week.monday.day + d - 1,
        ),
      ),
  ];

  final categoriser = Categoriser(
    rules: config.rules,
    categories: config.categories,
    projects: config.projects,
  );

  // Planned.
  final plannedSpans = <String, List<(DateTime, DateTime)>>{};
  final unclassifiedSpans = <(DateTime, DateTime)>[];
  if (events != null) {
    for (final e in events) {
      if (e.allDay) continue;
      final span = _clip(e.start, e.end, start, end);
      if (span == null) continue;
      final c = categoriser.classifyEvent(e);
      if (c == null) {
        unclassifiedSpans.add(span);
      } else {
        (plannedSpans[c.categoryId] ??= []).add(span);
      }
    }
  }

  // Projects of tasks, for sessions logged without one.
  final taskProjects = <String, String?>{
    for (final t in tasks) t.uid: categoriser.classifyTask(t)?.projectId,
  };
  String? projectOf(FocusSession s) =>
      s.projectId ??
      switch (taskUidOfActivity(s.activityId)) {
        final uid? => taskProjects[uid],
        null => null,
      };

  // Actual, per category, per project and per day.
  final actual = <String, Duration>{};
  final sessionCount = <String, int>{};
  final projectActual = <String?, Duration>{};
  final projectSessions = <String?, int>{};
  final dayMinutes = [for (var i = 0; i < 7; i++) <String, Duration>{}];
  final daySessions = List.filled(7, 0);
  for (final s in state.sessions) {
    final span = _clip(s.start, s.end, start, end);
    if (span == null) continue;
    final project = projectOf(s);
    actual[s.categoryId] =
        (actual[s.categoryId] ?? Duration.zero) + _length(span);
    projectActual[project] =
        (projectActual[project] ?? Duration.zero) + _length(span);
    if (!s.start.isBefore(start)) {
      sessionCount[s.categoryId] = (sessionCount[s.categoryId] ?? 0) + 1;
      projectSessions[project] = (projectSessions[project] ?? 0) + 1;
      daySessions[_dayIndex(dayBounds, s.start)]++;
    }
    for (var i = 0; i < 7; i++) {
      final part = _clip(span.$1, span.$2, dayBounds[i], dayBounds[i + 1]);
      if (part == null) continue;
      dayMinutes[i][s.categoryId] =
          (dayMinutes[i][s.categoryId] ?? Duration.zero) + _length(part);
    }
  }

  CategoryStats categoryRow(String id, Category? c) => CategoryStats(
    categoryId: id,
    category: c,
    plannedMin: _union(plannedSpans[id] ?? const []).inMinutes,
    actualMin: (actual[id] ?? Duration.zero).inMinutes,
    sessions: sessionCount[id] ?? 0,
  );

  final known = {for (final c in config.categories) c.id};
  final deleted = {
    ...actual.keys,
    ...plannedSpans.keys,
  }.where((id) => !known.contains(id)).toList()..sort();

  ProjectStats projectRow(String? id, Project? p) => ProjectStats(
    projectId: id,
    project: p,
    actualMin: (projectActual[id] ?? Duration.zero).inMinutes,
    sessions: projectSessions[id] ?? 0,
  );
  bool hasTime(ProjectStats p) => p.actualMin > 0;
  final knownProjects = {for (final p in config.projects) p.id};
  final deletedProjects = [
    for (final id in projectActual.keys)
      if (id != null && !knownProjects.contains(id)) id,
  ]..sort();
  final noProject = projectRow(null, null);
  final projectRows = [
    for (final p in config.projects)
      if (projectRow(p.id, p) case final row when !p.onHold || hasTime(row))
        row,
    for (final id in deletedProjects)
      if (projectRow(id, null) case final row when hasTime(row)) row,
  ];

  final days = [
    for (var i = 0; i < 7; i++)
      DayStats(
        date: week.day(i + 1),
        sessions: daySessions[i],
        minutes: {
          for (final e in dayMinutes[i].entries)
            if (e.value.inMinutes > 0) e.key: e.value.inMinutes,
        },
      ),
  ];

  return WeeklyStats(
    week: week,
    start: start,
    end: end,
    now: at,
    plannedKnown: events != null,
    categories: [
      for (final c in config.categories) categoryRow(c.id, c),
      for (final id in deleted) categoryRow(id, null),
    ],
    projects: [
      ...projectRows,
      // Without any project, "no project" would be everything: left out.
      if (projectRows.isNotEmpty && hasTime(noProject)) noProject,
    ],
    unclassifiedPlannedMin: _union(unclassifiedSpans).inMinutes,
    days: days,
    nudges: [
      for (final n in config.nudges)
        if (config.categoryById(n.categoryId) != null)
          NudgeStats(n, _nudgePeriods(n, state, week, dayBounds, at)),
    ],
    papersRead: [
      for (final paper in state.papers.values)
        if (paper.status == PaperStatus.read &&
            paper.statusChangedAt != null &&
            !paper.statusChangedAt!.isBefore(start) &&
            paper.statusChangedAt!.isBefore(end))
          paper,
    ]..sort((a, b) => a.statusChangedAt!.compareTo(b.statusChangedAt!)),
  );
}

/// True when [computeWeeklyStats] of [week] would use tasks: some project
/// is configured and a session on a task in the week was logged without a
/// project. Saves loading the tasks otherwise.
bool weekNeedsTasks({
  required AppConfig config,
  required AppState state,
  required IsoWeek week,
  required tz.Location zone,
}) {
  if (config.projects.isEmpty) return false;
  final (start, end) = week.bounds(zone);
  return state.sessions.any(
    (s) =>
        s.projectId == null &&
        taskUidOfActivity(s.activityId) != null &&
        _clip(s.start, s.end, start, end) != null,
  );
}

List<NudgePeriod> _nudgePeriods(
  Nudge n,
  AppState state,
  IsoWeek week,
  List<DateTime> dayBounds,
  DateTime now,
) {
  NudgePeriod? period(DateTime date, DateTime from, DateTime to) {
    if (now.isBefore(from)) return null;
    final done = categoryMinutes(
      state,
      n.categoryId,
      from,
      now.isBefore(to) ? now : to,
    );
    return NudgePeriod(
      date: date,
      start: from,
      end: to,
      doneMin: done,
      outcome: done >= n.minMinutes
          ? NudgeOutcome.kept
          : now.isBefore(to)
          ? NudgeOutcome.open
          : NudgeOutcome.missed,
    );
  }

  final weekdays = n.schedule.weekdays;
  if (weekdays.isEmpty) return const [];
  return switch (n.schedule.period) {
    SchedulePeriod.day => [
      for (var d = DateTime.monday; d <= DateTime.sunday; d++)
        if (weekdays.contains(d))
          ?period(week.day(d), dayBounds[d - 1], dayBounds[d]),
    ],
    SchedulePeriod.week => [?period(week.monday, dayBounds[0], dayBounds[7])],
  };
}

(DateTime, DateTime)? _clip(
  DateTime start,
  DateTime end,
  DateTime from,
  DateTime to,
) {
  final s = start.isAfter(from) ? start : from;
  final e = end.isBefore(to) ? end : to;
  return e.isAfter(s) ? (s, e) : null;
}

Duration _length((DateTime, DateTime) span) => span.$2.difference(span.$1);

/// Total length of the union of [spans].
Duration _union(List<(DateTime, DateTime)> spans) {
  if (spans.isEmpty) return Duration.zero;
  final sorted = [...spans]..sort((a, b) => a.$1.compareTo(b.$1));
  var total = Duration.zero;
  var (curStart, curEnd) = sorted.first;
  for (final (s, e) in sorted.skip(1)) {
    if (s.isAfter(curEnd)) {
      total += curEnd.difference(curStart);
      (curStart, curEnd) = (s, e);
    } else if (e.isAfter(curEnd)) {
      curEnd = e;
    }
  }
  return total + curEnd.difference(curStart);
}

/// Index (0 Monday … 6 Sunday) of the day containing [instant].
int _dayIndex(List<DateTime> dayBounds, DateTime instant) {
  for (var i = 0; i < 7; i++) {
    if (instant.isBefore(dayBounds[i + 1])) return i;
  }
  return 6;
}
