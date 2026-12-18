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
      'FREQ=MONTHLY;BYDAY=3TH',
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
