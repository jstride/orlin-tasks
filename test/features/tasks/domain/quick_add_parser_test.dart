import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/quick_add_parser.dart';

void main() {
  // Wednesday 18 November 2026, 14:00.
  final now = DateTime(2026, 11, 18, 14);

  QuickAddParse parse(String input, {DateTime? at, QuickAddTimes? times}) =>
      parseQuickAdd(
        input,
        now: at ?? now,
        times: times ?? const QuickAddTimes(),
      );

  QuickAddDue timed(int y, int m, int d, int h, [int min = 0]) =>
      QuickAddDue(year: y, month: m, day: d, hour: h, minute: min);

  QuickAddDue dateOnly(int y, int m, int d) =>
      QuickAddDue(year: y, month: m, day: d);

  group('time only', () {
    test('a time later today is today', () {
      final result = parse('Call Ada 3pm');
      expect(result.title, 'Call Ada');
      expect(result.due, timed(2026, 11, 18, 15));
    });

    test('a time that has passed rolls to tomorrow', () {
      expect(parse('Call Ada 9am').due, timed(2026, 11, 19, 9));
    });

    test('a dotted time follows the same rollover as a colon time', () {
      const input = 'Update the exhibit guide 11.15';
      final result = parse(input, at: DateTime(2026, 11, 18, 10));
      expect(result.title, 'Update the exhibit guide');
      expect(result.due, timed(2026, 11, 18, 11, 15));
      expect(parse(input).due, timed(2026, 11, 19, 11, 15));
    });

    test('the current minute counts as passed', () {
      expect(parse('Call Ada 2pm').due, timed(2026, 11, 19, 14));
    });

    test('a UTC now is compared as wall-clock time, not as an instant', () {
      final utcNow = DateTime.utc(2026, 11, 18, 14);
      expect(
        parseQuickAdd('Call Ada 3pm', now: utcNow).due,
        timed(2026, 11, 18, 15),
      );
      expect(
        parseQuickAdd('Call Ada 1pm', now: utcNow).due,
        timed(2026, 11, 19, 13),
      );
    });

    test('rolling over a month end', () {
      expect(
        parse('Call Ada 9am', at: DateTime(2026, 11, 30, 14)).due,
        timed(2026, 12, 1, 9),
      );
    });

    test('rolling over a year end', () {
      expect(
        parse('Call Ada 9am', at: DateTime(2026, 12, 31, 14)).due,
        timed(2027, 1, 1, 9),
      );
    });

    for (final (input, hour, minute) in [
      ('Call 9:30pm', 21, 30),
      ('Call 9.30pm', 21, 30),
      ('Call 9 pm', 21, 0),
      ('Call 9PM', 21, 0),
      ('Call 12pm', 12, 0),
      ('Call noon', 12, 0),
      ('Call 12:30am', 0, 30),
      ('Call 21:15', 21, 15),
      ('Call 9:30', 9, 30),
      ('Call 00:30', 0, 30),
      ('Call 11:59pm', 23, 59),
    ]) {
      test('reads "$input"', () {
        final due = parse(input).due!;
        expect(due.hasTime, isTrue);
        expect((due.hour, due.minute), (hour, minute));
        expect(parse(input).title, 'Call');
      });
    }
  });

  group('date only', () {
    test('today', () {
      final result = parse('Pay rent today');
      expect(result.title, 'Pay rent');
      expect(result.due, dateOnly(2026, 11, 18));
    });

    test('tomorrow and tmrw', () {
      expect(parse('Pay rent tomorrow').due, dateOnly(2026, 11, 19));
      expect(parse('Pay rent tmrw').due, dateOnly(2026, 11, 19));
    });

    test('a weekday is its next occurrence', () {
      expect(parse('Pay rent friday').due, dateOnly(2026, 11, 20));
      expect(parse('Pay rent fri').due, dateOnly(2026, 11, 20));
      expect(parse('Pay rent monday').due, dateOnly(2026, 11, 23));
    });

    test('the current weekday means a week on', () {
      expect(parse('Pay rent wednesday').due, dateOnly(2026, 11, 25));
    });

    test('next <weekday> is the same next occurrence', () {
      expect(parse('Pay rent next friday').due, dateOnly(2026, 11, 20));
      expect(parse('Pay rent next monday').due, dateOnly(2026, 11, 23));
    });

    test('a weekday wrapping over a month end', () {
      expect(
        parse('Pay rent monday', at: DateTime(2026, 11, 28, 10)).due,
        dateOnly(2026, 11, 30),
      );
      expect(
        parse('Pay rent tuesday', at: DateTime(2026, 11, 28, 10)).due,
        dateOnly(2026, 12, 1),
      );
    });
  });

  group('date and time', () {
    test('date then time', () {
      final result = parse('Call Ada tomorrow 9am');
      expect(result.title, 'Call Ada');
      expect(result.due, timed(2026, 11, 19, 9));
    });

    test('time then date', () {
      final result = parse('Call Ada 9am friday');
      expect(result.title, 'Call Ada');
      expect(result.due, timed(2026, 11, 20, 9));
    });

    test('joining words', () {
      expect(parse('Call Ada tomorrow at 9am').due, timed(2026, 11, 19, 9));
      expect(parse('Call Ada at 9am on friday').due, timed(2026, 11, 20, 9));
      expect(
        parse('Call Ada next friday at 5:30 pm').due,
        timed(2026, 11, 20, 17, 30),
      );
    });

    test('an explicit date never rolls, even when the time has passed', () {
      final result = parse('Call Ada today 9am');
      expect(result.due, timed(2026, 11, 18, 9));
    });

    test('tonight is the evening time today', () {
      expect(parse('Call Ada tonight').due, timed(2026, 11, 18, 18));
      expect(
        parse(
          "Call Ada tonight",
          times: const QuickAddTimes(evening: QuickAddTime(19, 30)),
        ).due,
        timed(2026, 11, 18, 19, 30),
      );
    });
  });

  group('in N minutes / hours', () {
    for (final (input, y, m, d, h, min) in [
      ('Call in 2 hours', 2026, 11, 18, 16, 0),
      ('Call in 90 minutes', 2026, 11, 18, 15, 30),
      ('Call in 30 mins', 2026, 11, 18, 14, 30),
      ('Call in an hour', 2026, 11, 18, 15, 0),
      ('Call in 1 hr', 2026, 11, 18, 15, 0),
      ('Call in 10 hours', 2026, 11, 19, 0, 1),
    ]) {
      test('reads "$input"', () {
        final result = parse(input);
        expect(result.title, 'Call');
        expect(result.due, timed(y, m, d, h, min));
      });
    }

    test('seconds are dropped', () {
      expect(
        parse('Call in 2 hours', at: DateTime(2026, 11, 18, 14, 0, 45)).due,
        timed(2026, 11, 18, 16),
      );
    });

    test('crossing midnight lands on the next day', () {
      expect(
        parse('Call in 2 hours', at: DateTime(2026, 11, 18, 22, 30)).due,
        timed(2026, 11, 19, 0, 30),
      );
    });

    test('landing exactly on midnight moves to 00:01', () {
      expect(
        parse('Call in 2 hours', at: DateTime(2026, 11, 18, 22)).due,
        timed(2026, 11, 19, 0, 1),
      );
    });

    test('a UTC now stays in UTC', () {
      expect(
        parseQuickAdd(
          'Call in 2 hours',
          now: DateTime.utc(2026, 11, 18, 14),
        ).due,
        timed(2026, 11, 18, 16),
      );
    });

    for (final input in [
      'Call in 0 hours',
      'Call in 1000 minutes',
      'Call in 2 fortnights',
      'Call in two hours',
      'Call in hours',
      'Call in 2',
    ]) {
      test('"$input" stays a title', () {
        expect(parse(input).due, isNull);
        expect(parse(input).title, input);
      });
    }
  });

  group('in N days / weeks', () {
    test('days and weeks are date-only', () {
      expect(parse('Pay rent in 3 days').due, dateOnly(2026, 11, 21));
      expect(parse('Pay rent in 1 day').due, dateOnly(2026, 11, 19));
      expect(parse('Pay rent in 2 weeks').due, dateOnly(2026, 12, 2));
      expect(parse('Pay rent in a week').due, dateOnly(2026, 11, 25));
      expect(parse('Pay rent in 3 days').title, 'Pay rent');
    });

    test('with a time', () {
      expect(parse('Pay rent in 3 days at 9am').due, timed(2026, 11, 21, 9));
      expect(parse('Pay rent in 3 days 9am').due, timed(2026, 11, 21, 9));
      expect(parse('Pay rent 9am in 3 days').due, timed(2026, 11, 21, 9));
    });

    test('crossing the year end', () {
      expect(
        parse('Pay rent in 2 weeks', at: DateTime(2026, 12, 25, 10)).due,
        dateOnly(2027, 1, 8),
      );
    });

    for (final input in ['Pay in 0 days', 'Pay in 1000 days', 'Pay in 3']) {
      test('"$input" stays a title', () {
        expect(parse(input).due, isNull);
        expect(parse(input).title, input);
      });
    }
  });

  group('month and day', () {
    for (final input in [
      'Call 20 nov',
      'Call nov 20',
      'Call 20th november',
      'Call November 20th',
      'Call on 20 Nov',
    ]) {
      test('reads "$input"', () {
        final result = parse(input);
        expect(result.title, 'Call');
        expect(result.due, dateOnly(2026, 11, 20));
      });
    }

    test('today counts', () {
      expect(parse('Call 18 nov').due, dateOnly(2026, 11, 18));
    });

    test('a date that has passed means next year', () {
      expect(parse('Call 5 nov').due, dateOnly(2027, 11, 5));
      expect(parse('Call jan 5').due, dateOnly(2027, 1, 5));
      expect(parse('Call 5 sept').due, dateOnly(2027, 9, 5));
    });

    test('29 February finds the next leap year', () {
      expect(parse('Call 29 feb').due, dateOnly(2028, 2, 29));
    });

    test('with a time', () {
      expect(parse('Call nov 20 at 9am').due, timed(2026, 11, 20, 9));
      expect(parse('Call 9am 20 nov').due, timed(2026, 11, 20, 9));
      expect(parse('Call 20 nov 9am').due, timed(2026, 11, 20, 9));
    });

    for (final input in [
      'Call 30 feb',
      'Call 31 apr',
      'Call 32 nov',
      'Call 0 nov',
      'Call may',
      'Call nov',
      'Call 20',
    ]) {
      test('"$input" stays a title', () {
        expect(parse(input).due, isNull);
        expect(parse(input).title, input);
      });
    }

    test(
      'a number before a month name is a date (the chip lets you undo it)',
      () {
        final result = parse('Chapter 3 may');
        expect(result.title, 'Chapter');
        expect(result.due, dateOnly(2027, 5, 3));
      },
    );
  });

  group('morning / afternoon / evening', () {
    test('beside a day', () {
      expect(parse('Call tomorrow morning').due, timed(2026, 11, 19, 9));
      expect(parse('Call friday afternoon').due, timed(2026, 11, 20, 13));
      expect(parse('Call tomorrow evening').due, timed(2026, 11, 19, 18));
      expect(parse('Call morning tomorrow').due, timed(2026, 11, 19, 9));
      expect(parse('Call tomorrow morning').title, 'Call');
    });

    test('this morning / afternoon / evening is today, even if passed', () {
      expect(parse('Call this morning').due, timed(2026, 11, 18, 9));
      expect(parse('Call this afternoon').due, timed(2026, 11, 18, 13));
      expect(parse('Call this evening').due, timed(2026, 11, 18, 18));
      expect(parse('Call this morning').title, 'Call');
    });

    test('they are the quick-set times from settings', () {
      const times = QuickAddTimes(
        morning: QuickAddTime(7, 30),
        afternoon: QuickAddTime(14, 15),
        evening: QuickAddTime(20, 0),
      );
      expect(
        parse('Call tomorrow morning', times: times).due,
        timed(2026, 11, 19, 7, 30),
      );
      expect(
        parse('Call this afternoon', times: times).due,
        timed(2026, 11, 18, 14, 15),
      );
      expect(parse('Call tonight', times: times).due, timed(2026, 11, 18, 20));
    });

    test('on their own they are words in the title', () {
      for (final input in [
        'Say good morning',
        'Call Ada evening',
        'Call this',
      ]) {
        expect(parse(input).due, isNull, reason: input);
        expect(parse(input).title, input);
      }
    });

    test('a quick-set time of exactly midnight is not read', () {
      const times = QuickAddTimes(morning: QuickAddTime(0, 0));
      expect(parse('Call tomorrow morning', times: times).due, isNull);
      expect(parse('Call this morning', times: times).due, isNull);
    });
  });

  group('lead-in words and punctuation', () {
    test('at / on / by / due are removed with the phrase', () {
      expect(parse('Call Ada at 9am').title, 'Call Ada');
      expect(parse('Call Ada on friday').title, 'Call Ada');
      expect(parse('Send report by tomorrow').title, 'Send report');
      expect(parse('Send report due friday').title, 'Send report');
    });

    test('trailing separators are trimmed from the title', () {
      expect(parse('Call Ada, tomorrow').title, 'Call Ada');
      expect(parse('Call Ada - tomorrow').title, 'Call Ada');
    });

    test('case and extra spaces do not matter', () {
      final result = parse('  Call Ada   TOMORROW   9AM  ');
      expect(result.title, 'Call Ada');
      expect(result.due, timed(2026, 11, 19, 9));
    });

    test('keeps the original case of the title', () {
      expect(parse('Email Dr. Smith tomorrow').title, 'Email Dr. Smith');
    });
  });

  group('left in the title', () {
    for (final input in [
      'Buy milk',
      'Call the 5pm club',
      'Flight 9 Main St',
      'tomorrow 9am call Ada',
      'Call Ada 9',
      'Call Ada 25:00',
      'Call Ada 24.15',
      'Call Ada 11.60',
      'Call Ada 11.1',
      'Call Ada 13pm',
      'Call Ada 0pm',
      'Call Ada 9:75am',
      'Call Ada at',
      'Call Ada next',
      'Ratio 3:1',
    ]) {
      test('"$input"', () {
        final result = parse(input);
        expect(result.due, isNull);
        expect(result.title, input);
      });
    }

    test('a phrase on its own is a title, not an empty task', () {
      for (final input in ['tomorrow', '9am', 'at 9am', 'tomorrow 9am']) {
        final result = parse(input);
        expect(result.due, isNull, reason: input);
        expect(result.title, input);
      }
    });

    test('midnight cannot be stored as a time, so it is not read', () {
      for (final input in ['Party 12am', 'Party 12:00am', 'Party 00:00']) {
        expect(parse(input).due, isNull, reason: input);
        expect(parse(input).title, input);
      }
    });

    test('only one date and one time are read, from the end', () {
      final twoDates = parse('Call Ada tomorrow friday');
      expect(twoDates.title, 'Call Ada tomorrow');
      expect(twoDates.due, dateOnly(2026, 11, 20));
      final twoTimes = parse('Call Ada 9am 10am');
      expect(twoTimes.title, 'Call Ada 9am');
      expect(twoTimes.due, timed(2026, 11, 19, 10));
    });

    test('a valid phrase earlier in the text is not read', () {
      final result = parse('Call Ada tomorrow about the plan');
      expect(result.due, isNull);
    });

    test('blank input', () {
      final result = parse('   ');
      expect(result.title, isEmpty);
      expect(result.due, isNull);
    });
  });

  group('QuickAddDue.toStored', () {
    test('a date-only due is UTC midnight', () {
      final stored = dateOnly(2026, 11, 19).toStored();
      expect(stored, DateTime.utc(2026, 11, 19));
      expect(stored.isUtc, isTrue);
      expect(
        (stored.hour, stored.minute, stored.second, stored.millisecond),
        (0, 0, 0, 0),
      );
    });

    test('a timed due is the device wall time as UTC, like the picker', () {
      final stored = timed(2026, 11, 19, 9, 30).toStored();
      expect(stored, DateTime(2026, 11, 19, 9, 30).toUtc());
      expect(stored.isUtc, isTrue);
      final local = stored.toLocal();
      expect((local.hour, local.minute), (9, 30));
    });

    test('a parsed phrase stores the same value as the equivalent picker', () {
      expect(
        parse('Call Ada tomorrow 9am').due!.toStored(),
        DateTime(2026, 11, 19, 9).toUtc(),
      );
      expect(
        parse('Call Ada tomorrow').due!.toStored(),
        DateTime.utc(2026, 11, 19),
      );
    });

    test('no timed due is ever stored at midnight', () {
      for (final input in ['x 12:30am', 'x 00:01', 'x 9am', 'x 11:59pm']) {
        final stored = parse(input).due!.toStored().toLocal();
        expect(stored.hour == 0 && stored.minute == 0, isFalse, reason: input);
      }
    });
  });
}
