import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/recurrence_step.dart';

void main() {
  final thursday = DateTime.utc(2026, 12, 17, 9, 30);

  test('daily completion consumes exactly one count, including the last', () {
    final second = nextRecurrence(start: thursday, rule: 'FREQ=DAILY;COUNT=3')!;
    expect(second.start, DateTime.utc(2026, 12, 18, 9, 30));
    expect(second.rule, 'FREQ=DAILY;COUNT=2');
    final last = nextRecurrence(start: second.start, rule: second.rule)!;
    expect(last.start, DateTime.utc(2026, 12, 19, 9, 30));
    expect(last.rule, 'FREQ=DAILY;COUNT=1');
    expect(nextRecurrence(start: last.start, rule: last.rule), isNull);
  });

  test('daily filters follow interval steps and keep other rule parts', () {
    const rule = 'COUNT=2;FREQ=DAILY;BYDAY=MO,TH;INTERVAL=2';
    final next = nextRecurrence(start: thursday, rule: rule)!;
    expect(next.start, DateTime.utc(2026, 12, 21, 9, 30));
    expect(next.rule, 'COUNT=1;FREQ=DAILY;BYDAY=MO,TH;INTERVAL=2');
  });

  test(
    'weekly rule retains its weekday by default and respects week start',
    () {
      final tuesday = DateTime.utc(2026, 12, 15);
      DateTime next(String parts) => nextRecurrence(
        start: tuesday,
        rule: 'FREQ=WEEKLY;INTERVAL=2$parts',
      )!.start;
      expect(next(''), DateTime.utc(2026, 12, 29));
      expect(next(';BYDAY=SU,TU'), DateTime.utc(2026, 12, 20));
      expect(next(';BYDAY=SU,TU;WKST=SU'), DateTime.utc(2026, 12, 27));
    },
  );

  test('multiple weekly days advance in order across the week boundary', () {
    const rule = 'FREQ=WEEKLY;BYDAY=MO,WE,FR';
    var start = DateTime.utc(2026, 12, 18);
    for (final day in [21, 23, 25]) {
      start = nextRecurrence(start: start, rule: rule)!.start;
      expect(start, DateTime.utc(2026, 12, day));
    }
  });

  test('monthly skips a missing day without consuming another count', () {
    final next = nextRecurrence(
      start: DateTime.utc(2027, 1, 31),
      rule: 'FREQ=MONTHLY;COUNT=2',
    )!;
    expect(next.start, DateTime.utc(2027, 3, 31));
    expect(next.rule, 'FREQ=MONTHLY;COUNT=1');
  });

  test('last-day starts keep first-of-month deadlines through February', () {
    const rule = 'FREQ=MONTHLY;BYMONTHDAY=-1';
    var start = DateTime.utc(2026, 12, 31);
    for (final month in [2, 3, 4, 5]) {
      start = nextRecurrence(start: start, rule: rule)!.start;
      expect(start.add(const Duration(days: 1)), DateTime.utc(2027, month));
    }
    expect(
      nextRecurrence(
        start: DateTime.utc(2027, 12, 1),
        rule: 'FREQ=MONTHLY;BYMONTHDAY=1;INTERVAL=2',
      )!.start,
      DateTime.utc(2028, 2, 1),
    );
  });

  test('third Monday follows the month interval and keeps the wall time', () {
    for (final rule in [
      'byday=3mo;freq=monthly;interval=2',
      'FREQ=MONTHLY;BYDAY=MO;BYSETPOS=3;INTERVAL=2',
    ]) {
      final next = nextRecurrence(
        start: DateTime.utc(2026, 12, 21, 9, 30, 45),
        rule: rule,
      )!;
      expect(next.start, DateTime.utc(2027, 2, 15, 9, 30, 45));
      expect(next.rule, rule);
    }
  });

  test('signed weekdays count from the start or end of the month', () {
    expect(
      nextRecurrence(
        start: DateTime.utc(2026, 12, 8),
        rule: 'FREQ=MONTHLY;BYDAY=+2TU',
      )!.start,
      DateTime.utc(2027, 1, 12),
    );
    const rule = 'FREQ=MONTHLY;BYDAY=-1FR;UNTIL=20270129';
    final last = nextRecurrence(start: DateTime.utc(2026, 12, 25), rule: rule)!;
    expect(last.start, DateTime.utc(2027, 1, 29));
    expect(nextRecurrence(start: last.start, rule: last.rule), isNull);
  });

  test('missing fifth Thursdays skip whole intervals without using COUNT', () {
    // March and June have four Thursdays. April is outside the interval.
    final next = nextRecurrence(
      start: DateTime.utc(2026, 12, 31),
      rule: 'FREQ=MONTHLY;INTERVAL=3;BYDAY=5TH;COUNT=2',
    )!;
    expect(next.start, DateTime.utc(2027, 9, 30));
    expect(next.rule, 'FREQ=MONTHLY;INTERVAL=3;BYDAY=5TH;COUNT=1');
    expect(nextRecurrence(start: next.start, rule: next.rule), isNull);
  });

  test('monthly BYSETPOS selects from all matching days in date order', () {
    const rule = 'FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1';
    var start = DateTime.utc(2026, 12, 31);
    for (final lastWeekday in [
      DateTime.utc(2027, 1, 29),
      DateTime.utc(2027, 2, 26),
      DateTime.utc(2027, 3, 31),
    ]) {
      start = nextRecurrence(start: start, rule: rule)!.start;
      expect(start, lastWeekday);
    }
    expect(
      nextRecurrence(
        start: DateTime.utc(2026, 12, 8),
        rule: 'FREQ=MONTHLY;BYDAY=TU,MO;BYSETPOS=3',
      )!.start,
      DateTime.utc(2027, 1, 11),
    );
  });

  group('Batch 6N monthly weekday lists', () {
    test('RFC 5545 first and last Sunday every other month', () {
      var rule = 'FREQ=MONTHLY;INTERVAL=2;COUNT=10;BYDAY=1SU,-1SU';
      var start = DateTime.utc(1997, 9, 7, 9);
      for (final (year, month, day) in [
        (1997, 9, 28),
        (1997, 11, 2),
        (1997, 11, 30),
        (1998, 1, 4),
        (1998, 1, 25),
        (1998, 3, 1),
        (1998, 3, 29),
        (1998, 5, 3),
        (1998, 5, 31),
      ]) {
        final next = nextRecurrence(start: start, rule: rule)!;
        start = next.start;
        rule = next.rule;
        expect(start, DateTime.utc(year, month, day, 9));
      }
      expect(rule, 'FREQ=MONTHLY;INTERVAL=2;COUNT=1;BYDAY=1SU,-1SU');
      expect(nextRecurrence(start: start, rule: rule), isNull);
    });

    test('all weekdays and ordinal lists advance within the month', () {
      for (final selector in ['TH', '3TH,4TH', '4TH,TH,3TH']) {
        final next = nextRecurrence(
          start: thursday,
          rule: 'FREQ=MONTHLY;BYDAY=$selector;INTERVAL=2',
        )!;
        expect(next.start, DateTime.utc(2026, 12, 24, 9, 30));
      }
      const rule = 'FREQ=MONTHLY;BYDAY=TH;BYSETPOS=-1,3;UNTIL=20261231';
      final last = nextRecurrence(start: thursday, rule: rule)!;
      expect(last.start, DateTime.utc(2026, 12, 31, 9, 30));
      expect(nextRecurrence(start: last.start, rule: rule), isNull);
    });

    test('positions apply to the full month after combining weekdays', () {
      // In January, the third Friday (15th) precedes the third Thursday.
      for (final (selector, day) in [
        ('3TH;BYSETPOS=1', 21),
        ('TH,3FR;BYSETPOS=3', 15),
      ]) {
        final next = nextRecurrence(
          start: thursday,
          rule: 'FREQ=MONTHLY;BYDAY=$selector',
        )!;
        expect(next.start, DateTime.utc(2027, 1, day, 9, 30));
      }
    });

    test('overlaps and absent fifth weekdays never use extra counts', () {
      for (final selector in ['-1TH,5TH', 'TH;BYSETPOS=5,-1,5']) {
        final next = nextRecurrence(
          start: DateTime.utc(2026, 12, 31),
          rule: 'FREQ=MONTHLY;BYDAY=$selector;COUNT=2',
        )!;
        expect(next.start, DateTime.utc(2027, 1, 28));
        expect(next.rule, 'FREQ=MONTHLY;BYDAY=$selector;COUNT=1');
        expect(nextRecurrence(start: next.start, rule: next.rule), isNull);
      }
    });

    test('invalid lists and mismatched starts fail even at COUNT=1', () {
      for (final selector in [
        'TH,',
        'TH,0TH',
        'TH,+6TU',
        'TH,XX',
        'TH,1.5FR',
        '1TH,-1TH',
        'TH;BYSETPOS=1,-1',
        'TH;BYSETPOS=3,0',
        'TH;BYSETPOS=3,-367',
        'TH;BYSETPOS=3,',
        'TH;BYSETPOS=3,++1',
        'TH,FR;BYMONTHDAY=17',
      ]) {
        expect(
          () => nextRecurrence(
            start: thursday,
            rule: 'FREQ=MONTHLY;BYDAY=$selector;COUNT=1',
          ),
          throwsFormatException,
          reason: selector,
        );
      }
    });
  });

  test('leap years preserve the clock and skip the 2100 exception', () {
    final next = nextRecurrence(
      start: DateTime.utc(2096, 2, 29, 13, 24, 45),
      rule: 'FREQ=YEARLY;INTERVAL=2',
    )!;
    expect(next.start, DateTime.utc(2104, 2, 29, 13, 24, 45));
  });

  test('date and floating UNTIL limits include the last start', () {
    for (final end in ['20261218', '20261218T093000']) {
      final rule = 'FREQ=DAILY;UNTIL=$end';
      final next = nextRecurrence(
        start: thursday,
        rule: rule,
        toUtc: (_) => fail('Wall limits do not use a UTC conversion'),
      )!;
      expect(next.start, DateTime.utc(2026, 12, 18, 9, 30));
      expect(nextRecurrence(start: next.start, rule: next.rule), isNull);
    }
  });

  test('UTC UNTIL compares instants but returns the original wall time', () {
    DateTime instant(DateTime wall) => wall.subtract(const Duration(hours: 8));
    const rule = 'FREQ=DAILY;UNTIL=20261218T013000Z';
    final next = nextRecurrence(start: thursday, rule: rule, toUtc: instant)!;
    expect(next.start, DateTime.utc(2026, 12, 18, 9, 30));
    expect(
      nextRecurrence(start: next.start, rule: rule, toUtc: instant),
      isNull,
    );
    expect(nextRecurrence(start: thursday, rule: rule), isNull);
  });

  test('unsafe or unsupported schedules fail distinctly from exhaustion', () {
    for (final rule in [
      '',
      'FREQ=DAILY;',
      'FREQ=DAILY;FREQ=DAILY',
      'FREQ=HOURLY',
      'FREQ=DAILY;COUNT=0',
      'FREQ=DAILY;INTERVAL=-2',
      'FREQ=DAILY;COUNT=1;UNTIL=20261218',
      'FREQ=DAILY;UNTIL=20270229',
      'FREQ=DAILY;UNTIL=20261218T240000Z',
      'FREQ=DAILY;UNTIL=20261218Z',
      'FREQ=WEEKLY;WKST=XX',
      'FREQ=WEEKLY;BYDAY=MO',
      'FREQ=MONTHLY;BYDAY=2TH',
      'FREQ=MONTHLY;BYDAY=TH;BYSETPOS=-1;COUNT=1',
      'FREQ=MONTHLY;BYDAY=0TH',
      'FREQ=MONTHLY;BYDAY=6TH',
      'FREQ=MONTHLY;BYDAY=3TH;BYMONTHDAY=17',
      'FREQ=MONTHLY;BYSETPOS=1',
      'FREQ=MONTHLY;BYDAY=TH;BYSETPOS=0',
      'FREQ=WEEKLY;BYDAY=TH;BYSETPOS=1',
      'FREQ=YEARLY;BYDAY=3TH',
      'FREQ=MONTHLY;BYMONTHDAY=-1',
      'FREQ=YEARLY;BYSETPOS=1',
      'FREQ=DAILY;INTERVAL=2147483647',
    ]) {
      expect(
        () => nextRecurrence(start: thursday, rule: rule),
        throwsFormatException,
        reason: rule,
      );
    }
    expect(
      () => nextRecurrence(
        start: DateTime.utc(9999, 12, 31),
        rule: 'FREQ=MONTHLY',
      ),
      throwsFormatException,
    );
  });
}
