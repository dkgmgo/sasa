import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

var _seq = 0;

LogEvent ev(DateTime ts, EventPayload p) => LogEvent(
  id: 'c${_seq++}',
  ts: ts,
  device: 'linux-1',
  type: p.type,
  v: eventSchemaVersion,
  data: p.toJson(),
);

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
  final now = z(2026, 12, 14, 9);
  final base = AppConfig.defaults(clock: FakeClock(now)).copyWith(
    rules: const [
      MappingRule(
        field: MatchField.list,
        pattern: 'PhD',
        categoryId: 'research',
      ),
      MappingRule(
        field: MatchField.list,
        pattern: 'Paused',
        categoryId: 'writing',
        projectId: 'paused',
      ),
    ],
    projects: [
      Project(id: 'paused', name: 'Paused', color: '#888888', onHold: true),
    ],
  );
  final state = AppState.fold([
    ev(
      now,
      const PaperAdded(
        paperId: 'doi:a',
        title: 'Attention',
        source: paperSourceManual,
      ),
    ),
    ev(
      now.add(const Duration(minutes: 1)),
      const PaperAdded(
        paperId: 'doi:b',
        title: 'Transformers',
        source: paperSourceManual,
      ),
    ),
  ]);

  List<FocusChoice> choices({
    List<TaskItem> tasks = const [],
    AppConfig? config,
    AppState? st,
  }) => focusChoices(tasks: tasks, config: config ?? base, state: st ?? state);

  group('choices', () {
    test('tasks by due date (none last), then papers, then routines', () {
      final c = choices(
        tasks: [
          task('later', due: z(2026, 12, 20)),
          task('undated', title: 'A undated'),
          task('soon', due: z(2026, 12, 15)),
        ],
      );
      expect(c.map((x) => x.activity.id), [
        'task:soon',
        'task:later',
        'task:undated',
        'paper:doi:a',
        'paper:doi:b',
        'template:deep-research',
        'template:news',
        'template:blog',
      ]);
      expect(c.map((x) => x.kind).toSet(), FocusChoiceKind.values.toSet());
    });

    test('completed, unclassified and on-hold tasks are left out', () {
      final c = choices(
        tasks: [
          task('done', completed: true),
          task('other', list: 'Groceries'),
          task('paused', list: 'Paused'),
        ],
      );
      expect(c.where((x) => x.kind == FocusChoiceKind.task), isEmpty);
    });

    test('a task keeps its rule: category, project, length', () {
      final t = choices(tasks: [task('t')]).first;
      expect(t.activity.categoryId, 'research');
      expect(t.category.id, 'research');
      expect(t.activity.refId, 't');
      expect(t.activity.durationMin, 90); // Research default.
    });

    test('a queued paper is read in the paper template category', () {
      final paper = choices().firstWhere(
        (x) => x.kind == FocusChoiceKind.paper,
      );
      expect(paper.activity.title, 'Read “Attention”');
      expect(paper.activity.paperId, 'doi:a');
      expect(paper.activity.categoryId, 'reading');
      expect(paper.activity.durationMin, 45);
      expect(paper.activity.source, ActivitySource.paper);
      // Starting it moves the paper to "being read".
      expect(
        readingStartedBy(paper.activity, state)?.status,
        PaperStatus.reading,
      );
    });

    test('papers that were read are not offered', () {
      final st = AppState.fold([
        ev(
          now,
          const PaperAdded(
            paperId: 'doi:a',
            title: 'A',
            source: paperSourceManual,
          ),
        ),
        ev(
          now.add(const Duration(minutes: 1)),
          const PaperStatusChanged(paperId: 'doi:a', status: PaperStatus.read),
        ),
      ]);
      expect(
        choices(st: st).where((x) => x.kind == FocusChoiceKind.paper),
        isEmpty,
      );
    });

    test('without a paper template, papers are not offered', () {
      final config = base.copyWith(
        templates: [
          for (final t in base.templates)
            if (!t.paperQueue) t,
        ],
        nudges: const [],
      );
      expect(
        choices(config: config).where((x) => x.kind == FocusChoiceKind.paper),
        isEmpty,
      );
    });

    test('without templates, a paper nudge gives the category', () {
      final config = base.copyWith(templates: const []);
      final paper = choices(config: config)
          .firstWhere((x) => x.kind == FocusChoiceKind.paper);
      expect(paper.activity.categoryId, 'reading');
      expect(
        choices(config: config).where((x) => x.kind == FocusChoiceKind.routine),
        isEmpty,
      );
    });
  });

  group('search', () {
    test('matches title or category name, any case', () {
      final c = choices(tasks: [task('t', title: 'Fix the proof')]);
      expect(searchFocusChoices(c, 'PROOF').map((x) => x.activity.id), [
        'task:t',
      ]);
      expect(searchFocusChoices(c, 'veille').map((x) => x.activity.id), [
        'template:news',
      ]);
      expect(searchFocusChoices(c, '  '), c);
    });
  });

  group('something else', () {
    final writing = base.categoryById('writing')!;

    test('a typed title in a category', () {
      final a = manualFocusActivity(
        id: 'u1',
        title: '  Slides for Friday ',
        category: writing,
      );
      expect(a.id, 'manual:u1');
      expect(a.title, 'Slides for Friday');
      expect(a.categoryId, 'writing');
      expect(a.durationMin, writing.defaultDurationMin);
      expect(a.energy, writing.defaultEnergy);
      expect(a.source, ActivitySource.manual);
      expect(a.projectId, isNull);
      expect(a.paperId, isNull);
    });

    test('no title: the category name', () {
      expect(
        manualFocusActivity(id: 'u', title: ' ', category: writing).title,
        'Writing/Blog',
      );
    });
  });

  group('durations', () {
    test('presets plus the activity length, sorted', () {
      expect(focusDurations(45), [15, 25, 45, 60, 90]);
      expect(focusDurations(20), [15, 20, 25, 45, 60, 90]);
      expect(focusDurations(120), [15, 25, 45, 60, 90, 120]);
    });

    test('a zero length is not offered', () {
      expect(focusDurations(0), [15, 25, 45, 60, 90]);
    });
  });
}
