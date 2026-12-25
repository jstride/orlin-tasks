/// Estimates an IANA zone from the device's name and UTC offsets.
///
/// Dart only exposes the device's offset and a name (`AEDT`, or on Windows the
/// Windows zone name). A name alone may be ambiguous, so check it against
/// several years of samples, including seasonal changes. This cannot predict
/// later changes to local time laws.
library;

import 'package:orlin_tasks/infrastructure/caldav/windows_time_zones.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// The device's zone id, or null if it is UTC or cannot be matched.
///
/// Worked out once per run: a device zone change needs a restart to be seen.
String? detectDeviceTimeZoneId() {
  if (!_detected) {
    _detected = true;
    _detectedId = inferTimeZoneId(
      offsetAt: (instant) => instant.toLocal().timeZoneOffset,
      zoneName: DateTime.now().timeZoneName,
      now: DateTime.now(),
    );
  }
  return _detectedId;
}

var _detected = false;
String? _detectedId;

/// The IANA zone whose offsets equal [offsetAt] (given a UTC instant) from a
/// year before [now] to three years after, or null if none does or the offset is
/// always zero.
///
/// Several zones can match (`America/New_York` and `America/Detroit`). [zoneName]
/// is the device's name. Try an exact identifier, a fixed offset if the
/// device supplies only that, then Windows names and regional abbreviations.
String? inferTimeZoneId({
  required Duration Function(DateTime utcInstant) offsetAt,
  required DateTime now,
  String? zoneName,
}) {
  tz_data.initializeTimeZones();
  final samples = _sampleInstants(now);
  final deviceOffsets = [for (final instant in samples) offsetAt(instant)];
  if (deviceOffsets.every((offset) => offset == Duration.zero)) {
    return null;
  }

  bool matchesDevice(tz.Location location) {
    for (var i = 0; i < samples.length; i++) {
      final zone = location.timeZone(samples[i].millisecondsSinceEpoch);
      if (zone.offset != deviceOffsets[i]) return false;
    }
    return true;
  }

  final zones = tz.timeZoneDatabase.locations;
  final exact = zones[zoneName];
  if (exact != null && exact.name.contains('/') && matchesDevice(exact)) {
    return exact.name;
  }
  // A generic GMT+8 name does not identify a city. Use a fixed IANA
  // zone only if its offset agrees with the device at every sample.
  final numeric = _numericZone.firstMatch(zoneName ?? '');
  if (numeric != null) {
    final hours = int.parse(numeric[1]!);
    final fixed = zones['Etc/GMT${hours > 0 ? '-' : '+'}${hours.abs()}'];
    if (fixed != null && matchesDevice(fixed)) return fixed.name;
  }

  final matches = [
    for (final location in zones.values)
      if (_isRegionZone(location.name) && matchesDevice(location)) location,
  ];
  if (matches.isEmpty) {
    return null;
  }

  final windowsZone = ianaZoneForWindowsName(zoneName);
  int rank(tz.Location location) {
    if (location.name == windowsZone) {
      return 0;
    }
    final preferred = _preferredZones.contains(location.name);
    final named =
        location.timeZone(now.millisecondsSinceEpoch).abbreviation == zoneName;
    if (named) {
      return preferred ? 1 : 2;
    }
    return preferred ? 3 : 4;
  }

  matches.sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    return byRank != 0 ? byRank : a.name.compareTo(b.name);
  });
  return matches.first.name;
}

final _numericZone = RegExp(r'^(?:GMT|UTC)([+-]\d{1,2})(?::?00)?$');

/// Three instants a month (1st, 12th, 24th) from a year before [now] to three
/// years after, so the daylight saving dates of different regions tell apart.
List<DateTime> _sampleInstants(DateTime now) {
  final start = now.toUtc().year - 1;
  return [
    for (var year = start; year <= start + 4; year++)
      for (var month = 1; month <= 12; month++)
        for (final day in const [1, 12, 24]) DateTime.utc(year, month, day, 12),
  ];
}

const _regionPrefixes = [
  'Africa/',
  'America/',
  'Antarctica/',
  'Asia/',
  'Atlantic/',
  'Australia/',
  'Europe/',
  'Indian/',
  'Pacific/',
];

bool _isRegionZone(String name) =>
    _regionPrefixes.any((prefix) => name.startsWith(prefix));

/// Well-known zones, chosen over an equivalent lesser-known one (or an old
/// alias such as `Asia/Calcutta`) so the `TZID` other apps see is the familiar
/// name. Only the name is affected, never a time.
const _preferredZones = <String>{
  'Africa/Cairo',
  'Africa/Johannesburg',
  'Africa/Lagos',
  'Africa/Nairobi',
  'America/Chicago',
  'America/Denver',
  'America/Halifax',
  'America/Los_Angeles',
  'America/Mexico_City',
  'America/New_York',
  'America/Phoenix',
  'America/Sao_Paulo',
  'America/Toronto',
  'America/Vancouver',
  'Asia/Bangkok',
  'Asia/Dhaka',
  'Asia/Dubai',
  'Asia/Hong_Kong',
  'Asia/Jakarta',
  'Asia/Karachi',
  'Asia/Kolkata',
  'Asia/Manila',
  'Asia/Seoul',
  'Asia/Shanghai',
  'Asia/Singapore',
  'Asia/Tokyo',
  'Australia/Adelaide',
  'Australia/Brisbane',
  'Australia/Darwin',
  'Australia/Hobart',
  'Australia/Melbourne',
  'Australia/Perth',
  'Australia/Sydney',
  'Europe/Athens',
  'Europe/Berlin',
  'Europe/Istanbul',
  'Europe/London',
  'Europe/Madrid',
  'Europe/Moscow',
  'Europe/Paris',
  'Europe/Rome',
  'Pacific/Auckland',
  'Pacific/Honolulu',
};
