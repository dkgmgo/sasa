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
  late FakeSource source;

  SasaFolder folder() => SasaFolder(IoSyncFolder(sync));

  Future<void> writeDeviceFile(String id) async {
    await DeviceFile('${tmp.path}/config/sasa/device.json')
        .write(DeviceInfo(deviceId: id, syncFolder: sync));
  }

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
    // Monday 9 November, 09:00: free until the lab at 10:30.
    clock = FakeClock(p(2026, 11, 9, 9));
    source = FakeSource(
      events: [
        CalEvent(
          uid: 'tp',
          title: 'Networks lab',
          start: p(2026, 11, 9, 10, 30),
          end: p(2026, 11, 9, 12, 30),
          allDay: false,
          busy: true,
          calendarName: 'Cours',
        ),
      ],
      tasks: [
        TaskItem(
          uid: 'r',
          title: 'review for X',
          listName: 'PhD',
          tags: const [],
          due: p(2026, 11, 9, 18),
          completed: false,
        ),
      ],
    );
    await folder().saveConfig(
      AppConfig.defaults(clock: clock).copyWith(
        rules: const [
          MappingRule(
            field: MatchField.list,
            pattern: 'PhD',
            categoryId: 'research',
            durationMin: 60,
          ),
        ],
      ),
    );
  });
  tearDown(() => tmp.delete(recursive: true));

  Future<(int, String, String)> run(
    List<String> args, {
    CalendarSource? from,
  }) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runSasa(
      ['--folder', sync, ...args],
      out,
      err,
      env: env,
      keyring: () async => null,
      clock: clock,
      notifier: FakeNotifier(),
      sourceFor: (_, _) => from ?? source,
    );
    return (code, '$out', '$err');
  }

  test('prints the top suggestion for the current free block', () async {
    final (code, out, err) = await run(['suggest']);
    expect(err, isEmpty);
    expect(code, 0);
    // 09:00–10:25: the lab starts at 10:30, minus the 5-min buffer.
    expect(out, startsWith('Free now: 09:00–10:25 (1 h 25)\n'));
    expect(out, contains('→ review for X (Research · 1 h)\n'));
    expect(out, contains('  why: due today · '));
    expect(out, contains('score '));
    expect(out, isNot(contains('2. ')));
    expect(out + err, isNot(contains('hunter2')));
  });

  test('--count lists more, best first', () async {
    final (code, out, _) = await run(['suggest', '--count', '3']);
    expect(code, 0);
    expect(out, contains('1. review for X'));
    expect(out, contains('2. '));
    expect(out, contains('3. '));
  });

  test('--energy low filters out demanding work', () async {
    final (code, out, _) = await run(['suggest', '--energy', 'low']);
    expect(code, 0);
    expect(out, contains('→ News/veille (News/Veille · 20 min)'));
  });

  test('not free now: says when the next block is', () async {
    clock.set(p(2026, 11, 9, 11));
    final (code, out, _) = await run(['suggest']);
    expect(code, 0);
    expect(out, contains('Busy now, per your calendar. Next free: 12:35'));
    expect(out, contains('--minutes'));
    expect(out, isNot(contains('→')));
  });

  test('--minutes overrides the calendar', () async {
    clock.set(p(2026, 11, 9, 11));
    final (code, out, _) = await run(['suggest', '--minutes', '20']);
    expect(code, 0);
    expect(out, startsWith('Free now: 20 min (as you said)\n'));
    expect(out, contains('→ News/veille'));
  });

  test('calendar unavailable: needs --minutes', () async {
    final (code, out, err) = await run([
      'suggest',
    ], from: _FailingEvents(source));
    expect(code, 0);
    expect(err, contains('Could not load events'));
    expect(out, contains('Free time unknown'));
    expect(out, isNot(contains('→')));
  });

  test('logs the shown suggestion as this device', () async {
    await writeDeviceFile('linux-test');
    final (code, _, _) = await run(['suggest']);
    expect(code, 0);
    final snap = await folder()
        .eventLog(deviceId: 'linux-test', clock: clock)
        .load();
    expect(snap.devices, ['linux-test']);
    final shown = snap.state.shown.single;
    expect(shown.activityId, 'task:r');
    expect(shown.categoryId, 'research');
  });

  test('--no-log and an unset device write nothing', () async {
    await run(['suggest']);
    expect(Directory('$sync/Sasa/devices').existsSync(), isFalse);
    await writeDeviceFile('linux-test');
    await run(['suggest', '--no-log']);
    expect(Directory('$sync/Sasa/devices').existsSync(), isFalse);
  });

  test('bad options are usage errors', () async {
    expect((await run(['suggest', '--minutes', 'x'])).$1, exitUsage);
    expect((await run(['suggest', '--minutes', '0'])).$1, exitUsage);
    expect((await run(['suggest', '--count', '0'])).$1, exitUsage);
    expect((await run(['suggest', '--energy', 'turbo'])).$1, exitUsage);
  });
}

final class _FailingEvents implements CalendarSource {
  _FailingEvents(this.inner);
  final CalendarSource inner;

  @override
  Future<List<CalEvent>> events(DateTime from, DateTime to) async =>
      throw const SourceUnavailable('server down');

  @override
  Future<List<TaskItem>> tasks() => inner.tasks();
}
