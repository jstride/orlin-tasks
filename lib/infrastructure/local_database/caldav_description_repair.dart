import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:sqlite3/sqlite3.dart';

/// Repair the cached plain text only. Keep the original server object and
/// ETag together, and never queue a remote change as part of this migration.
void repairCalDavDescriptions(Database db) {
  final candidates = db.select('''
SELECT local_id, uid, description, source_calendar_data, source_todo_index
FROM tasks
WHERE sync_status = 'synced' AND conflict_data IS NULL
  AND description GLOB 'text/html,*' AND source_calendar_data IS NOT NULL
''');
  for (final row in candidates) {
    final data = row['source_calendar_data'];
    final index = row['source_todo_index'];
    if (data is! String || (index != null && index is! int)) continue;
    final recovered = confirmedBetterbirdCorrection(
      cached: row['description'] as String,
      calendarData: data,
      uid: row['uid'] as String,
      todoIndex: index as int?,
    );
    if (recovered == null) continue;
    db.execute(
      '''
UPDATE tasks SET description = ?
WHERE local_id = ? AND sync_status = 'synced' AND conflict_data IS NULL
''',
      [recovered, row['local_id']],
    );
  }
}
