import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/caldav/windows_time_zones.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(tz_data.initializeTimeZones);

  final now = DateTime.utc(2026, 11, 24, 3);

  /// What `DateTime.toLocal().timeZoneOffset` would answer on a device set to
  /// [zoneId].
  Duration Function(DateTime) deviceIn(String zoneId) {
    final location = tz.getLocation(zoneId);
    return (instant) =>
        location.timeZone(instant.millisecondsSinceEpoch).offset;
  }

  String? infer(String deviceZone, {String? zoneName}) => inferTimeZoneId(
    offsetAt: deviceIn(deviceZone),
    now: now,
    zoneName: zoneName,
  );

  group('inferTimeZoneId', () {
    test('picks Perth, not Hong Kong, for a Windows device in Perth', () {
      // Perth, Hong Kong, Singapore and Shanghai are all UTC+8 with no daylight
      // saving, so only the device's name tells them apart.
      expect(
        infer('Australia/Perth', zoneName: 'W. Australia Standard Time'),
        'Australia/Perth',
      );
    });

    test('honours a matching IANA name even for equivalent regions', () {
      expect(
        infer('Australia/Perth', zoneName: 'Australia/Perth'),
        'Australia/Perth',
      );
      expect(
        infer('Australia/Perth', zoneName: 'Europe/Paris'),
        isNot('Europe/Paris'),
      );
    });

    test('generic whole-hour labels do not guess a city', () {
      for (final name in ['GMT+8', 'GMT+0800', 'UTC+08:00']) {
        expect(infer('Australia/Perth', zoneName: name), 'Etc/GMT-8');
      }
      expect(infer('America/Phoenix', zoneName: 'GMT-07:00'), 'Etc/GMT+7');
      expect(infer('Australia/Perth', zoneName: 'GMT+9'), isNot('Etc/GMT-9'));
    });

    test('a numeric summer offset never freezes a seasonal clock', () {
      final name = infer('Australia/Sydney', zoneName: 'GMT+11');
      expect(name, isNotNull);
      final offset = deviceIn(name!);
      expect(offset(DateTime.utc(2027, 1, 1)), const Duration(hours: 11));
      expect(offset(DateTime.utc(2027, 7, 1)), const Duration(hours: 10));
    });

    test('uses the abbreviation reported on other platforms', () {
      expect(infer('Australia/Perth', zoneName: 'AWST'), 'Australia/Perth');
      expect(infer('Asia/Hong_Kong', zoneName: 'HKT'), 'Asia/Hong_Kong');
    });

    test('follows daylight saving: New York and London', () {
      expect(
        infer('America/New_York', zoneName: 'Eastern Standard Time'),
        'America/New_York',
      );
      // A Windows device reports the daylight name while it is in force.
      expect(
        infer('America/New_York', zoneName: 'Eastern Daylight Time'),
        'America/New_York',
      );
      expect(infer('Europe/London', zoneName: 'GMT'), 'Europe/London');
    });

    test('separates zones whose daylight saving dates differ', () {
      // Europe and the US both observe it, but change on different dates.
      final result = infer('Europe/Berlin');
      final location = tz.getLocation(result!);
      final device = deviceIn('Europe/Berlin');
      for (final day in [
        DateTime.utc(2026, 3, 20),
        DateTime.utc(2026, 10, 28),
      ]) {
        expect(
          location.timeZone(day.millisecondsSinceEpoch).offset,
          device(day),
        );
      }
      expect(result, startsWith('Europe/'));
    });

    test('the match has the device offset on every sampled date', () {
      for (final zone in [
        'Australia/Adelaide',
        'Asia/Kolkata',
        'Pacific/Auckland',
        'America/St_Johns',
        'Pacific/Chatham',
      ]) {
        final result = infer(zone)!;
        final location = tz.getLocation(result);
        final device = deviceIn(zone);
        for (var month = 1; month <= 12; month++) {
          final day = DateTime.utc(2027, month, 12, 12);
          expect(
            location.timeZone(day.millisecondsSinceEpoch).offset,
            device(day),
            reason: '$zone matched as $result in month $month',
          );
        }
      }
    });

    test('a UTC device has no zone to write', () {
      expect(
        inferTimeZoneId(
          offsetAt: (_) => Duration.zero,
          now: now,
          zoneName: 'UTC',
        ),
        isNull,
      );
    });

    test('a device offset no zone has gives null', () {
      expect(
        inferTimeZoneId(
          offsetAt: (_) => const Duration(hours: 5, minutes: 7),
          now: now,
        ),
        isNull,
      );
    });
  });

  group('ianaZoneForWindowsName', () {
    test('reads both the standard and the daylight name', () {
      expect(
        ianaZoneForWindowsName('AUS Eastern Standard Time'),
        'Australia/Sydney',
      );
      expect(
        ianaZoneForWindowsName('AUS Eastern Daylight Time'),
        'Australia/Sydney',
      );
    });

    test('is null for a name it does not know', () {
      expect(ianaZoneForWindowsName('AEDT'), isNull);
      expect(ianaZoneForWindowsName(null), isNull);
    });

    test('every zone in the table exists in the time-zone database', () {
      for (final entry in windowsToIanaZones.entries) {
        expect(
          () => tz.getLocation(entry.value),
          returnsNormally,
          reason: '${entry.key} -> ${entry.value}',
        );
      }
    });
  });
}
