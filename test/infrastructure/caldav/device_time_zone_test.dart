import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:orlin_tasks/infrastructure/caldav/windows_time_zones.dart';
import 'package:orlin_tasks/infrastructure/time_zone_database.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(ensureTimeZonesInitialized);

  final now = DateTime.utc(2026, 11, 24, 3);

  test('calendar lookup covers the full bundled database across seasons', () {
    final zones = tz.timeZoneDatabase.locations;
    // tzdb 2026e. Catch a second initialiser replacing latest_all with the
    // smaller default data, while allowing later releases to add names.
    expect(zones.length, greaterThanOrEqualTo(598));
    for (final entry in zones.entries) {
      final zone = resolveCalendarZone(entry.key);
      expect(zone, isNotNull, reason: entry.key);
      for (final month in [1, 7]) {
        final at = DateTime.utc(2027, month, 20).millisecondsSinceEpoch;
        expect(
          zone!.timeZone(at).offset,
          entry.value.timeZone(at).offset,
          reason: entry.key,
        );
      }
    }
    ensureTimeZonesInitialized();
    expect(tz.timeZoneDatabase.locations, same(zones));
  });

  test('a clock with no matching rules is distinct from UTC in the cache', () {
    expect(cacheTimeZoneId(null, Duration.zero), 'UTC');
    expect(cacheTimeZoneId(null, const Duration(minutes: 17)), isEmpty);
    expect(cacheTimeZoneId('Europe/London', Duration.zero), 'Europe/London');
  });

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

  group('DeviceTimeZoneDetector', () {
    test('Windows distinguishes Sydney and Hobart with the same clock', () {
      for (final (month, label) in [(1, 'AEDT'), (7, 'AEST')]) {
        final detector = DeviceTimeZoneDetector();
        final clock = deviceIn('Australia/Sydney');
        String? detect(String key) => detector.resolve(
          now: DateTime.utc(2027, month, 20),
          name: label,
          windowsKey: key,
          offsetAt: clock,
        );

        // No resume or offset change to invalidate the cached identity.
        expect(detect('AUS Eastern Standard Time'), 'Australia/Sydney');
        expect(detect('Tasmania Standard Time'), 'Australia/Hobart');
        expect(detect('AUS Eastern Standard Time'), 'Australia/Sydney');
      }
    });

    test('the configured key takes precedence over a stale runtime name', () {
      expect(
        DeviceTimeZoneDetector().resolve(
          now: now,
          name: 'Tasmania Daylight Time',
          windowsKey: 'AUS Eastern Standard Time',
          offsetAt: deviceIn('Australia/Sydney'),
        ),
        'Australia/Sydney',
      );
    });

    test('unavailable, unknown and inconsistent keys fall back to Dart', () {
      for (final key in [
        null,
        '',
        'Unknown key',
        'AUS Eastern Standard Time',
      ]) {
        // Brisbane and Sydney share the winter offset but differ in summer.
        expect(
          DeviceTimeZoneDetector().resolve(
            now: DateTime.utc(2027, 7, 20),
            name: 'E. Australia Standard Time',
            windowsKey: key,
            offsetAt: deviceIn('Australia/Brisbane'),
          ),
          'Australia/Brisbane',
          reason: key,
        );
      }
    });

    test('detects travel between regions with identical clocks', () {
      final detector = DeviceTimeZoneDetector();
      for (final id in ['Australia/Perth', 'Asia/Singapore']) {
        expect(
          detector.resolve(now: now, name: id, offsetAt: deviceIn(id)),
          id,
        );
      }
    });

    test('notices a seasonal change even when the current offset matches', () {
      final detector = DeviceTimeZoneDetector();
      Duration summerOffset(String id) {
        final zone = detector.resolve(
          now: DateTime.utc(2026, 7, 20),
          name: 'GMT+10',
          offsetAt: deviceIn(id),
        );
        return deviceIn(zone!)(DateTime.utc(2027, 1, 15));
      }

      expect(summerOffset('Australia/Brisbane'), const Duration(hours: 10));
      expect(summerOffset('Australia/Sydney'), const Duration(hours: 11));
    });

    test('resume resamples regions with different spring transitions', () {
      // Both clocks read EET in November and agree in January and July.
      final detector = DeviceTimeZoneDetector();
      Duration aprilOffset(String id, {bool refresh = false}) {
        final zone = detector.resolve(
          now: now,
          name: 'EET',
          offsetAt: deviceIn(id),
          refresh: refresh,
        );
        return deviceIn(zone!)(DateTime.utc(2026, 4, 12));
      }

      expect(aprilOffset('Europe/Athens'), const Duration(hours: 3));
      expect(
        aprilOffset('Africa/Cairo', refresh: true),
        const Duration(hours: 2),
      );
    });
  });

  group('inferTimeZoneId', () {
    group('Batch 6AK same-day clock changes', () {
      test('an ambiguous name keeps Havana hours across both changes', () {
        // Havana and New York agree at noon throughout the sample window.
        // Between their clock changes even the offset differs.
        final zone = infer('America/Havana', zoneName: 'GMT-05:00');
        expect(zone, 'America/Havana');
        final offset = deviceIn(zone!);
        expect(offset(DateTime.utc(2027, 3, 14, 6)), const Duration(hours: -4));
        expect(
          offset(DateTime.utc(2027, 11, 7, 5, 30)),
          const Duration(hours: -5),
        );
      });

      test('a Windows key must match the hour the device changes', () {
        for (final (id, staleKey) in [
          ('America/New_York', 'Cuba Standard Time'),
          ('America/Havana', 'Eastern Standard Time'),
        ]) {
          expect(
            inferTimeZoneId(
              now: now,
              windowsKey: staleKey,
              zoneName: id,
              offsetAt: deviceIn(id),
            ),
            id,
          );
        }
      });

      test('a clock changing between the known rules stays unmatched', () {
        final newYork = deviceIn('America/New_York');
        final start = DateTime.utc(2027, 3, 14, 6);
        final end = DateTime.utc(2027, 3, 14, 7);
        expect(
          inferTimeZoneId(
            now: now,
            zoneName: 'America/New_York',
            offsetAt: (time) => !time.isBefore(start) && time.isBefore(end)
                ? const Duration(hours: -4)
                : newYork(time),
          ),
          isNull,
        );
      });
    });

    test('recognises matching historical IANA names from the full data', () {
      expect(
        infer('Australia/Perth', zoneName: 'Australia/West'),
        'Australia/West',
      );
      expect(infer('Asia/Kolkata', zoneName: 'Asia/Calcutta'), 'Asia/Calcutta');
    });

    test('preserves fractional offsets across southern daylight saving', () {
      for (final (id, name, summer, winter) in [
        ('Australia/Lord_Howe', 'Lord Howe Daylight Time', 660, 630),
        ('Pacific/Chatham', 'Chatham Islands Daylight Time', 825, 765),
        ('Asia/Kathmandu', 'Nepal Standard Time', 345, 345),
      ]) {
        final result = infer(id, zoneName: name);
        expect(result, id);
        final offset = deviceIn(result!);
        expect(offset(DateTime.utc(2027, 1, 15)).inMinutes, summer, reason: id);
        expect(offset(DateTime.utc(2027, 7, 15)).inMinutes, winter, reason: id);
      }
    });

    test('recognises a Windows device at UTC minus twelve', () {
      expect(
        infer('Etc/GMT+12', zoneName: 'Dateline Standard Time'),
        'Etc/GMT+12',
      );
      expect(
        infer('Australia/Perth', zoneName: 'Dateline Standard Time'),
        isNot('Etc/GMT+12'),
      );
    });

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
