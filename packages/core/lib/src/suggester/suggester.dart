/// "I'm free, what now?": transparent rules that turn tasks, nudges and
/// templates into one ranked list of suggestions, each with the score terms
/// behind it and the "why" chips shown to the user.
///
/// The pipeline is three pure steps: candidates → [filterCandidates] (hard
/// filters) → [rankCandidates] (weighted score). [suggest] runs all three.
library;

import 'package:timezone/timezone.dart' as tz;

import '../categoriser.dart';
import '../config/app_config.dart';
import '../config/suggester_weights.dart';
import '../display.dart';
import '../log/app_state.dart';
import '../log/events.dart';
import '../models/activity.dart';
import '../models/category.dart';
import '../models/energy.dart';
import '../models/free_block.dart';
import '../models/local_time.dart';
import '../models/mapping_rule.dart';
import '../models/nudge.dart';
import '../models/project.dart';
import '../models/task_item.dart';
import '../nudges.dart';
import '../projects.dart';
import '../reading/reading_queue.dart';
import '../time_zones.dart';

/// Minutes before or after a preferred window that still count as "near"
/// it (half the time-of-day score).
const int nearWindowMin = 60;

/// Urgency grows over the last week before a due date.
const int urgencyHorizonHours = 168;

/// Skips older than this no longer lower an activity's score.
const Duration skipMemory = Duration(hours: 24);

/// Everything the suggester reads, gathered once for one "I'm free".
final class SuggestContext {
  SuggestContext({
    required this.config,
    required this.state,
    required DateTime now,
    required this.zone,
    required this.freeMin,
    this.energy,
  }) : now = utcInstant(now),
       _local = tz.TZDateTime.from(now, zone) {
    dayStart = _midnight(0);
    weekStart = _midnight(1 - _local.weekday);
  }

  final AppConfig config;
  final AppState state;

  /// The moment of the request, UTC.
  final DateTime now;
  final tz.Location zone;

  /// Minutes of free time available from [now].
  final int freeMin;

  /// Energy the user reported today; null without a check-in.
  final Energy? energy;

  final tz.TZDateTime _local;

  /// Start of the local day, as a UTC instant.
  late final DateTime dayStart;

  /// Start of the local ISO week (Monday 00:00), as a UTC instant.
  late final DateTime weekStart;

  DateTime _midnight(int dayOffset) => utcInstant(
    tz.TZDateTime(zone, _local.year, _local.month, _local.day + dayOffset),
  );

  /// Local wall-clock time of [now].
  LocalTime get localTime => LocalTime(_local.hour, _local.minute);

  /// 1 (Monday) … 7 (Sunday).
  int get weekday => _local.weekday;

  /// Active projects that have today as one of their days.
  late final List<Project> projectsToday = projectsOn(config, weekday);

  final _weekMinutes = <String, int>{};

  /// Focus-session minutes in [categoryId] since [weekStart].
  int minutesThisWeek(String categoryId) => _weekMinutes.putIfAbsent(
    categoryId,
    () => categoryMinutes(state, categoryId, weekStart, now),
  );

  /// Completed sessions in [categoryId] started today.
  int completedToday(String categoryId) => state.sessions
      .where(
        (s) =>
            s.completed &&
            s.categoryId == categoryId &&
            !s.start.isBefore(dayStart),
      )
      .length;

  /// The paper a "read a paper" nudge or template names, if any.
  late final PaperRecord? paperToRead = nextPaper(state);

  /// Papers in the queue (being read or to read).
  late final int queueLength = readingQueue(state).length;

  final _projectMinutes = <String, int>{};

  /// Focus-session minutes logged for [projectId] since [weekStart].
  int projectMinutesThisWeek(String projectId) =>
      _projectMinutes.putIfAbsent(projectId, () {
        var total = Duration.zero;
        for (final s in state.sessions) {
          if (s.projectId != projectId) continue;
          final from = s.start.isAfter(weekStart) ? s.start : weekStart;
          final to = s.end.isBefore(now) ? s.end : now;
          if (to.isAfter(from)) total += to.difference(from);
        }
        return total.inMinutes;
      });

  /// Skips of [activityId] within [skipMemory] before [now].
  int recentSkips(String activityId) =>
      state.skipsOf(activityId, since: now.subtract(skipMemory));
}

// ---- Candidates ----

/// Id of the activity for task [uid].
String taskActivityId(String uid) => 'task:$uid';

/// The task uid of an activity id made by [taskActivityId]; null for other
/// activities.
String? taskUidOfActivity(String activityId) =>
    activityId.startsWith('task:') ? activityId.substring(5) : null;

/// Open tasks that a rule classifies, as activities. Unclassified tasks are
/// left to the inbox: without a category there is nothing to score.
List<Activity> taskCandidates(Iterable<TaskItem> tasks, AppConfig config) {
  final categoriser = Categoriser(
    rules: config.rules,
    categories: config.categories,
    projects: config.projects,
  );
  return [
    for (final t in tasks)
      if (!t.completed)
        if (categoriser.classifyTask(t) case final c?)
          Activity(
            id: taskActivityId(t.uid),
            title: t.title,
            categoryId: c.categoryId,
            durationMin: c.durationMin,
            energy: c.energy,
            source: ActivitySource.task,
            due: t.due,
            refId: t.uid,
            minChunkMin: c.minChunkMin,
            projectId: c.projectId,
          ),
  ];
}

/// The title of an activity that names [paper]: `Read “<short title>”`.
String paperActivityTitle(PaperRecord paper) =>
    'Read “${shortTitle(paper.title)}”';

/// The configured templates whose category still exists. A template that
/// takes papers from the queue names the next one in [state], if any.
List<Activity> templateCandidates(AppConfig config, {AppState? state}) {
  final paper = state == null ? null : nextPaper(state);
  return [
    for (final t in config.templates)
      if (config.categoryById(t.categoryId) case final c?)
        Activity(
          id: 'template:${t.id}',
          title: t.paperQueue && paper != null
              ? paperActivityTitle(paper)
              : t.title,
          categoryId: t.categoryId,
          durationMin: t.durationMin,
          energy: t.energy ?? c.defaultEnergy,
          source: ActivitySource.template,
          refId: t.id,
          minChunkMin: t.minChunkMin,
          paperId: t.paperQueue ? paper?.paperId : null,
        ),
  ];
}

/// Nudges that are due and not satisfied yet, as activities.
///
/// A nudge is due on a scheduled weekday once its window has started, for
/// the rest of that day, unless: it is satisfied (at least `minMinutes` of
/// its category in the current day or week), it was dismissed in the
/// current period, or it is snoozed past now (see [checkNudge]).
List<Activity> nudgeCandidates(SuggestContext ctx) {
  final out = <Activity>[];
  for (final n in ctx.config.nudges) {
    final category = ctx.config.categoryById(n.categoryId);
    if (category == null || !isNudgeDue(n, ctx)) continue;
    final paper = n.paperQueue ? ctx.paperToRead : null;
    out.add(
      Activity(
        id: 'nudge:${n.id}',
        title: paper == null ? n.title : paperActivityTitle(paper),
        categoryId: n.categoryId,
        durationMin: n.durationMin,
        energy: category.defaultEnergy,
        source: ActivitySource.nudge,
        refId: n.id,
        paperId: paper?.paperId,
      ),
    );
  }
  return out;
}

/// Whether [nudge] is due now (see [checkNudge]).
bool isNudgeDue(Nudge nudge, SuggestContext ctx) =>
    checkNudge(nudge, state: ctx.state, now: ctx.now, zone: ctx.zone).isDue;

/// Smallest piece of project work when its rule sets none.
const int projectChunkMin = 25;

/// How time on a project is spent: category, length and smallest piece.
final class ProjectWork {
  const ProjectWork({
    required this.category,
    required this.durationMin,
    required this.minChunkMin,
    required this.energy,
  });

  final Category category;
  final int durationMin;
  final int? minChunkMin;
  final Energy energy;
}

/// The work of [project], from the highest-priority rule that names it
/// and whose category exists (the first such rule on a tie): its category,
/// and its length, chunk and energy, else the category's (chunks of
/// [projectChunkMin]). Null when no rule names the project.
ProjectWork? projectWork(AppConfig config, Project project) {
  MappingRule? best;
  Category? category;
  for (final r in config.rules) {
    if (r.projectId != project.id) continue;
    final c = config.categoryById(r.categoryId);
    if (c == null) continue;
    if (best == null || r.priority > best.priority) {
      best = r;
      category = c;
    }
  }
  if (best == null || category == null) return null;
  final duration = best.durationMin ?? category.defaultDurationMin;
  return ProjectWork(
    category: category,
    durationMin: duration,
    minChunkMin:
        best.minChunkMin ??
        (duration > projectChunkMin ? projectChunkMin : null),
    energy: best.energy ?? category.defaultEnergy,
  );
}

/// Id of the activity of working on project [id].
String projectActivityId(String id) => 'project:$id';

/// The title of working on [project].
String projectActivityTitle(Project project) => 'Work on ${project.name}';

/// Projects behind their weekly target, as activities: active, with a
/// target, fewer minutes logged for them this week than the target, and a
/// rule that names them (see [projectWork]). Project days are left to the
/// filters.
List<Activity> projectCandidates(SuggestContext ctx) => [
  for (final p in ctx.config.projects)
    if (!p.onHold && p.targetMin > 0)
      if (ctx.projectMinutesThisWeek(p.id) < p.targetMin)
        if (projectWork(ctx.config, p) case final w?) projectActivity(p, w),
];

/// Working on [project] as [work] says.
Activity projectActivity(Project project, ProjectWork work) => Activity(
  id: projectActivityId(project.id),
  title: projectActivityTitle(project),
  categoryId: work.category.id,
  durationMin: work.durationMin,
  energy: work.energy,
  source: ActivitySource.project,
  refId: project.id,
  minChunkMin: work.minChunkMin,
  projectId: project.id,
);

/// Every candidate: tasks, then due nudges, then projects, then templates.
List<Activity> allCandidates(Iterable<TaskItem> tasks, SuggestContext ctx) => [
  ...taskCandidates(tasks, ctx.config),
  ...nudgeCandidates(ctx),
  ...projectCandidates(ctx),
  ...templateCandidates(ctx.config, state: ctx.state),
];

// ---- Hard filters ----

/// Why a candidate was left out.
enum Rejection {
  /// Longer than the free time and cannot be split that small.
  tooLong,

  /// Needs more energy than the user reported.
  tooTiring,

  /// Its template's daily cap is used up.
  dailyCap,

  /// Its category no longer exists.
  unknownCategory,

  /// Its project is on hold.
  onHold,

  /// Today belongs to other projects and it is not due soon.
  notProjectDay,
}

/// A candidate left out, and why.
final class Rejected {
  const Rejected(this.activity, this.reason);
  final Activity activity;
  final Rejection reason;

  @override
  String toString() => 'Rejected(${activity.id}, ${reason.name})';
}

/// A candidate that passed the filters, with the time it would get.
final class Candidate {
  const Candidate(
    this.activity,
    this.category,
    this.plannedMin, {
    this.project,
    this.gate = ProjectGate.open,
  });

  final Activity activity;
  final Category category;

  /// The activity's project, if any.
  final Project? project;

  /// Why its project lets it through today.
  final ProjectGate gate;

  /// Minutes it would run: its duration, or the free time when split.
  final int plannedMin;

  /// True when only a chunk of the activity fits.
  bool get isChunk => plannedMin < activity.durationMin;
}

/// Result of [filterCandidates].
final class FilterResult {
  FilterResult(List<Candidate> kept, List<Rejected> rejected)
    : kept = List.unmodifiable(kept),
      rejected = List.unmodifiable(rejected);

  /// In input order.
  final List<Candidate> kept;
  final List<Rejected> rejected;
}

/// Applies the hard filters, in order: known category, project day (see
/// [projectGate]), energy, daily cap, duration. The first copy of an id wins; later duplicates are dropped.
///
/// An activity longer than the free time is kept as a chunk of the free
/// time when its `minChunkMin` fits; otherwise it is rejected.
FilterResult filterCandidates(
  Iterable<Activity> candidates,
  SuggestContext ctx,
) {
  final kept = <Candidate>[];
  final rejected = <Rejected>[];
  final seen = <String>{};
  for (final a in candidates) {
    if (!seen.add(a.id)) continue;
    final category = ctx.config.categoryById(a.categoryId);
    if (category == null) {
      rejected.add(Rejected(a, Rejection.unknownCategory));
      continue;
    }
    final project = ctx.config.projectById(a.projectId);
    final gate = projectGate(
      project: project,
      today: ctx.projectsToday,
      due: a.due,
      now: ctx.now,
    );
    if (gate == ProjectGate.onHold || gate == ProjectGate.notToday) {
      rejected.add(
        Rejected(
          a,
          gate == ProjectGate.onHold
              ? Rejection.onHold
              : Rejection.notProjectDay,
        ),
      );
      continue;
    }
    if (ctx.energy case final e? when a.energy.index > e.index) {
      rejected.add(Rejected(a, Rejection.tooTiring));
      continue;
    }
    if (_capReached(a, ctx)) {
      rejected.add(Rejected(a, Rejection.dailyCap));
      continue;
    }
    final int planned;
    if (a.durationMin <= ctx.freeMin) {
      planned = a.durationMin;
    } else if (a.minChunkMin case final chunk? when chunk <= ctx.freeMin) {
      planned = ctx.freeMin;
    } else {
      rejected.add(Rejected(a, Rejection.tooLong));
      continue;
    }
    kept.add(Candidate(a, category, planned, project: project, gate: gate));
  }
  return FilterResult(kept, rejected);
}

/// Caps belong to templates ("news ≤ 1×/day") and count every completed
/// session of the template's category today, whatever started it. Tasks are
/// never capped: they are explicit work.
bool _capReached(Activity a, SuggestContext ctx) {
  if (a.source != ActivitySource.template) return false;
  for (final t in ctx.config.templates) {
    if (t.id != a.refId) continue;
    final cap = t.maxPerDay;
    return cap != null && ctx.completedToday(a.categoryId) >= cap;
  }
  return false;
}

// ---- Score ----

double _clamp01(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);

/// `overdue ? 1 : due ? clamp(1 − hoursToDue/168) : 0`.
double urgencyScore(DateTime? due, DateTime now) {
  if (due == null) return 0;
  if (!due.isAfter(now)) return 1;
  final hours =
      due.difference(now).inMicroseconds / Duration.microsecondsPerHour;
  return _clamp01(1 - hours / urgencyHorizonHours);
}

/// `clamp(1 − minutesThisWeek / proratedWeeklyTarget)`, where the target is
/// prorated by the days of the week begun so far (Monday: 1/7, Sunday: all
/// of it). A category without a target is never neglected.
double neglectScore({
  required int minutesThisWeek,
  required int weeklyTargetMin,
  required int daysIntoWeek,
}) {
  if (weeklyTargetMin <= 0) return 0;
  final prorated = weeklyTargetMin * daysIntoWeek / 7;
  return _clamp01(1 - minutesThisWeek / prorated);
}

/// `1 − |freeMin − durationMin| / freeMin`.
double fitScore({required int freeMin, required int durationMin}) {
  if (freeMin <= 0) return 0;
  return _clamp01(1 - (freeMin - durationMin).abs() / freeMin);
}

/// 1 inside [window], 0.5 within [nearWindowMin] of it, else 0 (also with
/// no window).
double timeOfDayScore(TimeWindow? window, LocalTime at) {
  if (window == null) return 0;
  if (window.contains(at)) return 1;
  final t = at.minutesSinceMidnight;
  final distance = t < window.start.minutesSinceMidnight
      ? window.start.minutesSinceMidnight - t
      : t - window.end.minutesSinceMidnight;
  return distance <= nearWindowMin ? 0.5 : 0;
}

/// 1 when [required] equals [reported], 0.5 one level apart, else 0; 0
/// without a check-in.
double energyMatchScore(Energy required, Energy? reported) {
  if (reported == null) return 0;
  return switch ((required.index - reported.index).abs()) {
    0 => 1,
    1 => 0.5,
    _ => 0,
  };
}

/// The terms of the score, in display order.
enum ScoreTerm { urgency, neglect, fit, timeOfDay, energyMatch, skipPenalty }

/// One candidate's score, term by term (each 0..1) with the weights used.
final class ScoreBreakdown {
  const ScoreBreakdown({
    required this.urgency,
    required this.neglect,
    required this.fit,
    required this.timeOfDay,
    required this.energyMatch,
    required this.skips,
    required this.weights,
  });

  final double urgency;
  final double neglect;
  final double fit;
  final double timeOfDay;
  final double energyMatch;

  /// Skips of the activity in the last 24 h.
  final int skips;
  final SuggesterWeights weights;

  /// The term's weighted share of [total] (negative for the skip penalty).
  double contribution(ScoreTerm term) => switch (term) {
    ScoreTerm.urgency => weights.urgency * urgency,
    ScoreTerm.neglect => weights.neglect * neglect,
    ScoreTerm.fit => weights.fit * fit,
    ScoreTerm.timeOfDay => weights.timeOfDay * timeOfDay,
    ScoreTerm.energyMatch => weights.energyMatch * energyMatch,
    ScoreTerm.skipPenalty => -weights.skipPenalty * skips,
  };

  double get total =>
      ScoreTerm.values.fold(0, (sum, t) => sum + contribution(t));

  @override
  String toString() =>
      'Score(${total.toStringAsFixed(3)}: u $urgency, n $neglect, f $fit, '
      't $timeOfDay, e $energyMatch, skips $skips)';
}

/// The preferred window used for [a]: a nudge's own window, else its
/// category's.
TimeWindow? preferredWindowOf(Activity a, Category c, AppConfig config) {
  if (a.source == ActivitySource.nudge) {
    for (final n in config.nudges) {
      if (n.id == a.refId) return n.window;
    }
  }
  return c.preferredWindow;
}

/// Scores [c] in [ctx].
ScoreBreakdown scoreCandidate(Candidate c, SuggestContext ctx) {
  final a = c.activity;
  final (done, target) = _progressOf(c, ctx);
  return ScoreBreakdown(
    urgency: urgencyScore(a.due, ctx.now),
    neglect: neglectScore(
      minutesThisWeek: done,
      weeklyTargetMin: target,
      daysIntoWeek: ctx.weekday,
    ),
    fit: fitScore(freeMin: ctx.freeMin, durationMin: c.plannedMin),
    timeOfDay: timeOfDayScore(
      preferredWindowOf(a, c.category, ctx.config),
      ctx.localTime,
    ),
    energyMatch: energyMatchScore(a.energy, ctx.energy),
    skips: ctx.recentSkips(a.id),
    weights: ctx.config.weights,
  );
}

/// Minutes this week and weekly target behind the neglect term: the
/// project's for project work, else the category's.
(int, int) _progressOf(Candidate c, SuggestContext ctx) {
  final p = c.project;
  if (c.activity.source == ActivitySource.project && p != null) {
    return (ctx.projectMinutesThisWeek(p.id), p.targetMin);
  }
  return (
    ctx.minutesThisWeek(c.activity.categoryId),
    c.category.weeklyTargetMin,
  );
}

// ---- Why chips ----

/// What a [Reason] chip is about.
enum ReasonKind {
  nudge,
  paper,
  project,
  due,
  neglect,
  fit,
  chunk,
  timeOfDay,
  energy,
  skipped,
}

/// One "why" chip: `due in 2 days`, `Reading: 1 h/8 h this week`.
final class Reason {
  const Reason(this.kind, this.text);
  final ReasonKind kind;
  final String text;

  /// True for a reason that counts against the suggestion.
  bool get negative => kind == ReasonKind.skipped;

  @override
  bool operator ==(Object other) =>
      other is Reason && other.kind == kind && other.text == text;

  @override
  int get hashCode => Object.hash(kind, text);

  @override
  String toString() => text;
}

/// A fit at least this good gets a "fits your gap" chip.
const double fitChipThreshold = 0.5;

/// The chips explaining [score]: the nudge or project first, then the
/// positive terms by weighted contribution (largest first), then the skip
/// penalty.
List<Reason> explain(Candidate c, ScoreBreakdown score, SuggestContext ctx) {
  final a = c.activity;
  final cat = c.category;
  final ranked = <(double, Reason)>[];

  if (score.urgency > 0 && a.due != null) {
    ranked.add((
      score.contribution(ScoreTerm.urgency),
      Reason(ReasonKind.due, _dueText(a.due!, ctx)),
    ));
  }
  if (score.neglect > 0) {
    final (done, target) = _progressOf(c, ctx);
    final name = a.source == ActivitySource.project
        ? c.project?.name ?? cat.name
        : cat.name;
    ranked.add((
      score.contribution(ScoreTerm.neglect),
      Reason(
        ReasonKind.neglect,
        '$name: ${formatMinutes(done)}/${formatMinutes(target)} this week',
      ),
    ));
  }
  if (c.isChunk) {
    ranked.add((
      score.contribution(ScoreTerm.fit),
      Reason(
        ReasonKind.chunk,
        'first ${formatMinutes(c.plannedMin)} of '
        '${formatMinutes(a.durationMin)}',
      ),
    ));
  } else if (score.fit >= fitChipThreshold) {
    final gap = ctx.freeMin < 60
        ? '${ctx.freeMin}-min'
        : formatMinutes(ctx.freeMin);
    ranked.add((
      score.contribution(ScoreTerm.fit),
      Reason(ReasonKind.fit, 'fits your $gap gap'),
    ));
  }
  if (score.timeOfDay > 0) {
    final w = preferredWindowOf(a, cat, ctx.config)!;
    ranked.add((
      score.contribution(ScoreTerm.timeOfDay),
      Reason(
        ReasonKind.timeOfDay,
        score.timeOfDay >= 1 ? 'best time: $w' : 'close to your best time ($w)',
      ),
    ));
  }
  if (score.energyMatch >= 1) {
    ranked.add((
      score.contribution(ScoreTerm.energyMatch),
      const Reason(ReasonKind.energy, 'matches your energy'),
    ));
  }
  // Stable: equal contributions keep the order above.
  final indexed = [for (var i = 0; i < ranked.length; i++) (i, ranked[i])]
    ..sort((x, y) {
      final by = y.$2.$1.compareTo(x.$2.$1);
      return by != 0 ? by : x.$1.compareTo(y.$1);
    });

  return [
    if (a.source == ActivitySource.nudge) _nudgeReason(a, ctx),
    ?_paperReason(a, ctx),
    if (c.project case final p?) _projectReason(p, c.gate),
    for (final (_, (_, r)) in indexed) r,
    if (score.skips > 0)
      Reason(ReasonKind.skipped, 'skipped ${score.skips}× in the last 24 h'),
  ];
}

Reason _nudgeReason(Activity a, SuggestContext ctx) {
  final period = ctx.config.nudges
      .where((n) => n.id == a.refId)
      .map((n) => n.schedule.period)
      .firstOrNull;
  return Reason(
    ReasonKind.nudge,
    period == SchedulePeriod.week
        ? 'not done yet this week'
        : 'not done yet today',
  );
}

Reason? _paperReason(Activity a, SuggestContext ctx) {
  final paper = a.paperId == null ? null : ctx.state.papers[a.paperId];
  if (paper == null) return null;
  final n = ctx.queueLength;
  return Reason(
    ReasonKind.paper,
    paper.status == PaperStatus.reading
        ? 'started, not finished'
        : n <= 1
        ? 'only paper in your queue'
        : 'next of $n in your queue',
  );
}

Reason _projectReason(Project p, ProjectGate gate) =>
    Reason(ReasonKind.project, switch (gate) {
      ProjectGate.projectDay => '${p.name} day',
      ProjectGate.urgent => '${p.name}, due soon',
      _ => p.name,
    });

String _dueText(DateTime due, SuggestContext ctx) {
  if (!due.isAfter(ctx.now)) return 'overdue';
  final d = tz.TZDateTime.from(due, ctx.zone);
  final n = tz.TZDateTime.from(ctx.now, ctx.zone);
  final days = DateTime.utc(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime.utc(n.year, n.month, n.day)).inDays;
  return switch (days) {
    0 => 'due today',
    1 => 'due tomorrow',
    _ => 'due in $days days',
  };
}

// ---- Ranking ----

/// A scored candidate, with its explanation.
final class Suggestion {
  Suggestion({
    required this.candidate,
    required this.score,
    required List<Reason> reasons,
    required this.minutesThisWeek,
  }) : reasons = List.unmodifiable(reasons);

  final Candidate candidate;
  final ScoreBreakdown score;
  final List<Reason> reasons;

  /// Focus minutes in the activity's category this week (for display).
  final int minutesThisWeek;

  Activity get activity => candidate.activity;
  Category get category => candidate.category;
  int get plannedMin => candidate.plannedMin;
  bool get isChunk => candidate.isChunk;

  @override
  String toString() => 'Suggestion(${activity.id}, $score)';
}

/// Scores below this difference count as equal.
const double _epsilon = 1e-9;

/// Concrete items before standing ones on equal scores.
int _sourceRank(ActivitySource s) => switch (s) {
  ActivitySource.task => 0,
  ActivitySource.deadline => 1,
  ActivitySource.teachingPrep => 2,
  ActivitySource.nudge => 3,
  ActivitySource.project => 4,
  ActivitySource.paper => 5,
  ActivitySource.template => 6,
  ActivitySource.manual => 7,
};

/// Orders suggestions best first. Ties (within 1e-9) go to: tasks before
/// deadlines, teaching prep, nudges, papers and templates; then the earlier
/// due date (none last); then the id. The result never depends on the order
/// of the input.
int compareSuggestions(Suggestion a, Suggestion b) {
  final diff = b.score.total - a.score.total;
  if (diff.abs() > _epsilon) return diff > 0 ? 1 : -1;
  final bySource = _sourceRank(a.activity.source)
      .compareTo(_sourceRank(b.activity.source));
  if (bySource != 0) return bySource;
  final da = a.activity.due;
  final db = b.activity.due;
  if (da != db) {
    if (da == null) return 1;
    if (db == null) return -1;
    return da.compareTo(db);
  }
  return a.activity.id.compareTo(b.activity.id);
}

/// Scores, explains and sorts [kept].
List<Suggestion> rankCandidates(Iterable<Candidate> kept, SuggestContext ctx) {
  final list = [
    for (final c in kept)
      if (scoreCandidate(c, ctx) case final s)
        Suggestion(
          candidate: c,
          score: s,
          reasons: explain(c, s, ctx),
          minutesThisWeek: ctx.minutesThisWeek(c.activity.categoryId),
        ),
  ]..sort(compareSuggestions);
  return list;
}

/// Result of [suggest].
final class SuggestionResult {
  SuggestionResult(List<Suggestion> ranked, List<Rejected> rejected)
    : ranked = List.unmodifiable(ranked),
      rejected = List.unmodifiable(rejected);

  /// Best first; empty when nothing fits.
  final List<Suggestion> ranked;

  /// Candidates the hard filters left out.
  final List<Rejected> rejected;

  Suggestion? get best => ranked.firstOrNull;
}

/// Candidates → filtered → scored: the whole suggester.
SuggestionResult suggest({
  required Iterable<TaskItem> tasks,
  required SuggestContext context,
}) {
  final filtered = filterCandidates(allCandidates(tasks, context), context);
  return SuggestionResult(
    rankCandidates(filtered.kept, context),
    filtered.rejected,
  );
}

// ---- Free time and energy now ----

/// The block containing [now] (`start ≤ now < end`), if any.
FreeBlock? currentFreeBlock(Iterable<FreeBlock> blocks, DateTime now) {
  for (final b in blocks) {
    if (!b.start.isAfter(now) && b.end.isAfter(now)) return b;
  }
  return null;
}

/// The first block starting after [now], if any.
FreeBlock? nextFreeBlock(Iterable<FreeBlock> blocks, DateTime now) {
  FreeBlock? best;
  for (final b in blocks) {
    if (b.start.isAfter(now) &&
        (best == null || b.start.isBefore(best.start))) {
      best = b;
    }
  }
  return best;
}

/// Whole minutes from [now] to the end of [block].
int freeMinutesLeft(FreeBlock block, DateTime now) =>
    block.end.difference(now).inMinutes;

/// The latest energy check-in of [now]'s local day, if any.
Energy? todaysEnergy(AppState state, DateTime now, tz.Location zone) {
  final latest = state.latestEnergy;
  if (latest == null) return null;
  final l = tz.TZDateTime.from(now, zone);
  final dayStart = utcInstant(tz.TZDateTime(zone, l.year, l.month, l.day));
  return latest.at.isBefore(dayStart) || latest.at.isAfter(now)
      ? null
      : latest.energy;
}

String _two(double x) => x.toStringAsFixed(2);

/// One line with the score and its terms (each 0..1, before weighting):
/// `score 0.83 (urgency 0.95 · neglect 1.00 · fit 0.71 · time 1.00 ·
/// energy 0.00)`, plus `· skips 1 (−0.30)` when skipped.
String describeScore(ScoreBreakdown b) {
  final terms = [
    'urgency ${_two(b.urgency)}',
    'neglect ${_two(b.neglect)}',
    'fit ${_two(b.fit)}',
    'time ${_two(b.timeOfDay)}',
    'energy ${_two(b.energyMatch)}',
    if (b.skips > 0)
      'skips ${b.skips} (−${_two(-b.contribution(ScoreTerm.skipPenalty))})',
  ];
  return 'score ${_two(b.total)} (${terms.join(' · ')})';
}
