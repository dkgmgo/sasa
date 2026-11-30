import '../json.dart';
import 'energy.dart';
import 'local_time.dart';

/// Icons a category can show, by name. The app draws each one; a name it
/// does not know (e.g. from a newer version) shows the default icon.
const List<String> categoryIconNames = [
  'book',
  'science',
  'edit',
  'newspaper',
  'school',
  'assignment',
  'code',
  'computer',
  'lightbulb',
  'brush',
  'music',
  'mic',
  'camera',
  'language',
  'calculate',
  'build',
  'sport',
  'run',
  'health',
  'spa',
  'home',
  'family',
  'groups',
  'mail',
  'call',
  'payments',
  'shopping',
  'restaurant',
  'travel',
  'garden',
  'pets',
  'star',
];

/// A user-defined bucket of time (Reading, Research, …).
final class Category {
  const Category({
    required this.id,
    required this.name,
    this.icon,
    required this.weeklyTargetMin,
    required this.defaultEnergy,
    required this.defaultDurationMin,
    this.preferredWindow,
  });

  factory Category.fromJson(Json json) => Category(
    id: json.req<String>('id'),
    name: json.req<String>('name'),
    // A `color` written by older versions is ignored.
    icon: json.opt<String>('icon'),
    weeklyTargetMin: json.req<int>('weeklyTargetMin'),
    defaultEnergy: json.reqEnum('defaultEnergy', Energy.values),
    defaultDurationMin: json.req<int>('defaultDurationMin'),
    preferredWindow: switch (json.optObject('preferredWindow')) {
      null => null,
      final w => TimeWindow.fromJson(w),
    },
  );

  final String id;
  final String name;

  /// One of [categoryIconNames]; null: the default icon.
  final String? icon;
  final int weeklyTargetMin;
  final Energy defaultEnergy;
  final int defaultDurationMin;

  /// Time of day this category fits best, e.g. research 09:00–12:00.
  final TimeWindow? preferredWindow;

  Category copyWith({
    String? name,
    String? icon,
    bool clearIcon = false,
    int? weeklyTargetMin,
    Energy? defaultEnergy,
    int? defaultDurationMin,
    TimeWindow? preferredWindow,
    bool clearPreferredWindow = false,
  }) => Category(
    id: id,
    name: name ?? this.name,
    icon: clearIcon ? null : icon ?? this.icon,
    weeklyTargetMin: weeklyTargetMin ?? this.weeklyTargetMin,
    defaultEnergy: defaultEnergy ?? this.defaultEnergy,
    defaultDurationMin: defaultDurationMin ?? this.defaultDurationMin,
    preferredWindow: clearPreferredWindow
        ? null
        : preferredWindow ?? this.preferredWindow,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    if (icon != null) 'icon': icon,
    'weeklyTargetMin': weeklyTargetMin,
    'defaultEnergy': defaultEnergy.name,
    'defaultDurationMin': defaultDurationMin,
    if (preferredWindow != null) 'preferredWindow': preferredWindow!.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is Category &&
      other.id == id &&
      other.name == name &&
      other.icon == icon &&
      other.weeklyTargetMin == weeklyTargetMin &&
      other.defaultEnergy == defaultEnergy &&
      other.defaultDurationMin == defaultDurationMin &&
      other.preferredWindow == preferredWindow;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    icon,
    weeklyTargetMin,
    defaultEnergy,
    defaultDurationMin,
    preferredWindow,
  );

  @override
  String toString() => 'Category($id)';
}
