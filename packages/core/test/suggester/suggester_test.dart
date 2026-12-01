import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

var _seq = 0;

LogEvent ev(DateTime ts, EventPayload p) => LogEvent(
  id: 'e${_seq++}',
  ts: ts,
  device: 'linux-1',
  type: p.type,
  v: eventSchemaVersion,
  data: p.toJson(),
);

/// A completed (or abandoned) session of [minutes] in [cat] from [start].
LogEvent session(
  DateTime start,
  int minutes,
  String cat, {
  bool completed = true,
  String activityId = 'x',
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
          )
        : SessionAbandoned(
            sessionId: id,
            activityId: activityId,
            categoryId: cat,
            start: start,
            end: end,
          ),
  );
}

LogEvent skip(DateTime at, String activityId, [String cat = 'research']) =>
    ev(at, SuggestionSkipped(activityId: activityId, categoryId: cat));

TaskItem task(
  String uid, {
  String list = 'PhD',
  DateTime? due,
  bool completed = false,
  String? title,
}) => TaskItem(
  uid: uid,
  title: title ?? 'Task $uid',
  listName: list,
  tags: const [],
  due: due,
  completed: completed,
);

void main() {
  // Wednesday 11 November 2026, 10:00 in Paris: third day of the week.
  final now = p(2026, 11, 11, 10);
  final base = AppConfig.defaults(clock: FakeClock(now)).copyWith(
    nudges: const [],
    rules: const [
      MappingRule(
        field: MatchField.list,
        pattern: 'PhD',
        categoryId: 'research',
      ),
      MappingRule(
        field: MatchField.list,
        pattern: 'Long',
        categoryId: 'writing',
        durationMin: 120,
        minChunkMin: 30,
      ),
    ],
  );
  Category cat(String id) => base.categoryById(id)!;

  SuggestContext ctx({
    AppConfig? config,
    List<LogEvent> events = const [],
    DateTime? at,
    int freeMin = 60,
    Energy? energy,
  }) => SuggestContext(
    config: config ?? base,
    state: AppState.fold(events),
    now: at ?? now,
    zone: paris,
    freeMin: freeMin,
    energy: energy,
  );

  group('score terms', () {
    test('urgency: none, overdue, due, beyond a week', () {
      expect(urgencyScore(null, now), 0);
      expect(urgencyScore(now.subtract(const Duration(minutes: 1)), now), 1);
      expect(urgencyScore(now, now), 1);
      expect(
        urgencyScore(now.add(const Duration(hours: 24)), now),
        closeTo(1 - 24 / 168, 1e-9),
      );
      expect(
        urgencyScore(now.add(const Duration(hours: 84)), now),
        closeTo(0.5, 1e-9),
      );
      expect(urgencyScore(now.add(const Duration(hours: 168)), now), 0);
      expect(urgencyScore(now.add(const Duration(days: 30)), now), 0);
    });

    test('neglect: prorated target, clamped', () {
      // Target 7 h, 3 days in: prorated 3 h.
      expect(
        neglectScore(minutesThisWeek: 0, weeklyTargetMin: 420, daysIntoWeek: 3),
        1,
      );
      expect(
        neglectScore(
          minutesThisWeek: 90,
          weeklyTargetMin: 420,
          daysIntoWeek: 3,
        ),
        closeTo(0.5, 1e-9),
      );
      expect(
        neglectScore(
          minutesThisWeek: 180,
          weeklyTargetMin: 420,
          daysIntoWeek: 3,
        ),
        0,
      );
      expect(
        neglectScore(
          minutesThisWeek: 500,
          weeklyTargetMin: 420,
          daysIntoWeek: 3,
        ),
        0,
      );
      // Monday: a seventh of the target is already due.
      expect(
        neglectScore(
          minutesThisWeek: 30,
          weeklyTargetMin: 420,
          daysIntoWeek: 1,
        ),
        closeTo(0.5, 1e-9),
      );
    });

    test('neglect: no target means never neglected', () {
      expect(
        neglectScore(minutesThisWeek: 0, weeklyTargetMin: 0, daysIntoWeek: 5),
        0,
      );
    });

    test('fit: exact, partial, no free time', () {
      expect(fitScore(freeMin: 60, durationMin: 60), 1);
      expect(fitScore(freeMin: 60, durationMin: 45), closeTo(0.75, 1e-9));
      expect(fitScore(freeMin: 100, durationMin: 20), closeTo(0.2, 1e-9));
      expect(fitScore(freeMin: 0, durationMin: 20), 0);
    });

    test('time of day: inside, near (≤ 60 min either side), far', () {
      final window = w('09:00', '12:00');
      expect(timeOfDayScore(null, const LocalTime(10, 0)), 0);
      expect(timeOfDayScore(window, const LocalTime(9, 0)), 1);
      expect(timeOfDayScore(window, const LocalTime(11, 59)), 1);
      expect(timeOfDayScore(window, const LocalTime(12, 0)), 0.5);
      expect(timeOfDayScore(window, const LocalTime(8, 0)), 0.5);
      expect(timeOfDayScore(window, const LocalTime(7, 59)), 0);
      expect(timeOfDayScore(window, const LocalTime(13, 0)), 0.5);
      expect(timeOfDayScore(window, const LocalTime(13, 1)), 0);
    });

    test('energy match: exact, one apart, two apart, not reported', () {
      expect(energyMatchScore(Energy.high, null), 0);
      expect(energyMatchScore(Energy.medium, Energy.medium), 1);
      expect(energyMatchScore(Energy.low, Energy.medium), 0.5);
      expect(energyMatchScore(Energy.high, Energy.medium), 0.5);
      expect(energyMatchScore(Energy.low, Energy.high), 0);
    });

    test('total is the weighted sum minus the skip penalty', () {
      const b = ScoreBreakdown(
        urgency: 1,
        neglect: 0.5,
        fit: 0.25,
        timeOfDay: 1,
        energyMatch: 0.5,
        skips: 1,
        weights: SuggesterWeights(),
      );
      expect(b.total, closeTo(0.30 + 0.125 + 0.05 + 0.15 + 0.05 - 0.30, 1e-9));
      expect(b.contribution(ScoreTerm.neglect), closeTo(0.125, 1e-9));
      expect(b.contribution(ScoreTerm.skipPenalty), closeTo(-0.30, 1e-9));
    });
  });

  test('describeScore: total and raw terms, skips when any', () {
    const b = ScoreBreakdown(
      urgency: 1,
      neglect: 0.5,
      fit: 0.25,
      timeOfDay: 1,
      energyMatch: 0,
      skips: 0,
      weights: SuggesterWeights(),
    );
    expect(
      describeScore(b),
      'score 0.63 (urgency 1.00 · neglect 0.50 · fit 0.25 · time 1.00 · '
      'energy 0.00)',
    );
    const skipped = ScoreBreakdown(
      urgency: 0,
      neglect: 0,
      fit: 1,
      timeOfDay: 0,
      energyMatch: 0,
      skips: 2,
      weights: SuggesterWeights(),
    );
    expect(describeScore(skipped), endsWith('· skips 2 (−0.60))'));
    expect(describeScore(skipped), startsWith('score -0.40 '));
  });

  group('candidates', () {
    test('open, classified tasks become task activities', () {
      final due = p(2026, 11, 12, 18);
      final list = taskCandidates([
        task('t1', due: due, title: 'Review §2'),
        task('t2', completed: true),
        task('t3', list: 'Shopping'),
        task('t4', list: 'Long'),
      ], base);
      expect(list.map((a) => a.id), ['task:t1', 'task:t4']);
      final t1 = list.first;
      expect(t1.title, 'Review §2');
      expect(t1.categoryId, 'research');
      expect(t1.source, ActivitySource.task);
      expect(t1.durationMin, cat('research').defaultDurationMin);
      expect(t1.energy, cat('research').defaultEnergy);
      expect(t1.due, due);
      expect(t1.refId, 't1');
      expect(t1.minChunkMin, isNull);
      expect(list.last.durationMin, 120);
      expect(list.last.minChunkMin, 30);
    });

    test('templates of existing categories, energy from the category', () {
      final config = base.copyWith(
        templates: const [
          ActivityTemplate(
            id: 'light',
            title: 'Light reading',
            categoryId: 'reading',
            durationMin: 30,
            energy: Energy.low,
          ),
          ActivityTemplate(
            id: 'gone',
            title: 'Orphan',
            categoryId: 'deleted',
            durationMin: 30,
          ),
        ],
      );
      final list = templateCandidates(config);
      expect(list.map((a) => a.id), ['template:light']);
      expect(list.single.energy, Energy.low);
      expect(list.single.source, ActivitySource.template);
      expect(list.single.refId, 'light');
      final defaults = templateCandidates(base);
      expect(defaults.map((a) => a.refId), [
        'deep-research',
        'read-paper',
        'news',
        'blog',
      ]);
      expect(defaults.first.energy, cat('research').defaultEnergy);
      expect(defaults.first.minChunkMin, 45);
    });

    group('nudges', () {
      // Read a paper on weekdays from 09:00, ≥ 30 min of Reading a day.
      final readNudge = Nudge(
        id: 'read',
        title: 'Read a paper',
        categoryId: 'reading',
        schedule: Schedule(
          weekdays: {1, 2, 3, 4, 5},
          period: SchedulePeriod.day,
        ),
        window: w('09:00', '11:00'),
        minMinutes: 30,
        durationMin: 40,
      );
      // Blog on Wednesdays, ≥ 45 min of Writing this week.
      final blogNudge = Nudge(
        id: 'blog',
        title: 'Write a blog post',
        categoryId: 'writing',
        schedule: Schedule(weekdays: {3}, period: SchedulePeriod.week),
        window: w('09:30', '18:00'),
        minMinutes: 45,
        durationMin: 60,
      );
      final config = base.copyWith(nudges: [readNudge, blogNudge]);

      List<String> due({List<LogEvent> events = const [], DateTime? at}) => [
        for (final a in nudgeCandidates(
          ctx(config: config, events: events, at: at),
        ))
          a.refId!,
      ];

      test('due once its window started on a scheduled day', () {
        expect(due(), ['read', 'blog']);
        final a = nudgeCandidates(ctx(config: config)).first;
        expect(a.id, 'nudge:read');
        expect(a.title, 'Read a paper');
        expect(a.durationMin, 40);
        expect(a.energy, cat('reading').defaultEnergy);
        expect(a.source, ActivitySource.nudge);
      });

      test('not before its window', () {
        expect(due(at: p(2026, 11, 11, 9, 15)), ['read']);
        expect(due(at: p(2026, 11, 11, 8, 59)), isEmpty);
      });

      test('still due after its window, for the rest of the day', () {
        expect(due(at: p(2026, 11, 11, 18, 30)), ['read', 'blog']);
      });

      test('not on other weekdays', () {
        expect(due(at: p(2026, 11, 12, 10)), ['read']);
        expect(due(at: p(2026, 11, 14, 10)), isEmpty);
      });

      test('satisfied by enough minutes in the period', () {
        expect(due(events: [session(p(2026, 11, 11, 8), 30, 'reading')]), [
          'blog',
        ]);
        // 20 min is not enough.
        expect(due(events: [session(p(2026, 11, 11, 8), 20, 'reading')]), [
          'read',
          'blog',
        ]);
        // Yesterday's reading does not count for a daily nudge…
        expect(due(events: [session(p(2026, 11, 10, 9), 60, 'reading')]), [
          'read',
          'blog',
        ]);
        // …but Monday's writing counts for a weekly one.
        expect(due(events: [session(p(2026, 11, 9, 14), 45, 'writing')]), [
          'read',
        ]);
        // Last week's does not.
        expect(due(events: [session(p(2026, 11, 8, 14), 60, 'writing')]), [
          'read',
          'blog',
        ]);
      });

      test('abandoned sessions count for the time they lasted', () {
        expect(
          due(
            events: [
              session(p(2026, 11, 11, 8), 30, 'reading', completed: false),
            ],
          ),
          ['blog'],
        );
      });

      test('dismissed in the current period: not due', () {
        final today = ev(
          p(2026, 11, 11, 9, 30),
          const NudgeDismissed(nudgeId: 'read'),
        );
        final yesterday = ev(
          p(2026, 11, 10, 9, 30),
          const NudgeDismissed(nudgeId: 'read'),
        );
        expect(due(events: [today]), ['blog']);
        expect(due(events: [yesterday]), ['read', 'blog']);
      });

      test('snoozed until later: not due until then', () {
        final snooze = ev(
          p(2026, 11, 11, 9, 30),
          NudgeSnoozed(nudgeId: 'read', until: p(2026, 11, 11, 14)),
        );
        expect(due(events: [snooze]), ['blog']);
        expect(due(events: [snooze], at: p(2026, 11, 11, 14)), [
          'read',
          'blog',
        ]);
      });

      test('nudge of a deleted category is skipped', () {
        final orphan = base.copyWith(
          nudges: [
            Nudge(
              id: 'o',
              title: 'Orphan',
              categoryId: 'deleted',
              schedule: readNudge.schedule,
              window: readNudge.window,
              minMinutes: 10,
              durationMin: 10,
            ),
          ],
        );
        expect(nudgeCandidates(ctx(config: orphan)), isEmpty);
      });
    });

    test('categoryMinutes clips sessions to the range', () {
      final state = AppState.fold([
        session(p(2026, 11, 10, 23, 30), 60, 'reading'),
        session(p(2026, 11, 11, 9), 30, 'reading'),
        session(p(2026, 11, 11, 9), 30, 'research'),
      ]);
      expect(
        categoryMinutes(state, 'reading', p(2026, 11, 11), p(2026, 11, 12)),
        60,
      );
    });
  });

  group('papers', () {
    final readNudge = defaultNudges().first;
    final config = base.copyWith(nudges: [readNudge]);
    final early = now.subtract(const Duration(days: 3));
    final queue = [
      ev(
        early,
        const PaperAdded(
          paperId: 'arxiv:2411.00001',
          title: 'Random Access with Delayed Feedback: Stability, Delay, and Age of Information',
          source: paperSourceFeed,
          arxivId: '2411.00001',
        ),
      ),
      ev(
        early.add(const Duration(hours: 1)),
        const PaperAdded(
          paperId: 'doi:10.1145/x',
          title: 'Second',
          source: paperSourceManual,
          doi: '10.1145/x',
        ),
      ),
    ];

    test('the flagged nudge and template name the next paper', () {
      final c = ctx(config: config, events: queue);
      final nudge = nudgeCandidates(c).single;
      expect(
        nudge.title,
        'Read “Random Access with Delayed Feedback: Stability, Delay, and…”',
      );
      expect(nudge.paperId, 'arxiv:2411.00001');
      expect(nudge.refId, readNudge.id);
      final templates = templateCandidates(config, state: c.state);
      final read = templates.singleWhere((a) => a.refId == 'read-paper');
      expect(read.paperId, 'arxiv:2411.00001');
      expect(read.title, startsWith('Read “Random Access'));
      expect(templates.where((a) => a.paperId != null).map((a) => a.refId), [
        'read-paper',
      ]);
    });

    test('a paper being read comes first', () {
      final c = ctx(
        config: config,
        events: [
          ...queue,
          ev(
            now.subtract(const Duration(hours: 2)),
            const PaperStatusChanged(
              paperId: 'doi:10.1145/x',
              status: PaperStatus.reading,
            ),
          ),
        ],
      );
      expect(nudgeCandidates(c).single.title, 'Read “Second”');
    });

    test('without a queue they keep their own title', () {
      final c = ctx(config: config);
      expect(nudgeCandidates(c).single.title, 'Read a paper');
      expect(nudgeCandidates(c).single.paperId, isNull);
      expect(
        templateCandidates(
          config,
          state: c.state,
        ).singleWhere((a) => a.refId == 'read-paper').title,
        'Read next paper from queue',
      );
    });

    test('unflagged nudges never name a paper', () {
      final plain = Nudge(
        id: 'n',
        title: 'Read anything',
        categoryId: 'reading',
        schedule: readNudge.schedule,
        window: readNudge.window,
        minMinutes: 30,
        durationMin: 30,
      );
      final c = ctx(
        config: base.copyWith(nudges: [plain]),
        events: queue,
      );
      expect(nudgeCandidates(c).single.title, 'Read anything');
    });

    test('a why chip says where the paper stands', () {
      final r = suggest(
        tasks: const [],
        context: ctx(config: config, events: queue, freeMin: 45),
      );
      final named = r.ranked.firstWhere(
        (s) => s.activity.id == 'nudge:read-paper',
      );
      expect(named.reasons.take(2).map((x) => x.text), [
        'not done yet today',
        'next of 2 in your queue',
      ]);
      final reading = suggest(
        tasks: const [],
        context: ctx(
          config: config,
          freeMin: 45,
          events: [
            queue.first,
            ev(
              early,
              const PaperStatusChanged(
                paperId: 'arxiv:2411.00001',
                status: PaperStatus.reading,
              ),
            ),
          ],
        ),
      ).ranked.firstWhere((s) => s.activity.id == 'nudge:read-paper');
      expect(
        reading.reasons.map((x) => x.text),
        contains('started, not finished'),
      );
      final only = suggest(
        tasks: const [],
        context: ctx(config: config, freeMin: 45, events: [queue.last]),
      ).ranked.firstWhere((s) => s.activity.id == 'nudge:read-paper');
      expect(
        only.reasons.map((x) => x.text),
        contains('only paper in your queue'),
      );
      expect(
        only.reasons
            .firstWhere((x) => x.text == 'only paper in your queue')
            .kind,
        ReasonKind.paper,
      );
    });
  });

  group('hard filters', () {
    Activity act(
      String id, {
      int duration = 30,
      Energy energy = Energy.medium,
      int? minChunk,
      String category = 'research',
      ActivitySource source = ActivitySource.task,
      String? refId,
    }) => Activity(
      id: id,
      title: id,
      categoryId: category,
      durationMin: duration,
      energy: energy,
      source: source,
      minChunkMin: minChunk,
      refId: refId,
    );

    test('longer than the free time: rejected unless it can be split', () {
      final r = filterCandidates([
        act('fits', duration: 60),
        act('long', duration: 90),
        act('split', duration: 120, minChunk: 45),
        act('chunkTooBig', duration: 120, minChunk: 75),
      ], ctx(freeMin: 60));
      expect(r.kept.map((c) => c.activity.id), ['fits', 'split']);
      expect(r.kept.first.plannedMin, 60);
      expect(r.kept.first.isChunk, isFalse);
      expect(r.kept.last.plannedMin, 60);
      expect(r.kept.last.isChunk, isTrue);
      expect(
        {for (final x in r.rejected) x.activity.id: x.reason},
        {'long': Rejection.tooLong, 'chunkTooBig': Rejection.tooLong},
      );
    });

    test('needs more energy than reported: rejected', () {
      final list = [
        act('hi', energy: Energy.high),
        act('mid', energy: Energy.medium),
        act('lo', energy: Energy.low),
      ];
      final low = filterCandidates(list, ctx(energy: Energy.low));
      expect(low.kept.map((c) => c.activity.id), ['lo']);
      expect(low.rejected.map((x) => x.reason).toSet(), {Rejection.tooTiring});
      final medium = filterCandidates(list, ctx(energy: Energy.medium));
      expect(medium.kept.map((c) => c.activity.id), ['mid', 'lo']);
      // No check-in: no energy filter.
      expect(filterCandidates(list, ctx()).kept, hasLength(3));
    });

    test('daily cap counts completed sessions of the category today', () {
      final news = templateCandidates(base).where((a) => a.refId == 'news');
      final newsTask = act('task:n', category: 'news', duration: 20);
      List<String> kept(List<LogEvent> events) => [
        for (final c in filterCandidates([
          ...news,
          newsTask,
        ], ctx(events: events)).kept)
          c.activity.id,
      ];

      expect(kept(const []), ['template:news', 'task:n']);
      final doneToday = session(p(2026, 11, 11, 8), 20, 'news');
      expect(kept([doneToday]), ['task:n']);
      final r = filterCandidates(news, ctx(events: [doneToday]));
      expect(r.rejected.single.reason, Rejection.dailyCap);
      // Abandoned or yesterday's sessions do not use up the cap.
      expect(kept([session(p(2026, 11, 11, 8), 5, 'news', completed: false)]), [
        'template:news',
        'task:n',
      ]);
      expect(kept([session(p(2026, 11, 10, 8), 20, 'news')]), [
        'template:news',
        'task:n',
      ]);
    });

    test('unknown category and duplicate ids', () {
      final r = filterCandidates([
        act('a'),
        act('a'),
        act('ghost', category: 'deleted'),
      ], ctx());
      expect(r.kept.map((c) => c.activity.id), ['a']);
      expect(r.rejected.single.reason, Rejection.unknownCategory);
    });
  });

  group('ranking', () {
    test('an urgent task beats the templates', () {
      final r = suggest(
        tasks: [task('t1', due: p(2026, 11, 11, 18))],
        context: ctx(freeMin: 90),
      );
      expect(r.ranked.first.activity.id, 'task:t1');
    });

    test('with no tasks, templates still give a suggestion', () {
      final r = suggest(tasks: const [], context: ctx(freeMin: 50));
      expect(r.ranked, isNotEmpty);
      expect(r.ranked.map((s) => s.activity.source).toSet(), {
        ActivitySource.template,
      });
      // Deep research (90) and blog (60) are split down to 50 min.
      final research = r.ranked.firstWhere(
        (s) => s.activity.refId == 'deep-research',
      );
      expect(research.plannedMin, 50);
      expect(research.isChunk, isTrue);
    });

    test('score uses the context for every term', () {
      // Research: 9–12 window, high energy, 15 h target (nothing done).
      final r = suggest(
        tasks: [task('t1', due: p(2026, 11, 14, 10))],
        context: ctx(freeMin: 120, energy: Energy.high),
      );
      final s = r.ranked.firstWhere((s) => s.activity.id == 'task:t1');
      expect(s.score.urgency, closeTo(1 - 72 / 168, 1e-9));
      expect(s.score.neglect, 1);
      expect(s.score.fit, closeTo(1 - 30 / 120, 1e-9));
      expect(s.score.timeOfDay, 1);
      expect(s.score.energyMatch, 1);
      expect(s.score.skips, 0);
    });

    test('neglect counts this week only, prorated by day', () {
      // Research target 900 min; Wednesday: 3/7 → 385.7 min due.
      final events = [
        session(p(2026, 11, 9, 9), 180, 'research'),
        session(p(2026, 11, 2, 9), 600, 'research'), // last week
      ];
      final s = suggest(
        tasks: [task('t1')],
        context: ctx(events: events, freeMin: 90),
      ).ranked.firstWhere((s) => s.activity.id == 'task:t1');
      expect(s.score.neglect, closeTo(1 - 180 / (900 * 3 / 7), 1e-9));
      expect(s.minutesThisWeek, 180);
    });

    test('skips in the last 24 h lower the score', () {
      final fresh = suggest(tasks: [task('t1')], context: ctx(freeMin: 90));
      final skipped = suggest(
        tasks: [task('t1')],
        context: ctx(
          freeMin: 90,
          events: [
            skip(now.subtract(const Duration(hours: 2)), 'task:t1'),
            skip(now.subtract(const Duration(hours: 23)), 'task:t1'),
            skip(now.subtract(const Duration(hours: 25)), 'task:t1'),
          ],
        ),
      );
      double total(SuggestionResult r) =>
          r.ranked.firstWhere((s) => s.activity.id == 'task:t1').score.total;
      expect(total(fresh) - total(skipped), closeTo(0.6, 1e-9));
    });

    test('weights come from the config', () {
      // Only fit counts: the best-fitting activity wins.
      final fitOnly = base.copyWith(
        weights: const SuggesterWeights(
          urgency: 0,
          neglect: 0,
          fit: 1,
          timeOfDay: 0,
          energyMatch: 0,
          skipPenalty: 0,
        ),
      );
      final r = suggest(
        tasks: [task('t1', due: p(2026, 11, 11, 11))],
        context: ctx(config: fitOnly, freeMin: 20),
      );
      expect(r.ranked.first.activity.refId, 'news');
    });

    test('ties: tasks first, then earlier due, then id', () {
      final zero = base.copyWith(
        templates: const [
          ActivityTemplate(
            id: 'a',
            title: 'A',
            categoryId: 'research',
            durationMin: 30,
          ),
        ],
        weights: const SuggesterWeights(
          urgency: 0,
          neglect: 0,
          fit: 0,
          timeOfDay: 0,
          energyMatch: 0,
        ),
      );
      final tasks = [
        task('z'),
        task('b', due: p(2026, 12, 2)),
        task('a', due: p(2026, 12, 1)),
        task('y'),
      ];
      List<String> order(List<TaskItem> t) => [
        for (final s in suggest(
          tasks: t,
          context: ctx(config: zero, freeMin: 90),
        ).ranked)
          s.activity.id,
      ];
      const expected = ['task:a', 'task:b', 'task:y', 'task:z', 'template:a'];
      expect(order(tasks), expected);
      expect(order(tasks.reversed.toList()), expected);
    });

    test('rejected candidates are reported', () {
      final r = suggest(tasks: [task('t1')], context: ctx(freeMin: 30));
      // Research tasks are 90 min with no chunk: too long.
      expect(
        r.rejected.firstWhere((x) => x.activity.id == 'task:t1').reason,
        Rejection.tooLong,
      );
    });
  });

  group('why chips', () {
    List<String> chips(Suggestion s) => [for (final r in s.reasons) r.text];

    test('due, neglect and fit, by weight', () {
      // Reading: 1 h done of 8 h; a task due in two days fills a 50-min gap.
      final config = base.copyWith(
        rules: const [
          MappingRule(
            field: MatchField.list,
            pattern: 'Read',
            categoryId: 'reading',
          ),
        ],
      );
      final s = suggest(
        tasks: [task('t1', list: 'Read', due: p(2026, 11, 13, 18))],
        context: ctx(
          config: config,
          freeMin: 50,
          events: [session(p(2026, 11, 9, 9), 60, 'reading')],
        ),
      ).ranked.firstWhere((s) => s.activity.id == 'task:t1');
      // Due: 0.30 × (1 − 56/168) = 0.200; fit: 0.20 × 0.9 = 0.180;
      // neglect: 0.25 × (1 − 60/205.7) = 0.177.
      expect(chips(s), [
        'due in 2 days',
        'fits your 50-min gap',
        'Reading: 1 h/8 h this week',
      ]);
      expect(s.reasons.map((r) => r.kind), [
        ReasonKind.due,
        ReasonKind.fit,
        ReasonKind.neglect,
      ]);
    });

    test('overdue, today, tomorrow', () {
      String dueChip(DateTime due) => suggest(
        tasks: [task('t', due: due)],
        context: ctx(freeMin: 90),
      ).ranked.first.reasons.first.text;
      expect(dueChip(p(2026, 11, 10, 18)), 'overdue');
      expect(dueChip(p(2026, 11, 11, 23)), 'due today');
      expect(dueChip(p(2026, 11, 12, 8)), 'due tomorrow');
    });

    test('time of day, energy, chunk, skips and nudges', () {
      final config = base.copyWith(
        nudges: [
          Nudge(
            id: 'read',
            title: 'Read a paper',
            categoryId: 'reading',
            schedule: Schedule(weekdays: {3}, period: SchedulePeriod.day),
            window: w('09:00', '11:00'),
            minMinutes: 30,
            durationMin: 40,
          ),
        ],
      );
      final r = suggest(
        tasks: [task('long', list: 'Long')],
        context: ctx(
          config: config,
          freeMin: 50,
          energy: Energy.high,
          events: [skip(now.subtract(const Duration(hours: 1)), 'task:long')],
        ),
      );
      Suggestion byId(String id) =>
          r.ranked.firstWhere((s) => s.activity.id == id);

      final research = byId('template:deep-research');
      expect(chips(research), contains('best time: 09:00–12:00'));
      expect(chips(research), contains('matches your energy'));
      expect(chips(research), contains('first 50 min of 1 h 30'));

      final long = byId('task:long');
      expect(chips(long).last, 'skipped 1× in the last 24 h');
      expect(long.reasons.last.negative, isTrue);

      final nudge = byId('nudge:read');
      expect(chips(nudge).first, 'not done yet today');
      expect(chips(nudge), contains('best time: 09:00–11:00'));
    });

    test('near the window', () {
      final s = suggest(
        tasks: const [],
        context: ctx(at: p(2026, 11, 11, 12, 30), freeMin: 90),
      ).ranked.firstWhere((s) => s.activity.refId == 'deep-research');
      expect(
        s.reasons.map((r) => r.text),
        contains('close to your best time (09:00–12:00)'),
      );
    });

    test('long gaps read in hours', () {
      final s = suggest(
        tasks: const [],
        context: ctx(freeMin: 100),
      ).ranked.firstWhere((s) => s.activity.refId == 'deep-research');
      expect(s.reasons.map((r) => r.text), contains('fits your 1 h 40 gap'));
    });
  });

  group('deck: one at a time, two rerolls, then three choices', () {
    final ranked = suggest(
      tasks: [task('t1'), task('t2'), task('t3')],
      context: ctx(freeMin: 120),
    ).ranked;

    test('shows the best first', () {
      final d = SuggestionDeck(ranked);
      expect(d.current, ranked[0]);
      expect(d.rerolls, 0);
      expect(d.canReroll, isTrue);
      expect(d.choosing, isFalse);
    });

    test('two rerolls walk down the ranking, the third offers 3', () {
      var d = SuggestionDeck(ranked);
      d = d.another();
      expect(d.current, ranked[1]);
      d = d.another();
      expect(d.current, ranked[2]);
      expect(d.rerolls, maxRerolls);
      expect(d.canReroll, isTrue);
      expect(d.nextIsChoice, isTrue);
      d = d.another();
      expect(d.choosing, isTrue);
      expect(d.current, isNull);
      expect(d.choices, ranked.take(3).toList());
      expect(d.canReroll, isFalse);
      expect(() => d.another(), throwsStateError);
    });

    test('fewer suggestions: choose among those seen', () {
      var d = SuggestionDeck(ranked.take(2).toList());
      expect(d.nextIsChoice, isFalse);
      d = d.another();
      expect(d.current, ranked[1]);
      expect(d.nextIsChoice, isTrue);
      d = d.another();
      expect(d.choosing, isTrue);
      expect(d.choices, ranked.take(2).toList());
    });

    test('one or none: no reroll', () {
      expect(SuggestionDeck(ranked.take(1).toList()).canReroll, isFalse);
      final empty = SuggestionDeck(const []);
      expect(empty.current, isNull);
      expect(empty.isEmpty, isTrue);
      expect(empty.canReroll, isFalse);
    });
  });

  group('free time now', () {
    final blocks = [
      FreeBlock(start: p(2026, 11, 11, 8), end: p(2026, 11, 11, 9)),
      FreeBlock(start: p(2026, 11, 11, 10), end: p(2026, 11, 11, 11, 30)),
    ];

    test('the block containing now, and minutes left in it', () {
      final b = currentFreeBlock(blocks, now)!;
      expect(b.start, p(2026, 11, 11, 10));
      expect(freeMinutesLeft(b, p(2026, 11, 11, 10, 20)), 70);
      expect(currentFreeBlock(blocks, p(2026, 11, 11, 9)), isNull);
      expect(currentFreeBlock(blocks, p(2026, 11, 11, 11, 30)), isNull);
    });

    test('next free block after now', () {
      expect(
        nextFreeBlock(blocks, p(2026, 11, 11, 9))!.start,
        p(2026, 11, 11, 10),
      );
      expect(nextFreeBlock(blocks, p(2026, 11, 11, 12)), isNull);
    });

    test("today's energy: the latest check-in of the local day", () {
      final yesterday = ev(
        p(2026, 11, 10, 20),
        const EnergyCheckin(energy: Energy.high),
      );
      final morning = ev(
        p(2026, 11, 11, 7),
        const EnergyCheckin(energy: Energy.low),
      );
      expect(todaysEnergy(AppState.fold([yesterday]), now, paris), isNull);
      expect(
        todaysEnergy(AppState.fold([yesterday, morning]), now, paris),
        Energy.low,
      );
    });
  });
}
