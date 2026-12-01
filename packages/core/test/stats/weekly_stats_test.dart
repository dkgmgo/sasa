import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

var _seq = 0;

LogEvent ev(DateTime ts, EventPayload p, {String device = 'linux-1'}) =>
    LogEvent(
      id: 'w${_seq++}',
      ts: ts,
      device: device,
      type: p.type,
      v: eventSchemaVersion,
      data: p.toJson(),
    );

/// An ended session of [minutes] in [cat] from [start].
LogEvent session(
  DateTime start,
  int minutes,
  String cat, {
  bool completed = true,
  String activityId = 'x',
  String? projectId,
}) {
  final end = start.add(Duration(minutes: minutes));
  final id = 's${_seq++}';
  return ev(
    end,
    completed
        ? SessionCompleted(
            sessionId: id,
            activityId: activityId,
            categoryId: cat,
            start: start,
            end: end,
            projectId: projectId,
          )
        : SessionAbandoned(
            sessionId: id,
            activityId: activityId,
            categoryId: cat,
            start: start,
            end: end,
            projectId: projectId,
          ),
  );
}

void main() {
  final clock = FakeClock(p(2026, 11, 1));
  final config = AppConfig.defaults(clock: clock).copyWith(
    rules: const [
      MappingRule(
        field: MatchField.calendar,
        pattern: 'Cours',
        categoryId: 'teaching',
      ),
      MappingRule(
        field: MatchField.titleRegex,
        pattern: 'Reading group',
        categoryId: 'reading',
      ),
    ],
  );
  // 2026-W45: Monday 2 – Sunday 8 November (no DST change).
  final w45 = IsoWeek(2026, 45);

  WeeklyStats stats({
    List<LogEvent> log = const [],
    List<CalEvent>? events = const [],
    DateTime? now,
    IsoWeek? week,
    AppConfig? cfg,
  }) => computeWeeklyStats(
    config: cfg ?? config,
    state: AppState.fold(log),
    events: events,
    week: week ?? w45,
    now: now ?? p(2026, 11, 9, 8),
    zone: paris,
  );

  CategoryStats row(WeeklyStats s, String id) =>
      s.categories.firstWhere((c) => c.categoryId == id);

  group('planned', () {
    test('sums categorised timed events inside the week', () {
      final s = stats(
        events: [
          event(
            p(2026, 11, 2, 9),
            p(2026, 11, 2, 11),
            calendarName: 'Cours',
            title: 'TP Réseaux',
          ),
          event(
            p(2026, 11, 4, 14),
            p(2026, 11, 4, 15, 30),
            title: 'Reading group',
          ),
        ],
      );
      expect(s.plannedKnown, isTrue);
      expect(row(s, 'teaching').plannedMin, 120);
      expect(row(s, 'reading').plannedMin, 90);
      expect(row(s, 'research').plannedMin, 0);
      expect(s.plannedMin, 210);
    });

    test('clips events at the week bounds and ignores other weeks', () {
      final s = stats(
        events: [
          // Sunday 23:00 → Monday 01:00 of the next week: 1 h counts.
          event(p(2026, 11, 8, 23), p(2026, 11, 9, 1), calendarName: 'Cours'),
          // Sunday before the week: nothing.
          event(p(2026, 11, 1, 9), p(2026, 11, 1, 10), calendarName: 'Cours'),
        ],
      );
      expect(row(s, 'teaching').plannedMin, 60);
    });

    test('overlapping events of one category count once', () {
      final s = stats(
        events: [
          event(
            p(2026, 11, 3, 10),
            p(2026, 11, 3, 11),
            uid: 'a',
            calendarName: 'Cours',
          ),
          event(
            p(2026, 11, 3, 10, 30),
            p(2026, 11, 3, 11, 30),
            uid: 'b',
            calendarName: 'Cours',
          ),
        ],
      );
      expect(row(s, 'teaching').plannedMin, 90);
    });

    test('all-day events are left out; unclassified time is kept apart', () {
      final s = stats(
        events: [
          CalEvent(
            uid: 'conf',
            title: 'Conference',
            start: DateTime.utc(2026, 11, 3),
            end: DateTime.utc(2026, 11, 4),
            allDay: true,
            busy: true,
            calendarName: 'Cours',
          ),
          event(p(2026, 11, 5, 14), p(2026, 11, 5, 15), title: 'Dentist'),
        ],
      );
      expect(row(s, 'teaching').plannedMin, 0);
      expect(s.unclassifiedPlannedMin, 60);
    });

    test('unknown when the calendar could not be loaded', () {
      final s = stats(events: null);
      expect(s.plannedKnown, isFalse);
      expect(s.plannedMin, 0);
    });
  });

  group('actual', () {
    test('sums ended sessions per category, abandoned ones included', () {
      final s = stats(
        log: [
          session(p(2026, 11, 2, 9), 45, 'reading'),
          session(p(2026, 11, 3, 9), 30, 'reading', completed: false),
          session(p(2026, 11, 4, 14), 90, 'research'),
          // Previous week.
          session(p(2026, 11, 1, 9), 60, 'reading'),
        ],
      );
      expect(row(s, 'reading').actualMin, 75);
      expect(row(s, 'reading').sessions, 2);
      expect(row(s, 'research').actualMin, 90);
      expect(s.actualMin, 165);
      expect(s.sessions, 3);
    });

    test('a running session is not counted yet', () {
      final s = stats(
        log: [
          ev(
            p(2026, 11, 4, 9),
            SessionStarted(
              sessionId: 'run',
              activityId: 'x',
              categoryId: 'reading',
              plannedMin: 45,
              start: p(2026, 11, 4, 9),
            ),
          ),
        ],
        now: p(2026, 11, 4, 9, 30),
      );
      expect(row(s, 'reading').actualMin, 0);
    });

    test('a session in a deleted category gets a row of its own', () {
      final s = stats(log: [session(p(2026, 11, 5, 9), 20, 'old-cat')]);
      final r = row(s, 'old-cat');
      expect(r.category, isNull);
      expect(r.name, 'old-cat');
      expect(r.actualMin, 20);
      expect(r.targetMin, 0);
      // Configured categories first, in their order.
      expect(s.categories.map((c) => c.categoryId), [
        ...config.categories.map((c) => c.id),
        'old-cat',
      ]);
    });

    test('targets come from the categories', () {
      final s = stats();
      expect(row(s, 'reading').targetMin, 8 * 60);
      expect(row(s, 'teaching').targetMin, 0);
      expect(row(s, 'reading').progress, 0);
      expect(row(s, 'teaching').progress, isNull);
      expect(
        s.targetMin,
        config.categories.fold(0, (a, c) => a + c.weeklyTargetMin),
      );
    });
  });

  group('days', () {
    test('seven local days with sessions and minutes per category', () {
      final s = stats(
        log: [
          session(p(2026, 11, 2, 9), 45, 'reading'),
          session(p(2026, 11, 2, 14), 60, 'research'),
          // Friday 23:30 → Saturday 00:30: split across the two days,
          // counted as a Friday session.
          session(p(2026, 11, 6, 23, 30), 60, 'research'),
        ],
      );
      expect(s.days.map((d) => d.date), [
        for (var d = 2; d <= 8; d++) DateTime.utc(2026, 11, d),
      ]);
      final mon = s.days[0];
      expect(mon.sessions, 2);
      expect(mon.minutes, {'reading': 45, 'research': 60});
      expect(mon.totalMin, 105);
      expect(s.days[4].sessions, 1);
      expect(s.days[4].minutes, {'research': 30});
      expect(s.days[5].sessions, 0);
      expect(s.days[5].minutes, {'research': 30});
      expect(s.days[6].totalMin, 0);
    });

    test('a 25-hour day (clocks go back) is still one day', () {
      // 2026-W43: Sunday 25 October has 25 hours in Paris.
      final s = stats(
        week: IsoWeek(2026, 43),
        now: p(2026, 10, 27),
        log: [session(p(2026, 10, 25, 23, 30), 20, 'reading')],
      );
      expect(s.days, hasLength(7));
      expect(s.days[6].date, DateTime.utc(2026, 10, 25));
      expect(s.days[6].minutes, {'reading': 20});
      expect(s.end.difference(s.start), const Duration(days: 7, hours: 1));
    });
  });

  group('nudges', () {
    NudgeStats nudge(WeeklyStats s, String id) =>
        s.nudges.firstWhere((n) => n.nudge.id == id);

    test('a daily nudge is kept or missed on each scheduled day', () {
      final s = stats(
        log: [
          session(p(2026, 11, 2, 9), 45, 'reading'), // Mon kept
          session(p(2026, 11, 3, 9), 20, 'reading'), // Tue 20 < 30: missed
          session(p(2026, 11, 4, 20), 30, 'reading'), // Wed kept, late
          // Thu nothing: missed. Fri kept by two short sessions.
          session(p(2026, 11, 6, 9), 15, 'reading'),
          session(p(2026, 11, 6, 16), 15, 'reading'),
          // Saturday is not a scheduled day.
          session(p(2026, 11, 7, 9), 60, 'reading'),
        ],
      );
      final n = nudge(s, 'read-paper');
      expect(n.periods.map((x) => x.outcome), [
        NudgeOutcome.kept,
        NudgeOutcome.missed,
        NudgeOutcome.kept,
        NudgeOutcome.missed,
        NudgeOutcome.kept,
      ]);
      expect(n.periods.map((x) => x.date.day), [2, 3, 4, 5, 6]);
      expect(n.periods[1].doneMin, 20);
      expect((n.kept, n.missed, n.open), (3, 2, 0));
    });

    test('a weekly nudge has one period for the whole week', () {
      final kept = stats(log: [session(p(2026, 11, 3, 20), 50, 'writing')]);
      final k = nudge(kept, 'write-blog');
      expect(k.periods, hasLength(1));
      expect(k.periods.single.date, DateTime.utc(2026, 11, 2));
      expect(k.periods.single.outcome, NudgeOutcome.kept);

      final missed = stats(log: [session(p(2026, 11, 8, 15), 30, 'writing')]);
      expect(
        nudge(missed, 'write-blog').periods.single.outcome,
        NudgeOutcome.missed,
      );
    });

    test('in the current week, today and the week stay open', () {
      // Wednesday 4 November, 12:00.
      final s = stats(
        now: p(2026, 11, 4, 12),
        log: [session(p(2026, 11, 2, 9), 45, 'reading')],
      );
      final read = nudge(s, 'read-paper');
      // Thursday and Friday have not come yet: not listed.
      expect(read.periods.map((x) => x.outcome), [
        NudgeOutcome.kept,
        NudgeOutcome.missed,
        NudgeOutcome.open,
      ]);
      expect(nudge(s, 'write-blog').periods.single.outcome, NudgeOutcome.open);
      expect(s.isComplete, isFalse);
    });

    test('a dismissed nudge still counts as missed', () {
      final s = stats(
        log: [
          ev(
            p(2026, 11, 2, 9, 30),
            const NudgeDismissed(nudgeId: 'read-paper'),
          ),
        ],
      );
      expect(nudge(s, 'read-paper').periods.first.outcome, NudgeOutcome.missed);
    });

    test('nudges whose category is gone are left out', () {
      final cfg = config.copyWith(
        categories: config.categories.where((c) => c.id != 'writing').toList(),
      );
      final s = stats(cfg: cfg);
      expect(s.nudges.map((n) => n.nudge.id), ['read-paper']);
    });

    test('a future week has no periods', () {
      final s = stats(week: IsoWeek(2026, 47));
      expect(s.nudges.every((n) => n.periods.isEmpty), isTrue);
      expect(s.nudgesKept, 0);
      expect(s.nudgesMissed, 0);
    });
  });

  group('projects', () {
    // Two days: 8 h a week by default.
    final thesis = Project(
      id: 'thesis',
      name: 'Thesis',
      color: '#336699',
      weekdays: {DateTime.monday, DateTime.tuesday},
    );
    // Set by hand.
    final app = Project(
      id: 'app',
      name: 'Sasa app',
      color: '#993366',
      weekdays: {DateTime.friday},
      weeklyTargetMin: 90,
    );
    final paused = Project(
      id: 'paused',
      name: 'Paused',
      color: '#666666',
      weekdays: {DateTime.monday},
      onHold: true,
    );
    final withProjects = config.copyWith(
      projects: [thesis, app, paused],
      rules: [
        ...config.rules,
        const MappingRule(
          field: MatchField.titleRegex,
          pattern: 'Thesis',
          categoryId: 'research',
          projectId: 'thesis',
        ),
        const MappingRule(
          field: MatchField.list,
          pattern: 'App',
          categoryId: 'research',
          projectId: 'app',
        ),
      ],
    );

    ProjectStats? prow(WeeklyStats s, String? id) =>
        s.projects.where((r) => r.projectId == id).firstOrNull;

    test('actual from the logged project, against its weekly time', () {
      final s = stats(
        cfg: withProjects,
        // The calendar plays no part for projects.
        events: [
          event(p(2026, 11, 2, 9), p(2026, 11, 2, 11), title: 'Thesis: ch. 2'),
        ],
        log: [
          session(p(2026, 11, 2, 14), 50, 'research', projectId: 'thesis'),
          session(p(2026, 11, 4, 9), 25, 'research', projectId: 'thesis'),
          session(p(2026, 11, 5, 9), 45, 'research', projectId: 'app'),
          session(p(2026, 11, 5, 14), 30, 'reading'),
        ],
      );
      final t = prow(s, 'thesis')!;
      expect((t.actualMin, t.sessions, t.targetMin), (75, 2, 480));
      final a = prow(s, 'app')!;
      expect((a.actualMin, a.targetMin, a.progress), (45, 90, 0.5));
      final none = prow(s, null)!;
      expect(none.name, 'No project');
      expect((none.actualMin, none.sessions, none.targetMin), (30, 1, 0));
      expect(none.progress, isNull);
      expect(
        [for (final r in s.projects) r.name],
        ['Thesis', 'Sasa app', 'No project'],
      );
    });

    test('a project on hold has no target', () {
      final s = stats(
        cfg: withProjects,
        log: [session(p(2026, 11, 2, 9), 20, 'research', projectId: 'paused')],
      );
      expect(prow(s, 'paused')!.targetMin, 0);
    });

    test('no rows at all without projects', () {
      final s = stats(log: [session(p(2026, 11, 2, 9), 20, 'research')]);
      expect(s.projects, isEmpty);
    });

    test('projects without time are listed, unless on hold', () {
      final s = stats(cfg: withProjects);
      expect([for (final r in s.projects) r.projectId], ['thesis', 'app']);
      final s2 = stats(
        cfg: withProjects,
        log: [
          session(p(2026, 11, 2, 9), 20, 'research', projectId: 'paused'),
          session(p(2026, 11, 2, 10), 15, 'research', projectId: 'gone'),
        ],
      );
      expect(
        [for (final r in s2.projects) r.name],
        ['Thesis', 'Sasa app', 'Paused', 'gone'],
      );
    });

    test('an older task session takes the project of its task rule', () {
      final log = [
        session(
          p(2026, 11, 2, 9),
          45,
          'research',
          activityId: taskActivityId('t1'),
        ),
        // Its task is gone: no project.
        session(
          p(2026, 11, 2, 10),
          10,
          'research',
          activityId: taskActivityId('t2'),
        ),
        // A logged project wins over the task's rule.
        session(
          p(2026, 11, 2, 11),
          5,
          'research',
          activityId: taskActivityId('t1'),
          projectId: 'thesis',
        ),
      ];
      WeeklyStats run(List<TaskItem> tasks) => computeWeeklyStats(
        config: withProjects,
        state: AppState.fold(log),
        events: const [],
        tasks: tasks,
        week: w45,
        now: p(2026, 11, 9, 8),
        zone: paris,
      );

      final withTask = run([
        TaskItem(
          uid: 't1',
          title: 'Fix sync',
          listName: 'App',
          tags: const [],
          completed: true,
        ),
      ]);
      expect(prow(withTask, 'app')!.actualMin, 45);
      expect(prow(withTask, 'thesis')!.actualMin, 5);
      expect(prow(withTask, null)!.actualMin, 10);

      bool needs(List<LogEvent> l, {AppConfig? cfg}) => weekNeedsTasks(
        config: cfg ?? withProjects,
        state: AppState.fold(l),
        week: w45,
        zone: paris,
      );
      expect(needs(log), isTrue);
      expect(needs(log, cfg: config), isFalse, reason: 'no projects');
      expect(needs([log.last]), isFalse, reason: 'project logged');
      expect(needs([session(p(2026, 11, 2, 9), 5, 'research')]), isFalse);
      expect(
        weekNeedsTasks(
          config: withProjects,
          state: AppState.fold(log),
          week: w45.next,
          zone: paris,
        ),
        isFalse,
        reason: 'another week',
      );

      final noTasks = run(const []);
      expect(prow(noTasks, 'app')!.actualMin, 0);
      expect(prow(noTasks, null)!.actualMin, 55);
    });
  });

  test('papers marked read during the week', () {
    final s = stats(
      log: [
        ev(
          p(2026, 10, 20),
          const PaperAdded(paperId: 'a', title: 'Paper A', source: 'manual'),
        ),
        ev(
          p(2026, 10, 20),
          const PaperAdded(paperId: 'b', title: 'Paper B', source: 'manual'),
        ),
        ev(
          p(2026, 10, 20),
          const PaperAdded(paperId: 'c', title: 'Paper C', source: 'manual'),
        ),
        ev(
          p(2026, 11, 3, 10),
          const PaperStatusChanged(paperId: 'a', status: PaperStatus.read),
        ),
        ev(
          p(2026, 11, 4, 10),
          const PaperStatusChanged(paperId: 'b', status: PaperStatus.reading),
        ),
        ev(
          p(2026, 10, 30, 10),
          const PaperStatusChanged(paperId: 'c', status: PaperStatus.read),
        ),
      ],
    );
    expect(s.papersRead.map((x) => x.title), ['Paper A']);
  });

  test('week bounds and completeness', () {
    final s = stats();
    expect(s.week, w45);
    expect(s.start, p(2026, 11, 2));
    expect(s.end, p(2026, 11, 9));
    expect(s.isComplete, isTrue);
  });
}
