import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

var _seq = 0;

LogEvent ev(DateTime ts, EventPayload p, {String device = 'linux-1'}) =>
    LogEvent(
      id: 'n${_seq++}',
      ts: ts,
      device: device,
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
}) {
  final end = start.add(Duration(minutes: minutes));
  final id = 's${_seq++}';
  return ev(
    end,
    completed
        ? SessionCompleted(
            sessionId: id,
            activityId: 'x',
            categoryId: cat,
            start: start,
            end: end,
          )
        : SessionAbandoned(
            sessionId: id,
            activityId: 'x',
            categoryId: cat,
            start: start,
            end: end,
          ),
  );
}

LogEvent fired(DateTime at, String id, {String device = 'linux-1'}) =>
    ev(at, NudgeFired(nudgeId: id), device: device);

LogEvent dismissed(DateTime at, String id) =>
    ev(at, NudgeDismissed(nudgeId: id));

LogEvent snoozed(DateTime at, String id, DateTime until) =>
    ev(at, NudgeSnoozed(nudgeId: id, until: until));

void main() {
  // Weekdays 09:00–11:00, ≥ 30 min of Reading a day.
  final read = Nudge(
    id: 'read',
    title: 'Read a paper',
    categoryId: 'reading',
    schedule: Schedule(weekdays: {1, 2, 3, 4, 5}, period: SchedulePeriod.day),
    window: w('09:00', '11:00'),
    minMinutes: 30,
    durationMin: 45,
  );
  // Sundays 14:00–18:00, ≥ 45 min of Writing this week.
  final blog = Nudge(
    id: 'blog',
    title: 'Write a blog post',
    categoryId: 'writing',
    schedule: Schedule(weekdays: {7}, period: SchedulePeriod.week),
    window: w('14:00', '18:00'),
    minMinutes: 45,
    durationMin: 60,
  );
  // Every day, 08:00–10:00, ≥ 20 min of Reading a day.
  final daily = Nudge(
    id: 'daily',
    title: 'Skim the news',
    categoryId: 'reading',
    schedule: Schedule(
      weekdays: {1, 2, 3, 4, 5, 6, 7},
      period: SchedulePeriod.day,
    ),
    window: w('08:00', '10:00'),
    minMinutes: 20,
    durationMin: 20,
  );
  final config = AppConfig.defaults(clock: FakeClock(p(2026, 11, 9)))
      .copyWith(nudges: [read, blog]);

  NudgeCheck check(Nudge n, DateTime at, [List<LogEvent> events = const []]) =>
      checkNudge(n, state: AppState.fold(events), now: at, zone: paris);

  List<String> toFire(DateTime at, [List<LogEvent> events = const []]) => [
    for (final c in nudgesToFire(
      config,
      state: AppState.fold(events),
      now: at,
      zone: paris,
    ))
      c.nudge.id,
  ];

  group('defaults', () {
    test('fresh configs get "Read a paper" and "Write a blog post"', () {
      final fresh = AppConfig.defaults(clock: FakeClock(p(2026, 11, 9)));
      expect(fresh.nudges, defaultNudges());
      final [r, b] = fresh.nudges;
      expect(r.title, 'Read a paper');
      expect(r.categoryId, 'reading');
      expect(r.schedule.weekdays, {1, 2, 3, 4, 5});
      expect(r.schedule.period, SchedulePeriod.day);
      expect(r.window, w('09:00', '11:00'));
      expect(r.minMinutes, 30);
      expect(b.title, 'Write a blog post');
      expect(b.categoryId, 'writing');
      expect(b.schedule.weekdays, {DateTime.sunday});
      expect(b.schedule.period, SchedulePeriod.week);
      expect(b.window, w('14:00', '18:00'));
      expect(b.minMinutes, 45);
      for (final n in fresh.nudges) {
        expect(fresh.categoryById(n.categoryId), isNotNull, reason: n.id);
      }
    });
  });

  group('status', () {
    // Wednesday 11 November 2026.
    test('off on unscheduled days', () {
      expect(check(read, p(2026, 11, 14, 10)).status, NudgeStatus.offToday);
      expect(check(blog, p(2026, 11, 11, 15)).status, NudgeStatus.offToday);
    });

    test('upcoming before its window, due from its start on', () {
      expect(check(read, p(2026, 11, 11, 8, 59)).status, NudgeStatus.upcoming);
      expect(check(read, p(2026, 11, 11, 9)).status, NudgeStatus.due);
      // Still due after the window, for the rest of the day.
      expect(check(read, p(2026, 11, 11, 22)).status, NudgeStatus.due);
    });

    test('satisfied by enough minutes in the day', () {
      final c = check(read, p(2026, 11, 11, 10), [
        session(p(2026, 11, 11, 7), 20, 'reading'),
        session(p(2026, 11, 11, 8), 10, 'reading', completed: false),
      ]);
      expect(c.doneMin, 30);
      expect(c.leftMin, 0);
      expect(c.status, NudgeStatus.satisfied);
      // Even before the window: nothing left to remind.
      expect(
        check(read, p(2026, 11, 11, 8, 50), [
          session(p(2026, 11, 11, 7), 30, 'reading'),
        ]).status,
        NudgeStatus.satisfied,
      );
    });

    test('only the category and the period count', () {
      final c = check(read, p(2026, 11, 11, 10), [
        session(p(2026, 11, 10, 9), 60, 'reading'), // yesterday
        session(p(2026, 11, 11, 8), 60, 'research'), // other category
        session(p(2026, 11, 11, 8), 10, 'reading'),
      ]);
      expect(c.doneMin, 10);
      expect(c.leftMin, 20);
      expect(c.status, NudgeStatus.due);
    });

    test('a session crossing midnight counts its part of the day', () {
      final c = check(read, p(2026, 11, 11, 10), [
        session(p(2026, 11, 10, 23, 40), 40, 'reading'),
      ]);
      expect(c.doneMin, 20);
    });

    test('a weekly nudge counts the whole ISO week', () {
      final sunday = p(2026, 11, 15, 15);
      expect(
        check(blog, sunday, [
          session(p(2026, 11, 9, 0, 10), 45, 'writing'), // Monday
        ]).status,
        NudgeStatus.satisfied,
      );
      expect(
        check(blog, sunday, [
          session(p(2026, 11, 8, 20), 60, 'writing'), // last Sunday
        ]).status,
        NudgeStatus.due,
      );
      final c = check(blog, sunday);
      expect(c.periodStart, p(2026, 11, 9));
      expect(c.periodEnd, p(2026, 11, 16));
    });

    test('dismissed for the current period only', () {
      final at = p(2026, 11, 11, 10);
      expect(
        check(read, at, [dismissed(p(2026, 11, 11, 9, 30), 'read')]).status,
        NudgeStatus.dismissed,
      );
      expect(
        check(read, at, [dismissed(p(2026, 11, 10, 9, 30), 'read')]).status,
        NudgeStatus.due,
      );
      // A weekly nudge dismissed earlier this week stays dismissed.
      expect(
        check(blog, p(2026, 11, 15, 16), [
          dismissed(p(2026, 11, 15, 14, 5), 'blog'),
        ]).status,
        NudgeStatus.dismissed,
      );
    });

    test('snoozed until the snooze ends', () {
      final events = [
        snoozed(p(2026, 11, 11, 9, 30), 'read', p(2026, 11, 11, 14)),
      ];
      final c = check(read, p(2026, 11, 11, 13, 59), events);
      expect(c.status, NudgeStatus.snoozed);
      expect(c.snoozedUntil, p(2026, 11, 11, 14));
      expect(check(read, p(2026, 11, 11, 14), events).status, NudgeStatus.due);
    });

    test('satisfied wins over dismissed and snoozed', () {
      final c = check(read, p(2026, 11, 11, 10), [
        dismissed(p(2026, 11, 11, 9, 5), 'read'),
        session(p(2026, 11, 11, 9, 10), 30, 'reading'),
      ]);
      expect(c.status, NudgeStatus.satisfied);
    });

    test('isNudgeSatisfied', () {
      final state = AppState.fold([session(p(2026, 11, 11, 8), 30, 'reading')]);
      expect(
        isNudgeSatisfied(
          read,
          state: state,
          now: p(2026, 11, 11, 10),
          zone: paris,
        ),
        isTrue,
      );
      expect(
        isNudgeSatisfied(
          read,
          state: state,
          now: p(2026, 11, 12, 10),
          zone: paris,
        ),
        isFalse,
      );
    });

    test('checkNudges skips nudges whose category is gone', () {
      final orphan = config.copyWith(
        nudges: [
          ...config.nudges,
          Nudge(
            id: 'o',
            title: 'Orphan',
            categoryId: 'deleted',
            schedule: read.schedule,
            window: read.window,
            minMinutes: 10,
            durationMin: 10,
          ),
        ],
      );
      expect(
        checkNudges(
          orphan,
          state: AppState.empty,
          now: p(2026, 11, 11, 10),
          zone: paris,
        ).map((c) => c.nudge.id),
        ['read', 'blog'],
      );
    });
  });

  group('daylight-saving changes (Europe/Paris)', () {
    test('the 25-hour day of the autumn change is one day', () {
      final n = daily;
      // Sunday 25 October 2026: clocks go back at 03:00 CEST.
      final c = check(n, p(2026, 10, 25, 9), [
        // 00:10 CEST is still 25 October: counts.
        session(p(2026, 10, 25, 0, 10), 20, 'reading'),
      ]);
      expect(c.periodStart, z(2026, 10, 24, 22));
      expect(c.periodEnd, z(2026, 10, 25, 23));
      expect(c.periodEnd.difference(c.periodStart), const Duration(hours: 25));
      expect(c.status, NudgeStatus.satisfied);
      // 23:30 CET on the 24th (before the day): does not count.
      expect(
        check(n, p(2026, 10, 25, 9), [
          session(p(2026, 10, 24, 23, 30), 20, 'reading'),
        ]).doneMin,
        0,
      );
    });

    test('the 23-hour day of the spring change is one day', () {
      final c = check(daily, p(2026, 3, 29, 9));
      expect(c.periodStart, z(2026, 3, 28, 23));
      expect(c.periodEnd, z(2026, 3, 29, 22));
      // 08:00 CEST is 06:00 UTC on the change day.
      expect(c.windowStart, z(2026, 3, 29, 6));
      expect(c.status, NudgeStatus.due);
    });

    test('the week of the spring change starts at Monday 00:00 CET', () {
      // Sunday 29 March 2026, 15:00 CEST.
      final sunday = p(2026, 3, 29, 15);
      final c = check(blog, sunday);
      expect(c.periodStart, z(2026, 3, 22, 23));
      expect(c.periodEnd, z(2026, 3, 29, 22));
      // Sunday 22 March, 23:30 CET: the week before.
      expect(
        check(blog, sunday, [
          session(p(2026, 3, 22, 23, 30), 60, 'writing'),
        ]).status,
        NudgeStatus.due,
      );
      // Monday 23 March, 00:05 CET: this week.
      expect(
        check(blog, sunday, [
          session(p(2026, 3, 23, 0, 5), 45, 'writing'),
        ]).status,
        NudgeStatus.satisfied,
      );
    });

    test('the window follows the wall clock across the change', () {
      // Friday 27 March (CET) and Monday 30 March (CEST): 09:00 local.
      expect(toFire(z(2026, 3, 27, 8)), ['read']);
      expect(toFire(z(2026, 3, 27, 7, 59)), isEmpty);
      expect(toFire(z(2026, 3, 30, 7)), ['read']);
      expect(toFire(z(2026, 3, 30, 6, 59)), isEmpty);
    });
  });

  group('firing', () {
    final wed9 = p(2026, 11, 11, 9);

    test('fires once at the window start when not satisfied', () {
      expect(toFire(wed9), ['read']);
      expect(toFire(p(2026, 11, 11, 10, 45)), ['read']);
      final log = [fired(wed9, 'read')];
      expect(toFire(p(2026, 11, 11, 9, 15), log), isEmpty);
      expect(toFire(p(2026, 11, 11, 10, 45), log), isEmpty);
    });

    test('a fire from another device counts too', () {
      expect(
        toFire(p(2026, 11, 11, 9, 15), [
          fired(p(2026, 11, 11, 9, 1), 'read', device: 'android-1'),
        ]),
        isEmpty,
      );
    });

    test('fires again the next scheduled day', () {
      expect(toFire(p(2026, 11, 12, 9), [fired(wed9, 'read')]), ['read']);
    });

    test('not before or after the window', () {
      expect(toFire(p(2026, 11, 11, 8, 59)), isEmpty);
      // A window missed entirely stays silent.
      expect(toFire(p(2026, 11, 11, 11)), isEmpty);
      expect(toFire(p(2026, 11, 11, 15)), isEmpty);
    });

    test('not when satisfied, dismissed, snoozed or off today', () {
      expect(
        toFire(wed9, [session(p(2026, 11, 11, 8), 30, 'reading')]),
        isEmpty,
      );
      expect(toFire(p(2026, 11, 11, 9, 5), [dismissed(wed9, 'read')]), isEmpty);
      expect(
        toFire(p(2026, 11, 11, 9, 5), [
          snoozed(wed9, 'read', p(2026, 11, 11, 10)),
        ]),
        isEmpty,
      );
      expect(toFire(p(2026, 11, 14, 9, 30)), isEmpty); // Saturday
    });

    test('a weekly nudge fires on its day if the week is not done', () {
      expect(toFire(p(2026, 11, 15, 14)), ['blog']);
      expect(
        toFire(p(2026, 11, 15, 14), [
          session(p(2026, 11, 10, 14), 45, 'writing'),
        ]),
        isEmpty,
      );
    });

    test('fires once more when a snooze ends, even after the window', () {
      final log = [
        fired(wed9, 'read'),
        snoozed(p(2026, 11, 11, 9, 10), 'read', p(2026, 11, 11, 14)),
      ];
      expect(toFire(p(2026, 11, 11, 13, 45), log), isEmpty);
      expect(toFire(p(2026, 11, 11, 14), log), ['read']);
      expect(toFire(p(2026, 11, 11, 15, 30), log), ['read']);
      // Only once…
      expect(
        toFire(p(2026, 11, 11, 14, 15), [
          ...log,
          fired(p(2026, 11, 11, 14), 'read'),
        ]),
        isEmpty,
      );
      // …and not long after: a late reminder would only nag.
      expect(toFire(p(2026, 11, 11, 16), log), isEmpty);
    });

    test('a snooze inside the window gives one notification, not two', () {
      final log = [
        snoozed(p(2026, 11, 11, 8, 59), 'read', p(2026, 11, 11, 9, 30)),
      ];
      expect(toFire(p(2026, 11, 11, 9, 30), log), ['read']);
      expect(
        toFire(p(2026, 11, 11, 9, 45), [
          ...log,
          fired(p(2026, 11, 11, 9, 30), 'read'),
        ]),
        isEmpty,
      );
    });

    test("yesterday's snooze does not fire today", () {
      final log = [
        fired(p(2026, 11, 10, 9), 'read'),
        snoozed(p(2026, 11, 10, 9, 10), 'read', p(2026, 11, 10, 14)),
        fired(wed9, 'read'),
      ];
      expect(toFire(p(2026, 11, 11, 14), log), isEmpty);
    });

    test('notification text', () {
      final c = check(read, p(2026, 11, 11, 9, 30), [
        session(p(2026, 11, 11, 8), 10, 'reading'),
      ]);
      expect(nudgeNotification(c), (
        'Read a paper',
        '10 min so far today: 20 min more would do it.',
      ));
      expect(nudgeNotification(check(blog, p(2026, 11, 15, 14))), (
        'Write a blog post',
        'Not done yet this week: 45 min would do it.',
      ));
    });

    test('a nudge that takes papers from the queue names the next one', () {
      final paper = PaperRecord(
        paperId: 'p',
        info: PaperInfo(title: 'Attention Is All You Need'),
        source: paperSourceManual,
        status: PaperStatus.toRead,
        addedAt: p(2026, 11, 1),
      );
      final named = Nudge(
        id: 'read',
        title: 'Read a paper',
        categoryId: 'reading',
        schedule: read.schedule,
        window: read.window,
        minMinutes: 30,
        durationMin: 45,
        paperQueue: true,
      );
      final c = check(named, p(2026, 11, 11, 9, 30));
      expect(nudgeNotification(c, paper: paper), (
        'Read a paper',
        'Next: “Attention Is All You Need”. Not done yet today: 30 min would '
            'do it.',
      ));
      expect(
        nudgeNotification(c).$2,
        'Not done yet today: 30 min would do it.',
      );
      // An unflagged nudge ignores the paper.
      expect(
        nudgeNotification(check(read, p(2026, 11, 11, 9, 30)), paper: paper).$2,
        'Not done yet today: 30 min would do it.',
      );
    });

    test('describeNudge', () {
      expect(describeNudge(read), 'Weekdays · 09:00–11:00 · 30 min a day');
      expect(describeNudge(blog), 'Sun · 14:00–18:00 · 45 min a week');
      expect(describeNudge(daily), 'Every day · 08:00–10:00 · 20 min a day');
    });

    test('describeNudgeCheck', () {
      expect(
        describeNudgeCheck(check(read, p(2026, 11, 11, 8)), paris),
        'From 09:00 · 0 min of 30 min today',
      );
      expect(
        describeNudgeCheck(
          check(read, p(2026, 11, 11, 10), [
            snoozed(wed9, 'read', p(2026, 11, 11, 14)),
          ]),
          paris,
        ),
        'Snoozed until 14:00 · 0 min of 30 min today',
      );
    });
  });

  group('snooze target', () {
    final blocks = [
      FreeBlock(start: p(2026, 11, 11, 8, 30), end: p(2026, 11, 11, 10, 30)),
      FreeBlock(start: p(2026, 11, 11, 15, 15), end: p(2026, 11, 11, 19)),
      FreeBlock(start: p(2026, 11, 11, 12, 35), end: p(2026, 11, 11, 13, 55)),
    ];

    test('the start of the first block after now', () {
      // Inside the morning block: the next one, not the current.
      expect(snoozeTarget(blocks, p(2026, 11, 11, 9)), p(2026, 11, 11, 12, 35));
      expect(
        snoozeTarget(blocks, p(2026, 11, 11, 13)),
        p(2026, 11, 11, 15, 15),
      );
    });

    test('free until the end of the day: one hour later', () {
      // In the last block, 15:15–19:00: no block starts later.
      expect(snoozeTarget(blocks, p(2026, 11, 11, 16)), p(2026, 11, 11, 17));
      expect(
        snoozeTarget(blocks, p(2026, 11, 11, 17, 59)),
        p(2026, 11, 11, 18, 59),
      );
    });

    test('none left today', () {
      // One hour later is past the end of the free time.
      expect(snoozeTarget(blocks, p(2026, 11, 11, 18)), isNull);
      expect(snoozeTarget(blocks, p(2026, 11, 11, 18, 30)), isNull);
      // Busy until the day ends.
      expect(snoozeTarget(blocks, p(2026, 11, 11, 19, 30)), isNull);
      expect(snoozeTarget(const [], p(2026, 11, 11, 9)), isNull);
    });
  });

  group('editing', () {
    final draft = NudgeDraft.of(read);

    NudgeDraft edit({
      String? title,
      String? categoryId,
      Set<int>? weekdays,
      String? start,
      String? end,
      int? minMinutes,
      int? durationMin,
    }) => NudgeDraft(
      title: title ?? draft.title,
      categoryId: categoryId ?? draft.categoryId,
      weekdays: weekdays ?? draft.weekdays,
      period: draft.period,
      start: start == null ? draft.start : LocalTime.parse(start),
      end: end == null ? draft.end : LocalTime.parse(end),
      minMinutes: minMinutes ?? draft.minMinutes,
      durationMin: durationMin ?? draft.durationMin,
    );

    test('a draft of a nudge builds the same nudge', () {
      expect(draft.problems(config), isEmpty);
      expect(draft.build('read'), read);
      expect(edit(title: '  Read  ').build('read').title, 'Read');
    });

    test('problems', () {
      expect(edit(title: ' ').problems(config), {NudgeProblem.emptyTitle});
      expect(edit(categoryId: 'gone').problems(config), {
        NudgeProblem.unknownCategory,
      });
      expect(edit(weekdays: {}).problems(config), {NudgeProblem.noDays});
      expect(edit(start: '11:00', end: '11:00').problems(config), {
        NudgeProblem.badWindow,
      });
      expect(edit(minMinutes: 0).problems(config), {NudgeProblem.badMinutes});
      expect(edit(durationMin: 1441).problems(config), {
        NudgeProblem.badDuration,
      });
    });

    test('put, replace and remove', () {
      final clock = FakeClock(p(2026, 11, 11, 12));
      final id = newNudgeId(config, 'Read a paper!');
      expect(id, 'read-a-paper');
      final added = applyConfigEdit(
        config,
        ConfigEdits.putNudge(edit(title: 'Read a paper!').build(id)),
        clock,
      );
      expect(added.nudges.map((n) => n.id), ['read', 'blog', id]);
      final renamed = applyConfigEdit(
        added,
        ConfigEdits.putNudge(edit(title: 'Read').build('read')),
        clock,
      );
      expect(renamed.nudges.map((n) => n.title), [
        'Read',
        'Write a blog post',
        'Read a paper!',
      ]);
      final removed = applyConfigEdit(
        renamed,
        ConfigEdits.removeNudge('blog'),
        clock,
      );
      expect(removed.nudges.map((n) => n.id), ['read', id]);
      expect(
        () => applyConfigEdit(removed, ConfigEdits.removeNudge('blog'), clock),
        throwsA(isA<ConfigEditConflict>()),
      );
    });

    test('deleting a category deletes its nudges', () {
      final c = applyConfigEdit(
        config,
        ConfigEdits.removeCategory('writing'),
        FakeClock(p(2026, 11, 11, 12)),
      );
      expect(c.nudges.map((n) => n.id), ['read']);
    });
  });
}
