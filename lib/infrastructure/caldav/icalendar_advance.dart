import 'package:orlin_tasks/features/tasks/domain/recurrence_step.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_schedule.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

const _unsafe = FormatException('Cannot advance this series safely.');

/// Return the next active task or null if this is the last occurrence.
/// Work from the same start and end limit the writer will actually send,
/// including for drafts whose first PUT is still pending.
Task? advanceCalendarTask(Task task) {
  final source = SourceCalendarParts.parse(
    task.sourceCalendarData,
    todoIndex: task.sourceTodoIndex,
  );
  if (source.properties.any(
    (line) => parseContentLine(line)?.name == 'EXRULE',
  )) {
    throw _unsafe;
  }
  // An exception's RECURRENCE-ID refers to the original DTSTART. Keep
  // that anchor, excluding only the start that was actually completed.
  if (dependsOnStart(source)) return advanceExcludedOccurrence(task);
  final zoneName = task.dueIsDateOnly || task.dueAt == null
      ? null
      : detectDeviceTimeZoneId();
  final schedule = CalendarSchedule.forTask(
    task,
    source,
    advancing: true,
    deviceZone: zoneName == null ? null : resolveCalendarZone(zoneName),
  );
  final start = schedule.start == null ? null : parseDateLine(schedule.start!);
  final rule = schedule.rule;
  if (start == null || rule == null) throw _unsafe;
  final wall = parseCalendarFields(start.value) ?? (throw _unsafe);
  final location = start.tzid == null ? null : resolveCalendarZone(start.tzid!);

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
  // occurrence. Shift the reminder by the same amount, including across DST.
  final nextDue = due?.add(delta);
  if (nextDue != null && (nextDue.year > 9999 || !nextDue.isAfter(nextStart))) {
    throw _unsafe;
  }
  return task.copyWith(
    status: TaskStatus.needsAction,
    clearCompletedAt: true,
    recurrenceRule: step.rule,
    pendingRepeatStart: due == null ? null : nextStart,
    repeatStartDate: due == null ? nextStart : null,
    dueAt: nextDue,
    dueIsDateOnly: task.dueIsDateOnly,
    reminderAt: task.reminderAt?.add(delta),
  );
}
