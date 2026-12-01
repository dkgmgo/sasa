import '../json.dart';

/// Default weekly time of a project: this much per project day.
const int projectDayTargetMin = 4 * 60;

/// A body of work (a thesis, an app, a paper) that the user gives days of
/// the week to, or puts on hold.
///
/// Tasks join a project through the [MappingRule] that classifies them.
final class Project {
  Project({
    required this.id,
    required this.name,
    required this.color,
    Set<int> weekdays = const {},
    this.onHold = false,
    DateTime? deadline,
    this.weeklyTargetMin,
  }) : weekdays = Set.unmodifiable(weekdays),
       deadline = deadline == null
           ? null
           : DateTime.utc(deadline.year, deadline.month, deadline.day) {
    for (final d in weekdays) {
      if (d < DateTime.monday || d > DateTime.sunday) {
        throw ArgumentError('Weekday must be 1 (Mon) … 7 (Sun): $d');
      }
    }
  }

  factory Project.fromJson(Json json) => Project(
    id: json.req<String>('id'),
    name: json.req<String>('name'),
    color: json.req<String>('color'),
    weekdays: switch (json.opt<List<Object?>>('weekdays')) {
      null => const {},
      final days => {
        for (final e in days)
          if (e is int && e >= DateTime.monday && e <= DateTime.sunday)
            e
          else
            throw FormatException('Weekday must be 1 (Mon) … 7 (Sun): $e'),
      },
    },
    onHold: json.opt<bool>('onHold') ?? false,
    deadline: switch (json.opt<String>('deadline')) {
      null => null,
      final d => parseDate(d, 'deadline'),
    },
    weeklyTargetMin: json.opt<int>('weeklyTargetMin'),
  );

  final String id;
  final String name;

  /// `#RRGGBB`.
  final String color;

  /// Days given to this project: `DateTime.monday` (1) … `DateTime.sunday`
  /// (7). Empty: no day of its own.
  final Set<int> weekdays;

  /// Never suggested while on hold.
  final bool onHold;

  /// Calendar date (UTC midnight), shown as a countdown only.
  final DateTime? deadline;

  /// Time the user wants to give it each week, in minutes; null: the
  /// default, [projectDayTargetMin] per day in [weekdays].
  final int? weeklyTargetMin;

  /// [weeklyTargetMin], or its default.
  int get targetMin => weeklyTargetMin ?? projectDayTargetMin * weekdays.length;

  Project copyWith({
    String? name,
    String? color,
    Set<int>? weekdays,
    bool? onHold,
    DateTime? deadline,
    bool clearDeadline = false,
    int? weeklyTargetMin,
    bool defaultTarget = false,
  }) => Project(
    id: id,
    name: name ?? this.name,
    color: color ?? this.color,
    weekdays: weekdays ?? this.weekdays,
    onHold: onHold ?? this.onHold,
    deadline: clearDeadline ? null : deadline ?? this.deadline,
    weeklyTargetMin: defaultTarget
        ? null
        : weeklyTargetMin ?? this.weeklyTargetMin,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'weekdays': weekdays.toList()..sort(),
    'onHold': onHold,
    if (deadline != null) 'deadline': dateToJson(deadline!),
    if (weeklyTargetMin != null) 'weeklyTargetMin': weeklyTargetMin,
  };

  @override
  bool operator ==(Object other) =>
      other is Project &&
      other.id == id &&
      other.name == name &&
      other.color == color &&
      other.onHold == onHold &&
      other.deadline == deadline &&
      other.weeklyTargetMin == weeklyTargetMin &&
      other.weekdays.length == weekdays.length &&
      other.weekdays.containsAll(weekdays);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    color,
    onHold,
    deadline,
    weeklyTargetMin,
    Object.hashAllUnordered(weekdays),
  );

  @override
  String toString() => 'Project($id)';
}
