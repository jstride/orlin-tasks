import 'dart:convert';

import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_duration.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_task_status.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:sqlite3/sqlite3.dart';

/// Repair cached fields and conflict drafts in a single pass. The server
/// calendar, validators, timestamps and queued operations stay untouched.
Set<String> repairCalDavCache(
  Database db, {
  required String previousZone,
  required String currentZone,
}) {
  final restoreStatuses = db.userVersion < 4;
  final legacyActions = db.userVersion < 5;
  final legacyZones = db.userVersion < 7;
  // Versions before 7 substituted the host clock for unknown names. Only
  // v7 left these values unreadable. Earlier nulls can be deliberate clears.
  final recoverAliases = db.userVersion == 7;
  final travelled = db.userVersion >= 6 && previousZone != currentZone;
  _Times? recoverTimes(Map<String, Object?> row) => _recoverTimes(
    row,
    legacyActions: legacyActions,
    legacyZones: legacyZones,
    recoverAliases: recoverAliases,
    travelled: travelled,
    previousZone: previousZone,
    currentZone: currentZone,
  );
  final changed = <String>{};
  if (travelled) {
    // A date-only task can have a local fallback alert even without a VALARM
    // or a server copy. The calendar date itself must remain unchanged.
    final allDay = db.select('''
SELECT local_id FROM tasks WHERE due_is_date_only = 1 AND due_at IS NOT NULL
  AND status != 'completed' AND sync_status != 'pendingDelete'
''');
    changed.addAll(allDay.map((row) => row['local_id'] as String));
  }
  // Bound the number of full calendar resources held during an upgrade.
  var after = 0;
  while (true) {
    final rows = db.select(
      '''
SELECT rowid, local_id, account_id, uid, status, sync_status, reminder_at,
       collection_id, title, created_at, updated_at, completed_at,
       due_at, due_is_date_only, recurrence_rule, pending_repeat_start,
       source_calendar_data, source_todo_index, conflict_data
FROM tasks WHERE rowid > ? AND (
  (source_calendar_data IS NOT NULL AND (
    ? OR (? AND reminder_at IS NOT NULL)
    OR (? AND due_at IS NOT NULL AND due_is_date_only = 0)
    OR (? AND source_calendar_data LIKE '%TZID%')
    OR (? AND (due_at IS NULL OR reminder_at IS NULL))
  ))
  OR conflict_data IS NOT NULL
)
ORDER BY rowid LIMIT 128
''',
      [
        after,
        legacyActions ? 1 : 0,
        previousZone != currentZone ? 1 : 0,
        travelled ? 1 : 0,
        legacyZones ? 1 : 0,
        recoverAliases ? 1 : 0,
      ],
    );
    if (rows.isEmpty) return Set.unmodifiable(changed);
    for (final row in rows) {
      after = row['rowid'] as int;
      final status = restoreStatuses ? _recoverStatus(row) : null;
      if (status != null) {
        db.execute('UPDATE tasks SET status = ? WHERE local_id = ?', [
          status.name,
          row['local_id'],
        ]);
      }
      final times = recoverTimes(row);
      if (times != null) {
        db.execute(
          'UPDATE tasks SET due_at = ?, reminder_at = ?, '
          'pending_repeat_start = ? WHERE local_id = ?',
          [times.due, times.reminder, times.pending, row['local_id']],
        );
        changed.add(row['local_id'] as String);
      }
      final conflict = row['conflict_data'];
      if (conflict is! String) continue;
      try {
        final draft = jsonDecode(conflict);
        if (draft is! Map<String, Object?> ||
            draft['uid'] != row['uid'] ||
            draft['account_id'] != row['account_id']) {
          continue;
        }
        final draftStatus = restoreStatuses ? _recoverStatus(draft) : null;
        final draftTimes = recoverTimes(draft);
        if (draftStatus == null && draftTimes == null) continue;
        if (draftStatus != null) draft['status'] = draftStatus.name;
        if (draftTimes != null) {
          if (draft.containsKey('due_at')) draft['due_at'] = draftTimes.due;
          if (draftTimes.pending != null) {
            draft['pending_repeat_start'] = draftTimes.pending;
          }
          draft['reminder_at'] = draftTimes.reminder;
        }
        db.execute('UPDATE tasks SET conflict_data = ? WHERE local_id = ?', [
          jsonEncode(draft),
          row['local_id'],
        ]);
      } on FormatException {
        // Leave an unreadable draft intact for recovery.
      }
    }
  }
}

TaskStatus? _recoverStatus(Map<String, Object?> row) {
  final data = row['source_calendar_data'];
  final index = row['source_todo_index'];
  final uid = row['uid'];
  if (row['status'] != TaskStatus.needsAction.name ||
      row['pending_repeat_start'] != null ||
      uid is! String ||
      data is! String ||
      (index != null && index is! int)) {
    return null;
  }
  return legacyCalendarStatus(data, uid, index as int?);
}

typedef _Times = ({String? due, String? reminder, String? pending});

/// Only replace values that still match the old interpretation. A null
/// reminder in the result withdraws a legacy non-DISPLAY alarm.
_Times? _recoverTimes(
  Map<String, Object?> row, {
  required bool legacyActions,
  required bool legacyZones,
  required bool recoverAliases,
  required bool travelled,
  required String previousZone,
  required String currentZone,
}) {
  final data = row['source_calendar_data'];
  final index = row['source_todo_index'];
  final uid = row['uid'];
  final cached = row['reminder_at'];
  final due = row['due_at'];
  final pending = row['pending_repeat_start'];
  if (data is! String ||
      uid is! String ||
      uid.trim().isEmpty ||
      !row.containsKey('reminder_at') ||
      (index != null && index is! int) ||
      (due != null && due is! String) ||
      (cached != null && cached is! String) ||
      (pending != null && (legacyActions || pending is! String)) ||
      row['sync_status'] == TaskSyncStatus.pendingDelete.name) {
    return null;
  }
  try {
    final source = SourceCalendarParts.parse(data, todoIndex: index as int?);
    final siblings =
        source.todosBefore.isNotEmpty || source.todosAfter.isNotEmpty;
    if (index == null && siblings) return null;
    final fields = source.properties
        .map(parseContentLine)
        .whereType<ICalContentLine>()
        .toList();
    ICalContentLine? unique(String name) {
      final matches = fields.where((field) => field.name == name);
      if (matches.isEmpty) return null;
      return matches.singleOrNull ??
          (throw const FormatException('Ambiguous cached property.'));
    }

    if (unique('UID')?.value != uid) return null;
    final start = unique('DTSTART');
    final deadline = unique('DUE');
    bool floating(ICalContentLine? field) =>
        travelled &&
        field != null &&
        field.parameter('TZID') == null &&
        field.rawValue.length == 15 &&
        parseDateLine(field.line)?.kind == ICalDateKind.floating &&
        parseCalendarFields(field.rawValue) != null;
    bool newlyReadable(ICalContentLine? field) {
      final id = field?.parameter('TZID');
      return recoverAliases &&
          id != null &&
          !source.timezones.any((zone) => zone.tzid == id) &&
          isNewCalendarZoneId(id);
    }

    final missingDue = due == null && newlyReadable(deadline);
    final trigger = source.reminderTriggerLine;
    final alarm = trigger == null ? null : parseContentLine(trigger);
    final relatedToDue =
        alarm?.parameter('RELATED')?.toUpperCase() == 'END' && deadline != null;
    final missingAlarm =
        cached == null &&
        alarm != null &&
        parseCalDavDuration(alarm.value) != null &&
        (relatedToDue ? missingDue : newlyReadable(start));
    final dateAlarm =
        previousZone != currentZone &&
        (start?.value.length == 8 || deadline?.value.length == 8);
    final zoned =
        legacyZones &&
        (start?.parameter('TZID') != null ||
            deadline?.parameter('TZID') != null);
    final floatingDue = floating(deadline);
    final floatingTime = floatingDue || floating(start);
    // With no matching device zone, read floating clocks through the actual
    // host. Never substitute UTC or infer an earlier device's unknown offset.
    final localZone = currentZone.isEmpty ? null : currentZone;
    if (!legacyActions &&
        !dateAlarm &&
        !zoned &&
        !floatingTime &&
        !missingDue &&
        !missingAlarm) {
      return null;
    }

    final hasExclusions = siblings || fields.any((f) => f.name == 'EXDATE');
    var newDue = due as String?;
    if (zoned || floatingTime || missingDue || missingAlarm) {
      // A queued start can come from RDATE even with no exclusions.
      // Check it against the series and recalculate the projected deadline.
      // Keep the usual path for rows still showing the original master.
      if (floatingDue &&
          floating(start) &&
          (hasExclusions || fields.any((f) => f.name == 'RDATE')) &&
          newDue != null &&
          row['due_is_date_only'] != 1 &&
          row['recurrence_rule'] != null &&
          (pending != null ||
              calDavDueFromSource(source, floatingZoneId: previousZone) !=
                  DateTime.parse(newDue).toUtc())) {
        return _moveFloatingException(
          row,
          previousZone: previousZone,
          currentZone: currentZone,
        );
      }
      // A queued advance no longer has the dates in the source. Move
      // the pair together only for a verified floating series.
      if (pending != null) {
        if (!floatingDue ||
            !floating(start) ||
            due == null ||
            row['due_is_date_only'] == 1 ||
            row['recurrence_rule'] == null ||
            unique('RRULE') == null ||
            siblings) {
          return null;
        }
        return _moveFloatingAdvance(
          previousZone: previousZone,
          currentZone: currentZone,
          masterStart: parseCalendarFields(start!.value)!,
          masterDue: parseCalendarFields(deadline!.value)!,
          pending: DateTime.parse(pending as String).toUtc(),
          due: DateTime.parse(due).toUtc(),
          reminder: cached as String?,
          alarm: alarm,
        );
      }
      for (final field in [start, deadline].nonNulls) {
        final id = field.parameter('TZID');
        if (id == null) continue;
        if (field.hasRepeatedParameter('TZID') ||
            parseDateLine(field.line)?.kind != ICalDateKind.zoned ||
            parseCalendarFields(field.value) == null ||
            source.resolveZone(id) == null) {
          return null;
        }
      }
      if (missingDue) {
        // With no embedded definition the old reader could never present
        // this deadline. Preserve it even on queued, unrelated title edits.
        if (row['due_is_date_only'] == 1 || !row.containsKey('due_at')) {
          return null;
        }
        newDue = calDavDueFromSource(source)?.toUtc().toIso8601String();
        if (newDue == null) return null;
      } else if (floatingDue ||
          (zoned && deadline?.parameter('TZID') != null)) {
        if (newDue == null || row['due_is_date_only'] == 1) return null;
        final previous = calDavDueFromSource(
          source,
          legacyZones: legacyZones,
          floatingZoneId: previousZone,
        );
        final current = calDavDueFromSource(source, floatingZoneId: localZone);
        if (previous != DateTime.parse(newDue).toUtc() || current == null) {
          return null;
        }
        if (current != previous) newDue = current.toUtc().toIso8601String();
      }
    }

    var newReminder = cached as String?;
    if (newReminder != null ||
        missingAlarm ||
        (legacyActions && source.children.isNotEmpty)) {
      final shift = _dayShift(
        row,
        start: start?.value,
        deadline: deadline?.value,
        hasExclusions: hasExclusions,
      );
      if (shift == null) return null;
      final previous = calDavReminderFromSource(
        source,
        legacy: legacyActions,
        legacyZones: legacyZones,
        localTimeZoneId: previousZone,
        dayShift: shift,
      );
      final saved = newReminder == null
          ? null
          : DateTime.parse(newReminder).toUtc();
      if (previous == saved || missingAlarm) {
        final current = calDavReminderFromSource(
          source,
          dayShift: shift,
          localTimeZoneId: localZone,
        );
        if (current != saved && (legacyActions || current != null)) {
          newReminder = current?.toUtc().toIso8601String();
        }
      }
    }
    if (newDue == due && newReminder == cached) return null;
    return (due: newDue, reminder: newReminder, pending: pending as String?);
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  }
}

// A conflict draft comes from JSON. Validate it before using the same
// projector that checks whether a queued occurrence can be uploaded.
_Times? _moveFloatingException(
  Map<String, Object?> row, {
  required String previousZone,
  required String currentZone,
}) {
  String text(String key) {
    final value = row[key];
    if (value is String) return value;
    throw const FormatException('Incomplete cached task.');
  }

  DateTime? date(String key) =>
      row[key] == null ? null : DateTime.parse(text(key)).toUtc();
  final status = TaskStatus.values.asNameMap()[row['status']];
  final syncStatus = TaskSyncStatus.values.asNameMap()[row['sync_status']];
  if (status == null || syncStatus == null) return null;
  final cached = Task(
    localId: text('local_id'),
    accountId: text('account_id'),
    collectionId: text('collection_id'),
    uid: text('uid'),
    title: text('title'),
    status: status,
    createdAt: DateTime.parse(text('created_at')).toUtc(),
    updatedAt: DateTime.parse(text('updated_at')).toUtc(),
    completedAt: date('completed_at'),
    syncStatus: syncStatus,
    sourceCalendarData: text('source_calendar_data'),
    sourceTodoIndex: row['source_todo_index'] as int?,
    recurrenceRule: text('recurrence_rule'),
    dueAt: date('due_at'),
    reminderAt: date('reminder_at'),
    pendingRepeatStart: date('pending_repeat_start'),
  );
  final moved = reprojectFloatingExceptions(
    cached,
    previousZoneId: previousZone,
    currentZoneId: currentZone,
  );
  if (moved == null ||
      (moved.dueAt == cached.dueAt &&
          moved.pendingRepeatStart == cached.pendingRepeatStart &&
          moved.reminderAt == cached.reminderAt)) {
    return null;
  }
  return (
    due: moved.dueAt?.toUtc().toIso8601String(),
    pending: moved.pendingRepeatStart?.toUtc().toIso8601String(),
    reminder: moved.reminderAt == cached.reminderAt
        ? row['reminder_at'] as String?
        : moved.reminderAt?.toUtc().toIso8601String(),
  );
}

// Completing a floating repeat offline records two UTC instants. Validate
// the exact start-to-due interval used by advanceCalendarTask before moving
// its wall clocks. A subsequent manual deadline edit clears the advance.
_Times? _moveFloatingAdvance({
  required String previousZone,
  required String currentZone,
  required DateTime masterStart,
  required DateTime masterDue,
  required DateTime pending,
  required DateTime due,
  required String? reminder,
  required ICalContentLine? alarm,
}) {
  final before = resolveCalendarZone(previousZone);
  final after = resolveCalendarZone(currentZone);
  if (before == null || after == null || !due.isAfter(pending)) return null;
  final first = importedCalendarInstant(before, masterStart);
  final last = importedCalendarInstant(before, masterDue);
  if (!pending.isAfter(first) ||
      due.difference(pending) != last.difference(first)) {
    return null;
  }
  final start = calendarInstant(after, wallClockIn(before, pending));
  final end = calendarInstant(after, wallClockIn(before, due));
  if (start == null || end == null || !end.isAfter(start)) return null;
  var nextReminder = reminder;
  if (reminder != null && alarm != null) {
    final offset = CalendarDuration.tryParse(alarm.rawValue);
    final fromEnd = alarm.parameter('RELATED')?.toUpperCase() == 'END';
    if (offset != null &&
        offset.addTo(fromEnd ? due : pending, zone: before) ==
            DateTime.parse(reminder).toUtc()) {
      final moved = offset.addTo(fromEnd ? end : start, zone: after);
      if (moved == null) return null;
      nextReminder = moved.toUtc().toIso8601String();
    }
  }
  if (start == pending && end == due && nextReminder == reminder) return null;
  return (
    due: end.toUtc().toIso8601String(),
    reminder: nextReminder,
    pending: start.toUtc().toIso8601String(),
  );
}

// Exclusions and queued completions can show a later all-day occurrence.
// Only adjust a pending advance when both dates moved by the same days.
Duration? _dayShift(
  Map<String, Object?> row, {
  required String? start,
  required String? deadline,
  required bool hasExclusions,
}) {
  final pending = row['pending_repeat_start'];
  if (row['due_is_date_only'] != 1 ||
      row['recurrence_rule'] == null ||
      (pending == null && !hasExclusions)) {
    return pending == null ? Duration.zero : null;
  }
  final due = row['due_at'];
  if (due is! String || deadline == null || deadline.length != 8) return null;
  final master = parseCalendarFields(deadline);
  if (master == null) return null;
  final shift = DateTime.parse(due).toUtc().difference(master);
  if (shift.isNegative || shift != Duration(days: shift.inDays)) return null;
  if (pending is String) {
    if (start == null || start.length != 8 || shift == Duration.zero) {
      return null;
    }
    final masterStart = parseCalendarFields(start);
    if (masterStart == null ||
        DateTime.parse(pending).toUtc().difference(masterStart) != shift) {
      return null;
    }
  }
  return shift;
}
