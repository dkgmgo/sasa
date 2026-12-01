import 'dart:io';

import 'package:sasa_cli/sasa_cli.dart';
import 'package:sasa_core/io.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';
import 'package:timezone/timezone.dart' as tz;

import 'fakes.dart';

final paris = locationFor('Europe/Paris');

DateTime p(int y, int m, int d, [int h = 0, int min = 0]) =>
    utcInstant(tz.TZDateTime(paris, y, m, d, h, min));

void main() {
  late Directory tmp;
  late String sync;
  late Map<String, String> env;
  late FakeClock clock;
  late FakeNotifier notifier;
  late FakeSource source;
  final ranges = <(DateTime, DateTime)>[];

  SasaFolder folder() => SasaFolder(IoSyncFolder(sync));
  final w45 = IsoWeek(2026, 45);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('sasa-cli-');
    sync = '${tmp.path}/Sync';
    Directory(sync).createSync();
    env = {
      'XDG_CONFIG_HOME': '${tmp.path}/config',
      'SASA_CALDAV_URL': 'https://dav.example.org/',
      'SASA_CALDAV_USER': 'me',
      'SASA_CALDAV_PASSWORD': 'hunter2',
    };
    // Sunday 8 November 2026, 18:05: the report of 2026-W45 is due.
    clock = FakeClock(p(2026, 11, 8, 18, 5));
    notifier = FakeNotifier();
    ranges.clear();
    source = FakeSource(
      events: [
        CalEvent(
          uid: 'tp',
          title: 'Networks lab',
          start: p(2026, 11, 2, 10),
          end: p(2026, 11, 2, 12),
          allDay: false,
          busy: true,
          calendarName: 'Cours',
        ),
      ],
    );
    await folder().saveConfig(
      AppConfig.defaults(clock: clock).copyWith(
        rules: const [
          MappingRule(
            field: MatchField.calendar,
            pattern: 'Cours',
            categoryId: 'teaching',
          ),
        ],
      ),
    );
    await DeviceFile('${tmp.path}/config/sasa/device.json')
        .write(DeviceInfo(deviceId: 'linux-test', syncFolder: sync));
    await folder()
        .eventLog(deviceId: 'android-1', clock: clock)
        .append(
          SessionCompleted(
            sessionId: 's1',
            activityId: 'x',
            categoryId: 'reading',
            start: p(2026, 11, 2, 9),
            end: p(2026, 11, 2, 9, 45),
          ),
        );
  });
  tearDown(() => tmp.delete(recursive: true));

  Future<(int, String, String)> sasa(List<String> args) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runSasa(
      args,
      out,
      err,
      env: env,
      keyring: () async => null,
      clock: clock,
      notifier: notifier,
      sourceFor: (account, zone) => _RecordingSource(source, ranges),
      run: (exe, a) async => ProcessResult(0, 0, '', ''),
      executable: '/opt/sasa/sasa',
    );
    return (code, '$out', '$err');
  }

  Future<AppState> state() async =>
      (await folder().eventLog(deviceId: 'x', clock: clock).load()).state;

  group('sasa report', () {
    test('--week prints and saves that week', () async {
      clock.set(p(2026, 11, 20, 12));
      final (code, out, err) = await sasa(['report', '--week', '2026-W45']);
      expect(code, 0, reason: err);
      expect(out, startsWith('# Week 2026-W45\n'));
      expect(out, contains('| Reading | – | 45 min | 8 h | 9 % |'));
      expect(out, contains('| Teaching | 2 h | – | – | – |'));
      expect(err, contains('Saved to $sync/Sasa/reports/2026-W45.md'));
      expect(File('$sync/Sasa/reports/2026-W45.md').readAsStringSync(), out);
      // Only the week's events are read, not the tasks.
      expect(ranges, [(p(2026, 11, 2), p(2026, 11, 9))]);
      // A manual report is not announced.
      expect(notifier.shown, isEmpty);
      expect((await state()).reports, isEmpty);
    });

    test('defaults to this week; "last" is the one before', () async {
      clock.set(p(2026, 11, 10, 9));
      final (_, thisWeek, _) = await sasa(['report', '--no-save']);
      expect(thisWeek, startsWith('# Week 2026-W46\n'));
      final (_, last, _) = await sasa(['report', '--week', 'last']);
      expect(last, startsWith('# Week 2026-W45\n'));
      expect(File('$sync/Sasa/reports/2026-W46.md').existsSync(), isFalse);
      expect(File('$sync/Sasa/reports/2026-W45.md').existsSync(), isTrue);
    });

    test('a bad week is a usage error', () async {
      final (code, _, err) = await sasa(['report', '--week', '2026-45']);
      expect(code, exitUsage);
      expect(err, contains('Not a week like 2026-W45'));
    });

    test('without a CalDAV account, planned time is unknown', () async {
      env.remove('SASA_CALDAV_URL');
      final (code, out, err) = await sasa(['report', '--week', '2026-W45']);
      expect(code, 0);
      expect(err, contains('No CalDAV account: no events are read.'));
      expect(out, contains('| Reading | ? | 45 min | 8 h | 9 % |'));
    });
  });

  group('tick', () {
    Future<(int, String, String)> tick() =>
        sasa(['tick', '--no-nudges', '--unit-dir', '${tmp.path}/units']);

    test('on Sunday evening: saves, notifies and logs the report', () async {
      final (code, out, err) = await tick();
      expect(code, 0, reason: err);
      expect(notifier.shown, [
        (
          'Your week (2026-W45)',
          'Focus 45 min of 27 h · nudges 1 kept, 4 missed',
        ),
      ]);
      expect(out, contains('Weekly report 2026-W45: saved to'));
      expect(
        File('$sync/Sasa/reports/2026-W45.md').readAsStringSync(),
        startsWith('# Week 2026-W45\n'),
      );
      expect((await state()).reportGenerated('2026-W45', 'linux-test'), isTrue);

      // Once per device.
      clock.advance(const Duration(minutes: 15));
      final (_, out2, _) = await tick();
      expect(notifier.shown, hasLength(1));
      expect(out2, contains('Weekly report: not due.'));
    });

    test('before Sunday 18:00 nothing happens', () async {
      clock.set(p(2026, 11, 8, 17, 45));
      final (_, out, _) = await tick();
      expect(out, contains('Weekly report: not due.'));
      expect(notifier.shown, isEmpty);
      expect(ranges, isEmpty);
    });

    test('a report saved by another device is kept, still announced', () async {
      await folder().saveReport(w45, 'from the phone\n');
      final (_, out, _) = await tick();
      expect(out, contains('Weekly report 2026-W45: already in'));
      expect(notifier.shown, hasLength(1));
      expect(
        File('$sync/Sasa/reports/2026-W45.md').readAsStringSync(),
        'from the phone\n',
      );
    });

    test(
      'a failed notification is not logged, so the next tick retries',
      () async {
        notifier.fail = true;
        final (code, _, err) = await tick();
        expect(code, exitUnavailable);
        expect(err, contains('Could not show the weekly report'));
        expect((await state()).reports, isEmpty);

        notifier.fail = false;
        clock.advance(const Duration(minutes: 15));
        await tick();
        expect(notifier.shown.map((n) => n.$1), ['Your week (2026-W45)']);
      },
    );
  });
}

/// Records the ranges asked for.
final class _RecordingSource implements CalendarSource {
  _RecordingSource(this._inner, this._ranges);

  final CalendarSource _inner;
  final List<(DateTime, DateTime)> _ranges;

  @override
  Future<List<CalEvent>> events(DateTime from, DateTime to) {
    _ranges.add((from, to));
    return _inner.events(from, to);
  }

  @override
  Future<List<TaskItem>> tasks() => _inner.tasks();
}
