import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

void main() {
  final t0 = z(2026, 11, 11, 9);
  DateTime at(int minutes) => t0.add(Duration(minutes: minutes));

  final activity = Activity(
    id: 'template:deep-research',
    title: 'Deep research block',
    categoryId: 'research',
    durationMin: 90,
    energy: Energy.high,
    source: ActivitySource.template,
    refId: 'deep-research',
  );

  group('FocusTimer', () {
    final timer = FocusTimer(start: t0, plannedMin: 45);

    test('counts down to start + planned', () {
      expect(timer.end, at(45));
      expect(timer.remaining(at(0)), const Duration(minutes: 45));
      expect(timer.remaining(at(30)), const Duration(minutes: 15));
      expect(timer.remaining(at(60)), Duration.zero);
      expect(timer.elapsed(at(30)), const Duration(minutes: 30));
      expect(timer.isOver(at(44)), isFalse);
      expect(timer.isOver(at(45)), isTrue);
    });

    test('extend adds 15 min each time', () {
      final once = timer.extend();
      expect(once.end, at(60));
      expect(once.extendedMin, 15);
      expect(once.extend().end, at(75));
      expect(once.totalMin, 60);
      expect(timer.extend(5).end, at(50));
    });

    test('rejects a negative duration', () {
      expect(() => FocusTimer(start: t0, plannedMin: -1), throwsArgumentError);
    });
  });

  group('Pomodoro', () {
    final timer = FocusTimer(start: t0, plannedMin: 60, pomodoro: true);

    test('25 min focus, 5 min break, repeated until the end', () {
      final p0 = timer.phaseAt(at(0))!;
      expect((p0.rest, p0.round, p0.end), (false, 1, at(25)));
      final p1 = timer.phaseAt(at(25))!;
      expect((p1.rest, p1.round, p1.end), (true, 1, at(30)));
      final p2 = timer.phaseAt(at(31))!;
      expect((p2.rest, p2.round, p2.end), (false, 2, at(55)));
      final p3 = timer.phaseAt(at(57))!;
      // The last break is cut at the end of the session.
      expect((p3.rest, p3.round, p3.end), (true, 2, at(60)));
      expect(timer.phaseAt(at(60)), isNull);
    });

    test('a short session is one focus phase', () {
      final short = FocusTimer(start: t0, plannedMin: 10, pomodoro: true);
      final p = short.phaseAt(at(3))!;
      expect((p.rest, p.round, p.end), (false, 1, at(10)));
    });

    test('off: no phases', () {
      expect(FocusTimer(start: t0, plannedMin: 60).phaseAt(at(5)), isNull);
    });

    test('extending keeps the rhythm', () {
      final p = timer.extend().phaseAt(at(62))!;
      expect((p.rest, p.round, p.end), (false, 3, at(75)));
    });
  });

  group('FocusRun', () {
    final run = FocusRun.start(
      sessionId: 's1',
      activity: activity,
      plannedMin: 10,
      now: t0,
    );

    test('start event carries the activity and the planned time', () {
      final e = run.started;
      expect(e.sessionId, 's1');
      expect(e.activityId, 'template:deep-research');
      expect(e.categoryId, 'research');
      expect(e.plannedMin, 10);
      expect(e.start, t0);
      expect(e.title, 'Deep research block');
    });

    test('done logs a completed session up to now', () {
      final e = run.done(at(8), note: '  read §3  ');
      expect(e, isA<SessionCompleted>());
      expect((e.start, e.end), (t0, at(8)));
      expect(e.note, 'read §3');
      expect(e.categoryId, 'research');
    });

    test('end is capped at the timer: time after it is not counted', () {
      expect(run.done(at(180)).end, at(10));
      expect(run.extend().done(at(180)).end, at(25));
    });

    test('abandon logs an abandoned session; empty note is dropped', () {
      final e = run.abandon(at(4), note: '   ');
      expect(e, isA<SessionAbandoned>());
      expect(e.end, at(4));
      expect(e.note, isNull);
    });

    test('a clock behind the start never gives a negative session', () {
      expect(run.done(t0.subtract(const Duration(minutes: 1))).end, t0);
    });

    test('resumes from the log after a restart', () {
      final state = AppState.fold([
        LogEvent(
          id: 'e1',
          ts: t0,
          device: 'android-1',
          type: SessionStarted.typeName,
          v: eventSchemaVersion,
          data: run.started.toJson(),
        ),
      ]);
      expect(activeSessionOn(state, 'linux-1'), isNull);
      final active = activeSessionOn(state, 'android-1')!;
      final back = FocusRun.resume(active);
      expect(back.sessionId, 's1');
      expect(back.title, 'Deep research block');
      expect(back.timer.end, at(10));
      expect(back.done(at(10)).activityId, 'template:deep-research');
    });

    test("the activity's project is logged at start and end", () {
      final r = FocusRun.start(
        sessionId: 's2',
        activity: Activity(
          id: taskActivityId('t1'),
          title: 'Fix sync',
          categoryId: 'research',
          durationMin: 30,
          energy: Energy.medium,
          source: ActivitySource.task,
          projectId: 'app',
        ),
        plannedMin: 30,
        now: t0,
      );
      expect(r.started.projectId, 'app');
      expect(r.extend().done(at(5)).projectId, 'app');
      expect(r.abandon(at(5)).projectId, 'app');
      final state = AppState.fold([
        LogEvent(
          id: 'e2',
          ts: t0,
          device: 'android-1',
          type: SessionStarted.typeName,
          v: eventSchemaVersion,
          data: r.started.toJson(),
        ),
      ]);
      expect(
        FocusRun.resume(state.activeSessions['s2']!).done(at(5)).projectId,
        'app',
      );
      expect(run.started.projectId, isNull);
    });

    test('resuming a session logged without a title', () {
      final back = FocusRun.resume(
        ActiveSession(
          sessionId: 's',
          activityId: 'task:x',
          categoryId: 'reading',
          plannedMin: 30,
          start: t0,
          device: 'd',
        ),
      );
      expect(back.title, 'Focus session');
    });
  });
}
