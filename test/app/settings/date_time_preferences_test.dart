import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/settings/date_time_preferences.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/time_zone_database.dart';
import 'package:timezone/timezone.dart' as tz;

// Exercise a device clock that changes offset regardless of the test host.
class _ZonedFormatter extends AppDateTimeFormatter {
  const _ZonedFormatter(this.zone) : super(const AppDateTimePreferences());

  final tz.Location zone;

  @override
  DateTime displayDateTime(DateTime dateTime) =>
      tz.TZDateTime.from(dateTime, zone);

  @override
  DateTime displayDate(DateTime dateTime) {
    final value = displayDateTime(dateTime);
    return tz.TZDateTime(zone, value.year, value.month, value.day);
  }
}

void main() {
  test('persists date and time preferences', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = DateTimePreferencesRepository(database: database);

    expect(
      await repository.loadPreferences(),
      isA<AppDateTimePreferences>()
          .having(
            (value) => value.timeZone,
            'timeZone',
            AppTimeZonePreference.system,
          )
          .having(
            (value) => value.dateFormat,
            'dateFormat',
            AppDateFormatPreference.system,
          )
          .having(
            (value) => value.timeFormat,
            'timeFormat',
            AppTimeFormatPreference.system,
          ),
    );

    await repository.savePreferences(
      const AppDateTimePreferences(
        timeZone: AppTimeZonePreference.utc,
        dateFormat: AppDateFormatPreference.dayMonthYear,
        timeFormat: AppTimeFormatPreference.twentyFourHour,
      ),
    );

    final preferences = await repository.loadPreferences();
    expect(preferences.timeZone, AppTimeZonePreference.utc);
    expect(preferences.dateFormat, AppDateFormatPreference.dayMonthYear);
    expect(preferences.timeFormat, AppTimeFormatPreference.twentyFourHour);
  });

  test('formats date time with selected preferences', () {
    const formatter = AppDateTimeFormatter(
      AppDateTimePreferences(
        timeZone: AppTimeZonePreference.utc,
        dateFormat: AppDateFormatPreference.monthDayYear,
        timeFormat: AppTimeFormatPreference.twentyFourHour,
      ),
    );

    expect(
      formatter.formatDateTime(DateTime.utc(2026, 6, 24, 14, 5)),
      'Wednesday, June 24, 14:05',
    );
    expect(formatter.timeZoneLabel(), 'UTC');
  });

  test('formats numeric dates with selected preferences', () {
    final value = DateTime.utc(2026, 6, 24, 14, 5);

    expect(
      const AppDateTimeFormatter(
        AppDateTimePreferences(
          timeZone: AppTimeZonePreference.utc,
          dateFormat: AppDateFormatPreference.dayMonthYear,
          timeFormat: AppTimeFormatPreference.twentyFourHour,
        ),
      ).formatNumericDateTime(value),
      '24/06/2026 14:05',
    );
    expect(
      const AppDateTimeFormatter(
        AppDateTimePreferences(
          timeZone: AppTimeZonePreference.utc,
          dateFormat: AppDateFormatPreference.monthDayYear,
        ),
      ).formatNumericDate(value),
      '06/24/2026',
    );
    expect(
      const AppDateTimeFormatter(
        AppDateTimePreferences(
          timeZone: AppTimeZonePreference.utc,
          dateFormat: AppDateFormatPreference.iso,
        ),
      ).formatNumericDate(value),
      '2026-06-24',
    );
  });

  test('uses system date formatter for system date preference', () {
    final formatter = AppDateTimeFormatter(
      const AppDateTimePreferences(
        timeZone: AppTimeZonePreference.utc,
        dateFormat: AppDateFormatPreference.system,
      ),
      systemDateFormatter: (dateTime) => 'system ${dateTime.day}',
    );

    expect(formatter.formatNumericDate(DateTime.utc(2026, 6, 24)), 'system 24');
  });

  for (final zone in AppTimeZonePreference.values) {
    test('repeat dates use nearby calendar days in ${zone.name} time', () {
      final formatter = AppDateTimeFormatter(
        AppDateTimePreferences(
          timeZone: zone,
          dateFormat: AppDateFormatPreference.iso,
        ),
      );
      final now = zone == AppTimeZonePreference.utc
          ? DateTime.utc(2026, 12, 31, 23, 55)
          : DateTime(2026, 12, 31, 23, 55);
      String label(int offset) => formatter.formatRepeatDate(
        DateTime.utc(2026, 12, 31 + offset),
        relativeTo: now,
      );

      expect(label(-2), '2026-12-29');
      expect(label(-1), 'Yesterday');
      expect(label(0), 'Today');
      expect(label(1), 'Tomorrow');
      expect(label(2), '2027-01-02');
    });
  }

  test('repeat dates outside nearby days use the system date format', () {
    final formatter = AppDateTimeFormatter(
      const AppDateTimePreferences(timeZone: AppTimeZonePreference.utc),
      systemDateFormatter: (value) => 'system ${value.day}',
    );
    expect(
      formatter.formatRepeatDate(
        DateTime.utc(2026, 12, 20),
        relativeTo: DateTime.utc(2026, 12, 17),
      ),
      'system 20',
    );
  });

  test('uses system 24 hour format when requested', () {
    const formatter = AppDateTimeFormatter(
      AppDateTimePreferences(
        timeZone: AppTimeZonePreference.utc,
        timeFormat: AppTimeFormatPreference.system,
      ),
      systemUses24HourFormat: true,
    );

    expect(formatter.formatTime(DateTime.utc(2026, 6, 24, 18, 45)), '18:45');
  });

  test('formats human dates relative to the current display day', () {
    const formatter = AppDateTimeFormatter(
      AppDateTimePreferences(timeZone: AppTimeZonePreference.utc),
    );
    final today = DateTime.utc(2026, 6, 24, 10);

    expect(
      formatter.formatHumanDate(DateTime.utc(2026, 6, 24), relativeTo: today),
      'Today',
    );
    expect(
      formatter.formatHumanDate(DateTime.utc(2026, 6, 25), relativeTo: today),
      'Tomorrow',
    );
    expect(
      formatter.formatHumanDate(DateTime.utc(2026, 6, 27), relativeTo: today),
      'Saturday',
    );
    expect(
      formatter.formatHumanDate(DateTime.utc(2026, 7, 7), relativeTo: today),
      '7 Jul',
    );
    expect(
      formatter.formatHumanDate(
        DateTime.utc(2026, 7, 7),
        relativeTo: DateTime.utc(2027, 1, 1),
      ),
      '7 Jul 2026',
    );
  });

  test('relative dates count calendar days across the Sydney clock change', () {
    ensureTimeZonesInitialized();
    final zone = tz.getLocation('Australia/Sydney');
    final formatter = _ZonedFormatter(zone);
    final today = tz.TZDateTime(zone, 2026, 10, 4);
    final tomorrow = tz.TZDateTime(zone, 2026, 10, 5);
    final nextWeek = tz.TZDateTime(zone, 2026, 10, 11);

    expect(tomorrow.difference(today).inHours, 23);
    expect(formatter.formatHumanDate(tomorrow, relativeTo: today), 'Tomorrow');
    expect(formatter.relativeDayName(today, relativeTo: tomorrow), 'Yesterday');
    expect(formatter.displayDayDifference(nextWeek, relativeTo: today), 7);
    expect(formatter.displayDayDifference(today, relativeTo: nextWeek), -7);
    expect(formatter.formatHumanDate(nextWeek, relativeTo: today), '11 Oct');
  });

  test('formats human date times with the selected clock rule', () {
    const formatter = AppDateTimeFormatter(
      AppDateTimePreferences(
        timeZone: AppTimeZonePreference.utc,
        timeFormat: AppTimeFormatPreference.twelveHour,
      ),
    );

    expect(
      formatter.formatHumanDateTime(
        DateTime.utc(2026, 6, 25, 18, 45),
        relativeTo: DateTime.utc(2026, 6, 24),
      ),
      'Tomorrow, 6:45 PM',
    );
  });

  test('compares display days using the configured timezone', () {
    const formatter = AppDateTimeFormatter(
      AppDateTimePreferences(timeZone: AppTimeZonePreference.utc),
    );

    final previousUtcDay = DateTime.utc(2026, 6, 26, 23, 30);
    final sameUtcDay = DateTime.utc(2026, 6, 26, 8);
    final nextUtcDay = DateTime.utc(2026, 6, 27, 0, 30);

    expect(formatter.isSameDisplayDay(previousUtcDay, sameUtcDay), isTrue);
    expect(formatter.isAfterDisplayDay(nextUtcDay, sameUtcDay), isTrue);
    expect(formatter.isBeforeDisplayDay(sameUtcDay, nextUtcDay), isTrue);
  });

  group('dueInstant', () {
    // A date-only due is a zone-less day, held as UTC midnight. Whatever zone
    // the device or the preference is in, it must read back as the same day.
    final day = DateTime.utc(2026, 7, 3);

    for (final zone in AppTimeZonePreference.values) {
      test('a date-only due keeps its own day with the ${zone.name} zone', () {
        final formatter = AppDateTimeFormatter(
          AppDateTimePreferences(
            timeZone: zone,
            dateFormat: AppDateFormatPreference.iso,
          ),
        );

        final shown = formatter.dueInstant(day, dateOnly: true);

        expect(formatter.formatNumericDate(shown), '2026-07-03');
        expect(formatter.displayDate(shown), DateTime(2026, 7, 3));
      });

      test('a timed due is left as the instant with the ${zone.name} zone', () {
        final formatter = AppDateTimeFormatter(
          AppDateTimePreferences(timeZone: zone),
        );
        final instant = DateTime.utc(2026, 7, 3, 0, 30);

        expect(formatter.dueInstant(instant, dateOnly: false), instant);
      });
    }

    test('a date-only due reads as today on its own day', () {
      const formatter = AppDateTimeFormatter(
        AppDateTimePreferences(timeZone: AppTimeZonePreference.utc),
      );
      final shown = formatter.dueInstant(day, dateOnly: true);

      expect(shown.isUtc, isTrue);
      expect(shown, day);
      expect(formatter.formatHumanDate(shown, relativeTo: day), 'Today');
    });
  });
}
