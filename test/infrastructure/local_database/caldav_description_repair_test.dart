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

  void reopen({String? zone}) {
    cache.close();
    cache = AppDatabase.open(path, localTimeZoneId: zone);
  }

  void seed(
    String id, {
    required String? source,
    String notes = _leaked,
    String status = 'synced',
    String? conflict,
    String? reminder,
    int? index = 0,
  }) {
    cache.raw.execute(
      '''
INSERT INTO tasks(local_id, account_id, collection_id, uid, remote_uri, etag,
 title, description, status, created_at, updated_at, last_synced_at,
 source_calendar_data, source_todo_index, conflict_data, sync_status, reminder_at)
VALUES (?, 'a', 'c', 'item', ?, '"version"', 'Title', ?, 'needsAction',
 '$_now', '$_now', '$_now', ?, ?, ?, ?, ?)
''',
      [
        id,
        'https://example.test/tasks/$id.ics',
        notes,
        source,
        index,
        conflict,
        status,
        reminder,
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
    expect(cache.raw.userVersion, 7);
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
    expect(cache.raw.userVersion, 7);
    expect(rows(), expected);
    seed('later', source: failed);
    reopen();
    expect(rows()['later']!['status'], 'needsAction');
  });

  const display =
      'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Reminder\r\n'
      'TRIGGER;RELATED=END:-PT15M\r\nEND:VALARM\r\n';
  const email =
      'BEGIN:VALARM\r\nACTION:EMAIL\r\n'
      'TRIGGER;RELATED=END:-PT5M\r\nEND:VALARM\r\n';
  const oldTime = '2026-12-17T09:55:00Z';
  const newTime = '2026-12-17T09:45:00.000Z';
  String todo(String alarms) =>
      'BEGIN:VTODO\r\nUID:item\r\n'
      'DUE:20261217T100000Z\r\n${alarms}END:VTODO\r\n';
  final both = _calendar(todo(display + email));

  test('v5 repairs only proven stale alarms in the row and its draft', () {
    cache.raw.userVersion = 4;
    seed('moved', source: both, reminder: oldTime, status: 'pendingUpdate');
    seed('completed', source: both, reminder: oldTime, status: 'pendingUpdate');
    seed(
      'selected',
      source: _calendar(todo(email) + todo(display + email)),
      reminder: oldTime,
      index: 1,
    );
    seed(
      'unknown',
      source: both.replaceFirst('EMAIL', 'X-OTHER'),
      reminder: oldTime,
      index: null,
    );
    seed('previously-empty', source: both.replaceFirst('-PT5M', 'INVALID'));
    cache.raw
      ..execute(
        "UPDATE tasks SET remote_collection_id='old' WHERE local_id='moved'",
      )
      ..execute(
        "UPDATE tasks SET status='completed', completed_at='$_now' WHERE local_id='completed'",
      );
    final draft = rows()['moved']!;
    seed(
      'review',
      source: _calendar(todo(email)),
      reminder: oldTime,
      status: 'syncConflict',
      conflict: jsonEncode(draft),
    );
    seed(
      'draft-only',
      source: null,
      status: 'syncConflict',
      conflict: jsonEncode(draft),
    );
    final expected = rows();
    const corrected = {
      'moved',
      'completed',
      'selected',
      'unknown',
      'previously-empty',
    };
    for (final id in corrected) {
      expected[id]!['reminder_at'] = newTime;
    }
    expected['review']!['reminder_at'] = null;
    for (final id in ['review', 'draft-only']) {
      expected[id]!['conflict_data'] = jsonEncode({
        ...draft,
        'reminder_at': newTime,
      });
    }
    reopen();
    expect(cache.raw.userVersion, 7);
    expect(rows(), expected);
    expect(cache.repairedReminderIds, {...corrected, 'review'});

    seed('later', source: both, reminder: oldTime);
    reopen();
    expect(cache.repairedReminderIds, isEmpty);
    expect(rows()['later']!['reminder_at'], oldTime);
  });

  test('v5 preserves local changes and skips ambiguous alarm sources', () {
    cache.raw.userVersion = 4;
    // A v4 user may have reopened a previously failed task intentionally.
    // The alarm upgrade must not replay status repair on either copy.
    final failed = _calendar(_todo('STATUS:FAILED'));
    seed('reopened', source: failed, status: 'pendingUpdate');
    seed(
      'review',
      source: failed,
      status: 'syncConflict',
      conflict: jsonEncode(rows()['reopened']),
    );
    seed('cleared', source: both, status: 'pendingUpdate');
    seed('changed', source: both, reminder: _now, status: 'pendingUpdate');
    seed('deleted', source: both, reminder: oldTime, status: 'pendingDelete');
    seed('advanced', source: both, reminder: oldTime, status: 'pendingUpdate');
    cache.raw.execute(
      "UPDATE tasks SET pending_repeat_start='$_now' WHERE local_id='advanced'",
    );
    seed('bad-index', source: both, reminder: oldTime, index: 2);
    seed(
      'bad-uid',
      source: both.replaceFirst('UID:item', 'UID:other'),
      reminder: oldTime,
    );
    seed(
      'missing-index',
      source: _calendar(todo(display + email) + todo(email)),
      reminder: oldTime,
      index: null,
    );
    seed(
      'broken',
      source: both.replaceFirst('END:VALARM', 'END:VTODO'),
      reminder: oldTime,
    );
    seed('bad-date', source: both, reminder: 'invalid');
    seed('bad-draft', source: null, conflict: '{');
    final before = rows();
    reopen();
    expect(rows(), before);
    expect(cache.repairedReminderIds, isEmpty);
  });

  test(
    'upgrading from v4 repairs actions and projected dates across batches',
    () {
      cache.raw.userVersion = 4;
      final series = _calendar(
        'BEGIN:VTODO\r\nUID:item\r\nDTSTART;VALUE=DATE:20261216\r\n'
        'DUE;VALUE=DATE:20261217\r\nRRULE:FREQ=DAILY\r\n'
        'EXDATE;VALUE=DATE:20261216\r\n$display${email}END:VTODO\r\n',
      );
      for (var i = 0; i < 129; i++) {
        seed('series-$i', source: series, reminder: '2026-12-17T23:55:00Z');
      }
      cache.raw.execute('''
UPDATE tasks SET due_is_date_only=1, due_at='2026-12-18T00:00:00.000Z',
 recurrence_rule='FREQ=DAILY'
''');
      reopen(zone: 'Australia/Perth');
      expect(cache.repairedReminderIds, hasLength(129));
      expect(
        rows().values.map((row) => row['reminder_at']),
        everyElement('2026-12-17T15:45:00.000Z'),
      );
    },
  );

  test('v6 uses the previous DISPLAY time for rows and conflict drafts', () {
    cache.raw.userVersion = 5;
    final source = both.replaceFirst(
      'DUE:20261217T100000Z',
      'DUE;VALUE=DATE:20261217',
    );
    const previous = '2026-12-16T23:45:00Z';
    const corrected = '2026-12-16T15:45:00.000Z';
    seed('synced', source: source, reminder: previous);
    seed('edited', source: source, reminder: previous, status: 'pendingUpdate');
    seed('changed', source: source, reminder: _now, status: 'pendingUpdate');
    seed('cleared', source: source, status: 'pendingUpdate');
    seed(
      'deleted',
      source: source,
      reminder: previous,
      status: 'pendingDelete',
    );
    seed('timed', source: both, reminder: newTime);
    // A v5 reminder matching EMAIL should never be mistaken for DISPLAY.
    seed('other', source: source, reminder: '2026-12-16T23:55:00Z');
    cache.raw.execute('''
UPDATE tasks SET due_is_date_only=1, due_at='2026-12-17T00:00:00.000Z'
WHERE local_id != 'timed'
''');
    final draft = rows()['edited']!;
    seed('review', source: null, conflict: jsonEncode(draft));
    final expected = rows();
    expected['synced']!['reminder_at'] = corrected;
    expected['edited']!['reminder_at'] = corrected;
    expected['review']!['conflict_data'] = jsonEncode({
      ...draft,
      'reminder_at': corrected,
    });
    reopen(zone: 'Australia/Perth');
    expect(cache.raw.userVersion, 7);
    expect(cache.repairedReminderIds, {'synced', 'edited'});
    expect(rows(), expected);
    reopen(zone: 'Australia/Perth');
    expect(cache.repairedReminderIds, isEmpty);
    expect(rows(), expected);
  });

  test('an offline DATE advance keeps its queued dates and custom edits', () {
    cache.raw.userVersion = 5;
    final source = _calendar(
      'BEGIN:VTODO\r\nUID:item\r\nDTSTART;VALUE=DATE:20261003\r\n'
      'DUE;VALUE=DATE:20261004\r\nRRULE:FREQ=DAILY\r\n${display}END:VTODO\r\n',
    );
    for (final key in ['next', 'custom', 'inconsistent']) {
      seed(
        key,
        source: source,
        status: 'pendingUpdate',
        reminder: key == 'custom' ? _now : '2026-10-04T23:45:00Z',
      );
    }
    cache.raw.execute('''
UPDATE tasks SET due_is_date_only=1, due_at='2026-10-05T00:00:00.000Z',
 recurrence_rule='FREQ=DAILY', pending_repeat_start='2026-10-04T00:00:00.000Z';
UPDATE tasks SET pending_repeat_start='2026-10-03T00:00:00.000Z'
 WHERE local_id='inconsistent';
''');
    final expected = rows();
    expected['next']!['reminder_at'] = '2026-10-04T12:45:00.000Z';
    reopen(zone: 'Australia/Sydney');
    expect(cache.repairedReminderIds, {'next'});
    expect(rows(), expected);
  });

  test('a zone change reevaluates the projected date across DST just once', () {
    cache.raw.userVersion = 5;
    final series = _calendar(
      'BEGIN:VTODO\r\nUID:item\r\nDTSTART;VALUE=DATE:20261003\r\n'
      'DUE;VALUE=DATE:20261004\r\nRRULE:FREQ=DAILY\r\n'
      'EXDATE;VALUE=DATE:20261003\r\n${display}END:VTODO\r\n',
    );
    seed('series', source: series, reminder: '2026-10-04T23:45:00Z');
    cache.raw.execute('''
UPDATE tasks SET due_is_date_only=1, due_at='2026-10-05T00:00:00.000Z',
 recurrence_rule='FREQ=DAILY'
''');
    final expected = rows();
    // Sydney enters daylight saving on Oct 4, before the projected deadline.
    for (final (zone, time) in [
      ('Australia/Sydney', '2026-10-04T12:45:00.000Z'),
      ('Australia/Perth', '2026-10-04T15:45:00.000Z'),
      ('UTC', '2026-10-04T23:45:00.000Z'),
    ]) {
      reopen(zone: zone);
      expected['series']!['reminder_at'] = time;
      expect(cache.repairedReminderIds, {'series'});
      expect(rows(), expected);
      reopen(zone: zone);
      expect(cache.repairedReminderIds, isEmpty);
      expect(rows(), expected);
    }
  });

  String zoned(String id, {String alarms = display, String field = 'DUE'}) =>
      _calendar(
        'BEGIN:VTIMEZONE\r\nTZID:$id\r\nBEGIN:STANDARD\r\n'
        'DTSTART:19700101T000000\r\nTZOFFSETFROM:+0830\r\nTZOFFSETTO:+0830\r\n'
        'END:STANDARD\r\nEND:VTIMEZONE\r\nBEGIN:VTODO\r\nUID:item\r\n'
        '$field;TZID=$id:20261217T100000\r\n${alarms}END:VTODO\r\n',
      );

  void setDeadline(String id, DateTime time) => cache.raw.execute(
    'UPDATE tasks SET due_at=? WHERE local_id=?',
    [time.toUtc().toIso8601String(), id],
  );

  test('v7 repairs custom clocks, overrides and drafts only once', () {
    cache.raw.userVersion = 6;
    final source = zoned('Custom/Clock');
    // An unknown TZID was previously read in the system clock.
    final oldDue = DateTime(2026, 12, 17, 10).toUtc();
    final oldReminder = oldDue.subtract(const Duration(minutes: 15));
    const due = '2026-12-17T01:30:00.000Z';
    const reminder = '2026-12-17T01:15:00.000Z';
    seed('custom', source: source, reminder: oldReminder.toIso8601String());
    setDeadline('custom', oldDue);
    seed('deadline', source: zoned('Custom/Clock', alarms: ''));
    setDeadline('deadline', oldDue);
    seed(
      'start',
      source: zoned(
        'Custom/Clock',
        field: 'DTSTART',
        alarms: display.replaceFirst(';RELATED=END', ''),
      ),
      reminder: oldReminder.toIso8601String(),
    );
    // A matching embedded definition takes precedence over the IANA name.
    seed(
      'renamed',
      source: zoned('Australia/Perth'),
      reminder: '2026-12-17T01:45:00Z',
      status: 'pendingUpdate',
    );
    setDeadline('renamed', DateTime.utc(2026, 12, 17, 2));
    final draft = rows()['renamed']!;
    seed('review', source: null, conflict: jsonEncode(draft));
    final expected = rows();
    for (final id in ['custom', 'deadline', 'renamed']) {
      expected[id]!['due_at'] = due;
    }
    for (final id in ['custom', 'start', 'renamed']) {
      expected[id]!['reminder_at'] = reminder;
    }
    expected['review']!['conflict_data'] = jsonEncode({
      ...draft,
      'due_at': due,
      'reminder_at': reminder,
    });
    reopen();
    expect(rows(), expected);
    expect(cache.repairedReminderIds, {
      'custom',
      'deadline',
      'start',
      'renamed',
    });
    seed('later', source: source);
    setDeadline('later', oldDue);
    final after = rows();
    reopen();
    expect(rows(), after);
    expect(cache.repairedReminderIds, isEmpty);
  });

  test('v7 skips changed deadlines, deletions and ambiguous schedules', () {
    cache.raw.userVersion = 6;
    final source = zoned('Australia/Perth');
    for (final id in ['changed', 'deleted', 'advanced', 'ambiguous', 'wrong']) {
      seed(
        id,
        source: switch (id) {
          'ambiguous' => source.replaceFirst(
            'UID:item',
            'UID:item\r\nDUE:20261217T100000Z',
          ),
          'wrong' => source.replaceFirst('UID:item', 'UID:other'),
          _ => source,
        },
        status: id == 'deleted' ? 'pendingDelete' : 'pendingUpdate',
        reminder: '2026-12-17T01:45:00Z',
      );
      setDeadline(id, DateTime.utc(2026, 12, 17, id == 'changed' ? 3 : 2));
    }
    cache.raw.execute(
      "UPDATE tasks SET pending_repeat_start='$_now' WHERE local_id='advanced'",
    );
    for (final id in ['manual', 'cleared']) {
      seed(
        id,
        source: source,
        status: 'pendingUpdate',
        reminder: id == 'manual' ? _now : null,
      );
      setDeadline(id, DateTime.utc(2026, 12, 17, 2));
    }
    final expected = rows();
    for (final id in ['manual', 'cleared']) {
      expected[id]!['due_at'] = '2026-12-17T01:30:00.000Z';
    }
    reopen();
    expect(rows(), expected);
    expect(cache.repairedReminderIds, {'manual', 'cleared'});
  });

  test('v7 corrects Sydney winter times beyond the old IANA horizon', () {
    cache.raw.userVersion = 6;
    final source = _calendar(
      'BEGIN:VTODO\r\nUID:item\r\nDUE;TZID=Australia/Sydney:20450701T120000\r\n'
      '${display}END:VTODO\r\n',
    );
    seed('winter', source: source, reminder: '2045-07-01T00:45:00Z');
    setDeadline('winter', DateTime.utc(2045, 7, 1, 1));
    final expected = rows();
    expected['winter']!['due_at'] = '2045-07-01T02:00:00.000Z';
    expected['winter']!['reminder_at'] = '2045-07-01T01:45:00.000Z';
    reopen();
    expect(rows(), expected);
    expect(cache.repairedReminderIds, {'winter'});
  });

  test('does not modify a newer database version', () {
    cache.raw.userVersion = 8;
    seed('future', source: original);
    seed('future-status', source: _calendar(_todo('STATUS:FAILED')));
    seed('future-reminder', source: both, reminder: oldTime);
    final before = rows();
    reopen();
    expect(cache.raw.userVersion, 8);
    expect(rows(), before);
  });
}
