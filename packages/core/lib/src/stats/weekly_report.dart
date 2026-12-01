/// The weekly report: Markdown text, when it is due and its notification.
library;

import 'package:timezone/timezone.dart' as tz;

import '../display.dart';
import '../log/app_state.dart';
import '../models/local_time.dart';
import '../models/nudge.dart';
import '../models/project.dart';
import '../nudges.dart';
import '../time_zones.dart';
import 'iso_week.dart';
import 'weekly_stats.dart';

/// On Sundays from this local time, the tick produces the week's report.
const LocalTime weeklyReportTime = LocalTime(18, 0);

/// How long after [weeklyReportTime] a device that was off may still
/// produce and announce the report; later, `sasa report` or the Stats
/// screen still have it.
const Duration weeklyReportLateLimit = Duration(hours: 24);

/// The week whose report [deviceId] should produce at [now], or null.
///
/// Due from Sunday at [weeklyReportTime] until [weeklyReportLateLimit]
/// later, once per device (each device tells its user; see
/// [AppState.reportGenerated]).
IsoWeek? weeklyReportDue({
  required AppState state,
  required String deviceId,
  required DateTime now,
  required tz.Location zone,
}) {
  final at = utcInstant(now);
  final l = tz.TZDateTime.from(at, zone);
  // The latest Sunday on or before today.
  var sunday = l.day - (l.weekday % 7);
  DateTime dueAt(int day) => utcInstant(
    tz.TZDateTime(
      zone,
      l.year,
      l.month,
      day,
      weeklyReportTime.hour,
      weeklyReportTime.minute,
    ),
  );
  var from = dueAt(sunday);
  if (at.isBefore(from)) {
    sunday -= 7;
    from = dueAt(sunday);
  }
  if (!at.isBefore(from.add(weeklyReportLateLimit))) return null;
  final week = IsoWeek.of(from, zone);
  return state.reportGenerated('$week', deviceId) ? null : week;
}

/// Path of [week]'s report inside the app folder [root].
String weeklyReportPath(IsoWeek week, {String root = 'Sasa'}) =>
    '$root/reports/$week.md';

/// `Mon 2 Nov – Sun 8 Nov 2026`.
String formatWeekRange(IsoWeek week) {
  final mon = week.monday;
  final sun = week.sunday;
  return mon.year == sun.year
      ? '${formatShortDate(mon)} – ${formatShortDate(sun)} ${sun.year}'
      : '${formatShortDate(mon)} ${mon.year} – '
            '${formatShortDate(sun)} ${sun.year}';
}

/// `45 %` of [actual] against [target]; `–` without a target.
String formatProgress(int actual, int target) =>
    target == 0 ? '–' : '${(actual * 100 / target).round()} %';

String _min(int m) => m == 0 ? '–' : formatMinutes(m);

String _cell(String s) => s.replaceAll('|', r'\|').replaceAll('\n', ' ');

/// Title and body of the "report ready" notification:
/// `Your week (2026-W45)` / `Focus 3 h 15 of 29 h · nudges 3 kept, 2 missed`.
(String, String) weeklyReportNotification(WeeklyStats s) {
  final parts = [
    s.targetMin == 0
        ? 'Focus ${formatMinutes(s.actualMin)}'
        : 'Focus ${formatMinutes(s.actualMin)} of '
              '${formatMinutes(s.targetMin)}',
    if (s.nudges.isNotEmpty)
      'nudges ${s.nudgesKept} kept, ${s.nudgesMissed} missed',
    if (s.papersRead.isNotEmpty)
      '${s.papersRead.length} paper${s.papersRead.length == 1 ? '' : 's'} read',
  ];
  return ('Your week (${s.week})', parts.join(' · '));
}

/// The report of [s] as Markdown, for `reports/YYYY-Www.md`.
String renderWeeklyReport(WeeklyStats s, {required tz.Location zone}) {
  final b = StringBuffer();
  final now = tz.TZDateTime.from(s.now, zone);
  b
    ..writeln('# Week ${s.week}')
    ..writeln()
    ..writeln(
      '${formatWeekRange(s.week)} · generated '
      '${formatShortDate(DateTime.utc(now.year, now.month, now.day))} '
      '${formatClock(s.now, zone)}'
      '${s.isComplete ? '' : ' (week in progress)'}',
    )
    ..writeln();

  // Summary.
  b
    ..writeln('## Summary')
    ..writeln()
    ..writeln(
      '- Focus time: ${formatMinutes(s.actualMin)} in ${s.sessions} '
      'session${s.sessions == 1 ? '' : 's'}'
      '${s.targetMin == 0 ? '' : ' (target ${formatMinutes(s.targetMin)}, '
                '${formatProgress(s.actualMin, s.targetMin)})'}',
    )
    ..writeln(
      s.plannedKnown
          ? '- Planned in the calendar: ${formatMinutes(s.plannedMin)}'
                '${s.unclassifiedPlannedMin == 0 ? '' : ' (and '
                          '${formatMinutes(s.unclassifiedPlannedMin)} '
                          'unclassified)'}'
          : '- Planned in the calendar: unknown (the calendar could not be '
                'loaded)',
    );
  if (s.nudges.isNotEmpty) {
    b.writeln(
      '- Nudges: ${s.nudgesKept} kept, ${s.nudgesMissed} missed'
      '${s.nudgesOpen == 0 ? '' : ', ${s.nudgesOpen} still open'}',
    );
  }
  b
    ..writeln('- Papers read: ${s.papersRead.length}')
    ..writeln();

  // Categories.
  final rows = [
    for (final c in s.categories)
      if (c.plannedMin > 0 || c.actualMin > 0 || c.targetMin > 0) c,
  ];
  b
    ..writeln('## Time by category')
    ..writeln()
    ..writeln('| Category | Planned | Actual | Target | Done |')
    ..writeln('|---|--:|--:|--:|--:|');
  String planned(int m) => s.plannedKnown ? _min(m) : '?';
  for (final c in rows) {
    b.writeln(
      '| ${_cell(c.name)} | ${planned(c.plannedMin)} | ${_min(c.actualMin)} '
      '| ${_min(c.targetMin)} | ${formatProgress(c.actualMin, c.targetMin)} |',
    );
  }
  b
    ..writeln(
      '| **Total** | ${planned(s.plannedMin)} | ${_min(s.actualMin)} '
      '| ${_min(s.targetMin)} | ${formatProgress(s.actualMin, s.targetMin)} |',
    )
    ..writeln()
    ..writeln(
      'Planned: calendar events matched by a rule. Actual: focus sessions, '
      'completed or abandoned.',
    )
    ..writeln();

  // Projects.
  if (s.projects.isNotEmpty) {
    b
      ..writeln('## Time by project')
      ..writeln()
      ..writeln('| Project | Actual | Target | Done | Sessions |')
      ..writeln('|---|--:|--:|--:|--:|');
    int sum(int Function(ProjectStats) f) =>
        s.projects.fold(0, (a, p) => a + f(p));
    String count(int n) => n == 0 ? '–' : '$n';
    for (final p in s.projects) {
      b.writeln(
        '| ${p.projectId == null ? '*${p.name}*' : _cell(p.name)} '
        '| ${_min(p.actualMin)} | ${_min(p.targetMin)} '
        '| ${formatProgress(p.actualMin, p.targetMin)} '
        '| ${count(p.sessions)} |',
      );
    }
    final actual = sum((p) => p.actualMin);
    final target = sum((p) => p.targetMin);
    b
      ..writeln(
        '| **Total** | ${_min(actual)} | ${_min(target)} '
        '| ${formatProgress(actual, target)} '
        '| ${count(sum((p) => p.sessions))} |',
      )
      ..writeln()
      ..writeln(
        'Target: the time set for each project, by default '
        '${_min(projectDayTargetMin)} per project day.',
      )
      ..writeln();
  }

  // Days.
  b
    ..writeln('## Day by day')
    ..writeln()
    ..writeln(
      '| | ${[for (final d in s.days) weekdayShort(d.date.weekday)].join(' | ')} |',
    )
    ..writeln('|---|${List.filled(7, '--:').join('|')}|')
    ..writeln(
      '| Sessions | '
      '${[for (final d in s.days) d.sessions == 0 ? '–' : '${d.sessions}'].join(' | ')} |',
    );
  for (final c in s.categories) {
    if (!s.days.any((d) => d.minutes.containsKey(c.categoryId))) continue;
    b.writeln(
      '| ${_cell(c.name)} | '
      '${[for (final d in s.days) _min(d.minutes[c.categoryId] ?? 0)].join(' | ')} |',
    );
  }
  b
    ..writeln(
      '| **Total** | '
      '${[for (final d in s.days) _min(d.totalMin)].join(' | ')} |',
    )
    ..writeln();

  // Nudges.
  if (s.nudges.isNotEmpty) {
    b
      ..writeln('## Nudges')
      ..writeln();
    for (final n in s.nudges) {
      b.writeln(
        '- **${n.nudge.title}** (${describeNudge(n.nudge)}): '
        '${_nudgeLine(n)}',
      );
    }
    b.writeln();
  }

  // Papers.
  if (s.papersRead.isNotEmpty) {
    b
      ..writeln('## Papers read')
      ..writeln();
    for (final p in s.papersRead) {
      final id = p.doi != null
          ? ' (doi:${p.doi})'
          : p.arxivId != null
          ? ' (arXiv:${p.arxivId})'
          : '';
      b.writeln('- ${p.title}$id');
    }
    b.writeln();
  }
  return '${b.toString().trimRight()}\n';
}

String _mark(NudgeOutcome o) => switch (o) {
  NudgeOutcome.kept => 'kept',
  NudgeOutcome.missed => 'missed',
  NudgeOutcome.open => 'open',
};

String _nudgeLine(NudgeStats n) {
  if (n.periods.isEmpty) return 'not due this week';
  if (n.nudge.schedule.period == SchedulePeriod.week) {
    final p = n.periods.single;
    return '${_mark(p.outcome)} (${formatMinutes(p.doneMin)} of '
        '${formatMinutes(n.nudge.minMinutes)})';
  }
  final counts = [
    '${n.kept} kept',
    '${n.missed} missed',
    if (n.open > 0) '${n.open} open',
  ].join(', ');
  final days = [
    for (final p in n.periods)
      '${weekdayShort(p.date.weekday)} ${_mark(p.outcome)}',
  ].join(' · ');
  return '$counts ($days)';
}
