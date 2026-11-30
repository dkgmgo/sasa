import 'suggester.dart';

/// "Another one" may be pressed this many times before Sasa stops offering
/// new suggestions and asks the user to pick among those seen.
const int maxRerolls = 2;

/// The suggestions of one "I'm free", shown one at a time.
///
/// The best comes first. Each **Another one** moves down the ranking; after
/// [maxRerolls] rerolls (or when the ranking runs out) the next press shows
/// the ones already seen (at most `maxRerolls + 1`, i.e. three) to pick
/// from. Immutable: [another] returns the next state.
final class SuggestionDeck {
  SuggestionDeck(List<Suggestion> ranked)
    : this._(List.unmodifiable(ranked), 0, false);

  const SuggestionDeck._(this.ranked, this.position, this.choosing);

  /// Best first.
  final List<Suggestion> ranked;

  /// Index in [ranked] of the suggestion shown; also the rerolls used.
  final int position;

  /// True once the user is asked to pick among [choices].
  final bool choosing;

  bool get isEmpty => ranked.isEmpty;

  int get rerolls => position;

  /// The one suggestion shown; null when choosing or empty.
  Suggestion? get current => choosing || isEmpty ? null : ranked[position];

  /// The suggestions seen so far, to pick from when [choosing].
  List<Suggestion> get choices => ranked.sublist(0, isEmpty ? 0 : position + 1);

  /// Whether **Another one** does anything: a next suggestion, or the
  /// choice among those seen.
  bool get canReroll => !choosing && ranked.length > 1;

  /// True when **Another one** leads to the choice among those seen, not to
  /// a new suggestion.
  bool get nextIsChoice =>
      position >= maxRerolls || position + 1 >= ranked.length;

  /// The state after **Another one**. The caller logs the skip of
  /// [current] first.
  SuggestionDeck another() {
    if (!canReroll) throw StateError('No other suggestion to show');
    if (!nextIsChoice) {
      return SuggestionDeck._(ranked, position + 1, false);
    }
    return SuggestionDeck._(ranked, position, true);
  }
}
