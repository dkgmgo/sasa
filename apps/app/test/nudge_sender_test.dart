import 'package:flutter_test/flutter_test.dart';
import 'package:sasa/src/nudges/nudge_notifier.dart';
import 'package:sasa/src/nudges/nudge_sender.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

final paris = locationFor('Europe/Paris');

DateTime p(int d, [int h = 0, int min = 0]) =>
    utcInstant(tz.TZDateTime(paris, 2026, 11, d, h, min));

final class FakeNudgeNotifier implements NudgeNotifier {
  final shown = <(String, String, String)>[];
  bool fail = false;

  @override
  Future<void> show({
    required String nudgeId,
    required String title,
    required String body,
  }) async {
    if (fail) throw Exception('notifications off');
    shown.add((nudgeId, title, body));
  }
}

void main() {
  // Monday 9 November 2026, 09:10: "Read a paper" is due.
  late FakeClock clock;
  late SasaFolder folder;
  late EventLog log;
  late FakeNudgeNotifier notifier;
  late AppConfig config;

  setUp(() {
    clock = FakeClock(p(9, 9, 10));
    folder = SasaFolder(MemorySyncFolder());
    log = folder.eventLog(deviceId: 'android-1', clock: clock);
    notifier = FakeNudgeNotifier();
    config = AppConfig.defaults(clock: clock);
  });

  Future<List<String>> send() async => sendDueNudges(
    config: config,
    state: (await log.load()).state,
    log: log,
    notifier: notifier,
    clock: clock,
    zone: paris,
  );

  test('shows a due nudge once and logs it', () async {
    expect(await send(), ['read-paper']);
    expect(notifier.shown, [
      ('read-paper', 'Read a paper', 'Not done yet today: 30 min would do it.'),
    ]);
    expect((await log.load()).state.nudges['read-paper']?.lastFired, isNotNull);

    clock.advance(const Duration(hours: 1));
    expect(await send(), isEmpty);
    expect(notifier.shown, hasLength(1));
  });

  test('a notification that failed is not logged', () async {
    notifier.fail = true;
    expect(await send(), isEmpty);
    expect((await log.load()).state.nudges, isEmpty);
    notifier.fail = false;
    expect(await send(), ['read-paper']);
  });

  test('notification ids are stable, distinct and clear of the others', () {
    final a = nudgeNotificationId('read-paper');
    expect(nudgeNotificationId('read-paper'), a);
    expect(nudgeNotificationId('write-blog'), isNot(a));
    expect(a, greaterThanOrEqualTo(nudgeNotificationBase));
    expect(a, lessThan(nudgeNotificationBase + 1000000));
  });
}
