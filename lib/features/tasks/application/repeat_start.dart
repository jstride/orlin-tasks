import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

ICalDateLine? _sourceStart(Task? task) {
  final data = task?.sourceCalendarData;
  if (data == null) return null;
  try {
    final source = SourceCalendarParts.parse(
      data,
      todoIndex: task?.sourceTodoIndex,
    );
    final line = source.dtstartLine;
    return line == null ? null : parseDateLine(line);
  } on FormatException {
    return null;
  }
}

/// A weekly rule with no BYDAY inherits the weekday at DTSTART.
int? repeatStartWeekday(Task? task) {
  final start = _sourceStart(task);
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
  final zoneId = value.endsWith('Z') ? _sourceStart(task)?.tzid : null;
  final zone = zoneId == null ? null : resolveCalendarZone(zoneId);
  final day = zone == null ? time : wallClockIn(zone, time);
  return DateTime.utc(day.year, day.month, day.day);
}

/// Editable first day for simple repeats without a deadline. A timed
/// start or a series with overrides must keep its original anchor.
DateTime? editableRepeatStart(Task? task, {required DateTime today}) {
  final chosen = task?.repeatStartDate;
  final data = task?.sourceCalendarData;
  if (data != null) {
    try {
      final source = SourceCalendarParts.parse(
        data,
        todoIndex: task?.sourceTodoIndex,
      );
      final line = source.dtstartLine;
      if (line != null) {
        final start = parseDateLine(line);
        if (start == null ||
            start.kind != ICalDateKind.date ||
            source.todosBefore.isNotEmpty ||
            source.todosAfter.isNotEmpty ||
            source.properties.any(
              (p) => const {
                'EXDATE',
                'RDATE',
                'RECURRENCE-ID',
              }.contains(parseContentLine(p)?.name),
            )) {
          return null;
        }
        return chosen ?? DateTime.tryParse('${start.value}T000000Z');
      }
    } on FormatException {
      return null;
    }
  }
  return chosen ?? DateTime.utc(today.year, today.month, today.day);
}

/// A weekly rule begins on the first selected weekday on or after the
/// chosen day. Use calendar-day arithmetic, independent of clock changes.
DateTime firstRepeatDay(DateTime day, Set<String> weekdays) {
  const codes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
  for (var i = 0; i < 7; i++) {
    if (weekdays.contains(codes[(day.weekday - 1 + i) % 7])) {
      return DateTime.utc(day.year, day.month, day.day + i);
    }
  }
  return day;
}
