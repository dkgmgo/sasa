/// Project days: which projects the user works on today, and whether a
/// project's task may be suggested now.
library;

import 'package:timezone/timezone.dart' as tz;

import 'config/app_config.dart';
import 'models/project.dart';

/// A task of a project that is not today's is still suggested when it is
/// due within this long (or overdue).
const Duration projectUrgentWithin = Duration(days: 2);

/// Active (not on hold) projects that have [weekday] (1 = Monday … 7 =
/// Sunday) as one of their days, in config order.
List<Project> projectsOn(AppConfig config, int weekday) => [
  for (final p in config.projects)
    if (!p.onHold && p.weekdays.contains(weekday)) p,
];

/// Whether, and why, a task of a project may be suggested.
enum ProjectGate {
  /// No project, or no project has today as its day.
  open,

  /// Today is one of the project's days.
  projectDay,

  /// Another project's day, but the task is due soon.
  urgent,

  /// Another project's day: left out.
  notToday,

  /// The project is on hold: left out.
  onHold,
}

/// The gate for a task of [project] (null: none) due at [due], when
/// [today] are the projects of the day (see [projectsOn]).
///
/// On-hold projects are never suggested. On a day given to some projects,
/// the others wait unless the task is due within [projectUrgentWithin]. On
/// a day given to no project, every active project is open.
ProjectGate projectGate({
  required Project? project,
  required List<Project> today,
  required DateTime? due,
  required DateTime now,
}) {
  if (project == null) return ProjectGate.open;
  if (project.onHold) return ProjectGate.onHold;
  if (today.isEmpty) return ProjectGate.open;
  if (today.any((p) => p.id == project.id)) return ProjectGate.projectDay;
  if (due != null && !due.isAfter(now.add(projectUrgentWithin))) {
    return ProjectGate.urgent;
  }
  return ProjectGate.notToday;
}

/// Calendar days from the local date of [now] in [zone] to [date] (a UTC
/// midnight calendar date); negative once it has passed.
int daysUntil(DateTime date, DateTime now, tz.Location zone) {
  final l = tz.TZDateTime.from(now, zone);
  final today = DateTime.utc(l.year, l.month, l.day);
  final target = DateTime.utc(date.year, date.month, date.day);
  // Both are UTC midnights: no DST in between, whole days only.
  return target.difference(today).inDays;
}

/// `deadline in 12 days`, `deadline tomorrow`, `deadline passed 4 days ago`.
String deadlineText(int days) => switch (days) {
  0 => 'deadline today',
  1 => 'deadline tomorrow',
  -1 => 'deadline passed yesterday',
  < 0 => 'deadline passed ${-days} days ago',
  _ => 'deadline in $days days',
};
