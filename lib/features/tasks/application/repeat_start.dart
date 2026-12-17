import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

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
