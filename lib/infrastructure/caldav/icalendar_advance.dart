import 'package:orlin_tasks/features/tasks/domain/recurrence_step.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_duration.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_schedule.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

const _unsafe = FormatException('Cannot advance this series safely.');

/// Return the next active task or null if this is the last occurrence.
/// Work from the same start and end limit the writer will actually send,
/// including for drafts whose first PUT is still pending.
Task? advanceCalendarTask(Task task, {String? localTimeZoneId}) {
  final source = SourceCalendarParts.parse(
    task.sourceCalendarData,
    todoIndex: task.sourceTodoIndex,
  );
  // An exception's RECURRENCE-ID refers to the original DTSTART. Keep
  // that anchor, excluding only the start that was actually completed.
  final zoneName = localTimeZoneId ?? detectDeviceTimeZoneId();
  if (hasOccurrenceReferences(source)) {
    return advanceExcludedOccurrence(task, localTimeZoneId: zoneName);
  }
  final schedule = CalendarSchedule.forTask(
    task,
    source,
    advancing: true,
    deviceZone: zoneName == null || task.dueIsDateOnly || task.dueAt == null
        ? null
        : resolveCalendarZone(zoneName),
  );
  final start = schedule.start == null ? null : parseDateLine(schedule.start!);
  final rule = schedule.rule;
  if (start == null || rule == null) throw _unsafe;
  final wall = parseCalendarFields(start.value) ?? (throw _unsafe);
  final location = start.tzid == null ? null : source.resolveZone(start.tzid!);

  DateTime instant(DateTime fields) {
    switch (start.kind) {
      case ICalDateKind.date:
      case ICalDateKind.utc:
        return fields;
      case ICalDateKind.zoned:
        if (location == null) throw _unsafe;
        return calendarInstant(location, fields) ?? (throw _unsafe);
      case ICalDateKind.floating:
        final local = DateTime(
          fields.year,
          fields.month,
          fields.day,
          fields.hour,
          fields.minute,
          fields.second,
        );
        if (formatFloatingDateTime(local) != formatFloatingDateTime(fields)) {
          throw _unsafe;
        }
        return local.toUtc();
    }
  }

  final step = nextRecurrence(start: wall, rule: rule, toUtc: instant);
  if (step == null) return null;
  final nextStart = instant(step.start);
  final delta = nextStart.difference(instant(wall));
  final due = task.dueAt;
  if (delta <= Duration.zero ||
      (due == null && start.kind != ICalDateKind.date)) {
    throw _unsafe;
  }
  // RFC 5545 §3.8.5.3 keeps the exact DTSTART-to-DUE duration for every
  // occurrence. Calendar dates themselves remain independent of the zone.
  final nextDue = due?.add(delta);
  if (nextDue != null && (nextDue.year > 9999 || !nextDue.isAfter(nextStart))) {
    throw _unsafe;
  }
  var nextReminder = task.reminderAt?.add(delta);
  final line = schedule.repairedTrigger ?? source.reminderTriggerLine;
  if (retainsAbsoluteTrigger(line, task.reminderAt)) {
    nextReminder = task.reminderAt;
  } else if (start.kind == ICalDateKind.date &&
      line != null &&
      nextReminder != null) {
    // For a relative DATE alarm calculate each midnight independently.
    // Keep the usual shift for a reminder the user has since replaced.
    final trigger = parseContentLine(line)!;
    final end = trigger.parameter('RELATED')?.toUpperCase() == 'END';
    final duration = end && due == null
        ? source.properties
              .map(parseContentLine)
              .whereType<ICalContentLine>()
              .where((field) => field.name == 'DURATION')
              .singleOrNull
              ?.rawValue
        : null;
    final day = end ? due ?? (duration == null ? null : wall) : wall;
    if (day != null) {
      DateTime? at(DateTime date) => dateAlarmInstant(
        date,
        trigger,
        localTimeZoneId: zoneName,
        endDuration: duration,
      );
      if (at(day) == task.reminderAt) {
        nextReminder = at(day.add(delta)) ?? (throw _unsafe);
      }
    }
  } else if (line != null &&
      due != null &&
      nextDue != null &&
      nextReminder != null) {
    final trigger = parseContentLine(line)!;
    final offset = CalendarDuration.tryParse(trigger.rawValue);
    if (trigger.parameter('RELATED')?.toUpperCase() == 'END' &&
        offset != null &&
        offset.days != 0) {
      final field = parseContentLine(schedule.due!)!;
      if (offset.addToTimed(due, field, source) == task.reminderAt) {
        nextReminder =
            offset.addToTimed(nextDue, field, source) ?? (throw _unsafe);
      }
    }
  }
  return task.copyWith(
    status: TaskStatus.needsAction,
    clearCompletedAt: true,
    recurrenceRule: step.rule,
    pendingRepeatStart: due == null ? null : nextStart,
    repeatStartDate: due == null ? nextStart : null,
    dueAt: nextDue,
    dueIsDateOnly: task.dueIsDateOnly,
    reminderAt: nextReminder,
  );
}
