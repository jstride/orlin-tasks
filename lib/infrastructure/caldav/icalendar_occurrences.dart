import 'package:orlin_tasks/features/tasks/domain/recurrence_step.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_duration.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_task_status.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

/// Show the first unexcluded occurrence without altering the source or RRULE.
/// Only project an exact master schedule, never an already projected row or
/// an offline edit that has a different schedule.
Task projectCalendarOccurrence(Task task, {String? localTimeZoneId}) {
  if (task.dueAt == null ||
      task.recurrenceRule == null ||
      task.pendingRepeatStart != null) {
    return task;
  }
  final view = _projection(task, localTimeZoneId: localTimeZoneId);
  if (view == null || _sameSchedule(task, view.current)) return task;
  return _sameSchedule(task, view.master) ? view.current : task;
}

/// Keep the original DTSTART and full rule. The pending date marks the next
/// open start, including when completing several occurrences offline.
Task? advanceExcludedOccurrence(Task task, {String? localTimeZoneId}) {
  final view = _projection(
    task,
    findNext: true,
    localTimeZoneId: localTimeZoneId,
  );
  if (view == null || task.isCompleted || !_sameSchedule(task, view.current)) {
    throw _unsupported;
  }
  return view.next;
}

/// Rebuild only the new exclusions from the last confirmed server copy.
/// A rename or retry must not turn a displayed deadline into the master DUE.
Task calendarMasterForWrite(
  Task task, {
  List<String>? extraProperties,
  String? localTimeZoneId,
}) {
  final view = _projection(
    task,
    findNext: task.isCompleted,
    localTimeZoneId: localTimeZoneId,
  );
  if (view == null) {
    if (task.pendingRepeatStart != null &&
        _exceptionMarker.hasMatch(task.sourceCalendarData ?? '')) {
      throw _unsupported;
    }
    return task;
  }
  if (_sameSchedule(task, view.master)) return task;
  var master = view.master;
  var current = view.current;
  if (task.isCompleted &&
      !current.isCompleted &&
      view.next == null &&
      task.completedAt != null) {
    // Complete the last open occurrence in place. Its start remains visible
    // on re-read since only earlier completed occurrences are excluded.
    Task finish(Task value) => value.copyWith(
      status: TaskStatus.completed,
      completedAt: task.completedAt,
    );
    master = finish(master);
    current = finish(current);
  } else if (master.isCompleted &&
      task.status == TaskStatus.needsAction &&
      task.completedAt == null) {
    // Reopening the last occurrence only reverses the status change.
    // Previously excluded occurrences stay excluded.
    Task reopen(Task value) =>
        value.copyWith(status: TaskStatus.needsAction, clearCompletedAt: true);
    master = reopen(master);
    current = reopen(current);
  }
  if (!_sameSchedule(task, current)) throw _unsupported;
  if (view.consumed.isNotEmpty) {
    if (extraProperties == null) throw _unsupported;
    final seen = extraProperties.toSet();
    for (final start in view.consumed) {
      final value = formatFloatingDateTime(start);
      final line = master.dueIsDateOnly
          ? 'EXDATE;VALUE=DATE:${value.substring(0, 8)}'
          : 'EXDATE:${value}Z';
      if (seen.add(line)) extraProperties.add(line);
    }
  }
  return master;
}

bool _sameSchedule(Task task, Task other) =>
    task.dueIsDateOnly == other.dueIsDateOnly &&
    task.dueAt == other.dueAt &&
    sameRuleParts(task.recurrenceRule, other.recurrenceRule) &&
    task.repeatStartDate == other.repeatStartDate &&
    task.pendingRepeatStart == other.pendingRepeatStart &&
    task.reminderAt == other.reminderAt &&
    task.status == other.status &&
    // A strong PUT ETag keeps the local subsecond completion time while
    // the COMPLETED property can only represent whole seconds.
    task.completedAt?.copyWith(millisecond: 0, microsecond: 0) ==
        other.completedAt?.copyWith(millisecond: 0, microsecond: 0);

const _unsupported = FormatException('Unsupported recurrence exceptions.');

// Most cached tasks have no exceptions. Also allow the start of a folded
// property name through this inexpensive check before parsing the resource.
final _exceptionMarker = RegExp(
  r'^(?:EXDATE|RECURRENCE-ID|[ER][A-Z-]*\r?\n[ \t])',
  multiLine: true,
  caseSensitive: false,
);

typedef _Projection = ({
  Task master,
  Task current,
  Task? next,
  List<DateTime> consumed,
});

_Projection? _projection(
  Task task, {
  bool findNext = false,
  required String? localTimeZoneId,
}) {
  final data = task.sourceCalendarData;
  if (data == null || !_exceptionMarker.hasMatch(data)) return null;
  try {
    final source = SourceCalendarParts.parse(
      data,
      todoIndex: task.sourceTodoIndex,
    );
    final skipped = <DateTime>{};
    // Use the source's time basis, even when checking an edited draft.
    final startLine = source.dtstartLine;
    final utc =
        startLine != null && parseDateLine(startLine)?.kind == ICalDateKind.utc;
    final fields = _fields(source.properties, excluded: skipped, utc: utc);
    if (fields['UID']?.value != task.uid ||
        fields.containsKey('RECURRENCE-ID')) {
      return null;
    }
    final rule = fields['RRULE']?.rawValue;
    if (rule == null) return null;
    final status = calendarTaskStatus(fields['STATUS']?.value);
    final stamp = fields['COMPLETED'];
    if (status == null ||
        status == TaskStatus.cancelled ||
        stamp != null && status != TaskStatus.completed) {
      return null;
    }
    final start = _occurrenceDate(fields['DTSTART'], utc: utc);
    final due = _occurrenceDate(fields['DUE'], utc: utc);
    if (due.isBefore(start) || utc && start == due) return null;
    if (utc &&
        rule
            .toUpperCase()
            .split(';')
            .any((part) => part.startsWith('UNTIL=') && !part.endsWith('Z'))) {
      return null;
    }
    final first = start == due ? repairedDailyStart(source, task.uid) : start;

    final completed = <DateTime, DateTime?>{};
    for (final lines in [source.todosBefore, source.todosAfter]) {
      for (final override in _overrides(lines)) {
        final id = _occurrenceDate(override['RECURRENCE-ID'], utc: utc);
        final stamp = override['COMPLETED'];
        final state = override['STATUS']?.value.toUpperCase();
        if (override['UID']?.value != task.uid ||
            override.containsKey('RRULE') ||
            completed.containsKey(id) ||
            state != 'COMPLETED' && !(state == null && stamp != null)) {
          return null;
        }
        completed[id] = stamp == null ? null : _utcTime(stamp);
        skipped.add(id);
      }
    }
    if (skipped.isEmpty) return null;
    final trigger = source.reminderTriggerLine;
    DateTime? Function(Duration shift) reminderAt = (_) => null;
    if (trigger != null) {
      final alarm = parseContentLine(trigger);
      if (alarm == null) return null;
      final offset = parseCalDavDuration(alarm.rawValue);
      if (offset != null) {
        if (utc && !isValidRelativeTrigger(alarm)) return null;
        final end = alarm.parameter('RELATED')?.toUpperCase() == 'END';
        final anchor = end ? due : first;
        reminderAt = (shift) => utc
            ? anchor.add(shift).add(offset)
            : dateAlarmInstant(
                    anchor.add(shift),
                    alarm,
                    localTimeZoneId: localTimeZoneId,
                  ) ??
                  (throw _unsupported);
      } else {
        // An absolute trigger fires only once (RFC 5545 §3.8.6.3).
        // Older all-day rows can already be projected with a bare UTC
        // trigger. Continue recognising them when restoring their master.
        if (utc &&
            (alarm.parameter('RELATED') != null ||
                alarm.parameter('TZID') != null ||
                alarm.hasRepeatedParameter('VALUE') ||
                alarm.parameter('VALUE')?.toUpperCase() != 'DATE-TIME')) {
          return null;
        }
        final instant = _utcTime(alarm);
        reminderAt = (_) => instant;
      }
    }
    final reminder = reminderAt(Duration.zero);
    final master = task.copyWith(
      dueAt: due,
      dueIsDateOnly: !utc,
      recurrenceRule: rule,
      reminderAt: reminder,
      clearReminderAt: reminder == null,
      status: status,
      completedAt: stamp == null ? null : _utcTime(stamp),
      clearCompletedAt: stamp == null,
      clearPendingRepeatStart: true,
    );
    return _locate(
      master,
      first,
      skipped,
      completed,
      reminderAt,
      target: task.pendingRepeatStart,
      findNext: findNext && !master.isCompleted,
    );
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  }
}

/// Reminders can advance a counted daily series, set DTSTART equal to DUE
/// and retain older EXDATEs. Restoring a one-day lead preserves every
/// deadline only when no exclusion can refer to a remaining start. Use the
/// same calendar day for pending completions and the eventual upload.
DateTime repairedDailyStart(SourceCalendarParts source, String uid) {
  final dates = _dailyDates(source, uid);
  if (dates.start != dates.due ||
      !dates.excluded.every((date) => date.isBefore(dates.first))) {
    throw _unsupported;
  }
  return dates.first;
}

/// The excluded day would be the first start if we moved DTSTART back.
/// Only accept that change when the server itself has restored the start.
/// The original master deadline, count and exclusion must still be present.
bool hasExcludedDailyStart(
  SourceCalendarParts source,
  Task task, {
  required DateTime masterDue,
  required bool restored,
}) {
  final dates = _dailyDates(source, task.uid);
  return dates.start == (restored ? dates.first : masterDue) &&
      dates.due == masterDue &&
      dates.excluded.length == 1 &&
      dates.excluded.single == dates.first &&
      sameRuleParts(dates.rule, task.recurrenceRule) &&
      dates.open &&
      task.dueIsDateOnly &&
      task.dueAt ==
          (restored ? masterDue.add(const Duration(days: 1)) : masterDue);
}

({
  DateTime start,
  DateTime due,
  DateTime first,
  Set<DateTime> excluded,
  String rule,
  bool open,
})
_dailyDates(SourceCalendarParts source, String uid) {
  if (source.todosBefore.isNotEmpty ||
      source.todosAfter.isNotEmpty ||
      source.children.isNotEmpty) {
    throw _unsupported;
  }
  final excluded = <DateTime>{};
  final fields = _fields(
    source.properties,
    excluded: excluded,
    plainDatesOnly: true,
  );
  final due = _occurrenceDate(fields['DUE']);
  final first = due.subtract(const Duration(days: 1));
  final rule = fields['RRULE']?.rawValue.toUpperCase();
  if (fields['UID']?.value != uid ||
      fields.containsKey('RECURRENCE-ID') ||
      first.year < 1 ||
      excluded.isEmpty ||
      rule == null ||
      rule.length > 256) {
    throw _unsupported;
  }
  final parts = rule.split(';')..remove('INTERVAL=1');
  if (!parts.remove('FREQ=DAILY') ||
      parts.length != 1 ||
      !parts.single.startsWith('COUNT=')) {
    throw _unsupported;
  }
  // Validate COUNT, duplicate parts and the next date with the stepper.
  nextRecurrence(start: first, rule: rule);
  return (
    start: _occurrenceDate(fields['DTSTART']),
    due: due,
    first: first,
    excluded: excluded,
    rule: rule,
    open:
        calendarTaskStatus(fields['STATUS']?.value) == TaskStatus.needsAction &&
        !fields.containsKey('COMPLETED'),
  );
}

// Both EXDATE and RECURRENCE-ID identify starts. Consume each RRULE step
// once, even when the server uses both forms for the same occurrence.
_Projection _locate(
  Task master,
  DateTime first,
  Set<DateTime> skipped,
  Map<DateTime, DateTime?> completed,
  DateTime? Function(Duration shift) reminderAt, {
  required DateTime? target,
  required bool findNext,
}) {
  final consumed = <DateTime>[];
  var occurrence = (start: first, rule: master.recurrenceRule!);
  Task? current;
  Task display({DateTime? pending}) {
    final shift = occurrence.start.difference(first);
    final due = master.dueAt!.add(shift);
    if (due.year > 9999) throw _unsupported;
    return master.copyWith(
      dueAt: due,
      dueIsDateOnly: master.dueIsDateOnly,
      reminderAt: reminderAt(shift),
      pendingRepeatStart: pending,
    );
  }

  // A corrupt pending start or a very large remote exclusion set must not
  // cause unbounded expansion on every SQLite read or write.
  var steps = 0;
  while (true) {
    if (++steps > 4096) throw _unsupported;
    final day = occurrence.start;
    if (!skipped.contains(day)) {
      if (current != null) {
        return (
          master: master,
          current: current,
          next: display(pending: day),
          consumed: consumed,
        );
      }
      if (target != null && day.isBefore(target)) {
        consumed.add(day);
      } else {
        if (target != null && day != target) throw _unsupported;
        current = display(pending: target);
        if (!findNext) break;
      }
    }
    final next = nextRecurrence(start: day, rule: occurrence.rule);
    if (next == null) {
      if (current == null) {
        if (target != null) throw _unsupported;
        current = display().copyWith(
          status: TaskStatus.completed,
          completedAt: completed[day],
          clearReminderAt: true,
        );
      }
      break;
    }
    occurrence = next;
  }
  return (master: master, current: current, next: null, consumed: consumed);
}

DateTime _occurrenceDate(
  ICalContentLine? field, {
  bool utc = false,
  String? value,
}) {
  final type = utc ? 'DATE-TIME' : 'DATE';
  if (field == null ||
      field.parameter('TZID') != null ||
      field.parameter('RANGE') != null ||
      utc && field.hasRepeatedParameter('VALUE') ||
      (field.parameter('VALUE') ?? type).toUpperCase() != type) {
    throw _unsupported;
  }
  final raw = value ?? field.rawValue;
  if (utc ? !raw.endsWith('Z') : raw.length != 8) throw _unsupported;
  return parseCalendarFields(raw) ?? (throw _unsupported);
}

DateTime _utcTime(ICalContentLine field) {
  if (!field.rawValue.endsWith('Z')) throw _unsupported;
  return parseCalendarFields(field.rawValue) ?? (throw _unsupported);
}

Map<String, ICalContentLine> _fields(
  List<String> lines, {
  Set<DateTime>? excluded,
  bool utc = false,
  bool plainDatesOnly = false,
}) {
  final fields = <String, ICalContentLine>{};
  for (final line in lines) {
    final field = parseContentLine(line);
    if (field == null) throw _unsupported;
    if (plainDatesOnly &&
        const {'DTSTART', 'DUE', 'EXDATE'}.contains(field.name) &&
        field.withRawValue('').toUpperCase() != '${field.name};VALUE=DATE:') {
      throw _unsupported;
    }
    switch (field.name) {
      case 'EXDATE':
        if (excluded == null) throw _unsupported;
        for (final value in field.rawValue.split(',')) {
          excluded.add(_occurrenceDate(field, utc: utc, value: value));
        }
      case 'RDATE' || 'EXRULE' || 'DURATION':
        throw _unsupported;
      case 'UID' ||
          'STATUS' ||
          'COMPLETED' ||
          'DTSTART' ||
          'DUE' ||
          'RRULE' ||
          'RECURRENCE-ID':
        if (fields.containsKey(field.name)) throw _unsupported;
        fields[field.name] = field;
    }
  }
  return fields;
}

/// The other VTODOs are already unfolded and structurally validated by
/// SourceCalendarParts. Ignore properties nested inside alarms and extensions.
Iterable<Map<String, ICalContentLine>> _overrides(List<String> lines) sync* {
  var depth = 0;
  final direct = <String>[];
  for (final line in lines) {
    final upper = line.toUpperCase();
    if (upper.startsWith('BEGIN:')) {
      depth++;
    } else if (upper.startsWith('END:')) {
      if (--depth == 0) {
        yield _fields(direct);
        direct.clear();
      }
    } else if (depth == 1 && line.isNotEmpty) {
      direct.add(line);
    }
  }
}
