import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

var _seq = 0;

LogEvent ev(DateTime ts, EventPayload p) => LogEvent(
  id: 'w${_seq++}',
  ts: ts,
  device: 'linux-1',
  type: p.type,
  v: eventSchemaVersion,
  data: p.toJson(),
);

/// A completed session of [minutes] from [start].
LogEvent session(
  DateTime start,
  int minutes, {
  String cat = 'research',
  String? projectId,
}) {
  final end = start.add(Duration(minutes: minutes));
  return ev(
    end,
    SessionCompleted(
      sessionId: 's${_seq++}',
      activityId: 'x',
      categoryId: cat,
      start: start,
      end: end,
      projectId: projectId,
    ),
  );
}

void main() {
  // Wednesday 11 November 2026, 10:00 in Paris: third day of the week.
  final now = p(2026, 11, 11, 10);
  final thesis = Project(
    id: 'thesis',
    name: 'Thesis',
    color: '#336699',
    weeklyTargetMin: 7 * 60,
  );
  final base = AppConfig.defaults(clock: FakeClock(now)).copyWith(
    nudges: const [],
    templates: const [],
    projects: [thesis],
    rules: const [
      MappingRule(
        field: MatchField.list,
        pattern: 'Thesis',
        categoryId: 'writing',
        projectId: 'thesis',
      ),
      MappingRule(
        field: MatchField.calendar,
        pattern: 'Thesis',
        categoryId: 'research',
        priority: 5,
        durationMin: 120,
        minChunkMin: 30,
        projectId: 'thesis',
      ),
    ],
  );

  SuggestContext ctx({
    AppConfig? config,
    List<LogEvent> events = const [],
    int freeMin = 120,
    DateTime? at,
  }) => SuggestContext(
    config: config ?? base,
    state: AppState.fold(events),
    now: at ?? now,
    zone: paris,
    freeMin: freeMin,
  );

  group('project work', () {
    test('category and length from the highest-priority rule', () {
      final w = projectWork(base, thesis)!;
      expect(w.category.id, 'research');
      expect(w.durationMin, 120);
      expect(w.minChunkMin, 30);
    });

    test('rule without length: the category default, chunks of 25', () {
      final config = base.copyWith(rules: [base.rules.first]);
      final w = projectWork(config, thesis)!;
      expect(w.category.id, 'writing');
      expect(w.durationMin, 60);
      expect(w.minChunkMin, 25);
    });

    test('no rule names the project: none', () {
      expect(projectWork(base.copyWith(rules: const []), thesis), isNull);
    });

    test('a rule whose category is gone is skipped', () {
      final config = base.copyWith(
        categories: [
          for (final c in base.categories)
            if (c.id != 'research') c,
        ],
      );
      expect(projectWork(config, thesis)!.category.id, 'writing');
    });
  });

  group('candidates', () {
    test('a project behind its target is suggested', () {
      final a = projectCandidates(ctx()).single;
      expect(a.id, 'project:thesis');
      expect(a.title, 'Work on Thesis');
      expect(a.categoryId, 'research');
      expect(a.projectId, 'thesis');
      expect(a.refId, 'thesis');
      expect(a.source, ActivitySource.project);
      expect(a.durationMin, 120);
      expect(a.minChunkMin, 30);
    });

    test('not once the weekly target is reached', () {
      final events = [session(p(2026, 11, 9, 9), 7 * 60, projectId: 'thesis')];
      expect(projectCandidates(ctx(events: events)), isEmpty);
    });

    test('time of other projects or none does not count', () {
      final events = [
        session(p(2026, 11, 9, 9), 7 * 60, projectId: 'other'),
        session(p(2026, 11, 10, 9), 7 * 60),
      ];
      expect(projectCandidates(ctx(events: events)), hasLength(1));
    });

    test('last week does not count', () {
      final events = [session(p(2026, 11, 2, 9), 7 * 60, projectId: 'thesis')];
      expect(projectCandidates(ctx(events: events)), hasLength(1));
    });

    test('on hold, without a target, or without a rule: not suggested', () {
      for (final p in [
        thesis.copyWith(onHold: true),
        Project(id: 'thesis', name: 'Thesis', color: '#336699'),
      ]) {
        expect(
          projectCandidates(ctx(config: base.copyWith(projects: [p]))),
          isEmpty,
        );
      }
      expect(
        projectCandidates(ctx(config: base.copyWith(rules: const []))),
        isEmpty,
      );
    });

    test('part of every candidate', () {
      expect(
        allCandidates(const [], ctx()).map((a) => a.id),
        contains('project:thesis'),
      );
    });
  });

  group('ranking', () {
    test('neglect is the project share of its own target', () {
      // 3 days in: 3 h prorated of 7 h; 90 min done = 0.5.
      final c = ctx(
        events: [session(p(2026, 11, 9, 9), 90, projectId: 'thesis')],
      );
      final s = suggest(tasks: const [], context: c).ranked.single;
      expect(s.activity.id, 'project:thesis');
      expect(s.score.neglect, closeTo(0.5, 1e-9));
      expect(
        s.reasons.map((r) => r.text),
        contains('Thesis: 1 h 30/7 h this week'),
      );
      expect(s.reasons.first.kind, ReasonKind.project);
    });

    test('split to the free time when the chunk fits', () {
      final s = suggest(
        tasks: const [],
        context: ctx(freeMin: 45),
      ).ranked.single;
      expect(s.plannedMin, 45);
      expect(s.isChunk, isTrue);
    });

    test("on another project's day, it waits", () {
      final config = base.copyWith(
        projects: [
          thesis,
          Project(
            id: 'paper',
            name: 'Paper',
            color: '#993366',
            weekdays: const {DateTime.wednesday},
          ),
        ],
      );
      final result = suggest(
        tasks: const [],
        context: ctx(config: config),
      );
      expect(result.ranked, isEmpty);
      expect(result.rejected.single.reason, Rejection.notProjectDay);
    });
  });
}
