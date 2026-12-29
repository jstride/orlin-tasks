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
  final deviceZone =
      zoneName == null || task.dueIsDateOnly || task.dueAt == null
      ? null
      : resolveCalendarZone(zoneName);
  final schedule = CalendarSchedule.forTask(
    task,
    source,
    advancing: true,
    deviceZone: deviceZone,
  );
  final start = schedule.start == null ? null : parseDateLine(schedule.start!);
  final rule = schedule.rule;
  if (start == null || rule == null) throw _unsafe;
  final wall = parseCalendarFields(start.value) ?? (throw _unsafe);
  final clock = OccurrenceClock.forSeries(
    source,
    zoneName,
    scheduledStart: start,
  );
  final step = clock.next(wall, rule);
  if (step == null) return null;
  final nextStart = clock.instant(step.start);
  final currentStart = clock.instant(wall);
  final delta = nextStart.difference(currentStart);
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
    if (offset != null && offset.days != 0) {
      // A nominal day belongs to the trigger's own anchor. DTSTART and
      // DUE can observe different daylight-saving transitions.
      final end = trigger.parameter('RELATED')?.toUpperCase() == 'END';
      DateTime? at(DateTime anchor) =>
          !end || clock.kind == ICalDateKind.floating
          ? offset.addTo(anchor, zone: clock.zone)
          : offset.addToTimed(anchor, parseContentLine(schedule.due!)!, source);
      if (at(end ? due : currentStart) == task.reminderAt) {
        nextReminder = at(end ? nextDue : nextStart) ?? (throw _unsafe);
      }
    }
  }
  final next = task.copyWith(
    status: TaskStatus.needsAction,
    clearCompletedAt: true,
    recurrenceRule: step.rule,
    pendingRepeatStart: due == null ? null : nextStart,
    repeatStartDate: due == null ? nextStart : null,
    dueAt: nextDue,
    dueIsDateOnly: task.dueIsDateOnly,
    reminderAt: nextReminder,
  );
  // Elapsed time can land DUE in the second pass through a repeated hour.
  // Check either named anchor and floating times before saving the series
  // and its history. Even a UTC start can have a named deadline.
  if (clock.zone != null || schedule.zones.isNotEmpty) {
    CalendarSchedule.forTask(next, source, deviceZone: deviceZone);
  }
  return next;
}
