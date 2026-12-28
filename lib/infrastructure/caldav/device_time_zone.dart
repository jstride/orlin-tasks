/// Resolves the device's IANA zone using its identifier, name and UTC offsets.
///
/// Dart's clock name can be ambiguous or localized. Check candidates against
/// several years of samples, including seasonal changes. This cannot predict
/// later changes to local time laws.
library;

import 'package:orlin_tasks/infrastructure/caldav/windows_time_zones.dart';
import 'package:orlin_tasks/infrastructure/time_zone_database.dart';
import 'package:orlin_tasks/infrastructure/windows_device_time_zone.dart';
import 'package:timezone/timezone.dart' as tz;

/// The device's zone id, or null if it is UTC or cannot be matched.
///
/// Check the current name and offsets cheaply during normal use. On resume
/// resample even if two regions happen to share today's clock and name.
String? detectDeviceTimeZoneId({bool refresh = false}) {
  final now = DateTime.now();
  return _deviceZone.resolve(
    now: now,
    name: now.timeZoneName,
    windowsKey: readWindowsTimeZoneKey(),
    offsetAt: (instant) => instant.toLocal().timeZoneOffset,
    refresh: refresh,
  );
}

final _deviceZone = DeviceTimeZoneDetector();

/// The cache needs to distinguish UTC from a local clock with no known rules.
/// An empty marker means the previous offset cannot safely be reconstructed.
String cacheTimeZoneId(String? id, Duration offset) =>
    id ?? (offset == Duration.zero ? 'UTC' : '');

class DeviceTimeZoneDetector {
  (String, String?, int, Duration, Duration, Duration)? _signature;
  String? _id;

  String? resolve({
    required DateTime now,
    required String name,
    String? windowsKey,
    required Duration Function(DateTime) offsetAt,
    bool refresh = false,
  }) {
    final year = now.toUtc().year;
    final signature = (
      name,
      windowsKey,
      year,
      offsetAt(now.toUtc()),
      offsetAt(DateTime.utc(year, 1, 15)),
      offsetAt(DateTime.utc(year, 7, 15)),
    );
    if (refresh || signature != _signature) {
      _id = inferTimeZoneId(
        offsetAt: offsetAt,
        now: now,
        zoneName: name,
        windowsKey: windowsKey,
      );
      _signature = signature;
    }
    return _id;
  }
}

/// The IANA zone whose offsets equal [offsetAt] (given a UTC instant) from a
/// year before [now] to three years after, or null if none does or the offset is
/// always zero.
///
/// Prefer the configured [windowsKey] when its rules fit the device. Then
/// try [zoneName] as an IANA identifier, fixed offset, Windows display name
/// or regional abbreviation.
String? inferTimeZoneId({
  required Duration Function(DateTime utcInstant) offsetAt,
  required DateTime now,
  String? zoneName,
  String? windowsKey,
}) {
  ensureTimeZonesInitialized();
  final firstYear = now.toUtc().year - 1;
  final endYear = firstYear + 5;
  final samples = [
    now.toUtc(),
    for (var year = firstYear; year < endYear; year++)
      for (var month = 1; month <= 12; month++)
        for (final day in const [1, 12, 24]) DateTime.utc(year, month, day, 12),
  ];
  final deviceOffsets = [for (final instant in samples) offsetAt(instant)];
  if (deviceOffsets.every((offset) => offset == Duration.zero)) {
    return null;
  }

  // Havana and New York change on the same dates but at different hours.
  // Reuse the device readings for zones that share transition instants.
  final start = DateTime.utc(firstYear).millisecondsSinceEpoch;
  final end = DateTime.utc(endYear).millisecondsSinceEpoch;
  final transitionOffsets = <int, Duration>{};
  Duration deviceOffset(int ms) => transitionOffsets[ms] ??= offsetAt(
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
  );

  bool matchesDevice(tz.Location location) {
    for (var i = 0; i < samples.length; i++) {
      final zone = location.timeZone(samples[i].millisecondsSinceEpoch);
      if (zone.offset != deviceOffsets[i]) return false;
    }
    for (final at in location.transitionAt.reversed) {
      if (at < start) break;
      if (at >= end) continue;
      final before = at - Duration.millisecondsPerSecond;
      if (location.timeZone(before).offset != deviceOffset(before) ||
          location.timeZone(at).offset != deviceOffset(at)) {
        return false;
      }
    }
    return true;
  }

  final zones = tz.timeZoneDatabase.locations;
  // Sydney and Hobart can share both AEDT and every sampled offset. Only
  // the configured key distinguishes them, including after a live switch.
  final configured = zones[ianaZoneForWindowsName(windowsKey)];
  if (configured != null && matchesDevice(configured)) return configured.name;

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

  // A Windows name can also map to a fixed zone outside the regional
  // candidates below, such as Dateline Standard Time (Etc/GMT+12).
  final windowsZone = zones[ianaZoneForWindowsName(zoneName)];
  if (windowsZone != null && matchesDevice(windowsZone)) {
    return windowsZone.name;
  }

  final matches = [
    for (final location in zones.values)
      if (_isRegionZone(location.name) && matchesDevice(location)) location,
  ];
  if (matches.isEmpty) {
    return null;
  }

  int rank(tz.Location location) {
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
