import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/recurrence_step.dart';

void main() {
  group('Batch 6AM bounded recurrence search', () {
    test('the last valid start can precede years of missing positions', () {
      // A clock change takes effect on the second Sunday of March from
      // 2007. Every remaining 02:30 in the finite series falls in the gap.
      final years = <int>[];
      DateTime? resolve(DateTime wall) {
        years.add(wall.year);
        return wall.year >= 2007 ? null : wall.add(const Duration(hours: 5));
      }

      for (final until in ['20080401T000000', '20080401T000000Z']) {
        years.clear();
        expect(
          nextRecurrence(
            start: DateTime.utc(2006, 3, 12, 2, 30),
            rule: 'FREQ=YEARLY;BYMONTH=3;BYDAY=2SU;BYSETPOS=1;UNTIL=$until',
            toUtc: resolve,
          ),
          isNull,
        );
        expect(years, [2006, 2007, 2008]);
      }
    });

    test('finite dates can end before an unrepresentable interval', () {
      for (final frequency in ['DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY']) {
        expect(
          nextRecurrence(
            start: DateTime.utc(2027, 1, 1),
            rule: 'FREQ=$frequency;INTERVAL=2147483647;UNTIL=20270102',
            dateOnly: true,
          ),
          isNull,
          reason: frequency,
        );
      }
    });

    test('rank the full final month before applying the cutoff', () {
      expect(
        nextRecurrence(
          start: DateTime.utc(2027, 1, 31),
          rule: 'FREQ=MONTHLY;BYMONTHDAY=1,-1;BYSETPOS=-1;UNTIL=20270215',
          dateOnly: true,
        ),
        isNull,
      );
    });

    test('include the first day of a new week or week year', () {
      for (final (rule, start, end) in [
        (
          'FREQ=WEEKLY;WKST=SU;BYDAY=SU,SA;UNTIL=20270103',
          DateTime.utc(2027, 1, 2),
          DateTime.utc(2027, 1, 3),
        ),
        (
          'FREQ=YEARLY;BYWEEKNO=1;BYDAY=MO;UNTIL=20241230',
          DateTime.utc(2024, 1, 1),
          DateTime.utc(2024, 12, 30),
        ),
      ]) {
        final next = nextRecurrence(start: start, rule: rule, dateOnly: true)!;
        expect(next.start, end);
        expect(nextRecurrence(start: end, rule: rule, dateOnly: true), isNull);
      }
    });

    test('the last local start can be a day ahead of its UTC cutoff', () {
      const rule = 'FREQ=DAILY;BYHOUR=0,23;UNTIL=20270101T163000Z';
      DateTime instant(DateTime wall) =>
          wall.subtract(const Duration(hours: 8));
      final next = nextRecurrence(
        start: DateTime.utc(2027, 1, 1, 23, 30),
        rule: rule,
        toUtc: instant,
      )!;
      expect(next.start, DateTime.utc(2027, 1, 2, 0, 30));
      expect(
        nextRecurrence(start: next.start, rule: rule, toUtc: instant),
        isNull,
      );
    });

    test('a short limit still requires DTSTART to match its selectors', () {
      expect(
        () => nextRecurrence(
          start: DateTime.utc(2027, 1, 1),
          rule: 'FREQ=MONTHLY;BYMONTHDAY=2;UNTIL=20270101',
          dateOnly: true,
        ),
        throwsFormatException,
      );
    });
  });
}
