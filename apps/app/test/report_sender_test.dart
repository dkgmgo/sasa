import 'package:flutter_test/flutter_test.dart';
import 'package:sasa/src/stats/report_sender.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

final paris = locationFor('Europe/Paris');

DateTime p(int d, [int h = 0, int min = 0]) =>
    utcInstant(tz.TZDateTime(paris, 2026, 11, d, h, min));

final class FakeReportNotifier implements ReportNotifier {
  final shown = <(IsoWeek, String, String)>[];
  bool fail = false;

  @override
  Future<void> show({
    required IsoWeek week,
    required String title,
    required String body,
  }) async {
    if (fail) throw Exception('notifications off');
    shown.add((week, title, body));
  }
}

final class FailingSource implements CalendarSource {
  @override
  Future<List<CalEvent>> events(DateTime from, DateTime to) async =>
      throw const SourceUnavailable('offline');

  @override
  Future<List<TaskItem>> tasks() async => const [];
}

void main() {
  final w45 = IsoWeek(2026, 45);
  late FakeClock clock;
  late MemorySyncFolder mem;
  late SasaFolder folder;
  late EventLog log;
  late FakeReportNotifier notifier;
  late AppConfig config;
  late CalendarSource source;

  setUp(() async {
    // Sunday 8 November 2026, 18:20: the report of 2026-W45 is due.
    clock = FakeClock(p(8, 18, 20));
    mem = MemorySyncFolder();
    folder = SasaFolder(mem);
    log = folder.eventLog(deviceId: 'android-1', clock: clock);
    notifier = FakeReportNotifier();
    config = AppConfig.defaults(clock: clock);
    source = FakeSource();
    await log.append(
      SessionCompleted(
        sessionId: 's1',
        activityId: 'x',
        categoryId: 'reading',
        start: p(2, 9),
        end: p(2, 9, 45),
      ),
    );
  });

  Future<IsoWeek?> send() async => sendWeeklyReport(
    config: config,
    state: (await log.load()).state,
    folder: folder,
    log: log,
    source: source,
    notifier: notifier,
    clock: clock,
    zone: paris,
  );

  test('saves, shows and logs the report once', () async {
    expect(await send(), w45);
    expect(notifier.shown, [
      (
        w45,
        'Your week (2026-W45)',
        'Focus 45 min of 27 h · nudges 1 kept, 4 missed',
      ),
    ]);
    expect(
      mem.files['Sasa/reports/2026-W45.md'],
      startsWith('# Week 2026-W45\n'),
    );
    expect(
      (await log.load()).state.reportGenerated('2026-W45', 'android-1'),
      isTrue,
    );

    clock.advance(const Duration(hours: 1));
    expect(await send(), isNull);
    expect(notifier.shown, hasLength(1));
  });

  test('not before Sunday 18:00', () async {
    clock.set(p(8, 17));
    expect(await send(), isNull);
    expect(mem.files.keys.where((k) => k.contains('reports')), isEmpty);
  });

  test('keeps a report another device saved', () async {
    await folder.saveReport(w45, 'from the laptop\n');
    expect(await send(), w45);
    expect(mem.files['Sasa/reports/2026-W45.md'], 'from the laptop\n');
    expect(notifier.shown, hasLength(1));
  });

  test(
    'a failed notification is not logged, so the next tick retries',
    () async {
      notifier.fail = true;
      expect(await send(), isNull);
      expect((await log.load()).state.reports, isEmpty);
      notifier.fail = false;
      expect(await send(), w45);
    },
  );

  test('without the calendar, planned time is unknown', () async {
    source = FailingSource();
    expect(await send(), w45);
    expect(
      mem.files['Sasa/reports/2026-W45.md'],
      contains('Planned in the calendar: unknown'),
    );
  });

  test('an older task session gets its project from the tasks', () async {
    config = config.copyWith(
      projects: [
        Project(
          id: 'app',
          name: 'Sasa app',
          color: '#336699',
          weekdays: const {DateTime.tuesday},
        ),
      ],
      rules: [
        ...config.rules,
        const MappingRule(
          field: MatchField.list,
          pattern: 'App',
          categoryId: 'research',
          projectId: 'app',
        ),
      ],
    );
    source = FakeSource(
      tasks: [
        TaskItem(
          uid: 't1',
          title: 'Fix sync',
          listName: 'App',
          tags: const [],
          completed: true,
        ),
      ],
    );
    await log.append(
      SessionCompleted(
        sessionId: 's2',
        activityId: taskActivityId('t1'),
        categoryId: 'research',
        start: p(3, 9),
        end: p(3, 9, 30),
      ),
    );
    expect(await send(), w45);
    final md = mem.files['Sasa/reports/2026-W45.md']!;
    expect(md, contains('| Sasa app | 30 min | 4 h | 13 % | 1 |'));
    expect(md, contains('| *No project* | 45 min | – | – | 1 |'));
  });

  test('the notification payload names the week', () {
    expect(weekOfStatsPayload('stats:2026-W45'), w45);
    expect(weekOfStatsPayload('stats:nope'), isNull);
    expect(weekOfStatsPayload('today'), isNull);
    expect(weekOfStatsPayload(null), isNull);
  });
}
