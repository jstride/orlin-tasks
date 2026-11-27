import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/settings/date_time_preferences.dart';
import 'package:orlin_tasks/app/startup/quick_add_interpreter.dart';
import 'package:orlin_tasks/features/tasks/domain/quick_add_parser.dart';

void main() {
  // Wednesday 18 November 2026, 14:00 device time.
  final now = DateTime(2026, 11, 18, 14);

  QuickAddInterpreter interpreter({
    bool defaultsToToday = false,
    AppDateTimePreferences preferences = const AppDateTimePreferences(
      timeFormat: AppTimeFormatPreference.twentyFourHour,
    ),
    QuickAddTimes times = const QuickAddTimes(),
  }) {
    return buildQuickAddInterpreter(
      formatter: AppDateTimeFormatter(preferences),
      times: times,
      defaultsToToday: defaultsToToday,
      now: () => now,
    );
  }

  test('a typed date and time becomes the title, due value and label', () {
    final reading = interpreter()('Call Ada tomorrow 9am');
    expect(reading.title, 'Call Ada');
    expect(reading.dueAt, DateTime(2026, 11, 19, 9).toUtc());
    expect(reading.dueLabel, 'Tomorrow, 09:00');
    expect(reading.dueIsDateOnly, isFalse);
    expect(reading.submission, (
      title: 'Call Ada',
      dueAt: DateTime(2026, 11, 19, 9).toUtc(),
      dueIsDateOnly: false,
    ));
  });

  test(
    'a date with no time is stored date-only and labelled without a time',
    () {
      final reading = interpreter()('Pay rent tomorrow');
      expect(reading.dueAt, DateTime.utc(2026, 11, 19));
      expect(reading.dueIsDateOnly, isTrue);
      expect(reading.dueLabel, 'Tomorrow');
    },
  );

  test(
    'a timed due keeps its time even when it is 00:00 UTC (8am in Perth)',
    () {
      // 08:00 at UTC+8 is exactly midnight UTC. The flag, not the clock value,
      // says it is timed, so the label keeps its time. In other zones the same
      // text simply isn't midnight UTC, which this holds for too.
      final reading = interpreter()('Call Ada tomorrow 8am');
      expect(reading.dueIsDateOnly, isFalse);
      expect(reading.dueAt, DateTime(2026, 11, 19, 8).toUtc());
      expect(reading.dueLabel, 'Tomorrow, 08:00');
    },
  );

  test('text with no date reads as a plain title with no label', () {
    final reading = interpreter()('  Buy milk  ');
    expect(reading.title, 'Buy milk');
    expect(reading.dueAt, isNull);
    expect(reading.dueLabel, isNull);
  });

  test('readDue: false keeps the date words in the title', () {
    final reading = interpreter()('Plan for tomorrow', readDue: false);
    expect(reading.title, 'Plan for tomorrow');
    expect(reading.dueAt, isNull);
    expect(reading.dueLabel, isNull);
  });

  test('tonight uses the evening quick-set time', () {
    final reading = interpreter(
      times: const QuickAddTimes(evening: QuickAddTime(19, 30)),
    )('Call Ada tonight');
    expect(reading.dueAt, DateTime(2026, 11, 18, 19, 30).toUtc());
  });

  group('Today view default', () {
    test('no typed date is due today, date-only, with no chip', () {
      final reading = interpreter(defaultsToToday: true)('Buy milk');
      expect(reading.dueAt, DateTime.utc(2026, 11, 18));
      expect(reading.dueIsDateOnly, isTrue);
      expect(reading.dueLabel, isNull);
    });

    test('dismissing the reading keeps the Today default', () {
      final reading = interpreter(defaultsToToday: true)(
        'Plan for tomorrow',
        readDue: false,
      );
      expect(reading.title, 'Plan for tomorrow');
      expect(reading.dueAt, DateTime.utc(2026, 11, 18));
    });

    test('a typed date overrides the default', () {
      final reading = interpreter(defaultsToToday: true)('Buy milk friday');
      expect(reading.dueAt, DateTime.utc(2026, 11, 20));
    });

    test('a typed time is today at that time', () {
      final reading = interpreter(defaultsToToday: true)('Buy milk 3pm');
      expect(reading.dueAt, DateTime(2026, 11, 18, 15).toUtc());
    });
  });

  test('a UTC display zone reads "now" in UTC', () {
    final reading = interpreter(
      preferences: const AppDateTimePreferences(
        timeZone: AppTimeZonePreference.utc,
        timeFormat: AppTimeFormatPreference.twentyFourHour,
      ),
      defaultsToToday: true,
    )('Buy milk');
    final utcNow = now.toUtc();
    expect(reading.dueAt, DateTime.utc(utcNow.year, utcNow.month, utcNow.day));
  });
}
