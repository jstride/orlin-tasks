import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:timezone/timezone.dart' as tz;

// Give the transmitted definition an unknown ID to catch any fallback to
// the local database when the component is read back on a second device.
tz.Location _readBack(tz.Location zone, {int fromYear = 2026}) {
  const custom = 'Test/Seasonal';
  final source = SourceCalendarParts.parse(
    [
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      ...buildVTimezoneLines(zone, tzid: custom, fromYear: fromYear),
      'END:VCALENDAR',
    ].join('\r\n'),
  );
  return source.resolveZone(custom)!;
}

void main() {
  for (final (name, january, july, first, second) in [
    ('Australia/Sydney', 660, 600, '4;BYDAY=1SU', '10;BYDAY=1SU'),
    ('Australia/Lord_Howe', 660, 630, '4;BYDAY=1SU', '10;BYDAY=1SU'),
    ('Europe/London', 0, 60, '3;BYDAY=-1SU', '10;BYDAY=-1SU'),
    ('America/New_York', -300, -240, '3;BYDAY=2SU', '11;BYDAY=1SU'),
    ('Pacific/Chatham', 825, 765, '4;BYDAY=1SU', '9;BYDAY=-1SU'),
  ]) {
    test('$name retains seasonal rules beyond the transition table', () {
      final zone = resolveCalendarZone(name)!;
      final other = _readBack(zone);
      for (final year in [2037, 2038, 2040, 2100, 2400]) {
        for (final (month, minutes) in [(1, january), (7, july)]) {
          final clock = DateTime.utc(year, month, 20, 9);
          final utc = clock.subtract(Duration(minutes: minutes));
          expect(calendarInstant(zone, clock), utc);
          expect(wallClockIn(zone, utc), clock);
          expect(calendarInstant(other, clock), utc);
        }
      }
      for (final fromYear in [2026, 2050]) {
        final lines = buildVTimezoneLines(zone, fromYear: fromYear);
        expect(lines, contains('RRULE:FREQ=YEARLY;BYMONTH=$first'));
        expect(lines, contains('RRULE:FREQ=YEARLY;BYMONTH=$second'));
      }
    });
  }

  test(
    'a repeat starting beyond the table keeps both transition boundaries',
    () {
      final local = resolveCalendarZone('America/New_York')!;
      final result = _readBack(local, fromYear: 2040);
      for (final zone in [local, result]) {
        expect(calendarInstant(zone, DateTime.utc(2040, 3, 11, 2, 30)), isNull);
        expect(
          calendarInstant(zone, DateTime.utc(2040, 3, 11, 3)),
          DateTime.utc(2040, 3, 11, 7),
        );
        expect(
          calendarInstant(zone, DateTime.utc(2040, 11, 4, 1, 30)),
          DateTime.utc(2040, 11, 4, 5, 30),
        );
        expect(
          calendarInstant(zone, DateTime.utc(2040, 11, 4, 2)),
          DateTime.utc(2040, 11, 4, 7),
        );
      }
    },
  );

  test('a shared weekday window can span two months', () {
    // The last Thursday in October 2041 is the 31st. The change occurs
    // at its end (Friday, 1 November) in the previous UTC+3 offset.
    final local = resolveCalendarZone('Africa/Cairo')!;
    for (final zone in [local, _readBack(local)]) {
      expect(
        wallClockIn(zone, DateTime.utc(2041, 10, 31, 20, 59)),
        DateTime.utc(2041, 10, 31, 23, 59),
      );
      expect(
        wallClockIn(zone, DateTime.utc(2041, 10, 31, 21)),
        DateTime.utc(2041, 10, 31, 23),
      );
    }
  });

  test('seasonal changes preserve explicit intervening observances', () {
    final local = resolveCalendarZone('Asia/Gaza')!;
    for (final zone in [local, _readBack(local)]) {
      for (final (year, hour) in [(2086, 2), (2087, 3), (2100, 3)]) {
        expect(
          wallClockIn(zone, DateTime.utc(year, 5, 1)),
          DateTime.utc(year, 5, 1, hour),
        );
      }
    }
  });

  test('a former daylight-saving zone stays fixed after its last season', () {
    for (final name in ['Australia/Perth', 'America/Sao_Paulo']) {
      final zone = resolveCalendarZone(name)!;
      final lines = buildVTimezoneLines(zone, fromYear: 2026);
      expect(lines, isNot(contains(startsWith('RRULE:'))));
      expect(lines.where((line) => line.startsWith('DTSTART:')), hasLength(1));
    }
  });

  test('one changed seasonal date prevents an unverified annual rule', () {
    final london = resolveCalendarZone('Europe/London', legacy: true)!;
    final times = [...london.transitionAt];
    times[times.length - 2] += Duration.millisecondsPerDay;
    final irregular = tz.Location(
      'Test/Irregular',
      times,
      london.transitionZone,
      london.zones,
    );
    final lines = buildVTimezoneLines(irregular, fromYear: 2026);
    expect(lines, isNot(contains(startsWith('RRULE:'))));
    expect(lines, contains('BEGIN:DAYLIGHT'));
  });
}
