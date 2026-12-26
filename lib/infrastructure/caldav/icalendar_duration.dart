import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:timezone/timezone.dart' as tz;

/// A UTC alarm is independent of the series (RFC 5545 §3.8.6.3). Check
/// the instant too, since the user may have replaced the alarm offline.
bool retainsAbsoluteTrigger(String? line, DateTime? reminder) {
  if (line == null || reminder == null) return false;
  final trigger = parseContentLine(line);
  return trigger != null &&
      trigger.parameter('RELATED') == null &&
      trigger.parameter('TZID') == null &&
      !trigger.hasRepeatedParameter('VALUE') &&
      trigger.parameter('VALUE')?.toUpperCase() == 'DATE-TIME' &&
      trigger.rawValue.endsWith('Z') &&
      parseCalendarFields(trigger.rawValue) == reminder.toUtc();
}

bool isValidRelativeTrigger(ICalContentLine trigger) =>
    !trigger.hasRepeatedParameter('RELATED') &&
    !trigger.hasRepeatedParameter('VALUE') &&
    trigger.parameter('TZID') == null &&
    (trigger.parameter('VALUE') ?? 'DURATION').toUpperCase() == 'DURATION' &&
    const {
      'START',
      'END',
    }.contains((trigger.parameter('RELATED') ?? 'START').toUpperCase());

/// On a DATE, the configured zone applies only to the alarm, never to the
/// calendar fields stored for the task (RFC 5545 §3.8.6.3).
DateTime? dateAlarmInstant(
  DateTime day,
  ICalContentLine trigger, {
  required String? localTimeZoneId,
  String? endDuration,
}) {
  final offset = CalendarDuration.tryParse(trigger.rawValue);
  if (offset == null) return null;
  final zone = localTimeZoneId == null
      ? null
      : resolveCalendarZone(localTimeZoneId);
  final midnight = zone == null ? day : importedCalendarInstant(zone, day);
  var anchor = midnight;
  if (endDuration != null) {
    final duration = CalendarDuration.tryParse(endDuration);
    if (duration == null || duration.total.isNegative) return null;
    final end = duration.addTo(midnight, zone: zone);
    if (end == null) return null;
    anchor = end;
  }
  return offset.addTo(anchor, zone: zone);
}

Duration? parseCalDavDuration(String value) =>
    CalendarDuration.tryParse(value)?.total;

/// RFC 5545 §3.3.6 adds weeks and days as calendar units before applying
/// elapsed hours, minutes and seconds. P1D and PT24H can differ by an hour.
class CalendarDuration {
  const CalendarDuration._(this.days, this.total);

  final int days;
  final Duration total;

  static CalendarDuration? tryParse(String value) {
    final match = RegExp(
      r'^([+-])?P(?:(\d+)W|(?:(\d+)D)?'
      r'(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?)$',
      caseSensitive: false,
    ).firstMatch(value);
    if (match == null ||
        match.groups([2, 3, 4, 5, 6]).every((part) => part == null)) {
      return null;
    }

    final components = match
        .groups([2, 3, 4, 5, 6])
        .map((part) => part == null ? BigInt.zero : BigInt.parse(part))
        .toList(growable: false);
    final [weeks, days, hours, minutes, seconds] = components;
    final totalSeconds =
        (weeks * BigInt.from(7) + days) * BigInt.from(86400) +
        hours * BigInt.from(3600) +
        minutes * BigInt.from(60) +
        seconds;
    // Bound before converting to native integers: Duration arithmetic can wrap.
    // Larger offsets cannot represent a useful reminder in DateTime's range.
    if (totalSeconds > BigInt.from(8640000000000)) {
      return null;
    }
    final duration = Duration(seconds: totalSeconds.toInt());

    final nominalDays = (weeks * BigInt.from(7) + days).toInt();
    return match[1] == '-'
        ? CalendarDuration._(-nominalDays, -duration)
        : CalendarDuration._(nominalDays, duration);
  }

  /// Resolve a timed alarm in its anchor's calendar, including on later
  /// occurrences when a nominal day may have a different length.
  DateTime? addToTimed(
    DateTime anchor,
    ICalContentLine field,
    SourceCalendarParts source, {
    bool legacyZones = false,
  }) {
    final id = field.parameter('TZID');
    final zone = id == null
        ? null
        : legacyZones
        ? resolveCalendarZone(id, legacy: true)
        : source.resolveZone(id);
    if (days != 0 && id != null && zone == null) return null;
    return addTo(
      anchor,
      zone: zone,
      floating: id == null && !field.rawValue.endsWith('Z'),
    );
  }

  DateTime? addTo(DateTime anchor, {tz.Location? zone, bool floating = false}) {
    try {
      if (days == 0) return anchor.add(total);
      DateTime shifted;
      if (zone != null) {
        final local = tz.TZDateTime.from(anchor, zone);
        shifted = tz.TZDateTime(
          zone,
          local.year,
          local.month,
          local.day + days,
          local.hour,
          local.minute,
          local.second,
          local.millisecond,
          local.microsecond,
        ).toUtc();
      } else if (floating) {
        final local = anchor.toLocal();
        shifted = DateTime(
          local.year,
          local.month,
          local.day + days,
          local.hour,
          local.minute,
          local.second,
          local.millisecond,
          local.microsecond,
        ).toUtc();
      } else {
        shifted = anchor.add(Duration(days: days));
      }
      final result = shifted.add(total - Duration(days: days));
      return DateTime.fromMicrosecondsSinceEpoch(
        result.microsecondsSinceEpoch,
        isUtc: true,
      );
    } on tz.LocationNotFoundException {
      return null;
    } on ArgumentError {
      // Out-of-range remote alarms must not abort the collection refresh.
      return null;
    }
  }
}
