import '../json.dart';
import 'energy.dart';

/// A standing kind of work the suggester can always offer, even with no
/// open tasks: "Deep research block (90 min)".
final class ActivityTemplate {
  const ActivityTemplate({
    required this.id,
    required this.title,
    required this.categoryId,
    required this.durationMin,
    this.energy,
    this.minChunkMin,
    this.maxPerDay,
  });

  factory ActivityTemplate.fromJson(Json json) {
    int? positive(String key, {bool required = false, bool zeroOk = false}) {
      final v = required ? json.req<int>(key) : json.opt<int>(key);
      if (v != null && (v < 0 || (v == 0 && !zeroOk))) {
        throw FormatException('Key "$key" must be positive: $v');
      }
      return v;
    }

    return ActivityTemplate(
      id: json.req<String>('id'),
      title: json.req<String>('title'),
      categoryId: json.req<String>('categoryId'),
      durationMin: positive('durationMin', required: true)!,
      energy: json.optEnum('energy', Energy.values),
      minChunkMin: positive('minChunkMin'),
      maxPerDay: positive('maxPerDay', zeroOk: true),
    );
  }

  final String id;
  final String title;
  final String categoryId;
  final int durationMin;

  /// Null: the category's default energy.
  final Energy? energy;

  /// Smallest piece it may be shortened to for a shorter free block; null:
  /// only suggested whole.
  final int? minChunkMin;

  /// At most this many completed sessions of its category a day before it
  /// is no longer suggested ("news ≤ 1×/day"); null: no cap.
  final int? maxPerDay;

  Json toJson() => {
    'id': id,
    'title': title,
    'categoryId': categoryId,
    'durationMin': durationMin,
    if (energy != null) 'energy': energy!.name,
    if (minChunkMin != null) 'minChunkMin': minChunkMin,
    if (maxPerDay != null) 'maxPerDay': maxPerDay,
  };

  @override
  bool operator ==(Object other) =>
      other is ActivityTemplate &&
      other.id == id &&
      other.title == title &&
      other.categoryId == categoryId &&
      other.durationMin == durationMin &&
      other.energy == energy &&
      other.minChunkMin == minChunkMin &&
      other.maxPerDay == maxPerDay;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    categoryId,
    durationMin,
    energy,
    minChunkMin,
    maxPerDay,
  );

  @override
  String toString() => 'ActivityTemplate($id)';
}
