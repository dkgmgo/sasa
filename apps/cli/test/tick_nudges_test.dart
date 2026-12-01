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

  SasaFolder folder() => SasaFolder(IoSyncFolder(sync));

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('sasa-cli-');
    sync = '${tmp.path}/Sync';
    Directory(sync).createSync();
    env = {'XDG_CONFIG_HOME': '${tmp.path}/config'};
    // Monday 9 November 2026, 09:05: "Read a paper" (09:00–11:00) is due.
    clock = FakeClock(p(2026, 11, 9, 9, 5));
    notifier = FakeNotifier();
    await folder().saveConfig(AppConfig.defaults(clock: clock));
    await DeviceFile('${tmp.path}/config/sasa/device.json')
        .write(DeviceInfo(deviceId: 'linux-test', syncFolder: sync));
  });
  tearDown(() => tmp.delete(recursive: true));

  Future<(int, String, String)> tick([
    List<String> args = const [],
    List<String> global = const [],
  ]) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runSasa(
      [...global, 'tick', '--no-report', ...args],
      out,
      err,
      env: env,
      keyring: () async => null,
      clock: clock,
      notifier: notifier,
      run: (exe, a) async => ProcessResult(0, 0, '', ''),
      executable: '/opt/sasa/sasa',
    );
    return (code, '$out', '$err');
  }

  Future<AppState> state() async =>
      (await folder().eventLog(deviceId: 'x', clock: clock).load()).state;

  test('sends a due nudge once and logs it as fired', () async {
    final (code, out, err) = await tick();
    expect(err, isEmpty);
    expect(code, 0);
    expect(notifier.shown, [
      ('Read a paper', 'Not done yet today: 30 min would do it.'),
    ]);
    expect(out, contains('Nudge sent: Read a paper'));
    expect((await state()).nudges['read-paper']?.lastFired, clock.now());

    // The next tick, 15 minutes later, stays quiet.
    clock.advance(const Duration(minutes: 15));
    final (_, out2, _) = await tick();
    expect(notifier.shown, hasLength(1));
    expect(out2, contains('Nudges: none due.'));
  });

  test('the "read a paper" nudge names the next paper of the queue', () async {
    final log = folder().eventLog(deviceId: 'android-1', clock: clock);
    await log.append(
      const PaperAdded(
        paperId: 'arxiv:1706.03762',
        title: 'Attention Is All You Need',
        source: paperSourceFeed,
        arxivId: '1706.03762',
      ),
    );
    await tick();
    expect(notifier.shown, [
      (
        'Read a paper',
        'Next: “Attention Is All You Need”. Not done yet today: 30 min would '
            'do it.',
      ),
    ]);
  });

  test('a nudge already satisfied today is not sent', () async {
    final log = folder().eventLog(deviceId: 'android-1', clock: clock);
    await log.append(
      SessionCompleted(
        sessionId: 's1',
        activityId: 'x',
        categoryId: 'reading',
        start: p(2026, 11, 9, 7, 30),
        end: p(2026, 11, 9, 8, 5),
      ),
    );
    await tick();
    expect(notifier.shown, isEmpty);
  });

  test(
    'a failed notification is not logged, so the next tick retries',
    () async {
      notifier.fail = true;
      final (code, _, err) = await tick();
      expect(code, exitUnavailable);
      expect(err, contains('Could not show nudge "Read a paper"'));
      expect((await state()).nudges, isEmpty);

      notifier.fail = false;
      clock.advance(const Duration(minutes: 15));
      await tick();
      expect(notifier.shown.map((n) => n.$1), ['Read a paper']);
    },
  );

  test('without a device id nothing is sent', () async {
    File('${tmp.path}/config/sasa/device.json').deleteSync();
    final (code, out, _) = await tick(const [], ['--folder', sync]);
    expect(code, 0);
    expect(out, contains('no device id'));
    expect(notifier.shown, isEmpty);
  });

  test('--no-nudges only checks the brief timer', () async {
    final (code, out, _) = await tick(['--no-nudges']);
    expect(code, 0);
    expect(notifier.shown, isEmpty);
    expect(out, isNot(contains('Nudge')));
    expect(out, contains('Brief timer not installed'));
  });
}
