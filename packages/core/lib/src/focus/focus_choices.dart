/// What a focus session can be started on directly, without "I'm free":
/// open tasks, queued papers, the routines (templates), or something typed
/// in. No free-time or energy filter: the user already knows what to do.
library;

import '../config/app_config.dart';
import '../log/app_state.dart';
import '../models/activity.dart';
import '../models/category.dart';
import '../models/project.dart';
import '../models/task_item.dart';
import '../reading/reading_queue.dart';
import '../suggester/suggester.dart';

/// Lengths offered for a focus session, in minutes.
const List<int> focusDurationPresets = [15, 25, 45, 60, 90];

/// Where a [FocusChoice] comes from, in display order.
enum FocusChoiceKind { task, project, paper, routine }

/// Something a focus session can be started on.
final class FocusChoice {
  const FocusChoice(this.activity, this.kind, this.category);

  final Activity activity;
  final FocusChoiceKind kind;
  final Category category;

  @override
  String toString() => 'FocusChoice(${activity.id})';
}

/// Every choice: tasks (earliest due first, undated last), then projects
/// (those of [weekday] first; 1 = Monday), then papers in queue order,
/// then routines in config order.
///
/// Tasks are those a rule classifies, not done, and not in a project on
/// hold. Projects are the active ones a rule names (see [projectWork]),
/// whatever their weekly time so far. Papers are read in the category of
/// the first template (else nudge) that takes papers from the queue;
/// without one they are left out.
/// Routines are the templates that do not take papers (the papers are
/// listed one by one instead).
List<FocusChoice> focusChoices({
  required Iterable<TaskItem> tasks,
  required AppConfig config,
  required AppState state,
  required int weekday,
}) {
  final out = <FocusChoice>[];

  final taskChoices = <FocusChoice>[
    for (final a in taskCandidates(tasks, config))
      if (config.categoryById(a.categoryId) case final c?)
        if (config.projectById(a.projectId)?.onHold != true)
          FocusChoice(a, FocusChoiceKind.task, c),
  ];
  taskChoices.sort((x, y) {
    final a = x.activity.due, b = y.activity.due;
    if (a != null && b != null && a != b) return a.compareTo(b);
    if ((a == null) != (b == null)) return a == null ? 1 : -1;
    return x.activity.title.compareTo(y.activity.title);
  });
  out.addAll(taskChoices);

  final active = [
    for (final p in config.projects)
      if (!p.onHold) p,
  ];
  for (final p in [
    for (final p in active)
      if (p.weekdays.contains(weekday)) p,
    for (final p in active)
      if (!p.weekdays.contains(weekday)) p,
  ]) {
    if (projectWork(config, p) case final w?) {
      out.add(
        FocusChoice(projectActivity(p, w), FocusChoiceKind.project, w.category),
      );
    }
  }

  if (_paperReading(config) case (final category, final minutes)) {
    for (final p in readingQueue(state)) {
      out.add(
        FocusChoice(
          Activity(
            id: 'paper:${p.paperId}',
            title: paperActivityTitle(p),
            categoryId: category.id,
            durationMin: minutes,
            energy: category.defaultEnergy,
            source: ActivitySource.paper,
            refId: p.paperId,
            paperId: p.paperId,
          ),
          FocusChoiceKind.paper,
          category,
        ),
      );
    }
  }

  final routines = {
    for (final t in config.templates)
      if (!t.paperQueue) t.id,
  };
  for (final a in templateCandidates(config)) {
    if (!routines.contains(a.refId)) continue;
    out.add(
      FocusChoice(
        a,
        FocusChoiceKind.routine,
        config.categoryById(a.categoryId)!,
      ),
    );
  }
  return out;
}

/// Category and length for reading a paper: from the first template, else
/// nudge, that takes papers from the queue and whose category exists.
(Category, int)? _paperReading(AppConfig config) {
  for (final t in config.templates) {
    if (!t.paperQueue) continue;
    if (config.categoryById(t.categoryId) case final c?) {
      return (c, t.durationMin);
    }
  }
  for (final n in config.nudges) {
    if (!n.paperQueue) continue;
    if (config.categoryById(n.categoryId) case final c?) {
      return (c, n.durationMin);
    }
  }
  return null;
}

/// The [choices] whose title or category name contains [query], case
/// ignored; all of them for a blank query.
List<FocusChoice> searchFocusChoices(List<FocusChoice> choices, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return choices;
  return [
    for (final c in choices)
      if (c.activity.title.toLowerCase().contains(q) ||
          c.category.name.toLowerCase().contains(q))
        c,
  ];
}

/// An activity typed in by the user: [title] (the category name when
/// blank) in [category], with its default length and energy, for
/// [project] if given. [id] makes it unique (a fresh UUID).
Activity manualFocusActivity({
  required String id,
  required String title,
  required Category category,
  Project? project,
}) {
  final t = title.trim().replaceAll(RegExp(r'\s+'), ' ');
  return Activity(
    id: 'manual:$id',
    title: t.isEmpty ? category.name : t,
    categoryId: category.id,
    durationMin: category.defaultDurationMin,
    energy: category.defaultEnergy,
    source: ActivitySource.manual,
    projectId: project?.id,
  );
}

/// The lengths to offer for an activity of [defaultMin]: the presets plus
/// [defaultMin] itself, ascending.
List<int> focusDurations(int defaultMin) =>
    {...focusDurationPresets, if (defaultMin > 0) defaultMin}.toList()..sort();
