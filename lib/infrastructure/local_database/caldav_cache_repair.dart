import 'dart:convert';

import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_task_status.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:sqlite3/sqlite3.dart';

/// Repair cached fields and conflict drafts in a single pass. The server
/// calendar, validators, timestamps and queued operations stay untouched.
Set<String> repairCalDavCache(Database db, {required bool restoreStatuses}) {
  final changed = <String>{};
  // Bound the number of full calendar resources held during an upgrade.
  var after = 0;
  while (true) {
    final rows = db.select(
      '''
SELECT rowid, local_id, account_id, uid, status, sync_status, reminder_at,
       due_at, due_is_date_only, recurrence_rule, pending_repeat_start,
       source_calendar_data, source_todo_index, conflict_data
FROM tasks WHERE rowid > ? AND
  (source_calendar_data IS NOT NULL OR conflict_data IS NOT NULL)
ORDER BY rowid LIMIT 128
''',
      [after],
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
      final reminder = _recoverReminder(row);
      if (reminder != null) {
        db.execute('UPDATE tasks SET reminder_at = ? WHERE local_id = ?', [
          reminder.value,
          row['local_id'],
        ]);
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
        final draftReminder = _recoverReminder(draft);
        if (draftStatus == null && draftReminder == null) continue;
        if (draftStatus != null) draft['status'] = draftStatus.name;
        if (draftReminder != null) draft['reminder_at'] = draftReminder.value;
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

/// A missing result preserves the cached value. A null value withdraws an
/// alarm that older versions mistook for an editable DISPLAY reminder.
({String? value})? _recoverReminder(Map<String, Object?> row) {
  final data = row['source_calendar_data'];
  final index = row['source_todo_index'];
  final uid = row['uid'];
  final cached = row['reminder_at'];
  if (data is! String ||
      uid is! String ||
      uid.trim().isEmpty ||
      !row.containsKey('reminder_at') ||
      (index != null && index is! int) ||
      (cached != null && cached is! String) ||
      row['pending_repeat_start'] != null ||
      row['sync_status'] == TaskSyncStatus.pendingDelete.name) {
    return null;
  }
  try {
    final source = SourceCalendarParts.parse(data, todoIndex: index as int?);
    final siblings =
        source.todosBefore.isNotEmpty || source.todosAfter.isNotEmpty;
    if (index == null && siblings) return null;
    if (source.children.isEmpty && cached == null) return null;
    final fields = source.properties
        .map(parseContentLine)
        .whereType<ICalContentLine>();
    String? unique(String name) =>
        fields.where((field) => field.name == name).singleOrNull?.value;
    if (unique('UID') != uid) return null;

    // The cache can show a later all-day occurrence than the master when
    // earlier starts were excluded. Relative alarms follow that day.
    var shift = Duration.zero;
    if (row['due_is_date_only'] == 1 &&
        row['recurrence_rule'] != null &&
        (siblings || fields.any((field) => field.name == 'EXDATE'))) {
      final due = row['due_at'];
      final raw = unique('DUE');
      if (raw == null || raw.length != 8) return null;
      final master = parseCalendarFields(raw);
      if (due is! String || master == null) return null;
      shift = DateTime.parse(due).toUtc().difference(master);
      if (shift.isNegative || shift != Duration(days: shift.inDays)) {
        return null;
      }
    }
    final previous = calDavReminderFromSource(
      source,
      legacy: true,
      dayShift: shift,
    );
    final saved = cached == null
        ? null
        : DateTime.parse(cached as String).toUtc();
    if (previous != saved) return null;
    final current = calDavReminderFromSource(source, dayShift: shift);
    if (current == saved) return null;
    return (value: current?.toUtc().toIso8601String());
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  }
}
