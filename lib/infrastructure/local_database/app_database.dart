import 'dart:io';

import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/local_database/caldav_cache_repair.dart';
import 'package:orlin_tasks/infrastructure/local_database/caldav_description_repair.dart';
import 'package:orlin_tasks/infrastructure/local_database/caldav_identity_repair.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

class AppDatabase {
  AppDatabase._(this._database, {String? localTimeZoneId})
    : _localTimeZoneId =
          localTimeZoneId ??
          cacheTimeZoneId(
            detectDeviceTimeZoneId(),
            DateTime.now().timeZoneOffset,
          ) {
    try {
      _migrate();
    } on Object {
      _database.close();
      rethrow;
    }
  }

  factory AppDatabase.open(String path, {String? localTimeZoneId}) {
    return AppDatabase._(sqlite3.open(path), localTimeZoneId: localTimeZoneId);
  }

  factory AppDatabase.inMemory() {
    return AppDatabase._(sqlite3.openInMemory());
  }

  static Future<AppDatabase> openDefault() async {
    final directory = await getApplicationSupportDirectory();
    if (!directory.existsSync()) {
      directory.createSync(recursive: true);
    }

    final path = '${directory.path}${Platform.pathSeparator}orlin_tasks.sqlite';
    return AppDatabase.open(path);
  }

  final Database _database;
  static const _version = 8;
  String _localTimeZoneId;
  String get localTimeZoneId => _localTimeZoneId;

  Database get raw => _database;

  /// Available only during the upgrade session. A later login may reuse a
  /// URL, so never infer ownership of old reminders from current URLs alone.
  Map<String, String> get legacyReminderIds => _legacyReminderIds;
  Map<String, String> _legacyReminderIds = const {};

  /// Recheck pending alerts after a cache upgrade or a device zone change.
  Set<String> get repairedReminderIds => _repairedReminderIds;
  Set<String> _repairedReminderIds = const {};

  void close() {
    _database.close();
  }

  void _migrate() {
    _database
      ..execute('PRAGMA foreign_keys = ON')
      ..execute('''
CREATE TABLE IF NOT EXISTS accounts (
  account_id TEXT PRIMARY KEY,
  display_name TEXT NOT NULL,
  server_url TEXT NOT NULL,
  principal_url TEXT,
  home_set_url TEXT,
  is_enabled INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
)
''')
      ..execute('''
CREATE TABLE IF NOT EXISTS task_collections (
  collection_id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  display_name TEXT NOT NULL,
  collection_url TEXT NOT NULL,
  calendar_color_hex TEXT,
  color_palette_key TEXT,
  color_custom_hue REAL,
  sync_token TEXT,
  ctag TEXT,
  last_synced_at TEXT,
  metadata_sync_status TEXT NOT NULL DEFAULT 'synced',
  FOREIGN KEY(account_id) REFERENCES accounts(account_id) ON DELETE CASCADE
)
''')
      ..execute('''
CREATE TABLE IF NOT EXISTS tasks (
  local_id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  collection_id TEXT NOT NULL,
  remote_uri TEXT,
  remote_collection_id TEXT,
  uid TEXT NOT NULL,
  etag TEXT,
  title TEXT NOT NULL,
  description TEXT,
  status TEXT NOT NULL,
  due_at TEXT,
  reminder_at TEXT,
  recurrence_rule TEXT,
  repeat_start_date TEXT,
  pending_repeat_start TEXT,
  priority INTEGER,
  completed_at TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  last_synced_at TEXT,
  last_pushed_at_ms INTEGER,
  manual_order INTEGER,
  source_calendar_data TEXT,
  source_todo_index INTEGER DEFAULT 0,
  conflict_data TEXT,
  sync_status TEXT NOT NULL,
  storage_blocked INTEGER NOT NULL DEFAULT 0,
  delete_paused INTEGER NOT NULL DEFAULT 0,
  write_rejection TEXT,
  FOREIGN KEY(account_id) REFERENCES accounts(account_id) ON DELETE CASCADE,
  FOREIGN KEY(collection_id) REFERENCES task_collections(collection_id) ON DELETE CASCADE
)
''')
      ..execute('''
CREATE INDEX IF NOT EXISTS tasks_account_collection_index
ON tasks(account_id, collection_id)
''')
      ..execute('''
CREATE TABLE IF NOT EXISTS task_move_copies (
  local_id TEXT PRIMARY KEY REFERENCES tasks(local_id) ON DELETE CASCADE,
  account_id TEXT NOT NULL,
  uid TEXT NOT NULL,
  source_uri TEXT NOT NULL,
  source_etag TEXT NOT NULL,
  collection_id TEXT NOT NULL,
  target_uri TEXT NOT NULL,
  target_etag TEXT NOT NULL,
  UNIQUE(account_id, target_uri)
)
''')
      ..execute('''
CREATE TRIGGER IF NOT EXISTS invalidate_task_move_copy AFTER UPDATE ON tasks
WHEN OLD.sync_status IN ('pendingUpdate', 'syncError') AND (
  NEW.sync_status NOT IN ('pendingUpdate', 'syncError') OR
  NEW.account_id != OLD.account_id OR NEW.uid != OLD.uid OR
  NEW.collection_id != OLD.collection_id OR NEW.remote_uri IS NOT OLD.remote_uri OR
  NEW.etag IS NOT OLD.etag
)
BEGIN
  DELETE FROM task_move_copies WHERE local_id = OLD.local_id;
END
''')
      ..execute('''
CREATE TABLE IF NOT EXISTS app_preferences (
  preference_key TEXT PRIMARY KEY,
  preference_value TEXT NOT NULL,
  updated_at TEXT NOT NULL
)
''');

    _addDueIsDateOnlyColumn();
    _addColumnIfMissing('tasks', 'reminder_at', 'TEXT');
    _addColumnIfMissing('tasks', 'recurrence_rule', 'TEXT');
    _addColumnIfMissing('tasks', 'repeat_start_date', 'TEXT');
    _addColumnIfMissing('tasks', 'pending_repeat_start', 'TEXT');
    _addColumnIfMissing('tasks', 'priority', 'INTEGER');
    _addColumnIfMissing('tasks', 'manual_order', 'INTEGER');
    _addColumnIfMissing('tasks', 'last_pushed_at_ms', 'INTEGER');
    _addColumnIfMissing('tasks', 'source_calendar_data', 'TEXT');
    // Earlier versions read the first VTODO. Keep existing edits tied to it.
    // New writes always bind their own index, including an explicit null.
    _addColumnIfMissing('tasks', 'source_todo_index', 'INTEGER DEFAULT 0');
    _addColumnIfMissing('tasks', 'conflict_data', 'TEXT');
    _addColumnIfMissing(
      'tasks',
      'storage_blocked',
      'INTEGER NOT NULL DEFAULT 0',
    );
    _addColumnIfMissing('tasks', 'delete_paused', 'INTEGER NOT NULL DEFAULT 0');
    _addColumnIfMissing('tasks', 'write_rejection', 'TEXT');
    _addColumnIfMissing('tasks', 'remote_collection_id', 'TEXT');
    _addColumnIfMissing('task_collections', 'calendar_color_hex', 'TEXT');
    _addColumnIfMissing('task_collections', 'color_palette_key', 'TEXT');
    _addColumnIfMissing('task_collections', 'color_custom_hue', 'REAL');
    _addColumnIfMissing(
      'task_collections',
      'metadata_sync_status',
      "TEXT NOT NULL DEFAULT 'synced'",
    );
    _addColumnIfMissing('accounts', 'is_enabled', 'INTEGER NOT NULL DEFAULT 1');
    if (_database.userVersion > _version) return;
    _scopeRemoteIdsToAccounts();
    _repairCachedTasks(localTimeZoneId);
  }

  /// Keep the in-memory zone and the persisted projection in step. Repeated
  /// foreground checks in the same zone need no SQLite access.
  bool refreshTimeZone(String zone) {
    if (zone == localTimeZoneId || _database.userVersion > _version) {
      return false;
    }
    _repairCachedTasks(zone);
    _localTimeZoneId = zone;
    return true;
  }

  // A zone change can move floating clocks and relative DATE alarms even
  // when every ETag is unchanged.
  void _repairCachedTasks(String zone) {
    final version = _database.userVersion;
    var previousZone = 'UTC';
    if (version >= 6) {
      final marker = _database.select('SELECT zone_id FROM caldav_alarm_zone');
      previousZone = marker.single['zone_id'] as String;
      if (version == _version && previousZone == zone) return;
    }
    _database.execute('BEGIN IMMEDIATE');
    try {
      if (version == 2) repairCalDavDescriptions(_database);
      final changed = repairCalDavCache(
        _database,
        previousZone: previousZone,
        currentZone: zone,
      );
      _database
        ..execute('''
CREATE TABLE IF NOT EXISTS caldav_alarm_zone (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  zone_id TEXT NOT NULL
)
''')
        ..execute('INSERT OR REPLACE INTO caldav_alarm_zone VALUES (1, ?)', [
          zone,
        ])
        ..userVersion = _version
        ..execute('COMMIT');
      _repairedReminderIds = changed;
    } on Object {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Older databases keyed remote rows by href alone. Move all references
  /// together so an interrupted upgrade cannot strand a pending edit.
  void _scopeRemoteIdsToAccounts() {
    final version = _database.userVersion;
    if (version >= 2 &&
        _database.select('''
SELECT 1 FROM task_collections WHERE collection_id = collection_url
UNION ALL SELECT 1 FROM tasks WHERE local_id = remote_uri LIMIT 1
''').isEmpty) {
      return;
    }
    _database.execute('BEGIN IMMEDIATE');
    try {
      _database.execute('PRAGMA defer_foreign_keys = ON');
      final lists = _database.select(
        '''
SELECT collection_id, account_id || ? || collection_id AS scoped_id
FROM task_collections
WHERE collection_id = collection_url
''',
        [calDavIdSeparator],
      );
      final renamed = {
        for (final row in lists)
          row['collection_id'] as String: row['scoped_id'] as String,
      };
      final reminders = _database.select(
        '''
SELECT account_id || ? || local_id AS scoped_id, local_id FROM tasks
WHERE local_id = remote_uri AND (reminder_at IS NOT NULL OR due_at IS NOT NULL)
''',
        [calDavIdSeparator],
      );
      _legacyReminderIds = Map.unmodifiable({
        for (final row in reminders)
          row['scoped_id'] as String: row['local_id'] as String,
      });
      consolidateTaskAliases(_database);

      // A previous collision may have overwritten one account's list while
      // leaving its tasks. Recover a list for those tasks without copying the
      // other account's private metadata or sync markers.
      _database
        ..execute(
          '''
INSERT OR IGNORE INTO task_collections (collection_id, account_id, display_name, collection_url)
SELECT DISTINCT t.account_id || ? || c.collection_id, t.account_id, 'Tasks', c.collection_url
FROM tasks t JOIN task_collections c ON t.collection_id = c.collection_id
WHERE c.collection_id = c.collection_url AND t.account_id != c.account_id
''',
          [calDavIdSeparator],
        )
        ..execute(
          '''
UPDATE tasks SET collection_id = account_id || ? || collection_id
WHERE collection_id IN (
  SELECT collection_id FROM task_collections WHERE collection_id = collection_url
)
''',
          [calDavIdSeparator],
        )
        ..execute(
          '''
UPDATE tasks SET remote_collection_id = account_id || ? || remote_collection_id
WHERE remote_collection_id IN (
  SELECT collection_id FROM task_collections WHERE collection_id = collection_url
)
''',
          [calDavIdSeparator],
        );
      consolidateListAliases(_database);
      remapConflictDrafts(_database, renamed);
      _database
        ..execute(
          '''
UPDATE task_collections SET collection_id = account_id || ? || collection_id
WHERE collection_id = collection_url
''',
          [calDavIdSeparator],
        )
        ..execute(
          '''
UPDATE tasks SET local_id = account_id || ? || local_id
WHERE local_id = remote_uri
''',
          [calDavIdSeparator],
        )
        // Pending rows may have moved offline. Their old href is still the
        // best evidence of the original list until a fresh server read.
        ..execute('''
UPDATE tasks SET remote_collection_id = collection_id
WHERE remote_uri IS NOT NULL AND sync_status = 'synced' AND remote_collection_id IS NULL
''');

      // Both single-list and multi-list settings use newline-delimited IDs.
      final preferences = _database.select('''
SELECT preference_key, preference_value FROM app_preferences
WHERE preference_key IN (
  'tasks_default_collection_id', 'tasks_last_used_collection_id',
  'hidden_task_collection_ids', 'today_view_list_filter'
)
''');
      for (final row in preferences) {
        final old = row['preference_value'] as String;
        final next = old
            .split('\n')
            .map((id) => renamed[id] ?? id)
            .toSet()
            .join('\n');
        if (next != old) {
          _database.execute(
            'UPDATE app_preferences SET preference_value = ? WHERE preference_key = ?',
            [next, row['preference_key']],
          );
        }
      }
      guardScopedIdentities(_database);
      if (version < 2) _database.userVersion = 2;
      _database.execute('COMMIT');
    } on Object {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Adds `tasks.due_is_date_only` and works out its value for existing rows.
  ///
  /// Before this column, "date only" was guessed from a due time of exactly
  /// 00:00 UTC, which also caught a timed due that lands on midnight UTC (8am in
  /// Perth) and, in zones west of UTC, showed the wrong day. The one-time
  /// backfill keeps the old guess for rows with a midnight-UTC due, except where
  /// the cached server copy shows a timed DUE (`DUE:…T…` or `DUE;TZID=…`), which
  /// is evidence the guess was wrong. A row with no such evidence stays
  /// date-only, exactly as it was displayed before.
  void _addDueIsDateOnlyColumn() {
    final columns = _database.select('PRAGMA table_info(tasks)');
    if (columns.any((row) => row['name'] == 'due_is_date_only')) {
      return;
    }
    _database
      ..execute(
        'ALTER TABLE tasks ADD COLUMN due_is_date_only '
        'INTEGER NOT NULL DEFAULT 0',
      )
      ..execute(r'''
UPDATE tasks
SET due_is_date_only = 1
WHERE due_at IS NOT NULL
  AND substr(due_at, 12, 8) = '00:00:00'
  AND NOT (
    source_calendar_data IS NOT NULL
    AND (
      source_calendar_data LIKE '%' || char(10) || 'DUE;TZID=%'
      OR source_calendar_data LIKE '%' || char(10) || 'DUE:%T%'
      OR source_calendar_data LIKE '%' || char(10) || 'DUE;VALUE=DATE-TIME%'
    )
  )
''');
  }

  void _addColumnIfMissing(String table, String column, String type) {
    final columns = _database.select('PRAGMA table_info($table)');
    final exists = columns.any((row) => row['name'] == column);
    if (!exists) {
      _database.execute('ALTER TABLE $table ADD COLUMN $column $type');
    }
  }
}
