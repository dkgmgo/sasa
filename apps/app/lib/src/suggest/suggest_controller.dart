import 'package:flutter/foundation.dart';
import 'package:sasa_core/sasa_core.dart';

import '../data_controller.dart';
import '../today_controller.dart';

/// Where the "I'm free" flow stands.
enum SuggestStatus {
  /// Not opened yet.
  idle,

  /// No config or today's data yet.
  notLoaded,

  /// The calendar did not load: free time is unknown.
  freeUnknown,

  /// The calendar says the user is busy now.
  busy,

  /// Suggestions are ready (possibly none fit: see [SuggestController.deck]).
  ready,
}

/// "I'm free, what now?": finds the free time now, ranks suggestions in core
/// and walks the reroll rules, logging each shown and skipped suggestion.
final class SuggestController extends ChangeNotifier {
  SuggestController({
    required this.data,
    required this.today,
    required this.clock,
  });

  final DataController data;
  final TodayController today;
  final Clock clock;

  SuggestStatus _status = SuggestStatus.idle;
  SuggestionDeck? _deck;
  FreeBlock? _block;
  FreeBlock? _next;
  int? _freeMin;
  bool _userMinutes = false;

  SuggestStatus get status => _status;
  SuggestionDeck? get deck => _deck;

  /// The free block containing now (calendar mode).
  FreeBlock? get block => _block;

  /// The next free block, when busy now.
  FreeBlock? get nextBlock => _next;

  /// Minutes the suggestions were made for.
  int? get freeMin => _freeMin;

  /// True when [freeMin] came from the user, not the calendar.
  bool get userMinutes => _userMinutes;

  /// Computes suggestions for now: for the current free block, or for
  /// [minutes] the user says they have.
  Future<void> open({int? minutes}) async {
    _deck = null;
    _block = _next = null;
    _freeMin = null;
    _userMinutes = minutes != null;
    final config = data.config;
    final view = today.today;
    final now = clock.now();
    if (config == null || view == null) {
      return _set(SuggestStatus.notLoaded);
    }
    if (minutes == null) {
      if (!view.freeKnown) return _set(SuggestStatus.freeUnknown);
      _block = currentFreeBlock(view.free, now);
      if (_block == null) {
        _next = nextFreeBlock(view.free, now);
        return _set(SuggestStatus.busy);
      }
      _freeMin = freeMinutesLeft(_block!, now);
    } else {
      _freeMin = minutes;
    }
    final state = data.snapshot?.state ?? AppState.empty;
    final result = suggest(
      tasks: today.tasks,
      context: SuggestContext(
        config: config,
        state: state,
        now: now,
        zone: today.zone,
        freeMin: _freeMin!,
        energy: todaysEnergy(state, now, today.zone),
      ),
    );
    _deck = SuggestionDeck(result.ranked);
    _set(SuggestStatus.ready);
    await _logShown(_deck!.current);
  }

  /// **Another one**: logs the skip, then shows the next suggestion or, after
  /// the rerolls, the choice among those seen.
  Future<void> another() async {
    final deck = _deck;
    if (deck == null || !deck.canReroll) return;
    final skipped = deck.current;
    _deck = deck.another();
    notifyListeners();
    if (skipped != null) {
      await _append(
        SuggestionSkipped(
          activityId: skipped.activity.id,
          categoryId: skipped.activity.categoryId,
        ),
      );
    }
    await _logShown(_deck!.current);
  }

  Future<void> _logShown(Suggestion? s) async {
    if (s == null) return;
    await _append(
      SuggestionShown(
        activityId: s.activity.id,
        categoryId: s.activity.categoryId,
        freeMin: _freeMin,
      ),
    );
  }

  Future<void> _append(EventPayload p) async {
    try {
      await data.log?.append(p);
    } on Exception catch (e) {
      // Losing one record only weakens the skip penalty: keep going.
      debugPrint('Suggestion not logged: $e');
    }
  }

  void _set(SuggestStatus s) {
    _status = s;
    notifyListeners();
  }
}
