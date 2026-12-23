import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

const _encoded =
    'text/html,%3Cbody%20id%3D%22calendar-item-body%22%3E'
    'Notes%20Added%3C%2Fbody%3E';
const _leaked = '$_encoded":Notes Added';
const _original = 'DESCRIPTION;ALTREP="data:$_encoded":Notes Added';
const _now = '2026-12-17T10:00:00Z';

String _todo(String line) =>
    'BEGIN:VTODO\r\nUID:item\r\n${foldContentLine(line)}\r\nEND:VTODO\r\n';

String _calendar(String todos) =>
    'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n${todos}END:VCALENDAR\r\n';

void main() {
  late Directory directory;
  late String path;
  late AppDatabase cache;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('orlin_description_');
    path = '${directory.path}/tasks.sqlite';
    cache = AppDatabase.open(path);
    cache.raw
      ..userVersion = 2
      ..execute('''
INSERT INTO accounts(account_id, display_name, server_url, created_at, updated_at)
VALUES ('a', 'Demo', 'https://example.test/', '$_now', '$_now')
''')
      ..execute('''
INSERT INTO task_collections(collection_id, account_id, display_name, collection_url)
VALUES ('c', 'a', 'Tasks', 'https://example.test/tasks/')
''');
  });

  tearDown(() {
    cache.close();
    directory.deleteSync(recursive: true);
  });

  void reopen() {
    cache.close();
    cache = AppDatabase.open(path);
  }

  void seed(
    String id, {
    required String? source,
    String notes = _leaked,
    String status = 'synced',
    String? conflict,
    int? index = 0,
  }) {
    cache.raw.execute(
      '''
INSERT INTO tasks(local_id, account_id, collection_id, uid, remote_uri, etag,
 title, description, status, created_at, updated_at, last_synced_at,
 source_calendar_data, source_todo_index, conflict_data, sync_status)
VALUES (?, 'a', 'c', 'item', ?, '"version"', 'Title', ?, 'needsAction',
 '$_now', '$_now', '$_now', ?, ?, ?, ?)
''',
      [
        id,
        'https://example.test/tasks/$id.ics',
        notes,
        source,
        index,
        conflict,
        status,
      ],
    );
  }

  Map<String, Map<String, Object?>> rows() => {
    for (final row in cache.raw.select('SELECT * FROM tasks'))
      row['local_id'] as String: Map<String, Object?>.of(row),
  };

  final original = _calendar(_todo(_original));
  final damaged = _calendar(
    _todo('DESCRIPTION:${_leaked.replaceFirst(',', r'\,')}'),
  );

  test('repairs only displayed notes from either matching source', () {
    seed('original', source: original);
    seed('damaged', source: damaged);
    seed(
      'selected',
      source: _calendar(_todo('DESCRIPTION:Other') + _todo(_original)),
      index: 1,
    );
    final expected = rows();
    for (final row in expected.values) {
      row['description'] = 'Notes Added';
    }
    reopen();
    expect(cache.raw.userVersion, 4);
    expect(rows(), expected);

    seed('later', source: original);
    reopen();
    expect(rows()['later']!['description'], _leaked);
  });

  test('skips unsent work, stored drafts and unconfirmed matches', () {
    for (final status in [
      'pendingCreate',
      'pendingUpdate',
      'pendingDelete',
      'syncError',
      'syncConflict',
    ]) {
      seed(status, source: original, status: status);
    }
    seed('draft', source: damaged, conflict: '{"description":"Draft"}');
    seed('absent', source: null);
    seed('bad', source: original.replaceAll('END:VTODO', 'END:VALARM'));
    seed('uid', source: original.replaceFirst('UID:item', 'UID:other'));
    seed('wrong-index', source: damaged, index: 2);
    seed('other-note', source: damaged, notes: '$_leaked edited');
    seed('other-uri', source: original.replaceFirst('Notes%20', 'Other%20'));
    seed('unrelated', source: _calendar(_todo('DESCRIPTION:Notes Added')));
    seed('legitimate', source: original, notes: 'Notes Added');
    seed(
      'nested',
      source: _calendar(_todo('BEGIN:VALARM\r\n$_original\r\nEND:VALARM')),
    );
    final before = rows();
    reopen();
    expect(rows(), before);
  });

  test('upgrades cached statuses and conflict copies without queuing edits', () {
    cache.raw.userVersion = 3;
    final pending = _calendar(_todo('STATUS;X-TEST=1:pending'));
    final failed = _calendar(_todo('STATUS:FAI\r\n LED'));
    final series = _calendar(_todo('STATUS:PENDING') + _todo('STATUS:FAILED'));
    seed('synced', source: pending);
    seed('offline', source: failed, status: 'pendingUpdate', notes: 'My edit');
    seed('selected', source: series, index: 1);
    seed('single', source: failed, index: null);
    final draft = rows()['offline']!;
    seed(
      'review',
      source: pending,
      status: 'syncConflict',
      conflict: jsonEncode(draft),
    );
    seed('ambiguous', source: series, index: null);
    seed('wrong', source: pending.replaceFirst('UID:item', 'UID:other'));
    seed('bad', source: pending.replaceFirst('END:VTODO', 'END:VALARM'));
    seed(
      'nested',
      source: _calendar(_todo('BEGIN:VALARM\r\nSTATUS:FAILED\r\nEND:VALARM')),
    );
    seed(
      'multiple',
      source: _calendar(_todo('STATUS:PENDING\r\nSTATUS:FAILED')),
    );
    seed('completed', source: failed, status: 'pendingUpdate');
    seed('advanced', source: pending, status: 'pendingUpdate');
    cache.raw
      ..execute(
        "UPDATE tasks SET status='completed' WHERE local_id='completed'",
      )
      ..execute(
        "UPDATE tasks SET pending_repeat_start='$_now' WHERE local_id='advanced'",
      );
    final expected = rows();
    expected['synced']!['status'] = 'pending';
    expected['offline']!['status'] = 'failed';
    expected['single']!['status'] = 'failed';
    expected['selected']!['status'] = 'failed';
    expected['review']!['status'] = 'pending';
    expected['review']!['conflict_data'] = jsonEncode({
      ...draft,
      'status': 'failed',
    });
    reopen();
    expect(cache.raw.userVersion, 4);
    expect(rows(), expected);
    seed('later', source: failed);
    reopen();
    expect(rows()['later']!['status'], 'needsAction');
  });

  test('does not modify a newer database version', () {
    cache.raw.userVersion = 5;
    seed('future', source: original);
    seed('future-status', source: _calendar(_todo('STATUS:FAILED')));
    final before = rows();
    reopen();
    expect(cache.raw.userVersion, 5);
    expect(rows(), before);
  });
}
