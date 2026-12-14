import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

const mon = DateTime.monday;
const tue = DateTime.tuesday;
const wed = DateTime.wednesday;
const thu = DateTime.thursday;

Project proj(
  String id, {
  Set<int> days = const {},
  bool onHold = false,
  DateTime? deadline,
}) => Project(
  id: id,
  name: id[0].toUpperCase() + id.substring(1),
  color: '#0B7474',
  weekdays: days,
  onHold: onHold,
  deadline: deadline,
);

TaskItem task(String uid, String list, {DateTime? due}) => TaskItem(
  uid: uid,
  title: 'Task $uid',
  listName: list,
  tags: const [],
  due: due,
  completed: false,
);

MappingRule listRule(String list, {String? project}) => MappingRule(
  field: MatchField.list,
  pattern: list,
  categoryId: 'research',
  projectId: project,
);

void main() {
  // Wednesday 11 November 2026, 10:00 in Paris.
  final now = p(2026, 11, 11, 10);
  final base = AppConfig.defaults(clock: FakeClock(now))
      .copyWith(nudges: const []);

  group('Project', () {
    test('round-trips JSON; the deadline is a plain date', () {
      final full = proj(
        'thesis',
        days: {wed, mon},
        onHold: true,
        deadline: DateTime.utc(2026, 12, 15),
      );
      final json = full.toJson();
      expect(json['weekdays'], [mon, wed]);
      expect(json['deadline'], '2026-12-15');
      expect(Project.fromJson(json), full);

      final bare = proj('sasa');
      expect(bare.toJson().containsKey('deadline'), isFalse);
      expect(Project.fromJson(bare.toJson()), bare);
    });

    test('absent weekdays and onHold default to none and active', () {
      final p = Project.fromJson({'id': 'x', 'name': 'X', 'color': '#0B7474'});
      expect(p.weekdays, isEmpty);
      expect(p.onHold, isFalse);
      expect(p.deadline, isNull);
    });

    test('rejects invalid weekdays and dates', () {
      expect(() => proj('x', days: {0}), throwsArgumentError);
      expect(
        () => Project.fromJson({
          'id': 'x',
          'name': 'X',
          'color': '#0B7474',
          'weekdays': [8],
        }),
        throwsFormatException,
      );
      expect(
        () => Project.fromJson({
          'id': 'x',
          'name': 'X',
          'color': '#0B7474',
          'deadline': '2026-02-30',
        }),
        throwsFormatException,
      );
    });

    test('the deadline keeps only the calendar date', () {
      final p = proj('x', deadline: DateTime(2026, 12, 15, 18, 30));
      expect(p.deadline, DateTime.utc(2026, 12, 15));
    });

    test('weekly time: 4 h per project day unless set', () {
      expect(proj('x').targetMin, 0);
      expect(proj('x', days: {mon, wed}).targetMin, 480);
      final set = Project(
        id: 'x',
        name: 'X',
        color: '#0B7474',
        weekdays: {mon, wed},
        weeklyTargetMin: 300,
      );
      expect(set.targetMin, 300);
      expect(set.toJson()['weeklyTargetMin'], 300);
      expect(Project.fromJson(set.toJson()), set);
      expect(proj('x').toJson().containsKey('weeklyTargetMin'), isFalse);
      expect(set.copyWith(name: 'Y').weeklyTargetMin, 300);
      expect(set.copyWith(defaultTarget: true).targetMin, 480);
      expect(set == set.copyWith(weeklyTargetMin: 60), isFalse);
    });

    test('copyWith can clear the deadline', () {
      final p = proj('x', deadline: DateTime.utc(2026, 12, 15));
      expect(p.copyWith(clearDeadline: true).deadline, isNull);
      expect(p.copyWith(onHold: true).deadline, p.deadline);
    });
  });

  group('config', () {
    test('projects are optional in config.json and round-trip', () {
      final json = base.toJson()..remove('projects');
      expect(AppConfig.fromJson(json).projects, isEmpty);

      final c = base.copyWith(
        projects: [
          proj('thesis', days: {mon}),
        ],
      );
      expect(AppConfig.fromJson(c.toJson()), c);
    });

    test('duplicate project ids are rejected', () {
      final json = base.toJson()
        ..['projects'] = [proj('a').toJson(), proj('a').toJson()];
      expect(() => AppConfig.fromJson(json), throwsFormatException);
      expect(
        () => base.copyWith(projects: [proj('a'), proj('a')]),
        throwsArgumentError,
      );
    });

    test('a rule keeps its project through JSON', () {
      final r = listRule('PhD', project: 'thesis');
      expect(r.toJson()['projectId'], 'thesis');
      expect(MappingRule.fromJson(r.toJson()), r);
      expect(listRule('PhD').toJson().containsKey('projectId'), isFalse);
    });
  });

  group('edits', () {
    test('putProject adds, then replaces by id', () {
      var c = ConfigEdits.putProject(proj('thesis'))(base);
      c = ConfigEdits.putProject(proj('sasa'))(c);
      c = ConfigEdits.putProject(proj('thesis', onHold: true))(c);
      expect(c.projects.map((p) => p.id), ['thesis', 'sasa']);
      expect(c.projectById('thesis')!.onHold, isTrue);
    });

    test('removeProject keeps its rules but unlinks them', () {
      final c = base.copyWith(
        projects: [proj('thesis'), proj('sasa')],
        rules: [
          listRule('PhD', project: 'thesis'),
          listRule('Code', project: 'sasa'),
        ],
      );
      final out = ConfigEdits.removeProject('thesis')(c);
      expect(out.projects.map((p) => p.id), ['sasa']);
      expect(out.rules, [listRule('PhD'), listRule('Code', project: 'sasa')]);
      expect(
        () => ConfigEdits.removeProject('thesis')(out),
        throwsA(isA<ConfigEditConflict>()),
      );
    });

    test('newProjectId slugs the name and avoids taken ids', () {
      final c = base.copyWith(projects: [proj('these')]);
      expect(newProjectId(c, 'Thèse'), 'these-2');
      expect(newProjectId(c, 'Sasa app'), 'sasa-app');
      expect(newProjectId(c, '!!!'), 'project');
    });

    test('projectProblems: name, duplicates and colour', () {
      final c = base.copyWith(projects: [proj('thesis')]);
      expect(
        projectProblems(
          Project(id: 'n', name: 'N', color: '#0B7474', weeklyTargetMin: -1),
          c,
        ),
        {ProjectProblem.negativeTarget},
      );
      expect(projectProblems(proj('sasa'), c), isEmpty);
      expect(projectProblems(proj('thesis'), c), isEmpty, reason: 'itself');
      expect(
        projectProblems(
          Project(id: 'other', name: ' thesis ', color: '#0B7474'),
          c,
        ),
        {ProjectProblem.duplicateName},
      );
      expect(projectProblems(Project(id: 'x', name: '', color: 'red'), c), {
        ProjectProblem.emptyName,
        ProjectProblem.badColor,
      });
    });

    test('a rule pointing at a missing project cannot be saved', () {
      final c = base.copyWith(projects: [proj('thesis')]);
      expect(ruleProblems(listRule('PhD', project: 'thesis'), c), isEmpty);
      expect(ruleProblems(listRule('PhD'), c), isEmpty);
      expect(ruleProblems(listRule('PhD', project: 'gone'), c), {
        RuleProblem.unknownProject,
      });
    });
  });

  group('classification', () {
    test('the matching rule gives the project; a missing one gives none', () {
      final c = Categoriser(
        rules: [
          listRule('PhD', project: 'thesis'),
          listRule('Old', project: 'gone'),
          listRule('Misc'),
        ],
        categories: base.categories,
        projects: [proj('thesis')],
      );
      expect(c.classifyTask(task('1', 'PhD'))!.projectId, 'thesis');
      expect(c.classifyTask(task('2', 'Old'))!.projectId, isNull);
      expect(c.classifyTask(task('3', 'Misc'))!.projectId, isNull);
    });
  });

  group('project days', () {
    final thesis = proj('thesis', days: {mon, wed});
    final sasa = proj('sasa', days: {tue, wed});
    final paper = proj('paper', days: {thu});
    final held = proj('held', days: {wed}, onHold: true);
    final loose = proj('loose');
    final config = base.copyWith(projects: [thesis, sasa, paper, held, loose]);

    test('projectsOn: active projects assigned to the weekday, in order', () {
      expect(projectsOn(config, wed), [thesis, sasa]);
      expect(projectsOn(config, thu), [paper]);
      expect(projectsOn(config, DateTime.friday), isEmpty);
    });

    group('projectGate', () {
      ProjectGate gate(Project? project, int weekday, {DateTime? due}) =>
          projectGate(
            project: project,
            today: projectsOn(config, weekday),
            due: due,
            now: now,
          );

      test('no project: always open', () {
        expect(gate(null, wed), ProjectGate.open);
      });

      test('on hold: never, even when urgent or assigned', () {
        expect(gate(held, wed, due: now), ProjectGate.onHold);
      });

      test('assigned today', () {
        expect(gate(thesis, wed), ProjectGate.projectDay);
      });

      test('another project day: left out unless due within 2 days', () {
        expect(gate(paper, wed), ProjectGate.notToday);
        expect(gate(loose, wed), ProjectGate.notToday);
        expect(
          gate(paper, wed, due: now.add(const Duration(days: 3))),
          ProjectGate.notToday,
        );
        expect(
          gate(paper, wed, due: now.add(projectUrgentWithin)),
          ProjectGate.urgent,
        );
        expect(
          gate(paper, wed, due: now.subtract(const Duration(days: 9))),
          ProjectGate.urgent,
          reason: 'overdue',
        );
      });

      test('a day with no project assigned: every active project is open', () {
        expect(gate(thesis, DateTime.friday), ProjectGate.open);
        expect(gate(loose, DateTime.friday), ProjectGate.open);
        expect(gate(held, DateTime.friday), ProjectGate.onHold);
      });
    });
  });

  group('deadline', () {
    test('daysUntil counts local calendar days', () {
      expect(daysUntil(DateTime.utc(2026, 11, 11), now, paris), 0);
      expect(daysUntil(DateTime.utc(2026, 11, 12), now, paris), 1);
      expect(daysUntil(DateTime.utc(2026, 11, 1), now, paris), -10);
      // Late evening in Paris is already the next day in UTC+1 terms only
      // locally: 23:30 Paris on the 11th is still day 0.
      expect(
        daysUntil(DateTime.utc(2026, 11, 11), p(2026, 11, 11, 23, 30), paris),
        0,
      );
      // Across the end of DST (25 October 2026).
      expect(daysUntil(DateTime.utc(2026, 10, 26), p(2026, 10, 24), paris), 2);
    });

    test('deadlineText', () {
      expect(deadlineText(0), 'deadline today');
      expect(deadlineText(1), 'deadline tomorrow');
      expect(deadlineText(12), 'deadline in 12 days');
      expect(deadlineText(-1), 'deadline passed yesterday');
      expect(deadlineText(-4), 'deadline passed 4 days ago');
    });
  });

  group('display', () {
    test('weekdayShort', () {
      expect(
        [for (var d = 1; d <= 7; d++) weekdayShort(d)],
        ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
      );
    });

    test('describeProject: days, hold and deadline', () {
      expect(describeProject(proj('a', days: {wed, mon})), 'Mon, Wed');
      expect(describeProject(proj('a')), 'No day of its own');
      expect(describeProject(proj('a', days: {mon}, onHold: true)), 'On hold');
      expect(
        describeProject(
          proj('a', days: {thu}, deadline: DateTime.utc(2026, 12, 15)),
        ),
        'Thu · deadline Tue 15 Dec',
      );
    });
  });

  group('suggester', () {
    final thesis = proj('thesis', days: {wed});
    final paper = proj('paper', days: {thu});
    final held = proj('held', onHold: true);
    final config = base.copyWith(
      templates: const [],
      projects: [thesis, paper, held],
      rules: [
        listRule('PhD', project: 'thesis'),
        listRule('Paper', project: 'paper'),
        listRule('Held', project: 'held'),
        listRule('Misc'),
      ],
    );

    SuggestContext ctx(AppConfig c, DateTime at) => SuggestContext(
      config: c,
      state: AppState.empty,
      now: at,
      zone: paris,
      freeMin: 120,
    );

    test('task candidates carry their project, through JSON too', () {
      final a = taskCandidates([task('1', 'PhD'), task('2', 'Misc')], config);
      expect(a.map((x) => x.projectId), ['thesis', null]);
      expect(Activity.fromJson(a.first.toJson()), a.first);
      expect(a.last.toJson().containsKey('projectId'), isFalse);
    });

    test('filters on-hold and other-day projects, keeps the rest', () {
      final r = suggest(
        tasks: [
          task('t', 'PhD'),
          task('p', 'Paper'),
          task('urgent', 'Paper', due: now.add(const Duration(days: 1))),
          task('h', 'Held', due: now),
          task('m', 'Misc'),
        ],
        context: ctx(config, now),
      );
      bool isTask(Activity a) => a.source == ActivitySource.task;
      expect(
        r.ranked
            .where((s) => isTask(s.activity))
            .map((s) => s.activity.refId)
            .toSet(),
        {'t', 'urgent', 'm'},
      );
      expect(
        {
          for (final x in r.rejected)
            if (isTask(x.activity)) x.activity.refId: x.reason,
        },
        {'p': Rejection.notProjectDay, 'h': Rejection.onHold},
      );
      // Project work follows the same project days.
      expect(r.ranked.map((s) => s.activity.id), contains('project:thesis'));
      expect(
        {
          for (final x in r.rejected)
            if (!isTask(x.activity)) x.activity.id: x.reason,
        },
        {'project:paper': Rejection.notProjectDay},
      );
    });

    test('a day with no project assigned opens every active project', () {
      final friday = p(2026, 11, 13, 10);
      final r = suggest(
        tasks: [task('t', 'PhD'), task('p', 'Paper'), task('h', 'Held')],
        context: ctx(config, friday),
      );
      expect(
        r.ranked
            .where((s) => s.activity.source == ActivitySource.task)
            .map((s) => s.activity.refId)
            .toSet(),
        {'t', 'p'},
      );
      expect(
        r.ranked
            .where((s) => s.activity.source == ActivitySource.project)
            .map((s) => s.activity.id)
            .toSet(),
        {'project:thesis', 'project:paper'},
      );
    });

    test('templates and nudges are never held back by projects', () {
      final c = AppConfig.defaults(clock: FakeClock(now))
          .copyWith(projects: [thesis]);
      final r = suggest(tasks: const [], context: ctx(c, now));
      expect(r.ranked, isNotEmpty);
      expect(
        r.rejected.where((x) => x.reason == Rejection.notProjectDay),
        isEmpty,
      );
    });

    test('a project chip says why it is allowed today', () {
      Reason chipFor(String refId, DateTime at, List<TaskItem> tasks) =>
          suggest(
            tasks: tasks,
            context: ctx(config, at),
          ).ranked.firstWhere((s) => s.activity.refId == refId).reasons.first;

      final tasks = [
        task('t', 'PhD'),
        task('u', 'Paper', due: now.add(const Duration(hours: 5))),
      ];
      expect(
        chipFor('t', now, tasks),
        const Reason(ReasonKind.project, 'Thesis day'),
      );
      expect(
        chipFor('u', now, tasks),
        const Reason(ReasonKind.project, 'Paper, due soon'),
      );
      expect(
        chipFor('t', p(2026, 11, 13, 10), tasks),
        const Reason(ReasonKind.project, 'Thesis'),
      );
    });
  });

  group('today', () {
    test('lists the projects of the day with their deadline', () {
      final c = base.copyWith(
        projects: [
          proj('thesis', days: {wed}, deadline: DateTime.utc(2026, 11, 20)),
          proj('sasa', days: {wed}),
          proj('paper', days: {thu}),
          proj('held', days: {wed}, onHold: true),
        ],
      );
      final view = buildToday(
        config: c,
        events: const [],
        tasks: const [],
        now: now,
        zone: paris,
      );
      expect(view.projects.map((x) => x.project.id), ['thesis', 'sasa']);
      expect(view.projects.map((x) => x.daysToDeadline), [9, null]);
      expect(view.openProjectDay, isFalse);
    });

    test('a day with no project assigned, but active projects, is open', () {
      ({List<ProjectToday> projects, bool open}) at(List<Project> projects) {
        final v = buildToday(
          config: base.copyWith(projects: projects),
          events: const [],
          tasks: const [],
          now: now,
          zone: paris,
        );
        return (projects: v.projects, open: v.openProjectDay);
      }

      expect(
        at([
          proj('paper', days: {thu}),
        ]).open,
        isTrue,
      );
      expect(
        at([
          proj('paper', days: {thu}),
        ]).projects,
        isEmpty,
      );
      expect(at([proj('held', onHold: true)]).open, isFalse);
      expect(at(const []).open, isFalse);
    });
  });
}
