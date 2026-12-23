import 'dart:convert';

import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_task_status.dart';
import 'package:sqlite3/sqlite3.dart';

/// Restore task status without changing sync state, revision or the original
/// calendar. A queued notes edit must not overwrite a previously unknown state.
void repairCalDavStatuses(Database db) {
  // Bound the number of full calendar resources held during an upgrade.
  var after = 0;
  while (true) {
    final rows = db.select(
      '''
SELECT rowid, local_id, uid, status, source_calendar_data, source_todo_index,
       pending_repeat_start, conflict_data
FROM tasks WHERE rowid > ? AND (
  (status = 'needsAction' AND source_calendar_data IS NOT NULL) OR
  conflict_data IS NOT NULL
) ORDER BY rowid LIMIT 128
''',
      [after],
    );
    if (rows.isEmpty) return;
    for (final row in rows) {
      after = row['rowid'] as int;
      final status = _recover(row);
      if (status != null) {
        db.execute('UPDATE tasks SET status = ? WHERE local_id = ?', [
          status.name,
          row['local_id'],
        ]);
      }
      final conflict = row['conflict_data'];
      if (conflict is! String) continue;
      try {
        final draft = jsonDecode(conflict);
        if (draft is! Map<String, Object?> || draft['uid'] != row['uid']) {
          continue;
        }
        final draftStatus = _recover(draft);
        if (draftStatus == null) continue;
        draft['status'] = draftStatus.name;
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

TaskStatus? _recover(Map<String, Object?> row) {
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
