import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/caldav_identity_repair.dart';
import 'package:sqlite3/sqlite3.dart';

const _list = 'https://example.test/dav/tasks/';
const _item = '${_list}one.ics';
const _now = '2026-12-16T10:00:00Z';

void main() {
  late Directory directory;
  late String path;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('orlin_mixed_ids_');
    path = '${directory.path}/tasks.sqlite';
    final db = AppDatabase.open(path);
    for (final account in ['a', 'b']) {
      db.raw.execute(
        'INSERT INTO accounts(account_id, display_name, server_url, created_at, updated_at) VALUES (?, ?, ?, ?, ?)',
        [account, account, _list, _now, _now],
      );
    }
    db.close();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  void seed({
    String legacy = 'synced',
    String scoped = 'synced',
    String otherUid = 'one',
  }) {
    final db = sqlite3.open(path);
    try {
      // Reproduce a v1 cache after the previous build independently synced
      // the same server URLs. The other account intentionally shares both.
      db.userVersion = 1;
      for (final prefix in ['', 'a|', 'b|']) {
        final owner = prefix == 'b|' ? 'b' : 'a';
        db.execute(
          '''
INSERT INTO task_collections(collection_id,account_id,collection_url,display_name,sync_token,ctag)
VALUES (?,?,?,?,'token','tag')
''',
          ['$prefix$_list', owner, _list, 'Tasks'],
        );
        db.execute(
          '''
INSERT INTO tasks(local_id,account_id,collection_id,remote_uri,uid,etag,title,status,created_at,updated_at,sync_status,source_calendar_data)
VALUES (?,?,?,?,?,?,?,'needsAction',?,?,?,?)
''',
          [
            '$prefix$_item',
            owner,
            '$prefix$_list',
            _item,
            prefix.isEmpty ? otherUid : 'one',
            '"${prefix}etag"',
            '${prefix}title',
            _now,
            _now,
            prefix.isEmpty ? legacy : (owner == 'a' ? scoped : 'synced'),
            '${prefix}body',
          ],
        );
      }
      db.execute(
        "INSERT INTO app_preferences VALUES ('tasks_default_collection_id',?,?)",
        [_list, _now],
      );
      db.execute(
        "INSERT INTO app_preferences VALUES ('hidden_task_collection_ids',?,?)",
        ['$_list\na|$_list', _now],
      );
    } finally {
      db.close();
    }
  }

  test('consolidates only equivalent keys, retains preferences and never queues a DELETE', () {
    seed();
    final before = sqlite3.open(path);
    before.execute('UPDATE tasks SET manual_order=5 WHERE local_id=?', [_item]);
    before.execute(
      'UPDATE task_collections SET color_custom_hue=45 WHERE collection_id=?',
      [_list],
    );
    before.close();
    for (var i = 0; i < 2; i++) {
      final cache = AppDatabase.open(path);
      final db = cache.raw;
      try {
        final lists = db.select(
          'SELECT * FROM task_collections ORDER BY account_id',
        );
        expect(lists, hasLength(2));
        expect(lists.first['collection_id'], 'a|$_list');
        expect(lists.first['color_custom_hue'], 45);
        expect(lists.first['sync_token'], isNull);
        expect(lists.first['ctag'], isNull);
        expect(lists.last['sync_token'], 'token');
        final tasks = db.select('SELECT * FROM tasks ORDER BY account_id');
        expect(tasks, hasLength(2));
        expect(tasks.first['local_id'], 'a|$_item');
        expect(tasks.first['manual_order'], 5);
        expect(tasks.first['source_calendar_data'], 'a|body');
        expect(tasks.last['local_id'], 'b|$_item');
        expect(tasks.every((r) => r['sync_status'] == 'synced'), isTrue);
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
        expect(
          db
              .select('SELECT preference_value FROM app_preferences')
              .map((r) => r.values.single),
          everyElement('a|$_list'),
        );
      } finally {
        cache.close();
      }
    }
  });

  for (final legacy in [true, false]) {
    test(
      'keeps pending operations, original validator and offline drafts (legacy $legacy)',
      () {
        seed(
          legacy: legacy ? 'pendingDelete' : 'synced',
          scoped: legacy ? 'synced' : 'pendingUpdate',
        );
        final db = sqlite3.open(path);
        db.execute(
          "UPDATE task_collections SET metadata_sync_status='pendingUpdate',display_name='Offline' WHERE collection_id=?",
          [_list],
        );
        db.execute(
          """
INSERT INTO tasks(local_id,account_id,collection_id,uid,title,status,created_at,updated_at,sync_status)
VALUES ('draft','a',?,'new','Unsent','needsAction',?,?,'pendingCreate')
""",
          [_list, _now, _now],
        );
        db.close();
        final cache = AppDatabase.open(path);
        addTearDown(cache.close);
        final saved = cache.raw.select(
          "SELECT * FROM tasks WHERE account_id='a' ORDER BY local_id",
        );
        expect(saved, hasLength(2));
        final edit = saved.first;
        final prefix = legacy ? '' : 'a|';
        expect(edit['sync_status'], legacy ? 'pendingDelete' : 'pendingUpdate');
        expect(edit['local_id'], 'a|$_item');
        expect(edit['etag'], '"${prefix}etag"');
        expect(edit['source_calendar_data'], '${prefix}body');
        expect(saved.last['collection_id'], 'a|$_list');
        expect(saved.last['sync_status'], 'pendingCreate');
        final list = cache.raw
            .select("SELECT * FROM task_collections WHERE account_id='a'")
            .single;
        expect(list['display_name'], 'Offline');
        expect(list['metadata_sync_status'], 'pendingUpdate');
        expect(cache.raw.select('pragma foreign_key_check'), isEmpty);
      },
    );
  }

  for (final differentUid in [true, false]) {
    test(
      'rolls back ambiguous pairs instead of discarding either row (UID mismatch $differentUid)',
      () {
        seed(
          legacy: 'pendingUpdate',
          scoped: differentUid ? 'synced' : 'pendingDelete',
          otherUid: differentUid ? 'unrelated' : 'one',
        );
        expect(
          () => AppDatabase.open(path),
          throwsA(isA<CalDavCacheConflict>()),
        );
        final db = sqlite3.open(path);
        addTearDown(db.close);
        expect(db.select('SELECT * FROM tasks'), hasLength(3));
        expect(db.select('SELECT * FROM task_collections'), hasLength(3));
        expect(db.userVersion, 1);
      },
    );
  }

  test('retains a conflict draft and blocks legacy edits until resolution', () {
    seed();
    final before = sqlite3.open(path);
    final draft =
        Map<String, Object?>.of(
            before.select('SELECT * FROM tasks WHERE local_id=?', [
              _item,
            ]).single,
          )
          ..['remote_collection_id'] = _list
          ..['title'] = 'Offline'
          ..['sync_status'] = 'pendingUpdate';
    before.execute('UPDATE tasks SET conflict_data=? WHERE local_id=?', [
      jsonEncode(draft),
      _item,
    ]);
    before.close();

    final cache = AppDatabase.open(path);
    addTearDown(cache.close);
    final db = cache.raw;
    final task = db.select('SELECT * FROM tasks WHERE account_id=?', [
      'a',
    ]).single;
    final saved =
        jsonDecode(task['conflict_data'] as String) as Map<String, Object?>;
    expect(task['sync_status'], 'syncConflict');
    expect(saved['title'], 'Offline');
    expect(saved['local_id'], 'a|$_item');
    expect(saved['collection_id'], 'a|$_list');
    expect(saved['remote_collection_id'], 'a|$_list');
    expect(saved['remote_uri'], _item);
    expect(
      () => db.execute(
        "UPDATE tasks SET sync_status='pendingDelete' WHERE account_id='a'",
      ),
      throwsA(isA<SqliteException>()),
    );
  });

  test('rolls back when both list copies have unsent metadata', () {
    seed();
    final before = sqlite3.open(path);
    before.execute(
      "UPDATE task_collections SET metadata_sync_status='pendingUpdate' WHERE account_id='a'",
    );
    before.close();
    expect(() => AppDatabase.open(path), throwsA(isA<CalDavCacheConflict>()));
    final db = sqlite3.open(path);
    addTearDown(db.close);
    expect(db.select('SELECT * FROM tasks'), hasLength(3));
    expect(db.select('SELECT * FROM task_collections'), hasLength(3));
  });

  test(
    'a previous binary cannot recreate an unscoped list or task after repair',
    () {
      seed();
      final cache = AppDatabase.open(path);
      addTearDown(cache.close);
      final db = cache.raw;
      expect(
        () => db.execute(
          """
INSERT INTO task_collections(collection_id, account_id,display_name,collection_url)
VALUES (?, 'a', 'Tasks', ?)
""",
          [_list, _list],
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => db.execute(
          """
INSERT INTO tasks(local_id,account_id,collection_id,remote_uri,uid,title,status,created_at,updated_at,sync_status)
VALUES (?, 'a', ?, ?, 'one', 'Old', 'needsAction', ?, ?, 'synced')
""",
          [_item, 'a|$_list', _item, _now, _now],
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(db.select('SELECT * FROM tasks'), hasLength(2));
    },
  );
}
