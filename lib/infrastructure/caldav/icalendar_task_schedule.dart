import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_duration.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

/// Display an imported start and any duration without inventing a DUE.
ImportedTaskSchedule? readImportedTaskSchedule(Task task) {
  final data = task.sourceCalendarData;
  if (data == null || task.dueAt != null || task.pendingRepeatStart != null) {
    return null;
  }
  try {
    final source = SourceCalendarParts.identified(
      data,
      todoIndex: task.sourceTodoIndex,
      uid: task.uid,
    );
    if (source.dtstartLine == null) return null;
    ICalContentLine? start;
    ICalContentLine? duration;
    for (final line in source.properties) {
      final field = parseContentLine(line);
      // A cleared or unreadable DUE can leave a generated start in the
      // cached source. Do not present it as an independently chosen date.
      if (field == null || field.name == 'DUE') return null;
      if (field.name == 'DTSTART') {
        if (start != null) return null;
        start = field;
      } else if (field.name == 'DURATION') {
        if (duration != null) return null;
        duration = field;
      }
    }
    if (start == null ||
        start.hasRepeatedParameter('VALUE') ||
        start.hasRepeatedParameter('TZID')) {
      return null;
    }
    final wall = parseCalendarFields(start.rawValue);
    if (wall == null) return null;
    final dateOnly = start.rawValue.length == 8;
    final type = start.parameter('VALUE')?.toUpperCase();
    if (type != null && type != (dateOnly ? 'DATE' : 'DATE-TIME')) return null;
    final id = start.parameter('TZID');
    final DateTime at;
    if (dateOnly) {
      if (id != null) return null;
      // Offline completion can advance an all-day repeat before the next
      // upload replaces its source calendar.
      at = task.repeatStartDate ?? wall;
    } else if (start.rawValue.endsWith('Z')) {
      if (id != null) return null;
      at = wall;
    } else if (id != null) {
      final zone = source.resolveZone(id);
      if (zone == null) return null;
      at = importedCalendarInstant(zone, wall).toUtc();
    } else {
      at = DateTime(
        wall.year,
        wall.month,
        wall.day,
        wall.hour,
        wall.minute,
        wall.second,
      ).toUtc();
    }

    DateTime? end;
    if (duration != null) {
      final value = duration.rawValue.toUpperCase();
      if (duration.hasRepeatedParameter('VALUE') ||
          (duration.parameter('VALUE') ?? 'DURATION').toUpperCase() !=
              'DURATION' ||
          duration.parameter('TZID') != null ||
          value.endsWith('T') ||
          (dateOnly && value.contains('T'))) {
        return null;
      }
      final span = CalendarDuration.tryParse(value);
      if (span == null || span.total <= Duration.zero) return null;
      end = dateOnly ? span.addTo(at) : span.addToTimed(at, start, source);
      if (end == null || end.year > 9999 || !end.isAfter(at)) return null;
    }
    return (start: at, dateOnly: dateOnly, derivedDue: end);
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}
