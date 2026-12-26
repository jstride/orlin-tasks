import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

void main() {
  final calendar = File('test/fixtures/phase6b-time-zones.ics')
      .readAsStringSync();

  for (final (zone, due, reminder) in [
    (
      'Australia/Perth',
      DateTime.utc(2027, 1, 20, 1),
      DateTime.utc(2027, 1, 20, 0, 45),
    ),
    (
      'Australia/Sydney',
      DateTime.utc(2027, 1, 19, 22),
      DateTime.utc(2027, 1, 19, 21, 45),
    ),
  ]) {
    test('H03–H05 only the floating deadline and alarm follow $zone', () {
      void check(
        int index,
        String title,
        ICalDateKind kind,
        DateTime deadline, {
        DateTime? alarm,
      }) {
        final source = SourceCalendarParts.parse(calendar, todoIndex: index);
        expect(source.properties, contains('SUMMARY:$title'));
        final field = source.properties.singleWhere(
          (line) => line.startsWith('DUE'),
        );
        expect(parseDateLine(field)?.kind, kind, reason: title);
        expect(
          calDavDueFromSource(source, floatingZoneId: zone),
          deadline,
          reason: title,
        );
        expect(
          calDavReminderFromSource(source, localTimeZoneId: zone),
          alarm,
          reason: title,
        );
      }

      check(0, 'H03 Floating', ICalDateKind.floating, due, alarm: reminder);
      check(1, 'H04 UTC', ICalDateKind.utc, DateTime.utc(2027, 1, 20, 1));
      check(2, 'H05 All-day', ICalDateKind.date, DateTime.utc(2027, 1, 20));
    });
  }
}
