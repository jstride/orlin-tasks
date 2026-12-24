import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

typedef _OldRow = ({String id, String? dueAt, String? source});

String _todo(String uid, String dueLine) =>
    'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:$uid\r\n$dueLine\r\n'
    'END:VTODO\r\nEND:VCALENDAR\r\n';

void main() {
  late Directory directory;
  late String path;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('orlin_migration_test');
    path = '${directory.path}${Platform.pathSeparator}orlin_tasks.sqlite';
  });

  tearDown(() {
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
  });

  /// A database as it was before `due_is_date_only` existed.
  void createOldDatabase(List<_OldRow> rows) {
    final old = sqlite3.open(path)
      ..execute('''
CREATE TABLE tasks (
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
  sync_status TEXT NOT NULL
)
''');
    for (final row in rows) {
      old.execute(
        '''
INSERT INTO tasks (
  local_id, account_id, collection_id, uid, title, status, due_at,
  created_at, updated_at, source_calendar_data, sync_status
) VALUES (?, 'a', 'c', ?, ?, 'needsAction', ?, ?, ?, ?, 'synced')
''',
        [
          row.id,
          row.id,
          row.id,
          row.dueAt,
          '2026-06-23T09:00:00.000Z',
          '2026-06-23T09:00:00.000Z',
          row.source,
        ],
      );
    }
    old.close();
  }

  Future<Map<String, Task>> reopen() async {
    final database = AppDatabase.open(path);
    addTearDown(database.close);
    final result = await SqliteTaskRepository(database: database).loadTasks();
    final tasks = (result as Success<List<Task>>).value;
    return {for (final task in tasks) task.localId: task};
  }

  test('adding retry pauses keeps existing deletes queued', () async {
    createOldDatabase([(id: 'deleted', dueAt: null, source: null)]);
    // Recreate the previous cache with all data repairs already applied.
    final previous = AppDatabase.open(path);
    previous.raw
      ..execute('ALTER TABLE tasks DROP COLUMN storage_blocked')
      ..execute('ALTER TABLE tasks DROP COLUMN delete_paused')
      ..execute('ALTER TABLE tasks DROP COLUMN write_rejection')
      ..execute("UPDATE tasks SET sync_status = 'pendingDelete', etag = 'v1'");
    previous.close();

    final database = AppDatabase.open(path);
    addTearDown(database.close);
    final repository = SqliteTaskRepository(database: database);
    final queued = await repository.loadPendingSyncTasks();
    final task = (queued as Success<List<Task>>).value.single;
    expect(task.syncStatus, TaskSyncStatus.pendingDelete);
    expect(task.etag, 'v1');
    expect(task.storageBlocked, isFalse);
    expect(task.deletePaused, isFalse);
    expect(task.writeRejection, isNull);
    expect(
      (await repository.loadTasks() as Success<List<Task>>).value,
      isEmpty,
    );
  });

  test('a midnight-UTC due stays date-only, as it was displayed', () async {
    createOldDatabase([
      (id: 'midnight', dueAt: '2026-07-03T00:00:00.000Z', source: null),
      (id: 'morning', dueAt: '2026-07-03T01:00:00.000Z', source: null),
      (id: 'none', dueAt: null, source: null),
    ]);

    final tasks = await reopen();

    expect(tasks['midnight']!.dueIsDateOnly, isTrue);
    expect(tasks['morning']!.dueIsDateOnly, isFalse);
    expect(tasks['none']!.dueIsDateOnly, isFalse);
  });

  test(
    'the cached server copy shows a midnight due was really timed',
    () async {
      createOldDatabase([
        (
          // 08:00 in Perth is 00:00 UTC: the old guess got this one wrong.
          id: 'perth-8am',
          dueAt: '2026-07-03T00:00:00.000Z',
          source: _todo(
            'perth-8am',
            'DUE;TZID=Australia/Perth:20260703T080000',
          ),
        ),
        (
          id: 'utc-time',
          dueAt: '2026-07-03T00:00:00.000Z',
          source: _todo('utc-time', 'DUE:20260703T000000Z'),
        ),
        (
          id: 'real-date',
          dueAt: '2026-07-03T00:00:00.000Z',
          source: _todo('real-date', 'DUE;VALUE=DATE:20260703'),
        ),
      ]);

      final tasks = await reopen();

      expect(tasks['perth-8am']!.dueIsDateOnly, isFalse);
      expect(tasks['utc-time']!.dueIsDateOnly, isFalse);
      expect(tasks['real-date']!.dueIsDateOnly, isTrue);
    },
  );

  test('reopening does not redo the backfill', () async {
    createOldDatabase([
      (id: 'midnight', dueAt: '2026-07-03T00:00:00.000Z', source: null),
    ]);
    var tasks = await reopen();
    expect(tasks['midnight']!.dueIsDateOnly, isTrue);

    // The person later gives it a time at 00:00 UTC; opening the database again
    // must not flip it back to a date.
    AppDatabase.open(path)
      ..raw.execute(
        'UPDATE tasks SET due_is_date_only = 0 WHERE local_id = ?',
        ['midnight'],
      )
      ..close();

    tasks = await reopen();
    expect(tasks['midnight']!.dueIsDateOnly, isFalse);
  });
}
