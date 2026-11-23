/// iCalendar (RFC 5545) date-time and time-zone formatting helpers.
///
/// A `TZID` parameter is only valid when the same calendar object carries a
/// matching `VTIMEZONE` component (RFC 5545 §3.2.19). Orlin writes timed due
/// dates in UTC, which needs none; a repeating task keeps its zone so that
/// "8am" stays 8am across daylight saving, and then ships the `VTIMEZONE`
/// built here.
library;

import 'package:timezone/timezone.dart' as tz;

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

/// The wall-clock reading of [instant] in [location], as a plain `DateTime`.
DateTime wallClockIn(tz.Location location, DateTime instant) {
  final local = tz.TZDateTime.from(instant.toUtc(), location);
  return DateTime(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
  );
}

/// The lines of a `VTIMEZONE` for [location], covering [fromYear] to [toYear].
///
/// The first observance states the offset in force at the start of the window;
/// each later one is a real transition from the zone database. Times past the
/// database's last transition (about 2037) keep the final offset.
List<String> buildVTimezoneLines(
  tz.Location location, {
  required int fromYear,
  int toYear = 2037,
}) {
  final fromMs = DateTime.utc(fromYear).millisecondsSinceEpoch;
  final toMs = DateTime.utc(toYear + 1).millisecondsSinceEpoch;

  var previous = location.timeZone(fromMs);
  final lines = <String>[
    'BEGIN:VTIMEZONE',
    'TZID:${location.name}',
    ..._observance(
      zone: previous,
      offsetFrom: previous.offset,
      localStart: DateTime.utc(1970),
    ),
  ];

  for (var i = 0; i < location.transitionAt.length; i++) {
    final at = location.transitionAt[i];
    if (at <= fromMs || at > toMs) {
      continue;
    }
    final zone = location.zones[location.transitionZone[i]];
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

  lines.add('END:VTIMEZONE');
  return lines;
}

List<String> _observance({
  required tz.TimeZone zone,
  required Duration offsetFrom,
  required DateTime localStart,
}) {
  final kind = zone.isDst ? 'DAYLIGHT' : 'STANDARD';
  return [
    'BEGIN:$kind',
    'DTSTART:${formatFloatingDateTime(localStart)}',
    'TZOFFSETFROM:${_formatUtcOffset(offsetFrom)}',
    'TZOFFSETTO:${_formatUtcOffset(zone.offset)}',
    'TZNAME:${zone.abbreviation}',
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
