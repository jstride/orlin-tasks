import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

/// Only return fields the Repeat picker can write back. A null result means
/// the whole rule must stay intact unless the user explicitly replaces it.
Map<String, String>? editableRepeatParts(String? rule) {
  if (rule == null) return const {};
  const supported = {
    'FREQ',
    'INTERVAL',
    'COUNT',
    'UNTIL',
    'BYDAY',
    'BYMONTHDAY',
  };
  final parts = <String, String>{};
  for (final part in rule.toUpperCase().split(';')) {
    final pair = part.split('=');
    if (pair.length != 2 ||
        !supported.contains(pair.first) ||
        parts.containsKey(pair.first)) {
      return null;
    }
    parts[pair.first] = pair.last;
  }
  final frequency = parts['FREQ'];
  if (!const {'DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'}.contains(frequency)) {
    return null;
  }
  for (final key in ['INTERVAL', 'COUNT']) {
    if (parts.containsKey(key) && positiveRepeatNumber(parts[key]) == null) {
      return null;
    }
  }
  final until = parts['UNTIL'];
  if (until != null &&
      (parts.containsKey('COUNT') || parseCalendarFields(until) == null)) {
    return null;
  }
  final days = parts['BYDAY']?.split(',');
  if (days != null &&
      (frequency != 'WEEKLY' ||
          !days.every(repeatWeekdays.contains) ||
          days.toSet().length != days.length)) {
    return null;
  }
  // Orlin pins the last start of each month for first-of-month deadlines.
  final monthDay = parts['BYMONTHDAY'];
  if (monthDay != null && (frequency != 'MONTHLY' || monthDay != '-1')) {
    return null;
  }
  return parts;
}

/// COUNT and INTERVAL are positive iCalendar integers.
int? positiveRepeatNumber(String? value) {
  if (value == null || !RegExp(r'^\d+$').hasMatch(value)) return null;
  final parsed = int.tryParse(value);
  return parsed != null && parsed >= 1 && parsed <= 2147483647 ? parsed : null;
}

const repeatWeekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

SourceCalendarParts? _repeatSource(Task? task) {
  final data = task?.sourceCalendarData;
  if (data == null) return null;
  try {
    return SourceCalendarParts.parse(data, todoIndex: task?.sourceTodoIndex);
  } on FormatException {
    return null;
  }
}

ICalDateLine? _sourceStart(SourceCalendarParts? source) {
  final line = source?.dtstartLine;
  return line == null ? null : parseDateLine(line);
}

/// A weekly rule with no BYDAY inherits the weekday at DTSTART.
int? repeatStartWeekday(Task? task) {
  final start = _sourceStart(_repeatSource(task));
  return start == null
      ? null
      : parseCalendarFields(start.value.toUpperCase())?.weekday;
}

/// The inclusive calendar day of UNTIL, stored like other date-only values at
/// UTC midnight. Only a zoned DTSTART needs its UTC end converted to local time
/// in the series' zone. An edited bare date already names the chosen day.
DateTime? repeatEndDay(String until, {Task? task}) {
  final value = until.trim().toUpperCase();
  final time = parseCalendarFields(value);
  if (time == null) return null;
  final source = value.endsWith('Z') ? _repeatSource(task) : null;
  final zoneId = _sourceStart(source)?.tzid;
  if (zoneId == null) return DateTime.utc(time.year, time.month, time.day);
  final zone = source?.resolveZone(zoneId);
  if (zone == null) return null;
  try {
    final day = wallClockIn(zone, time);
    return DateTime.utc(day.year, day.month, day.day);
  } on FormatException {
    return null;
  }
}

/// A new repeat gets a calendar-day deadline in the selected display zone.
/// Keep a future first day when explicitly editing a start-only series.
DateTime proposedRepeatDue(DateTime today, {DateTime? existingStart}) {
  final day = DateTime.utc(today.year, today.month, today.day);
  return existingStart != null && existingStart.isAfter(day)
      ? existingStart
      : day;
}

/// A weekly rule begins on the first selected weekday on or after the
/// chosen day. Use calendar-day arithmetic, independent of clock changes.
DateTime firstRepeatDay(DateTime day, Set<String> weekdays) {
  for (var i = 0; i < 7; i++) {
    if (weekdays.contains(repeatWeekdays[(day.weekday - 1 + i) % 7])) {
      return DateTime.utc(day.year, day.month, day.day + i);
    }
  }
  return day;
}
