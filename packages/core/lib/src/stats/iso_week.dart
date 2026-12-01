import 'package:timezone/timezone.dart' as tz;

import '../time_zones.dart';

/// An ISO 8601 week (Monday to Sunday), e.g. `2026-W45`.
///
/// Week 1 is the week with the year's first Thursday, so a few days of
/// early January can belong to the previous year's last week, and late
/// December to the next year's first week.
final class IsoWeek implements Comparable<IsoWeek> {
  IsoWeek(this.year, this.week) {
    if (week < 1 || week > weeksIn(year)) {
      throw ArgumentError('$year has no week $week');
    }
  }

  /// The week containing the calendar date [date] (only its date fields
  /// are used).
  factory IsoWeek.ofDate(DateTime date) {
    final d = DateTime.utc(date.year, date.month, date.day);
    // The Thursday of the same week decides the year.
    final thursday = DateTime.utc(d.year, d.month, d.day + 4 - d.weekday);
    final dayOfYear =
        thursday.difference(DateTime.utc(thursday.year)).inDays + 1;
    return IsoWeek(thursday.year, (dayOfYear - 1) ~/ 7 + 1);
  }

  /// The week of the local date of [instant] in [zone].
  factory IsoWeek.of(DateTime instant, tz.Location zone) =>
      IsoWeek.ofDate(tz.TZDateTime.from(instant, zone));

  /// Parses `2026-W45` (the `W` may be lower case).
  factory IsoWeek.parse(String text) {
    final m = _pattern.firstMatch(text.trim());
    if (m == null) {
      throw FormatException('Not a week like 2026-W45: "$text"');
    }
    final year = int.parse(m[1]!);
    final week = int.parse(m[2]!);
    if (week < 1 || week > weeksIn(year)) {
      throw FormatException('$year has no week $week');
    }
    return IsoWeek(year, week);
  }

  static final _pattern = RegExp(r'^(\d{4})-[Ww](\d{2})$');

  /// 52 or 53: the week number of 28 December, always in the last week.
  static int weeksIn(int year) {
    final d = DateTime.utc(year, 12, 28);
    final thursday = DateTime.utc(year, 12, 28 + 4 - d.weekday);
    return (thursday.difference(DateTime.utc(year)).inDays) ~/ 7 + 1;
  }

  final int year;
  final int week;

  /// Its Monday, as a date (UTC midnight).
  DateTime get monday {
    final jan4 = DateTime.utc(year, 1, 4);
    return DateTime.utc(year, 1, 4 - (jan4.weekday - 1) + (week - 1) * 7);
  }

  /// Its Sunday, as a date (UTC midnight).
  DateTime get sunday => day(DateTime.sunday);

  /// The date of [weekday] (1 Monday … 7 Sunday) in this week.
  DateTime day(int weekday) {
    final m = monday;
    return DateTime.utc(m.year, m.month, m.day + weekday - 1);
  }

  IsoWeek get next => IsoWeek.ofDate(day(8));
  IsoWeek get previous => IsoWeek.ofDate(day(0));

  /// Monday's and the next Monday's local midnights in [zone], as UTC
  /// instants: the week is `[start, end)`. Usually 7 × 24 h, one hour more
  /// or less across a daylight-saving change.
  (DateTime, DateTime) bounds(tz.Location zone) {
    final m = monday;
    return (
      utcInstant(tz.TZDateTime(zone, m.year, m.month, m.day)),
      utcInstant(tz.TZDateTime(zone, m.year, m.month, m.day + 7)),
    );
  }

  @override
  int compareTo(IsoWeek other) =>
      year != other.year ? year - other.year : week - other.week;

  @override
  bool operator ==(Object other) =>
      other is IsoWeek && other.year == year && other.week == week;

  @override
  int get hashCode => Object.hash(year, week);

  /// `2026-W45`.
  @override
  String toString() => '$year-W${week.toString().padLeft(2, '0')}';
}
