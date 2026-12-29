import 'package:orlin_tasks/features/tasks/domain/recurrence_step.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_duration.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_task_status.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:timezone/timezone.dart' as tz;

/// Only direct VTODO properties count. VTIMEZONE can contain its own RDATEs.
bool hasOccurrenceReferences(SourceCalendarParts source) =>
    source.todosBefore.isNotEmpty ||
    source.todosAfter.isNotEmpty ||
    source.properties.any(
      (line) => const {
        'RECURRENCE-ID',
        'EXDATE',
        'RDATE',
        'EXRULE',
      }.contains(parseContentLine(line)?.name),
    );

/// RDATE can define a series without RRULE. Removing an RRULE also leaves
/// independent RDATEs in the source. A status edit would affect every date.
bool canCompleteAsSingleTask(Task task) {
  final data = task.sourceCalendarData;
  if (data == null || !_exceptionMarker.hasMatch(data)) return true;
  try {
    final source = SourceCalendarParts.identified(
      data,
      todoIndex: task.sourceTodoIndex,
      uid: task.uid,
    );
    return !source.properties.any(
      (line) => parseContentLine(line)?.name == 'RDATE',
    );
  } on FormatException {
    return false;
  }
}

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

/// A floating repeat follows the device. Only move a cached occurrence if
/// it still matches the old calendar and consumes the same starts in both
/// zones. A user's independent reminder edit must survive the move.
Task? reprojectFloatingExceptions(
  Task task, {
  required String previousZoneId,
  required String currentZoneId,
}) {
  final before = _projection(
    task,
    localTimeZoneId: previousZoneId,
    floatingOnly: true,
  );
  if (before == null ||
      task.dueIsDateOnly ||
      task.dueAt != before.current.dueAt ||
      !sameRuleParts(task.recurrenceRule, before.current.recurrenceRule)) {
    return null;
  }
  var moved = task;
  final pending = task.pendingRepeatStart;
  if (pending != null) {
    final from = resolveCalendarZone(previousZoneId);
    final to = resolveCalendarZone(currentZoneId);
    if (from == null || to == null) return null;
    final target = calendarInstant(to, wallClockIn(from, pending));
    if (target == null) return null;
    moved = task.copyWith(pendingRepeatStart: target);
  }
  final after = _projection(moved, localTimeZoneId: currentZoneId);
  if (after == null ||
      before.current.status != after.current.status ||
      before.consumed.length != after.consumed.length) {
    return null;
  }
  for (var index = 0; index < before.consumed.length; index++) {
    if (before.consumed[index] != after.consumed[index]) return null;
  }
  final reminder = task.reminderAt == before.current.reminderAt
      ? after.current.reminderAt
      : task.reminderAt;
  return moved.copyWith(
    dueAt: after.current.dueAt,
    pendingRepeatStart: moved.pendingRepeatStart,
    reminderAt: reminder,
    clearReminderAt: reminder == null,
  );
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
        _exceptionMarker.hasMatch(task.sourceCalendarData ?? '') &&
        hasOccurrenceReferences(
          SourceCalendarParts.parse(
            task.sourceCalendarData,
            todoIndex: task.sourceTodoIndex,
          ),
        )) {
      throw _unsupported;
    }
    return task;
  }
  // Clearing STATUS cannot restore an excluded start. For a one-start
  // series the reopened draft can even match the unfinished master.
  if (view.exhausted && !task.isCompleted) throw _unsupported;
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
    for (final line in view.consumed) {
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

const _unsupported = FormatException('Unsupported recurrence schedule.');
const _maxSteps = 4096;

// Most cached tasks have no exceptions. Also allow the start of a folded
// property name through this inexpensive check before parsing the resource.
final _exceptionMarker = RegExp(
  r'^(?:EXDATE|RDATE|RECURRENCE-ID|[ER][A-Z-]*\r?\n[ \t])',
  multiLine: true,
  caseSensitive: false,
);

typedef _Projection = ({
  Task master,
  Task current,
  Task? next,
  bool exhausted,
  List<String> consumed,
});

_Projection? _projection(
  Task task, {
  bool findNext = false,
  bool floatingOnly = false,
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
    final additions = <DateTime>{};
    // Use the source's time basis, even when checking an edited draft.
    final clock = OccurrenceClock.forSeries(source, localTimeZoneId);
    if (floatingOnly && clock.kind != ICalDateKind.floating) return null;
    final fields = _fields(
      source.properties,
      excluded: skipped,
      added: additions,
      clock: clock,
    );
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
    final start = clock.read(fields['DTSTART']);
    // Only DTSTART identifies occurrences and their exceptions. A timed DUE
    // can use a different named zone or UTC, including for its END alarms.
    final deadline = fields['DUE'];
    if (deadline == null) return null;
    var dueClock = clock;
    if (clock.kind.isAbsolute) {
      final date = parseDateLine(deadline.line);
      if (date == null || !date.kind.isAbsolute) return null;
      dueClock = OccurrenceClock.forSeries(
        source,
        localTimeZoneId,
        scheduledStart: date,
      );
    }
    final dueFields = dueClock.read(deadline);
    final first = clock.isDate && start == dueFields
        ? repairedDailyStart(source, task.uid)
        : start;
    final firstInstant = clock.instant(first);
    final due = dueClock.instant(dueFields);
    if (!due.isAfter(firstInstant)) return null;
    // Validate every addition before allowing even the first completion.
    // DTSTART must remain the first start, including across clock changes.
    final span = due.difference(firstInstant);
    for (final date in additions) {
      if (date.isBefore(first) || clock.instant(date).add(span).year > 9999) {
        return null;
      }
    }
    if (!clock.isDate) {
      for (final part in rule.toUpperCase().split(';')) {
        if (!part.startsWith('UNTIL=')) continue;
        final until = part.substring(6);
        if (until.length != (clock.kind == ICalDateKind.floating ? 15 : 16) ||
            parseCalendarFields(until) == null) {
          return null;
        }
      }
    }

    final completed = <DateTime, DateTime?>{};
    for (final lines in [source.todosBefore, source.todosAfter]) {
      for (final override in _overrides(lines)) {
        final id = clock.read(override['RECURRENCE-ID']);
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
    if (skipped.isEmpty && additions.isEmpty) return null;
    final trigger = source.reminderTriggerLine;
    DateTime? Function(Duration shift) reminderAt = (_) => null;
    if (trigger != null) {
      final alarm = parseContentLine(trigger);
      if (alarm == null) return null;
      final offset = CalendarDuration.tryParse(alarm.rawValue);
      if (offset != null) {
        if (!clock.isDate && !isValidRelativeTrigger(alarm)) return null;
        final end = alarm.parameter('RELATED')?.toUpperCase() == 'END';
        final anchor = end ? due : firstInstant;
        final zone = end ? dueClock.zone : clock.zone;
        reminderAt = (shift) {
          final at = anchor.add(shift);
          final reminder = clock.isDate
              ? dateAlarmInstant(at, alarm, localTimeZoneId: localTimeZoneId)
              : offset.addTo(at, zone: zone);
          return reminder ?? (throw _unsupported);
        };
      } else {
        // An absolute trigger fires only once (RFC 5545 §3.8.6.3).
        // Older all-day rows can already be projected with a bare UTC
        // trigger. Continue recognising them when restoring their master.
        if (!clock.isDate &&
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
      dueIsDateOnly: clock.isDate,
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
      clock,
      additions.toList()..sort(),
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
  final due = OccurrenceClock.date.read(fields['DUE']);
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
  nextRecurrence(start: first, rule: rule, dateOnly: true);
  return (
    start: OccurrenceClock.date.read(fields['DTSTART']),
    due: due,
    first: first,
    excluded: excluded,
    rule: rule,
    open:
        calendarTaskStatus(fields['STATUS']?.value) == TaskStatus.needsAction &&
        !fields.containsKey('COMPLETED'),
  );
}

// Merge sorted RDATEs with the rule in calendar order. Only a rule start
// can advance its cursor or consume COUNT. A start in both sets occurs once.
Iterable<DateTime> _occurrenceStarts(
  DateTime first,
  String rule,
  OccurrenceClock clock,
  List<DateTime> additions,
) sync* {
  var index = 0;
  var steps = 0;
  void countStep() {
    if (++steps > _maxSteps) throw _unsupported;
  }

  ({DateTime start, String rule})? occurrence = (start: first, rule: rule);
  while (occurrence != null || index < additions.length) {
    // Bound expansion even for stale pending starts or large exclusion sets.
    countStep();
    if (occurrence == null ||
        index < additions.length &&
            additions[index].isBefore(occurrence.start)) {
      yield additions[index++];
      continue;
    }
    if (index < additions.length && additions[index] == occurrence.start) {
      index++;
    }
    yield occurrence.start;
    occurrence = clock.next(
      occurrence.start,
      occurrence.rule,
      onGap: countStep,
    );
  }
}

_Projection _locate(
  Task master,
  DateTime first,
  OccurrenceClock clock,
  List<DateTime> additions,
  Set<DateTime> skipped,
  Map<DateTime, DateTime?> completed,
  DateTime? Function(Duration shift) reminderAt, {
  required DateTime? target,
  required bool findNext,
}) {
  final consumed = <String>[];
  final firstInstant = clock.instant(first);
  Task display(DateTime day, {DateTime? pending}) {
    // DUE preserves the exact elapsed duration, including on a DST boundary.
    final shift = clock.instant(day).difference(firstInstant);
    final due = master.dueAt!.add(shift);
    if (due.year > 9999) throw _unsupported;
    return master.copyWith(
      dueAt: due,
      dueIsDateOnly: master.dueIsDateOnly,
      reminderAt: reminderAt(shift),
      pendingRepeatStart: pending,
    );
  }

  Task? current;
  var last = first;
  final starts = _occurrenceStarts(
    first,
    master.recurrenceRule!,
    clock,
    additions,
  );
  for (final day in starts) {
    last = day;
    if (skipped.contains(day)) continue;
    final instant = clock.instant(day);
    if (current != null) {
      return (
        master: master,
        current: current,
        next: display(day, pending: instant),
        exhausted: false,
        consumed: consumed,
      );
    }
    if (target != null && instant.isBefore(target)) {
      consumed.add(clock.exclusion(day));
      continue;
    }
    if (target != null && instant != target) throw _unsupported;
    current = display(day, pending: target);
    if (!findNext) break;
  }
  final exhausted = current == null;
  if (exhausted) {
    if (target != null) throw _unsupported;
    current = display(last).copyWith(
      status: TaskStatus.completed,
      completedAt: completed[last],
      clearReminderAt: true,
    );
  }
  return (
    master: master,
    current: current,
    next: null,
    exhausted: exhausted,
    consumed: consumed,
  );
}

/// RRULE steps and exception identities are calendar fields. Only convert to
/// instants when comparing deadlines, pending starts or a UTC UNTIL.
class OccurrenceClock {
  const OccurrenceClock._(this.kind, {this.tzid, this.zone});

  static const date = OccurrenceClock._(ICalDateKind.date);

  factory OccurrenceClock.forSeries(
    SourceCalendarParts source,
    String? device, {
    ICalDateLine? scheduledStart,
  }) {
    final line = source.dtstartLine;
    final start = scheduledStart ?? (line == null ? null : parseDateLine(line));
    if (start == null) throw _unsupported;
    final id = start.tzid;
    if (start.kind == ICalDateKind.zoned && id != null) {
      return OccurrenceClock._(
        start.kind,
        tzid: id,
        zone: source.resolveZone(id) ?? (throw _unsupported),
      );
    }
    if (id != null) throw _unsupported;
    if (start.kind == ICalDateKind.floating) {
      final name = device ?? detectDeviceTimeZoneId();
      if (name == null && DateTime.now().timeZoneOffset != Duration.zero) {
        throw _unsupported;
      }
      return OccurrenceClock._(
        start.kind,
        zone: resolveCalendarZone(name ?? 'UTC') ?? (throw _unsupported),
      );
    }
    return OccurrenceClock._(start.kind);
  }

  final ICalDateKind kind;
  final String? tzid;
  final tz.Location? zone;

  bool get isDate => kind == ICalDateKind.date;

  DateTime? tryInstant(DateTime fields) =>
      zone == null ? fields : calendarInstant(zone!, fields);

  DateTime instant(DateTime fields) =>
      tryInstant(fields) ?? (throw _unsupported);

  /// Generated local times in a gap are absent from the recurrence set
  /// (RFC 5545 §3.3.10). Advance the cursor but keep the same COUNT until
  /// there is a real start. Charge skipped candidates to the projection
  /// limit too, so a large set of exclusions cannot multiply the work.
  ({DateTime start, String rule})? next(
    DateTime cursor,
    String rule, {
    void Function()? onGap,
  }) {
    for (var step = 0; step < _maxSteps; step++) {
      final next = nextRecurrence(
        start: cursor,
        rule: rule,
        dateOnly: isDate,
        toUtc: zone == null ? null : tryInstant,
      );
      if (next == null || tryInstant(next.start) != null) return next;
      onGap?.call();
      cursor = next.start;
    }
    throw _unsupported;
  }

  DateTime read(ICalContentLine? field, {String? value}) {
    final type = isDate ? 'DATE' : 'DATE-TIME';
    if (field == null ||
        field.parameter('TZID') != tzid ||
        field.hasRepeatedParameter('TZID') ||
        field.parameter('RANGE') != null ||
        field.hasRepeatedParameter('VALUE') ||
        (field.parameter('VALUE') ?? type).toUpperCase() != type) {
      throw _unsupported;
    }
    final raw = value ?? field.rawValue;
    if ((raw.length == 8) != isDate ||
        raw.endsWith('Z') != (kind == ICalDateKind.utc)) {
      throw _unsupported;
    }
    return parseCalendarFields(raw) ?? (throw _unsupported);
  }

  String exclusion(DateTime fields) {
    final value = formatFloatingDateTime(fields);
    return switch (kind) {
      ICalDateKind.date => 'EXDATE;VALUE=DATE:${value.substring(0, 8)}',
      ICalDateKind.utc => 'EXDATE:${value}Z',
      ICalDateKind.floating => 'EXDATE:$value',
      ICalDateKind.zoned =>
        'EXDATE;TZID=${encodeICalendarParameter(tzid!)}:$value',
    };
  }
}

DateTime _utcTime(ICalContentLine field) {
  if (!field.rawValue.endsWith('Z')) throw _unsupported;
  return parseCalendarFields(field.rawValue) ?? (throw _unsupported);
}

Map<String, ICalContentLine> _fields(
  List<String> lines, {
  Set<DateTime>? excluded,
  Set<DateTime>? added,
  OccurrenceClock clock = OccurrenceClock.date,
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
      case 'EXDATE' || 'RDATE':
        final isAddition = field.name == 'RDATE';
        final dates = isAddition ? added : excluded;
        if (dates == null ||
            isAddition && clock.isDate && field.parameter('VALUE') == null) {
          throw _unsupported;
        }
        for (final value in field.rawValue.split(',')) {
          dates.add(clock.read(field, value: value));
          if (isAddition && dates.length > _maxSteps) throw _unsupported;
        }
      case 'EXRULE' || 'DURATION':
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
