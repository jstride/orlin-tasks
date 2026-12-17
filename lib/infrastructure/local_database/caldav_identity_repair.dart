import 'dart:convert';

import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:sqlite3/sqlite3.dart';

/// Both versions must survive if we cannot identify a disposable cache copy.
class CalDavCacheConflict implements Exception {
  const CalDavCacheConflict();
}

/// Run inside the key migration, before the ordinary URL-to-scoped rename.
/// A legacy build can populate the same cache again after the first upgrade.
void consolidateTaskAliases(Database db) {
  final aliases = db.select(
    '''
SELECT old.local_id AS old_id, scoped.local_id AS scoped_id,
       old.account_id = scoped.account_id AND old.remote_uri = scoped.remote_uri
         AND old.uid = scoped.uid AS same_object,
       old.sync_status != 'synced' OR old.conflict_data IS NOT NULL AS old_pending,
       scoped.sync_status != 'synced' OR scoped.conflict_data IS NOT NULL AS scoped_pending,
       old.manual_order AS old_order, scoped.manual_order AS scoped_order,
       old.collection_id AS old_list, scoped.collection_id AS scoped_list
FROM tasks old JOIN tasks scoped
  ON scoped.local_id = old.account_id || ? || old.local_id
WHERE old.local_id = old.remote_uri
''',
    [calDavIdSeparator],
  );
  if (aliases.isEmpty) return;

  final refresh = <String>{};
  final remove = db.prepare('''
DELETE FROM tasks WHERE local_id = ? AND sync_status = 'synced' AND conflict_data IS NULL
''');
  try {
    for (final pair in aliases) {
      final keepOld = pair['old_pending'] == 1;
      if (pair['same_object'] != 1 ||
          (keepOld && pair['scoped_pending'] == 1)) {
        throw const CalDavCacheConflict();
      }
      // Never transfer a validator from the clean copy to a pending write.
      // That would allow the old edit to overwrite a newer server revision.
      final keep = keepOld ? 'old' : 'scoped';
      final discard = keepOld ? 'scoped' : 'old';
      if (pair['${keep}_order'] == null && pair['${discard}_order'] != null) {
        db.execute('UPDATE tasks SET manual_order = ? WHERE local_id = ?', [
          pair['${discard}_order'],
          pair['${keep}_id'],
        ]);
      }
      remove.execute([pair['${discard}_id']]);
      if (db.updatedRows != 1) throw const CalDavCacheConflict();
      refresh.add(pair['scoped_list'] as String);
      refresh.add(pair['old_list'] as String);
    }
  } finally {
    remove.close();
  }
  for (final id in refresh) {
    db.execute(
      'UPDATE task_collections SET sync_token=NULL, ctag=NULL WHERE collection_id=?',
      [id],
    );
  }
}

/// Task foreign keys have already been remapped. Remove only the old list
/// shell and carry over unsent metadata, including the user's colour choice.
void consolidateListAliases(Database db) {
  final aliases = db.select(
    '''
SELECT old.*, scoped.collection_id AS scoped_id,
       scoped.metadata_sync_status AS scoped_status,
       scoped.account_id = old.account_id AND scoped.collection_url = old.collection_url AS same_list
FROM task_collections old JOIN task_collections scoped
  ON scoped.collection_id = old.account_id || ? || old.collection_id
WHERE old.collection_id = old.collection_url
''',
    [calDavIdSeparator],
  );
  for (final pair in aliases) {
    final keepOld = pair['metadata_sync_status'] != 'synced';
    if (pair['same_list'] != 1 ||
        (keepOld && pair['scoped_status'] != 'synced')) {
      throw const CalDavCacheConflict();
    }
    if (keepOld) {
      db.execute(
        '''
UPDATE task_collections SET display_name=?, calendar_color_hex=?, color_palette_key=?,
  color_custom_hue=?, metadata_sync_status=? WHERE collection_id=?
''',
        [
          pair['display_name'],
          pair['calendar_color_hex'],
          pair['color_palette_key'],
          pair['color_custom_hue'],
          pair['metadata_sync_status'],
          pair['scoped_id'],
        ],
      );
    } else if (pair['scoped_status'] == 'synced') {
      db.execute(
        '''
UPDATE task_collections SET color_palette_key=?, color_custom_hue=?
WHERE collection_id=? AND color_palette_key IS NULL AND color_custom_hue IS NULL
''',
        [
          pair['color_palette_key'],
          pair['color_custom_hue'],
          pair['scoped_id'],
        ],
      );
    }
    db.execute(
      'UPDATE task_collections SET sync_token=NULL, ctag=NULL WHERE collection_id=?',
      [pair['scoped_id']],
    );
    db.execute(
      '''
DELETE FROM task_collections WHERE collection_id=? AND metadata_sync_status=?
  AND NOT EXISTS (SELECT 1 FROM tasks WHERE collection_id=task_collections.collection_id)
''',
      [pair['collection_id'], pair['metadata_sync_status']],
    );
    if (db.updatedRows != 1) throw const CalDavCacheConflict();
  }
}

void remapConflictDrafts(Database db, Map<String, String> renamed) {
  final rows = db.select(
    'SELECT local_id, conflict_data FROM tasks WHERE conflict_data IS NOT NULL',
  );
  for (final row in rows) {
    final draft =
        jsonDecode(row['conflict_data'] as String) as Map<String, Object?>;
    final account = draft['account_id'] as String;
    for (final field in ['collection_id', 'remote_collection_id']) {
      final id = draft[field];
      if (id is String && renamed.containsKey(id)) {
        draft[field] = '$account$calDavIdSeparator$id';
      }
    }
    if (draft['remote_uri'] != null &&
        draft['local_id'] == draft['remote_uri']) {
      draft['local_id'] = '$account$calDavIdSeparator${draft['remote_uri']}';
    }
    // A legacy build can change the visible status without knowing about
    // conflict_data. Keep the draft out of the upload and deletion queues.
    db.execute(
      "UPDATE tasks SET conflict_data=?, sync_status='syncConflict' WHERE local_id=?",
      [jsonEncode(draft), row['local_id']],
    );
  }
}

/// Older binaries ignore user_version. Abort their snapshot transaction at
/// the first duplicate instead of letting them recreate a second key space.
void guardScopedIdentities(Database db) {
  db.execute('''
CREATE TRIGGER IF NOT EXISTS protect_conflict_drafts BEFORE UPDATE OF sync_status ON tasks
WHEN NEW.conflict_data IS NOT NULL AND NEW.sync_status != 'syncConflict'
BEGIN SELECT RAISE(ABORT, 'Resolve the saved conflict before editing this task.'); END
''');
  db.execute('''
CREATE TRIGGER IF NOT EXISTS protect_scoped_lists BEFORE INSERT ON task_collections
WHEN NEW.collection_id = NEW.collection_url AND EXISTS (
  SELECT 1 FROM task_collections
  WHERE collection_id = NEW.account_id || '$calDavIdSeparator' || NEW.collection_url
)
BEGIN SELECT RAISE(ABORT, 'This cache requires a newer version of Orlin Tasks.'); END
''');
  db.execute('''
CREATE TRIGGER IF NOT EXISTS protect_scoped_tasks BEFORE INSERT ON tasks
WHEN NEW.local_id = NEW.remote_uri AND EXISTS (
  SELECT 1 FROM tasks
  WHERE local_id = NEW.account_id || '$calDavIdSeparator' || NEW.remote_uri
)
BEGIN SELECT RAISE(ABORT, 'This cache requires a newer version of Orlin Tasks.'); END
''');
}
