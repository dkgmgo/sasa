import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

void main() {
  group('IsoWeek.ofDate', () {
    test('a mid-year Monday', () {
      expect(IsoWeek.ofDate(DateTime.utc(2026, 11, 2)), IsoWeek(2026, 45));
      expect(IsoWeek.ofDate(DateTime.utc(2026, 11, 8)), IsoWeek(2026, 45));
      expect(IsoWeek.ofDate(DateTime.utc(2026, 11, 9)), IsoWeek(2026, 46));
    });

    test('early January can belong to the previous year', () {
      // Sunday 3 January 2021 is in 2020-W53.
      expect(IsoWeek.ofDate(DateTime.utc(2021, 1, 3)), IsoWeek(2020, 53));
      expect(IsoWeek.ofDate(DateTime.utc(2021, 1, 4)), IsoWeek(2021, 1));
    });

    test('late December can belong to the next year', () {
      // Monday 30 December 2024 is in 2025-W01.
      expect(IsoWeek.ofDate(DateTime.utc(2024, 12, 30)), IsoWeek(2025, 1));
      expect(IsoWeek.ofDate(DateTime.utc(2024, 12, 29)), IsoWeek(2024, 52));
    });

    test('2026 has 53 weeks (it starts on a Thursday)', () {
      expect(IsoWeek.ofDate(DateTime.utc(2026, 1, 1)), IsoWeek(2026, 1));
      expect(IsoWeek.ofDate(DateTime.utc(2026, 12, 31)), IsoWeek(2026, 53));
      expect(IsoWeek.ofDate(DateTime.utc(2027, 1, 3)), IsoWeek(2026, 53));
      expect(IsoWeek.weeksIn(2026), 53);
      expect(IsoWeek.weeksIn(2025), 52);
    });
  });

  test('IsoWeek.of uses the local date of the instant', () {
    // Sunday 8 November 2026, 23:30 in Paris is 22:30 UTC: still W45.
    expect(IsoWeek.of(p(2026, 11, 8, 23, 30), paris), IsoWeek(2026, 45));
    // Monday 9 November, 00:30 in Paris is Sunday 23:30 UTC: already W46.
    expect(IsoWeek.of(p(2026, 11, 9, 0, 30), paris), IsoWeek(2026, 46));
  });

  test('monday, next and previous', () {
    final w = IsoWeek(2026, 45);
    expect(w.monday, DateTime.utc(2026, 11, 2));
    expect(w.sunday, DateTime.utc(2026, 11, 8));
    expect(w.next, IsoWeek(2026, 46));
    expect(w.previous, IsoWeek(2026, 44));
    expect(IsoWeek(2026, 53).next, IsoWeek(2027, 1));
    expect(IsoWeek(2027, 1).previous, IsoWeek(2026, 53));
    expect(IsoWeek(2025, 1).monday, DateTime.utc(2024, 12, 30));
  });

  test('bounds are local midnights, even across a DST change', () {
    // 2026-W43: Mon 19 – Sun 25 October; clocks go back on the 25th.
    final (start, end) = IsoWeek(2026, 43).bounds(paris);
    expect(start, p(2026, 10, 19));
    expect(end, p(2026, 10, 26));
    expect(end.difference(start), const Duration(days: 7, hours: 1));
  });

  test('parse and toString', () {
    expect(IsoWeek.parse('2026-W45'), IsoWeek(2026, 45));
    expect(IsoWeek.parse('2026-w05'), IsoWeek(2026, 5));
    expect(IsoWeek(2026, 5).toString(), '2026-W05');
    for (final bad in ['2026-45', '2026-W00', '2025-W53', 'W45', '']) {
      expect(() => IsoWeek.parse(bad), throwsFormatException, reason: bad);
    }
  });

  test('compares by year then week', () {
    expect(IsoWeek(2026, 45).compareTo(IsoWeek(2026, 46)), lessThan(0));
    expect(IsoWeek(2027, 1).compareTo(IsoWeek(2026, 53)), greaterThan(0));
    expect(() => IsoWeek(2026, 54), throwsArgumentError);
  });
}
