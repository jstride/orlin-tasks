import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

class AppDatabase {
  AppDatabase._(this._database) {
    _migrate();
  }

  factory AppDatabase.open(String path) {
    return AppDatabase._(sqlite3.open(path));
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

  Database get raw => _database;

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
  uid TEXT NOT NULL,
  etag TEXT,
  title TEXT NOT NULL,
  description TEXT,
  status TEXT NOT NULL,
  due_at TEXT,
  reminder_at TEXT,
  recurrence_rule TEXT,
  priority INTEGER,
  completed_at TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  last_synced_at TEXT,
  manual_order INTEGER,
  source_calendar_data TEXT,
  sync_status TEXT NOT NULL,
  FOREIGN KEY(account_id) REFERENCES accounts(account_id) ON DELETE CASCADE,
  FOREIGN KEY(collection_id) REFERENCES task_collections(collection_id) ON DELETE CASCADE
)
''')
      ..execute('''
CREATE INDEX IF NOT EXISTS tasks_account_collection_index
ON tasks(account_id, collection_id)
''')
      ..execute('''
CREATE TABLE IF NOT EXISTS app_preferences (
  preference_key TEXT PRIMARY KEY,
  preference_value TEXT NOT NULL,
  updated_at TEXT NOT NULL
)
''');

    _addColumnIfMissing('tasks', 'reminder_at', 'TEXT');
    _addColumnIfMissing('tasks', 'recurrence_rule', 'TEXT');
    _addColumnIfMissing('tasks', 'priority', 'INTEGER');
    _addColumnIfMissing('tasks', 'manual_order', 'INTEGER');
    _addColumnIfMissing('tasks', 'source_calendar_data', 'TEXT');
    _addColumnIfMissing('task_collections', 'calendar_color_hex', 'TEXT');
    _addColumnIfMissing('task_collections', 'color_palette_key', 'TEXT');
    _addColumnIfMissing('task_collections', 'color_custom_hue', 'REAL');
    _addColumnIfMissing(
      'task_collections',
      'metadata_sync_status',
      "TEXT NOT NULL DEFAULT 'synced'",
    );
    _addColumnIfMissing('accounts', 'is_enabled', 'INTEGER NOT NULL DEFAULT 1');
  }

  void _addColumnIfMissing(String table, String column, String type) {
    final columns = _database.select('PRAGMA table_info($table)');
    final exists = columns.any((row) => row['name'] == column);
    if (!exists) {
      _database.execute('ALTER TABLE $table ADD COLUMN $column $type');
    }
  }
}
