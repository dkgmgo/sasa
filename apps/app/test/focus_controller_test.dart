import 'package:flutter_test/flutter_test.dart';
import 'package:sasa/src/data_controller.dart';
import 'package:sasa/src/device_settings.dart';
import 'package:sasa/src/focus/focus_controller.dart';
import 'package:sasa/src/focus/focus_notifier.dart';
import 'package:sasa_core/sasa_core.dart';

import 'fakes.dart';

final class RecordingFocusNotifier implements FocusNotifier {
  final shown = <FocusRun>[];
  int cancels = 0;

  @override
  Future<void> show(FocusRun run) async => shown.add(run);

  @override
  Future<void> cancel() async => cancels++;
}

void main() {
  late FakeClock clock;
  late MemoryFolderAccess access;
  late RecordingFocusNotifier notifier;

  final suggestion = Suggestion(
    candidate: Candidate(
      Activity(
        id: 'template:deep-research',
        title: 'Deep research block',
        categoryId: 'research',
        durationMin: 90,
        energy: Energy.high,
        source: ActivitySource.template,
        refId: 'deep-research',
      ),
      defaultCategories()[1],
      60,
    ),
    score: const ScoreBreakdown(
      urgency: 0,
      neglect: 1,
      fit: 1,
      timeOfDay: 1,
      energyMatch: 0,
      skips: 0,
      weights: SuggesterWeights(),
    ),
    reasons: const [],
    minutesThisWeek: 0,
  );

  Future<DataController> openData({String deviceId = 'android-a'}) async {
    final data = DataController(
      settings: MemoryDeviceSettings(syncFolder: syncA, deviceId: deviceId),
      access: access,
      clock: clock,
    );
    expect(await data.openSaved(), isTrue);
    return data;
  }

  Future<AppState> logged(DataController data) async =>
      (await data.log!.load()).state;

  setUp(() {
    clock = FakeClock(DateTime.utc(2026, 11, 9, 9));
    access = MemoryFolderAccess();
    notifier = RecordingFocusNotifier();
  });

  test('start logs session.started and shows the countdown', () async {
    final data = await openData();
    final f = FocusController(data: data, clock: clock, notifier: notifier);
    await f.start(suggestion);
    expect(f.active, isTrue);
    expect(f.run!.timer.plannedMin, 60);
    expect(notifier.shown.single.title, 'Deep research block');
    final active = (await logged(data)).activeSessions.values.single;
    expect(active.plannedMin, 60);
    expect(active.title, 'Deep research block');
    expect(active.activityId, 'template:deep-research');
    expect(() => f.start(suggestion), throwsStateError);
  });

  test('a session on a queued paper marks it as being read', () async {
    final data = await openData();
    await data.log!.append(
      const PaperAdded(
        paperId: 'arxiv:1706.03762',
        title: 'Attention Is All You Need',
        source: paperSourceFeed,
      ),
    );
    await data.reload();
    final reading = Suggestion(
      candidate: Candidate(
        Activity(
          id: 'nudge:read-paper',
          title: 'Read “Attention Is All You Need”',
          categoryId: 'reading',
          durationMin: 45,
          energy: Energy.medium,
          source: ActivitySource.nudge,
          refId: 'read-paper',
          paperId: 'arxiv:1706.03762',
        ),
        defaultCategories().first,
        45,
      ),
      score: suggestion.score,
      reasons: const [],
      minutesThisWeek: 0,
    );
    await FocusController(data: data, clock: clock).start(reading);
    final paper = (await logged(data)).papers['arxiv:1706.03762']!;
    expect(paper.status, PaperStatus.reading);
  });

  test('start on a chosen activity for a chosen length', () async {
    final data = await openData();
    final f = FocusController(data: data, clock: clock, notifier: notifier);
    final writing = defaultCategories()[2];
    await f.startActivity(
      manualFocusActivity(id: 'u1', title: 'Slides', category: writing),
      plannedMin: 25,
    );
    expect(f.run!.timer.plannedMin, 25);
    final active = (await logged(data)).activeSessions.values.single;
    expect(active.activityId, 'manual:u1');
    expect(active.categoryId, 'writing');
    expect(active.title, 'Slides');
    expect(active.plannedMin, 25);
    expect(
      () => f.startActivity(suggestion.activity, plannedMin: 25),
      throwsStateError,
    );
  });

  test('a length of zero is refused', () async {
    final f = FocusController(data: await openData(), clock: clock);
    expect(
      () => f.startActivity(suggestion.activity, plannedMin: 0),
      throwsArgumentError,
    );
    expect(f.active, isFalse);
  });

  test('just 10 min, extend, then done with a note', () async {
    final data = await openData();
    final f = FocusController(data: data, clock: clock, notifier: notifier);
    await f.start(suggestion, justTen: true);
    expect(f.run!.timer.plannedMin, justStartMin);
    clock.advance(const Duration(minutes: 10));
    await f.extend();
    expect(f.run!.timer.totalMin, 25);
    expect(notifier.shown, hasLength(2));
    clock.advance(const Duration(minutes: 12));
    await f.done(note: 'outline ok');
    expect(f.active, isFalse);
    expect(notifier.cancels, 1);
    final s = (await logged(data)).sessions.single;
    expect(s.completed, isTrue);
    expect(s.duration, const Duration(minutes: 22));
    expect(s.note, 'outline ok');
    expect(s.categoryId, 'research');
    // The data was reloaded: the session counts for the suggester.
    expect(data.snapshot!.state.sessions, hasLength(1));
  });

  test('abandon logs an abandoned session', () async {
    final data = await openData();
    final f = FocusController(data: data, clock: clock, notifier: notifier);
    await f.start(suggestion);
    clock.advance(const Duration(minutes: 5));
    await f.abandon();
    final s = (await logged(data)).sessions.single;
    expect(s.completed, isFalse);
    expect(s.duration, const Duration(minutes: 5));
    expect(f.active, isFalse);
  });

  test(
    "a running session is restored after a restart, not another device's",
    () async {
      final first = await openData();
      await FocusController(data: first, clock: clock).start(suggestion);

      final again = await openData();
      final f = FocusController(data: again, clock: clock);
      expect(f.run?.title, 'Deep research block');
      expect(f.run?.timer.plannedMin, 60);

      final other = await openData(deviceId: 'linux-b');
      expect(FocusController(data: other, clock: clock).active, isFalse);
    },
  );

  test('without a folder the session runs but says it is not saved', () async {
    final data = DataController(
      settings: MemoryDeviceSettings(),
      access: access,
      clock: clock,
    );
    final f = FocusController(data: data, clock: clock);
    await f.start(suggestion);
    expect(f.active, isTrue);
    expect(f.error, contains('not saved'));
  });
}
