import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sasa_core/sasa_core.dart';

import '../data_controller.dart';
import 'focus_notifier.dart';

/// The focus session running on this device, if any: starts it from a
/// suggestion, extends and ends it, logging every step. Timing rules live in
/// core ([FocusRun]); this only wires them to the log and the notification.
///
/// A session left running when the app was closed is picked up again from
/// the log.
final class FocusController extends ChangeNotifier {
  FocusController({
    required this.data,
    required this.clock,
    this.notifier = const NoFocusNotifier(),
    Random? random,
  }) : _random = random ?? Random.secure() {
    data.addListener(_restore);
    _restore();
  }

  final DataController data;
  final Clock clock;
  final FocusNotifier notifier;
  final Random _random;

  FocusRun? _run;
  bool _pomodoro = false;
  String? _error;

  /// Sessions ended here, until the reloaded log shows them ended too.
  final _ended = <String>{};

  FocusRun? get run => _run;
  bool get active => _run != null;

  /// Pomodoro rhythm for the next session.
  bool get pomodoro => _pomodoro;
  set pomodoro(bool on) {
    _pomodoro = on;
    notifyListeners();
  }

  /// The last logging problem, for a message.
  String? get error => _error;

  /// Starts [s]: its planned time, or [justStartMin] when [justTen].
  Future<void> start(Suggestion s, {bool justTen = false}) => startActivity(
    s.activity,
    plannedMin: justTen ? min(justStartMin, s.plannedMin) : s.plannedMin,
  );

  /// Starts [activity] for [plannedMin] minutes (more than zero), without
  /// a suggestion: the user picked it.
  Future<void> startActivity(
    Activity activity, {
    required int plannedMin,
  }) async {
    if (_run != null) throw StateError('A focus session is already running');
    if (plannedMin <= 0) throw ArgumentError('plannedMin must be > 0');
    final run = FocusRun.start(
      sessionId: uuidV4(_random),
      activity: activity,
      plannedMin: plannedMin,
      now: clock.now(),
      pomodoro: _pomodoro,
    );
    _run = run;
    notifyListeners();
    await _append(run.started);
    // A session on a queued paper: it is now being read.
    final state = data.snapshot?.state;
    if (state != null) {
      if (readingStartedBy(activity, state) case final change?) {
        await _append(change);
      }
    }
    await _notify(run);
  }

  /// **Extend 15 min**.
  Future<void> extend() async {
    final run = _run?.extend();
    if (run == null) return;
    _run = run;
    notifyListeners();
    await _notify(run);
  }

  /// **Done**.
  Future<void> done({String? note}) =>
      _end((r) => r.done(clock.now(), note: note));

  /// **Abandon**.
  Future<void> abandon({String? note}) =>
      _end((r) => r.abandon(clock.now(), note: note));

  Future<void> _end(SessionEnded Function(FocusRun) event) async {
    final run = _run;
    if (run == null) return;
    _ended.add(run.sessionId);
    _run = null;
    notifyListeners();
    await _append(event(run));
    try {
      await notifier.cancel();
    } on Exception catch (e) {
      debugPrint('Focus notification not removed: $e');
    }
    // Neglect, nudges and stats count the new session.
    await data.reload();
  }

  Future<void> _append(EventPayload p) async {
    final log = data.log;
    if (log == null) {
      _error = 'No synced folder is open: this session is not saved.';
      notifyListeners();
      return;
    }
    try {
      await log.append(p);
      _error = null;
    } on Exception catch (e) {
      _error = 'The session could not be saved: $e';
      notifyListeners();
    }
  }

  Future<void> _notify(FocusRun run) async {
    try {
      await notifier.show(run);
    } on Exception catch (e) {
      debugPrint('Focus notification not shown: $e');
    }
  }

  void _restore() {
    final log = data.log;
    final state = data.snapshot?.state;
    if (log == null || state == null) return;
    _ended.removeWhere((id) => !state.activeSessions.containsKey(id));
    if (_run != null) return;
    final active = activeSessionOn(state, log.deviceId);
    if (active == null || _ended.contains(active.sessionId)) return;
    _run = FocusRun.resume(active, pomodoro: _pomodoro);
    notifyListeners();
  }

  @override
  void dispose() {
    data.removeListener(_restore);
    super.dispose();
  }
}
