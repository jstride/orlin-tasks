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
        'TH,FR;BYMONTHDAY=18',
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

  group('Batch 6O monthly calendar days', () {
    test('RFC 5545 first and last day with a partial first month', () {
      var rule = 'FREQ=MONTHLY;COUNT=10;BYMONTHDAY=1,-1';
      var start = DateTime.utc(1997, 9, 30, 9);
      for (final date in [
        '19971001',
        '19971031',
        '19971101',
        '19971130',
        '19971201',
        '19971231',
        '19980101',
        '19980131',
        '19980201',
      ]) {
        final next = nextRecurrence(start: start, rule: rule)!;
        start = next.start;
        rule = next.rule;
        expect(start, DateTime.parse('${date}T090000Z'));
      }
      expect(rule, 'FREQ=MONTHLY;COUNT=1;BYMONTHDAY=1,-1');
      expect(nextRecurrence(start: start, rule: rule), isNull);
    });

    test('negative days follow month length, including leap years', () {
      for (final (year, day) in [(2027, 26), (2028, 27), (2100, 26)]) {
        const rule = 'FREQ=MONTHLY;BYMONTHDAY=-3';
        final next = nextRecurrence(
          start: DateTime.utc(year, 1, 29),
          rule: rule,
        )!;
        expect(next.start, DateTime.utc(year, 2, day));
      }
    });

    test('ignore missing days and count overlapping dates only once', () {
      const rule = 'FREQ=MONTHLY;BYMONTHDAY=-31,+31,31;COUNT=3';
      final second = nextRecurrence(start: DateTime.utc(2027, 1), rule: rule)!;
      expect(second.start, DateTime.utc(2027, 1, 31));
      final last = nextRecurrence(start: second.start, rule: second.rule)!;
      expect(last.start, DateTime.utc(2027, 3));
      expect(last.rule, 'FREQ=MONTHLY;BYMONTHDAY=-31,+31,31;COUNT=1');
      expect(nextRecurrence(start: last.start, rule: last.rule), isNull);
    });

    test('RFC 5545 Saturday between the seventh and thirteenth', () {
      const rule = 'FREQ=MONTHLY;BYDAY=SA;BYMONTHDAY=7,8,9,10,11,12,13';
      var start = DateTime.utc(1997, 9, 13, 9);
      for (final (month, day) in [(10, 11), (11, 8), (12, 13)]) {
        start = nextRecurrence(start: start, rule: rule)!.start;
        expect(start, DateTime.utc(1997, month, day, 9));
      }
    });

    test('weekday ordinals refer to the whole month before BYSETPOS', () {
      const rule =
          'FREQ=MONTHLY;BYMONTHDAY=17,18,19,20,21;BYDAY=3TH,3FR;BYSETPOS=1';
      final next = nextRecurrence(start: thursday, rule: rule)!;
      // January's third Friday is the 15th and falls outside the range.
      expect(next.start, DateTime.utc(2027, 1, 21, 9, 30));
    });

    test('skip months until the seventeenth matches the weekday', () {
      for (final days in ['3TH', 'TH,FR']) {
        final next = nextRecurrence(
          start: thursday,
          rule: 'FREQ=MONTHLY;BYDAY=$days;BYMONTHDAY=17',
        )!;
        expect(next.start, DateTime.utc(2027, 6, 17, 9, 30));
      }
    });

    test('positions use the full set before interval and inclusive UNTIL', () {
      const rule =
          'freq=monthly;interval=2;bymonthday=-1,+01,12;bysetpos=1,-1;until=20270301';
      final second = nextRecurrence(start: DateTime.utc(2027), rule: rule)!;
      expect(second.start, DateTime.utc(2027, 1, 31));
      final last = nextRecurrence(start: second.start, rule: rule)!;
      expect(last.start, DateTime.utc(2027, 3));
      expect(last.rule, rule);
      expect(nextRecurrence(start: last.start, rule: rule), isNull);
    });

    test('reject invalid or mismatched selectors even at COUNT=1', () {
      for (final part in [
        '',
        '17,',
        ',17',
        '17,,18',
        '17,0',
        '17,-0',
        '17,32',
        '17,-32',
        '17,+',
        '17,001',
        '17, 1',
        '17,1.0',
        '17,++2',
        '16,18',
        '17;BYDAY=FR',
        '17,18;BYSETPOS=-1',
        '17;BYMONTHDAY=17',
      ]) {
        expect(
          () => nextRecurrence(
            start: thursday,
            rule: 'FREQ=MONTHLY;BYMONTHDAY=$part;COUNT=1',
          ),
          throwsFormatException,
          reason: part,
        );
      }
    });
  });

  void checkSeries(String parts, List<String> starts) {
    DateTime at(String date) => DateTime.parse('${date}T093045.123456Z');
    var start = at(starts.first);
    var rule = '$parts;COUNT=${starts.length}';
    for (var i = 1; i < starts.length; i++) {
      final next = nextRecurrence(start: start, rule: rule)!;
      expect(next.start, at(starts[i]), reason: parts);
      expect(next.rule, '$parts;COUNT=${starts.length - i}');
      start = next.start;
      rule = next.rule;
    }
    expect(nextRecurrence(start: start, rule: rule), isNull);
  }

  group('Batch 6P selected months', () {
    test('filter interval months without changing the starting phase', () {
      checkSeries('FREQ=MONTHLY;INTERVAL=2;BYMONTH=1,2,5', [
        '20270115',
        '20270515',
        '20280115',
      ]);
      checkSeries('FREQ=MONTHLY;BYMONTH=1,2,3,4', [
        '20270131',
        '20270331',
        '20280131',
      ]);
    });

    test('use the full selected month for weekday positions', () {
      checkSeries('FREQ=MONTHLY;BYMONTH=01,04;BYDAY=MO;BYSETPOS=1,-1', [
        '20270104',
        '20270125',
        '20270405',
        '20270426',
      ]);
    });
  });

  group('Batch 6Q yearly calendar selectors', () {
    test('a month list inherits only the starting day of the month', () {
      checkSeries('FREQ=YEARLY;BYMONTH=12,2,3;INTERVAL=2', [
        '20270331',
        '20271231',
        '20290331',
      ]);
      checkSeries('FREQ=YEARLY;BYMONTHDAY=31', [
        '20270131',
        '20270331',
        '20270531',
      ]);
    });

    test('weekday ordinals span the full year unless months are given', () {
      checkSeries('FREQ=YEARLY;BYDAY=20MO,-1MO', [
        '20270517',
        '20271227',
        '20280515',
      ]);
      checkSeries('FREQ=YEARLY;BYDAY=53FR', ['20271231', '20321231']);
      checkSeries('FREQ=YEARLY;BYMONTH=2,3;BYDAY=-1MO', [
        '20270222',
        '20270329',
        '20280228',
      ]);
    });

    test('positions include earlier matches before the current start', () {
      checkSeries('FREQ=YEARLY;BYMONTHDAY=1;BYSETPOS=2,-2;INTERVAL=2', [
        '20271101',
        '20290201',
        '20291101',
      ]);
      checkSeries('FREQ=YEARLY;BYMONTH=2,3;BYMONTHDAY=-1;BYDAY=SU,WE', [
        '20270228',
        '20270331',
        '20290228',
      ]);
    });
  });

  group('Batch 6R yearly calendar days', () {
    test('RFC 5545 every third year with three selected days', () {
      checkSeries('FREQ=YEARLY;INTERVAL=3;BYYEARDAY=1,100,200', [
        '19970101',
        '19970410',
        '19970719',
        '20000101',
        '20000409',
        '20000718',
        '20030101',
        '20030410',
        '20030719',
        '20060101',
      ]);
    });

    test('count distinct valid start dates across leap years', () {
      checkSeries('FREQ=YEARLY;BYYEARDAY=+060,-1,366,60', [
        '20270301',
        '20271231',
        '20280229',
        '20281231',
        '20290301',
      ]);
      checkSeries('FREQ=YEARLY;BYYEARDAY=-366', ['20960101', '21040101']);
    });

    test('intersect leap days and months before selecting positions', () {
      const rule =
          'FREQ=YEARLY;BYYEARDAY=1,60,61;BYMONTH=2,3;BYSETPOS=1;UNTIL=20280229';
      final next = nextRecurrence(start: DateTime.utc(2027, 3), rule: rule)!;
      expect(next.start, DateTime.utc(2028, 2, 29));
      expect(nextRecurrence(start: next.start, rule: next.rule), isNull);
    });

    test(
      'unsafe selectors and mismatched starts fail even on the last date',
      () {
        for (final parts in [
          'MONTHLY;BYMONTH=11',
          'MONTHLY;BYMONTH=12,+1',
          'MONTHLY;BYYEARDAY=351',
          'YEARLY;BYMONTH=00,12',
          'YEARLY;BYMONTH=12,13',
          'YEARLY;BYMONTH=12,001',
          'YEARLY;BYMONTH=12;BYDAY=6TH,3TH',
          'YEARLY;BYDAY=TH,-54TH',
          'YEARLY;BYDAY=1TH;BYWEEKNO=51',
          'YEARLY;BYYEARDAY=351,0',
          'YEARLY;BYYEARDAY=351,-367',
          'YEARLY;BYYEARDAY=0351',
          'YEARLY;BYYEARDAY=351,',
          'YEARLY;BYYEARDAY=351;BYMONTHDAY=-1',
          'YEARLY;BYYEARDAY=351;BYDAY=FR',
          'YEARLY;BYMONTHDAY=17;BYSETPOS=1',
        ]) {
          expect(
            () => nextRecurrence(start: thursday, rule: 'FREQ=$parts;COUNT=1'),
            throwsFormatException,
            reason: parts,
          );
        }
      },
    );
  });

  group('Batch 6S daily calendar filters', () {
    test('skip filtered days without resetting the original interval', () {
      checkSeries('FREQ=DAILY;INTERVAL=2;BYMONTH=1,3', [
        '20270131',
        '20270302',
        '20270304',
      ]);
      checkSeries('FREQ=DAILY;BYMONTH=2;BYMONTHDAY=29', [
        '20960229',
        '21040229',
      ]);
    });

    test('intersect plain weekdays and signed days without duplicates', () {
      checkSeries('FREQ=DAILY;BYMONTHDAY=-1,31;BYDAY=SU,WE;BYSETPOS=1,-1', [
        '20270131',
        '20270228',
        '20270331',
      ]);
    });
  });

  group('Batch 6T weekly month filters', () {
    test('inherit the weekday and keep the fortnight across skipped weeks', () {
      checkSeries('FREQ=WEEKLY;INTERVAL=2;BYMONTH=1,3', [
        '20270125',
        '20270308',
        '20270322',
      ]);
    });

    test('filter each date within the week across a year boundary', () {
      checkSeries('FREQ=WEEKLY;BYDAY=MO,FR;BYMONTH=12;INTERVAL=2', [
        '20261228',
        '20271203',
        '20271213',
      ]);
    });
  });

  group('Batch 6U weekly positions', () {
    test('select from the full week after month filtering', () {
      checkSeries(
        'FREQ=WEEKLY;WKST=SU;INTERVAL=2;BYDAY=SU,MO,FR;BYMONTH=2;BYSETPOS=1',
        ['20270201', '20270214', '20270228'],
      );
      checkSeries('FREQ=WEEKLY;BYMONTH=3;BYDAY=MO,FR;BYSETPOS=-1', [
        '20270326',
        '20270329',
        '20280303',
      ]);
    });

    test(
      'use each matching date once and keep earlier days in the ranking',
      () {
        checkSeries('FREQ=WEEKLY;WKST=SU;BYDAY=FR,SU,MO,MO;BYSETPOS=2,-2,-1', [
          '20270125',
          '20270129',
          '20270201',
          '20270205',
        ]);
        checkSeries('FREQ=WEEKLY;BYDAY=TH;BYSETPOS=1', [
          '20261217',
          '20261224',
        ]);
      },
    );

    test('respect an inclusive end across skipped weeks', () {
      const rule =
          'FREQ=WEEKLY;BYMONTH=1,3;BYDAY=MO,FR;BYSETPOS=1;UNTIL=20270301';
      final next = nextRecurrence(
        start: DateTime.utc(2027, 1, 25),
        rule: rule,
      )!;
      expect(next.start, DateTime.utc(2027, 3, 1));
      expect(nextRecurrence(start: next.start, rule: rule), isNull);
    });

    test('reject invalid selectors or a mismatched start even at COUNT=1', () {
      for (final parts in [
        'DAILY;BYMONTH=1,3',
        'DAILY;BYMONTHDAY=16,-1',
        'DAILY;BYMONTHDAY=0,17',
        'DAILY;BYYEARDAY=351',
        'DAILY;BYDAY=3TH',
        'DAILY;BYDAY=TH;BYSETPOS=2',
        'WEEKLY;BYMONTH=13,12',
        'WEEKLY;BYDAY=MO,TH;BYSETPOS=1',
        'WEEKLY;BYDAY=1TH',
        'WEEKLY;BYMONTHDAY=17',
        'WEEKLY;BYYEARDAY=351',
        'WEEKLY;BYSETPOS=1',
      ]) {
        expect(
          () => nextRecurrence(start: thursday, rule: 'FREQ=$parts;COUNT=1'),
          throwsFormatException,
          reason: parts,
        );
      }
    });

    test('reject starts outside the calendar even in the same week', () {
      for (final rule in [
        'FREQ=WEEKLY;BYDAY=FR,SU;BYSETPOS=1,-1',
        'FREQ=WEEKLY;INTERVAL=2147483647;BYMONTH=12',
        'FREQ=DAILY;BYMONTHDAY=-1',
      ]) {
        expect(
          () => nextRecurrence(start: DateTime.utc(9999, 12, 31), rule: rule),
          throwsFormatException,
          reason: rule,
        );
      }
    });
  });

  group('Batch 6W time selectors', () {
    test('order distinct times before advancing by the interval', () {
      var start = thursday;
      var rule =
          'FREQ=DAILY;INTERVAL=2;BYHOUR=13,9,09;BYMINUTE=45,30;'
          'BYSECOND=10,0;COUNT=9';
      for (final expected in [
        DateTime.utc(2026, 12, 17, 9, 30, 10),
        DateTime.utc(2026, 12, 17, 9, 45),
        DateTime.utc(2026, 12, 17, 9, 45, 10),
        DateTime.utc(2026, 12, 17, 13, 30),
        DateTime.utc(2026, 12, 17, 13, 30, 10),
        DateTime.utc(2026, 12, 17, 13, 45),
        DateTime.utc(2026, 12, 17, 13, 45, 10),
        DateTime.utc(2026, 12, 19, 9, 30),
      ]) {
        final next = nextRecurrence(start: start, rule: rule)!;
        expect(next.start, expected);
        start = next.start;
        rule = next.rule;
      }
      expect(nextRecurrence(start: start, rule: rule), isNull);
    });

    test('inherit unset fields and reset the clock after filtering dates', () {
      for (final parts in [
        'DAILY;BYDAY=TH,MO',
        'WEEKLY;BYDAY=TH,MO',
        'MONTHLY;BYMONTHDAY=17,21',
        'YEARLY;BYMONTH=12;BYMONTHDAY=17,21',
      ]) {
        final rule = 'FREQ=$parts;BYHOUR=9,17;UNTIL=20261221T093000Z';
        final later = nextRecurrence(start: thursday, rule: rule)!;
        expect(later.start, DateTime.utc(2026, 12, 17, 17, 30));
        final last = nextRecurrence(start: later.start, rule: rule)!;
        expect(last.start, DateTime.utc(2026, 12, 21, 9, 30));
        expect(nextRecurrence(start: last.start, rule: rule), isNull);
      }
    });

    test('only DATE ignores time selectors at midnight', () {
      final start = DateTime.utc(2027);
      const rule = 'FREQ=DAILY;BYHOUR=0,12';
      expect(
        nextRecurrence(start: start, rule: rule)!.start,
        DateTime.utc(2027, 1, 1, 12),
      );
      expect(
        nextRecurrence(start: start, rule: rule, dateOnly: true)!.start,
        DateTime.utc(2027, 1, 2),
      );
    });

    test('reject unsupported times and mismatches before spending COUNT', () {
      for (final parts in [
        'BYHOUR=9,24',
        'BYHOUR=10,12',
        'BYMINUTE=30,60',
        'BYSECOND=0,60',
        'BYMINUTE=-1,30',
        'BYSECOND=0,',
        'BYHOUR=9,11;BYSETPOS=2',
        'BYDAY=MO;BYHOUR=9,12',
      ]) {
        expect(
          () => nextRecurrence(
            start: thursday,
            rule: 'FREQ=DAILY;$parts;COUNT=1',
          ),
          throwsFormatException,
          reason: parts,
        );
      }
    });
  });

  group('Batch 6X numbered weeks', () {
    test(
      'preserve signed weeks, weekdays and the week year across New Year',
      () {
        checkSeries('FREQ=YEARLY;BYWEEKNO=2,-2;BYDAY=MO', [
          '20270111',
          '20271220',
          '20280110',
          '20281218',
        ]);
        checkSeries('FREQ=YEARLY;BYWEEKNO=1;BYDAY=MO,SU', [
          '20241230',
          '20250105',
          '20251229',
          '20260104',
          '20270104',
        ]);
        checkSeries('FREQ=YEARLY;WKST=SU;BYWEEKNO=1;BYDAY=SU', [
          '20241229',
          '20260104',
          '20270103',
        ]);
      },
    );

    test('skip missing week 53 and rank distinct dates in the whole set', () {
      checkSeries('FREQ=YEARLY;BYWEEKNO=53;BYDAY=FR', [
        '20210101',
        '20270101',
        '20321231',
      ]);
      checkSeries(
        'FREQ=YEARLY;BYWEEKNO=-1,52,1;BYDAY=FR,MO;BYSETPOS=1,-1;INTERVAL=2',
        ['20270104', '20271231', '20290101', '20291228'],
      );
    });

    test('reject ambiguous, out-of-range and mismatched selections', () {
      for (final parts in [
        'YEARLY;BYWEEKNO=0,51;BYDAY=TH',
        'YEARLY;BYWEEKNO=-54,51;BYDAY=TH',
        'YEARLY;BYWEEKNO=51',
        'YEARLY;BYWEEKNO=52;BYDAY=TH',
        'YEARLY;BYWEEKNO=51;BYDAY=TH;BYMONTH=11',
        'YEARLY;BYWEEKNO=51;BYDAY=TH;BYMONTHDAY=0',
        'YEARLY;BYWEEKNO=51;BYDAY=TH;BYYEARDAY=351',
        'MONTHLY;BYWEEKNO=51;BYDAY=TH',
      ]) {
        expect(
          () => nextRecurrence(start: thursday, rule: 'FREQ=$parts;COUNT=1'),
          throwsFormatException,
          reason: parts,
        );
      }
    });
  });

  group('Batch 6Y daily time positions', () {
    test('sort and deduplicate the clock before picking positions', () {
      const rule =
          'FREQ=DAILY;INTERVAL=2;BYHOUR=11,9,9;BYMINUTE=45,30;BYSECOND=10,0;'
          'BYSETPOS=9,-9,-1,1,2,-7;UNTIL=20261219T093000Z';
      var start = thursday;
      for (final expected in [
        DateTime.utc(2026, 12, 17, 9, 30, 10),
        DateTime.utc(2026, 12, 17, 11, 45, 10),
        DateTime.utc(2026, 12, 19, 9, 30),
      ]) {
        final next = nextRecurrence(start: start, rule: rule)!;
        expect(next.start, expected);
        expect(next.rule, rule);
        start = next.start;
      }
      expect(nextRecurrence(start: start, rule: rule), isNull);
    });

    test('a date-only start still ignores time selectors', () {
      expect(
        () => nextRecurrence(
          start: DateTime.utc(2027),
          rule: 'FREQ=DAILY;BYDAY=FR;BYHOUR=0,12;BYSETPOS=2',
          dateOnly: true,
        ),
        throwsFormatException,
      );
    });
  });

  group('Batch 6Z time positions across dates', () {
    test('rank the whole week in WKST order and keep the interval', () {
      const rule =
          'FREQ=WEEKLY;BYDAY=MO,SU;WKST=SU;BYHOUR=7,14;BYSETPOS=2,-2;'
          'INTERVAL=2;COUNT=3';
      final first = nextRecurrence(
        start: DateTime.utc(2027, 1, 3, 14),
        rule: rule,
      )!;
      expect(first.start, DateTime.utc(2027, 1, 4, 7));
      final last = nextRecurrence(start: first.start, rule: first.rule)!;
      expect(last.start, DateTime.utc(2027, 1, 17, 14));
      expect(nextRecurrence(start: last.start, rule: last.rule), isNull);
    });

    test('skip empty months without changing the selected dates or times', () {
      const rule = 'FREQ=MONTHLY;BYMONTHDAY=1,31;BYHOUR=9,15;BYSETPOS=3,4';
      final next = nextRecurrence(
        start: DateTime.utc(2027, 1, 31, 9),
        rule: rule,
      )!;
      expect(next.start, DateTime.utc(2027, 1, 31, 15));
      expect(
        nextRecurrence(start: next.start, rule: rule)!.start,
        DateTime.utc(2027, 3, 31, 9),
      );
      expect(
        () => nextRecurrence(
          start: DateTime.utc(2027, 1, 1, 15),
          rule: '$rule;COUNT=1',
        ),
        throwsFormatException,
      );
    });

    test('rank millions of yearly starts without expanding every time', () {
      final values = List.generate(22, (i) => i).join(',');
      final rule =
          'FREQ=YEARLY;BYDAY=MO,TU,WE,TH,FR,SA,SU;BYHOUR=$values;'
          'BYMINUTE=$values;BYSECOND=$values;BYSETPOS=1,-1';
      final next = nextRecurrence(start: DateTime.utc(2028), rule: rule)!;
      expect(next.start, DateTime.utc(2028, 12, 31, 21, 21, 21));
      var probes = 0;
      final local = nextRecurrence(
        start: DateTime.utc(2028),
        rule: rule,
        toUtc: (wall) {
          probes++;
          return wall;
        },
      );
      expect(local, next);
      expect(probes, 2);
      expect(
        nextRecurrence(start: next.start, rule: rule)!.start,
        DateTime.utc(2029),
      );
    });
  });

  group('Batch 6AD positions across daylight saving gaps', () {
    DateTime? resolve(DateTime wall) {
      final gap = DateTime.utc(2027, 10, 3, 2);
      if (wall.isBefore(gap)) return wall.subtract(const Duration(hours: 10));
      if (wall.isBefore(gap.add(const Duration(hours: 1)))) return null;
      return wall.subtract(const Duration(hours: 11));
    }

    test('rank only real starts before applying an inclusive UTC limit', () {
      const rule = 'FREQ=DAILY;BYHOUR=2,3;BYSETPOS=1;UNTIL=20271002T163000Z';
      final next = nextRecurrence(
        start: DateTime.utc(2027, 10, 2, 2, 30),
        rule: rule,
        toUtc: resolve,
      )!;
      expect(next.start, DateTime.utc(2027, 10, 3, 3, 30));
      expect(
        nextRecurrence(start: next.start, rule: rule, toUtc: resolve),
        isNull,
      );
    });

    test('a missing position skips a period without spending a count', () {
      const rule = 'FREQ=DAILY;BYHOUR=1,2,3;BYSETPOS=3';
      final next = nextRecurrence(
        start: DateTime.utc(2027, 10, 2, 3),
        rule: '$rule;COUNT=3',
        toUtc: resolve,
      )!;
      expect(next.start, DateTime.utc(2027, 10, 4, 3));
      expect(next.rule, '$rule;COUNT=2');
    });

    test('validate the current position after filtering even for COUNT=1', () {
      expect(
        () => nextRecurrence(
          start: DateTime.utc(2027, 10, 3, 3),
          rule: 'FREQ=DAILY;BYHOUR=1,2,3;BYSETPOS=3;COUNT=1',
          toUtc: resolve,
        ),
        throwsFormatException,
      );
    });
  });

  group('Batch 6AA filtered week numbers', () {
    test('filter by the calendar month of each date across New Year', () {
      checkSeries('FREQ=YEARLY;BYWEEKNO=1,-1;BYMONTH=1;BYDAY=MO,SU', [
        '20250105',
        '20260104',
        '20270103',
        '20270104',
        '20270110',
      ]);
    });

    test('intersect signed month days before ranking the week year', () {
      checkSeries(
        'FREQ=YEARLY;BYWEEKNO=1,-1;BYMONTH=1,12;BYMONTHDAY=1,2,-2,-1;'
        'BYDAY=MO,TU,WE,TH,FR,SA,SU;BYSETPOS=1,-1',
        [
          '20241230',
          '20250102',
          '20251230',
          '20270102',
          '20271230',
          '20280102',
        ],
      );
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
      'FREQ=MONTHLY;BYDAY=3TH;BYMONTHDAY=18',
      'FREQ=WEEKLY;BYMONTHDAY=17,18',
      'FREQ=MONTHLY;BYSETPOS=1',
      'FREQ=MONTHLY;BYDAY=TH;BYSETPOS=0',
      'FREQ=WEEKLY;BYDAY=TH;BYSETPOS=2',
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
