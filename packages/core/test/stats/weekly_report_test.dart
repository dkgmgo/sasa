import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

var _seq = 0;

LogEvent ev(DateTime ts, EventPayload p, {String device = 'linux-1'}) =>
    LogEvent(
      id: 'r${_seq++}',
      ts: ts,
      device: device,
      type: p.type,
      v: eventSchemaVersion,
      data: p.toJson(),
    );

LogEvent session(DateTime start, int minutes, String cat, {String? projectId}) {
  final end = start.add(Duration(minutes: minutes));
  final id = 's${_seq++}';
  return ev(
    end,
    SessionCompleted(
      sessionId: id,
      activityId: 'x',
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
    projects: [
      Project(
        id: 'thesis',
        name: 'Thesis',
        color: '#336699',
        weekdays: {DateTime.monday, DateTime.thursday},
      ),
      Project(
        id: 'app',
        name: 'Sasa | app',
        color: '#993366',
        weeklyTargetMin: 90,
      ),
    ],
    rules: const [
      MappingRule(
        field: MatchField.calendar,
        pattern: 'Cours',
        categoryId: 'teaching',
      ),
    ],
  );
  final w45 = IsoWeek(2026, 45);

  WeeklyStats stats({
    List<LogEvent> log = const [],
    List<CalEvent>? events = const [],
    DateTime? now,
  }) => computeWeeklyStats(
    config: config,
    state: AppState.fold(log),
    events: events,
    week: w45,
    now: now ?? p(2026, 11, 8, 18),
    zone: paris,
  );

  group('renderWeeklyReport', () {
    test('a full week', () {
      final s = stats(
        events: [
          event(p(2026, 11, 2, 10), p(2026, 11, 2, 12), calendarName: 'Cours'),
          event(p(2026, 11, 3, 14), p(2026, 11, 3, 15), title: 'Dentist'),
        ],
        log: [
          session(p(2026, 11, 2, 9), 45, 'reading'),
          session(p(2026, 11, 2, 14), 90, 'research', projectId: 'thesis'),
          session(p(2026, 11, 4, 9), 30, 'reading'),
          session(p(2026, 11, 8, 15), 60, 'writing'),
          ev(
            p(2026, 10, 1),
            const PaperAdded(
              paperId: 'a',
              title: 'Attention | is all',
              source: 'manual',
              doi: '10.1000/x',
            ),
          ),
          ev(
            p(2026, 11, 4, 10),
            const PaperStatusChanged(paperId: 'a', status: PaperStatus.read),
          ),
        ],
      );
      expect(renderWeeklyReport(s, zone: paris), r'''
# Week 2026-W45

Mon 2 Nov – Sun 8 Nov 2026 · generated Sun 8 Nov 18:00 (week in progress)

## Summary

- Focus time: 3 h 45 in 4 sessions (target 27 h, 14 %)
- Planned in the calendar: 2 h (and 1 h unclassified)
- Nudges: 3 kept, 3 missed
- Papers read: 1

## Time by category

| Category | Planned | Actual | Target | Done |
|---|--:|--:|--:|--:|
| Reading | – | 1 h 15 | 8 h | 16 % |
| Research | – | 1 h 30 | 15 h | 10 % |
| Writing/Blog | – | 1 h | 2 h | 50 % |
| News/Veille | – | – | 1 h | 0 % |
| Teaching | 2 h | – | – | – |
| Admin | – | – | 1 h | 0 % |
| **Total** | 2 h | 3 h 45 | 27 h | 14 % |

Planned: calendar events matched by a rule. Actual: focus sessions, completed or abandoned.

## Time by project

| Project | Actual | Target | Done | Sessions |
|---|--:|--:|--:|--:|
| Thesis | 1 h 30 | 8 h | 19 % | 1 |
| Sasa \| app | – | 1 h 30 | 0 % | – |
| *No project* | 2 h 15 | – | – | 3 |
| **Total** | 3 h 45 | 9 h 30 | 39 % | 4 |

Target: the time set for each project, by default 4 h per project day.

## Day by day

| | Mon | Tue | Wed | Thu | Fri | Sat | Sun |
|---|--:|--:|--:|--:|--:|--:|--:|
| Sessions | 2 | – | 1 | – | – | – | 1 |
| Reading | 45 min | – | 30 min | – | – | – | – |
| Research | 1 h 30 | – | – | – | – | – | – |
| Writing/Blog | – | – | – | – | – | – | 1 h |
| **Total** | 2 h 15 | – | 30 min | – | – | – | 1 h |

## Nudges

- **Read a paper** (Weekdays · 09:00–11:00 · 30 min a day): 2 kept, 3 missed (Mon kept · Tue missed · Wed kept · Thu missed · Fri missed)
- **Write a blog post** (Sun · 14:00–18:00 · 45 min a week): kept (1 h of 45 min)

## Papers read

- Attention | is all (doi:10.1000/x)
''');
    });

    test('unknown planned time and an empty week', () {
      final text = renderWeeklyReport(
        stats(events: null, now: p(2026, 11, 10, 9)),
        zone: paris,
      );
      expect(
        text,
        contains(
          '- Planned in the calendar: unknown (the calendar could not be '
          'loaded)',
        ),
      );
      expect(text, contains('| Reading | ? | – | 8 h | 0 % |'));
      expect(text, contains('| Thesis | – | 8 h | 0 % | – |'));
      expect(text, isNot(contains('No project')));
      expect(text, contains('generated Tue 10 Nov 09:00\n'));
      expect(text, contains('- Focus time: 0 min in 0 sessions'));
      expect(text, isNot(contains('## Papers read')));
    });
  });

  test('weeklyReportNotification', () {
    final s = stats(log: [session(p(2026, 11, 2, 9), 45, 'reading')]);
    expect(weeklyReportNotification(s), (
      'Your week (2026-W45)',
      'Focus 45 min of 27 h · nudges 1 kept, 4 missed',
    ));
  });

  test('formatWeekRange across a year end', () {
    expect(
      formatWeekRange(IsoWeek(2026, 53)),
      'Mon 28 Dec 2026 – Sun 3 Jan 2027',
    );
  });

  group('weeklyReportDue', () {
    IsoWeek? due(DateTime now, {List<LogEvent> log = const []}) =>
        weeklyReportDue(
          state: AppState.fold(log),
          deviceId: 'linux-1',
          now: now,
          zone: paris,
        );

    test('from Sunday 18:00 until Monday 18:00', () {
      expect(due(p(2026, 11, 8, 17, 59)), isNull);
      expect(due(p(2026, 11, 8, 18)), w45);
      expect(due(p(2026, 11, 9, 9)), w45);
      expect(due(p(2026, 11, 9, 17, 59)), w45);
      expect(due(p(2026, 11, 9, 18)), isNull);
      expect(due(p(2026, 11, 11, 12)), isNull);
    });

    test('once per device', () {
      final mine = ev(
        p(2026, 11, 8, 18),
        const ReportGenerated(week: '2026-W45'),
      );
      final other = ev(
        p(2026, 11, 8, 18),
        const ReportGenerated(week: '2026-W45'),
        device: 'android-1',
      );
      expect(due(p(2026, 11, 8, 19), log: [mine]), isNull);
      expect(due(p(2026, 11, 8, 19), log: [other]), w45);
    });

    test('on the Sunday clocks go back', () {
      // Sunday 25 October 2026 has 25 hours in Paris.
      expect(due(p(2026, 10, 25, 18)), IsoWeek(2026, 43));
      expect(due(p(2026, 10, 26, 17, 59)), IsoWeek(2026, 43));
      expect(due(p(2026, 10, 26, 18)), isNull);
    });
  });

  test('reports are saved under reports/ in the app folder', () async {
    final mem = MemorySyncFolder();
    final folder = SasaFolder(mem);
    expect(folder.reportPath(w45), 'Sasa/reports/2026-W45.md');
    expect(await folder.loadReport(w45), isNull);
    expect(await folder.saveReport(w45, 'one\n'), isTrue);
    expect(await folder.saveReport(w45, 'two\n', overwrite: false), isFalse);
    expect(await folder.loadReport(w45), 'one\n');
    expect(await folder.saveReport(w45, 'two\n'), isTrue);
    expect(mem.files['Sasa/reports/2026-W45.md'], 'two\n');
  });
}
