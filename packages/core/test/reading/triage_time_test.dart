import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

var _seq = 0;

LogEvent ev(DateTime ts, EventPayload p) => LogEvent(
  id: 't${_seq++}',
  ts: ts,
  device: 'linux-1',
  type: p.type,
  v: eventSchemaVersion,
  data: p.toJson(),
);

const news = Category(
  id: triageCategoryId,
  name: 'News/Veille',
  weeklyTargetMin: 60,
  defaultEnergy: Energy.low,
  defaultDurationMin: 20,
);

void main() {
  final t0 = z(2026, 12, 14, 9);
  DateTime at(int min, [int sec = 0]) =>
      t0.add(Duration(minutes: min, seconds: sec));

  group('decisions', () {
    test('the first decision opens a span', () {
      final step = triageDecision(null, at(0));
      expect(step.open.start, at(0));
      expect(step.open.last, at(0));
      expect(step.closed, isNull);
    });

    test('a decision within the idle gap extends the span', () {
      var step = triageDecision(null, at(0));
      step = triageDecision(step.open, at(3));
      step = triageDecision(step.open, at(8));
      expect(step.open.start, at(0));
      expect(step.open.last, at(8));
      expect(step.closed, isNull);
    });

    test('exactly the idle gap still extends', () {
      final first = triageDecision(null, at(0)).open;
      final step = triageDecision(first, at(5));
      expect(step.open.start, at(0));
      expect(step.closed, isNull);
    });

    test('a decision after the idle gap closes the span, opens another', () {
      final first = triageDecision(triageDecision(null, at(0)).open, at(2));
      final step = triageDecision(first.open, at(7, 1));
      expect(step.closed?.start, at(0));
      expect(step.closed?.last, at(2));
      expect(step.open.start, at(7, 1));
      expect(step.open.last, at(7, 1));
    });

    test('a clock going backwards does not move the span back', () {
      final first = triageDecision(null, at(4)).open;
      final step = triageDecision(first, at(2));
      expect(step.open.start, at(4));
      expect(step.open.last, at(4));
      expect(step.closed, isNull);
    });
  });

  group('session', () {
    TriageSpan span(int from, int to) =>
        TriageSpan(start: at(from), last: at(to));

    test('counts from the first decision to the last plus the tail', () {
      final s = triageSession(
        span(0, 4),
        categories: [news],
        state: AppState.empty,
        sessionId: 's1',
      )!;
      expect(s.sessionId, 's1');
      expect(s.activityId, triageActivityId);
      expect(s.categoryId, 'news');
      expect(s.start, at(0));
      expect(s.end, at(4, 30));
      expect(s.projectId, isNull);
    });

    test('a span shorter than the minimum is not logged', () {
      // One decision: only the tail, 30 s.
      expect(
        triageSession(
          span(0, 0),
          categories: [news],
          state: AppState.empty,
          sessionId: 's',
        ),
        isNull,
      );
      // 30 s of decisions + 30 s tail: exactly the minimum.
      expect(
        triageSession(
          TriageSpan(start: at(0), last: at(0, 30)),
          categories: [news],
          state: AppState.empty,
          sessionId: 's',
        )?.end,
        at(1),
      );
    });

    test('nothing is logged without the news category', () {
      expect(
        triageSession(
          span(0, 10),
          categories: const [],
          state: AppState.empty,
          sessionId: 's',
        ),
        isNull,
      );
    });

    test('a span overlapping an ended session is not logged', () {
      final state = AppState.fold([
        ev(
          at(30),
          SessionCompleted(
            sessionId: 'f',
            activityId: 'news',
            categoryId: 'news',
            start: at(3),
            end: at(30),
          ),
        ),
      ]);
      expect(
        triageSession(
          span(0, 4),
          categories: [news],
          state: state,
          sessionId: 's',
        ),
        isNull,
      );
      // Before the session, with the tail ending at its start: kept.
      expect(
        triageSession(
          TriageSpan(start: at(0), last: at(2, 30)),
          categories: [news],
          state: state,
          sessionId: 's',
        ),
        isNotNull,
      );
    });

    test('a span overlapping a running session is not logged', () {
      final state = AppState.fold([
        ev(
          at(0),
          SessionStarted(
            sessionId: 'f',
            activityId: 'deep-research',
            categoryId: 'research',
            plannedMin: 25,
            start: at(0),
          ),
        ),
      ]);
      expect(
        triageSession(
          span(10, 15),
          categories: [news],
          state: state,
          sessionId: 's',
        ),
        isNull,
      );
      // After its planned end: a forgotten session does not block.
      expect(
        triageSession(
          span(30, 35),
          categories: [news],
          state: state,
          sessionId: 's',
        ),
        isNotNull,
      );
    });

    test('folds back as a completed session of the news category', () {
      final s = triageSession(
        span(0, 6),
        categories: [news],
        state: AppState.empty,
        sessionId: 's1',
      )!;
      final state = AppState.fold([ev(s.end, s)]);
      final f = state.sessions.single;
      expect(f.categoryId, 'news');
      expect(f.completed, isTrue);
      expect(f.duration, const Duration(minutes: 6, seconds: 30));
    });
  });
}
