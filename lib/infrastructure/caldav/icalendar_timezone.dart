/// iCalendar (RFC 5545) date-time and time-zone formatting helpers.
///
/// A `TZID` parameter is only valid when the same calendar object carries a
/// matching `VTIMEZONE` component (RFC 5545 §3.2.19). For named zones a
/// repeat can keep the same clock time across daylight saving. UTC times
/// and floating times need no zone component.
library;

import 'package:orlin_tasks/infrastructure/caldav/windows_time_zones.dart';
import 'package:orlin_tasks/infrastructure/time_zone_database.dart';
import 'package:timezone/timezone.dart' as tz;

part 'icalendar_future_zone.dart';
part 'legacy_time_zones.dart';

/// Whether a bare TZID that cache version 7 could not read now resolves.
/// An embedded definition must be evaluated by its calendar instead.
bool isNewCalendarZoneId(String id) =>
    resolveCalendarZone(id, legacy: true) == null &&
    resolveCalendarZone(id) != null;

/// Resolve the same calendar identifiers when reading, editing and writing.
/// An unknown TZID must never silently become the device's local time.
tz.Location? resolveCalendarZone(String id, {bool legacy = false}) {
  ensureTimeZonesInitialized();
  // Cache repair must reproduce the old lookup before comparing local edits.
  final name = switch (id.trim()) {
    'AWST' || 'W. Australia Standard Time' => 'Australia/Perth',
    final value when legacy => _legacyZoneNames.contains(value) ? value : null,
    final value => ianaZoneForWindowsName(value) ?? value,
  };
  final zone = tz.timeZoneDatabase.locations[name];
  return zone == null || legacy ? zone : _withFutureRules(zone);
}

/// Read a calendar date or timestamp without letting the device zone shift it
/// or accepting out-of-range fields that DateTime would carry to another day.
DateTime? parseCalendarFields(String value) {
  if (!RegExp(r'^\d{8}(?:T\d{6}Z?)?$').hasMatch(value)) return null;
  final wall = value.length == 8 ? '${value}T000000' : value.substring(0, 15);
  final time = DateTime.tryParse('${wall}Z');
  return time != null && formatFloatingDateTime(time) == wall ? time : null;
}

/// Interpret the fields of a UTC calendar clock in [zone]. RFC 5545 §3.3.5
/// selects the earlier occurrence during a fold. Decline to guess in a gap.
DateTime? calendarInstant(tz.Location zone, DateTime wall) {
  final offsets = {
    Duration.zero,
    for (final period in zone.zones) period.offset,
  };
  DateTime? instant;
  for (final offset in offsets) {
    final candidate = wall.subtract(offset);
    if (zone.timeZone(candidate.millisecondsSinceEpoch).offset != offset) {
      continue;
    }
    if (instant == null || candidate.isBefore(instant)) instant = candidate;
  }
  return instant;
}

/// Interpret a supplied DATE-TIME consistently on read and comparison.
/// RFC 5545 §3.3.5 uses the pre-transition offset in a missing hour.
/// New clock values and recurrence expansion still use [calendarInstant].
DateTime importedCalendarInstant(tz.Location location, DateTime wall) {
  return calendarInstant(location, wall) ??
      tz.TZDateTime(
        location,
        wall.year,
        wall.month,
        wall.day,
        wall.hour,
        wall.minute,
        wall.second,
      ).native;
}

/// `YYYYMMDDTHHMMSS` with no zone: a wall-clock reading, used with `TZID` and
/// inside a `VTIMEZONE`.
String formatFloatingDateTime(DateTime value) {
  return '${value.year.toString().padLeft(4, '0')}'
      '${value.month.toString().padLeft(2, '0')}'
      '${value.day.toString().padLeft(2, '0')}T'
      '${value.hour.toString().padLeft(2, '0')}'
      '${value.minute.toString().padLeft(2, '0')}'
      '${value.second.toString().padLeft(2, '0')}';
}

/// Carry wall-clock fields in UTC so the device's DST cannot alter them.
DateTime wallClockIn(tz.Location location, DateTime instant) {
  final local = tz.TZDateTime.from(instant.toUtc(), location);
  return DateTime.utc(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
  );
}

/// Emit observed transitions and, where available, continuing seasonal rules.
/// Supplying a finite [toYear] inside the table retains the explicit format.
List<String> buildVTimezoneLines(
  tz.Location location, {
  String? tzid,
  required int fromYear,
  int? toYear,
}) {
  location = _withFutureRules(location);
  final continuation =
      location is _SeasonalLocation &&
          (toYear == null || toYear >= location.firstYear)
      ? location
      : null;
  final fromMs = DateTime.utc(fromYear).millisecondsSinceEpoch;
  final toMs = DateTime.utc(continuation?.firstYear ?? (toYear ?? 9999) + 1)
      .millisecondsSinceEpoch;

  var previous = location.timeZone(fromMs);
  final lines = <String>[
    'BEGIN:VTIMEZONE',
    'TZID:${tzid ?? location.name}',
    ..._observance(
      zone: previous,
      offsetFrom: previous.offset,
      localStart: DateTime.utc(fromYear < 1970 ? fromYear : 1970),
    ),
  ];

  for (var i = 0; i < location.transitionAt.length; i++) {
    final at = location.transitionAt[i];
    if (at <= fromMs || at > toMs) {
      continue;
    }
    final zone = location.zones[location.transitionZone[i]];
    // Some tables end with a 32-bit boundary marker without a clock change.
    if (toYear == null && zone == previous) continue;
    // DTSTART is the local time the change happens at, read in the offset that
    // applies *before* it (TZOFFSETFROM).
    final localStart = DateTime.fromMillisecondsSinceEpoch(
      at + previous.offset.inMilliseconds,
      isUtc: true,
    );
    lines.addAll(
      _observance(
        zone: zone,
        offsetFrom: previous.offset,
        localStart: localStart,
      ),
    );
    previous = zone;
  }

  if (continuation != null) {
    final first = fromYear > continuation.firstYear
        ? fromYear
        : continuation.firstYear;
    for (final change in [continuation.early, continuation.late]) {
      lines.addAll(
        _observance(
          zone: change.zone,
          offsetFrom: change.from,
          localStart: change.wall(first),
          rule: change.rule,
        ),
      );
    }
  }
  lines.add('END:VTIMEZONE');
  return lines;
}

List<String> _observance({
  required tz.TimeZone zone,
  required Duration offsetFrom,
  required DateTime localStart,
  String? rule,
}) {
  final kind = zone.isDst ? 'DAYLIGHT' : 'STANDARD';
  return [
    'BEGIN:$kind',
    'DTSTART:${formatFloatingDateTime(localStart)}',
    'TZOFFSETFROM:${_formatUtcOffset(offsetFrom)}',
    'TZOFFSETTO:${_formatUtcOffset(zone.offset)}',
    'TZNAME:${zone.abbreviation}',
    if (rule != null) 'RRULE:FREQ=YEARLY;$rule',
    'END:$kind',
  ];
}

String _formatUtcOffset(Duration offset) {
  final sign = offset.isNegative ? '-' : '+';
  final total = offset.abs();
  final hours = total.inHours.toString().padLeft(2, '0');
  final minutes = (total.inMinutes % 60).toString().padLeft(2, '0');
  final seconds = total.inSeconds % 60;
  return '$sign$hours$minutes'
      '${seconds == 0 ? '' : seconds.toString().padLeft(2, '0')}';
}
