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
    expect(cache.raw.userVersion, 8);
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
    expect(cache.raw.userVersion, 8);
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
    expect(cache.raw.userVersion, 8);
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
    expect(cache.raw.userVersion, 8);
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

  test('v8 recovers newly readable clocks without overwriting edits', () {
    cache.raw.userVersion = 7;
    String imported(String id) => _calendar(
      'BEGIN:VTODO\r\nUID:item\r\nDUE;TZID=$id:20261217T100000\r\n'
      '${display}END:VTODO\r\n',
    );
    final legacy = imported('Asia/Calcutta');
    seed('alias', source: legacy, status: 'pendingUpdate');
    seed('folded', source: legacy.replaceFirst('TZID', 'TZ\r\n ID'));
    seed('windows', source: imported('India Standard Time'));
    seed('changed', source: legacy);
    setDeadline('changed', DateTime.utc(2027, 1, 1));
    seed('cleared', source: imported('Asia/Kolkata'), status: 'pendingUpdate');
    seed('embedded', source: zoned('Asia/Calcutta'), status: 'pendingUpdate');
    seed('unknown', source: imported('Some/Unknown'));
    seed('deleted', source: legacy, status: 'pendingDelete');
    final expected = rows();
    for (final id in ['alias', 'folded', 'windows']) {
      expected[id]!['due_at'] = '2026-12-17T04:30:00.000Z';
      expected[id]!['reminder_at'] = '2026-12-17T04:15:00.000Z';
    }
    reopen();
    expect(cache.repairedReminderIds, {'alias', 'folded', 'windows'});
    expect(rows(), expected);
    reopen();
    expect(cache.repairedReminderIds, isEmpty);
    expect(rows(), expected);
  });

  test(
    'travel adjusts floating clocks and alarms, preserving offline edits',
    () {
      reopen(zone: 'Australia/Perth');
      final source = _calendar(
        'BEGIN:VTODO\r\nUID:item\r\nDUE:20261217T090000\r\n'
        '${display}END:VTODO\r\n',
      );
      for (final id in ['rename', 'newDue', 'newAlarm', 'cleared', 'deleted']) {
        seed(
          id,
          source: source,
          reminder: '2026-12-17T00:45:00Z',
          status: id == 'deleted' ? 'pendingDelete' : 'pendingUpdate',
        );
        if (id != 'cleared') setDeadline(id, DateTime.utc(2026, 12, 17, 1));
      }
      setDeadline('newDue', DateTime.utc(2026, 12, 17, 2));
      cache.raw.execute(
        "UPDATE tasks SET reminder_at='2026-12-17T00:09:00Z' WHERE local_id='newAlarm'",
      );
      final draft = rows()['rename']!;
      seed('review', source: null, conflict: jsonEncode(draft));
      seed(
        'utc',
        source: source.replaceFirst('090000', '010000Z'),
        reminder: '2026-12-17T00:45:00Z',
      );
      setDeadline('utc', DateTime.utc(2026, 12, 17, 1));
      seed(
        'named',
        source: source.replaceFirst('DUE:', 'DUE;TZID=Australia/Perth:'),
        reminder: '2026-12-17T00:45:00Z',
      );
      setDeadline('named', DateTime.utc(2026, 12, 17, 1));
      seed('fallback', source: null, status: 'pendingCreate');
      setDeadline('fallback', DateTime.utc(2026, 12, 17));
      cache.raw.execute(
        "UPDATE tasks SET due_is_date_only=1 WHERE local_id='fallback'",
      );

      final expected = rows();
      const due = '2026-12-16T22:00:00.000Z';
      const alarm = '2026-12-16T21:45:00.000Z';
      expected['rename']!['due_at'] = due;
      expected['rename']!['reminder_at'] = alarm;
      expected['newAlarm']!['due_at'] = due;
      expected['review']!['conflict_data'] = jsonEncode({
        ...draft,
        'due_at': due,
        'reminder_at': alarm,
      });
      expect(cache.refreshTimeZone('Australia/Sydney'), isTrue);
      expect(cache.localTimeZoneId, 'Australia/Sydney');
      expect(cache.repairedReminderIds, {'rename', 'newAlarm', 'fallback'});
      expect(rows(), expected);
      expect(cache.refreshTimeZone('Australia/Sydney'), isFalse);
      reopen(zone: 'Australia/Sydney');
      expect(cache.repairedReminderIds, isEmpty);
      expect(rows(), expected);
    },
  );

  test(
    'an offline floating advance travels with both clocks and its alarm',
    () {
      reopen(zone: 'Australia/Perth');
      final source = _calendar(
        'BEGIN:VTODO\r\nUID:item\r\nDTSTART:20261217T085900\r\n'
        'DUE:20261217T090000\r\nRRULE:FREQ=DAILY\r\n'
        '${display}END:VTODO\r\n',
      );
      for (final id in ['advanced', 'changed', 'mismatch']) {
        seed(
          id,
          source: source,
          status: 'pendingUpdate',
          reminder: id == 'changed' ? _now : '2026-12-19T00:45:00.000Z',
        );
        setDeadline(id, DateTime.utc(2026, 12, 19, id == 'mismatch' ? 2 : 1));
      }
      cache.raw.execute('''
UPDATE tasks SET recurrence_rule='FREQ=DAILY',
 pending_repeat_start='2026-12-19T00:59:00.000Z'
''');
      final original = rows();
      final expected = rows();
      for (final id in ['advanced', 'changed']) {
        expected[id]!['due_at'] = '2026-12-18T22:00:00.000Z';
        expected[id]!['pending_repeat_start'] = '2026-12-18T21:59:00.000Z';
      }
      expected['advanced']!['reminder_at'] = '2026-12-18T21:45:00.000Z';
      expect(cache.refreshTimeZone('Australia/Sydney'), isTrue);
      expect(rows(), expected);
      reopen(zone: 'Australia/Perth');
      expect(rows(), original);
    },
  );

  test(
    'Batch 6K floating exceptions travel with queued and conflict dates',
    () {
      reopen(zone: 'Australia/Perth');
      const override =
          'BEGIN:VTODO\r\nUID:item\r\nRECURRENCE-ID:20261003T085932\r\n'
          'STATUS:COMPLETED\r\nEND:VTODO\r\n';
      final alarm = display.replaceFirst('-PT15M', '-P1D');
      final master =
          'BEGIN:VTODO\r\nUID:item\r\nDTSTART:20261003T085932\r\n'
          'DUE:20261003T090000\r\nRRULE:FREQ=DAILY;COUNT=4\r\n'
          'EXDATE:20261003T085932\r\n${alarm}END:VTODO\r\n';
      final source = _calendar(override + master);
      for (final (id, status, day, hour, reminder) in [
        ('projected', 'synced', 4, 1, '2026-10-03T01:00:00.000Z'),
        ('edited', 'pendingUpdate', 4, 2, '2026-10-03T01:00:00.000Z'),
        ('custom', 'pendingUpdate', 4, 1, _now),
        ('queued', 'pendingUpdate', 5, 1, '2026-10-04T01:00:00.000Z'),
        ('deleted', 'pendingDelete', 5, 1, '2026-10-04T01:00:00.000Z'),
      ]) {
        seed(id, source: source, index: 1, status: status, reminder: reminder);
        setDeadline(id, DateTime.utc(2026, 10, day, hour));
      }
      // A stale queued start can still have the right duration. It must
      // belong to an open occurrence of the cached rule before it can move.
      seed(
        'excluded',
        source: _calendar(
          master.replaceFirst(
            'EXDATE:20261003T085932',
            'EXDATE:20261003T085932,20261005T085932',
          ),
        ),
        status: 'pendingUpdate',
        reminder: '2026-10-04T01:00:00.000Z',
      );
      setDeadline('excluded', DateTime.utc(2026, 10, 5, 1));
      cache.raw.execute('''
UPDATE tasks SET recurrence_rule='FREQ=DAILY;COUNT=4';
UPDATE tasks SET pending_repeat_start='2026-10-05T00:59:32.000Z'
 WHERE local_id IN ('queued', 'deleted', 'excluded');
''');
      final draft = rows()['queued']!;
      seed('review', source: null, conflict: jsonEncode(draft));
      seed(
        'invalid',
        source: null,
        conflict: jsonEncode({...draft, 'created_at': 0}),
      );
      final before = rows();
      final expected = rows();
      // The projected due and its previous-day alarm straddle the Sydney
      // daylight saving transition. They change by different UTC offsets.
      expected['projected']!['due_at'] = '2026-10-03T22:00:00.000Z';
      expected['projected']!['reminder_at'] = '2026-10-02T23:00:00.000Z';
      expected['custom']!['due_at'] = '2026-10-03T22:00:00.000Z';
      expected['queued']!['due_at'] = '2026-10-04T22:00:00.000Z';
      expected['queued']!['pending_repeat_start'] = '2026-10-04T21:59:32.000Z';
      expected['queued']!['reminder_at'] = '2026-10-03T22:00:00.000Z';
      expected['review']!['conflict_data'] = jsonEncode(expected['queued']);
      expect(cache.refreshTimeZone('Australia/Sydney'), isTrue);
      expect(cache.repairedReminderIds, {'projected', 'custom', 'queued'});
      expect(rows(), expected);
      reopen(zone: 'Australia/Sydney');
      expect(cache.repairedReminderIds, isEmpty);
      expect(rows(), expected);
      reopen(zone: 'Australia/Perth');
      expect(rows(), before);
    },
  );

  test('Batch 6L a queued floating RDATE travels without an EXDATE', () {
    reopen(zone: 'Australia/Perth');
    final source = _calendar(
      'BEGIN:VTODO\r\nUID:item\r\nDTSTART:20261003T083000\r\n'
      'DUE:20261003T090000\r\nRRULE:FREQ=WEEKLY;COUNT=2\r\n'
      'RDATE:20261004T014500\r\n${display}END:VTODO\r\n',
    );
    // Both rows have the right duration. Only the first queued start
    // belongs to this series, between the two weekly occurrences.
    for (final (id, day) in [('added', 3), ('unrelated', 4)]) {
      seed(
        id,
        source: source,
        status: 'pendingUpdate',
        reminder: DateTime.utc(2026, 10, day, 18).toIso8601String(),
      );
      cache.raw.execute(
        "UPDATE tasks SET recurrence_rule='FREQ=WEEKLY;COUNT=2', "
        'pending_repeat_start=?, due_at=? WHERE local_id=?',
        [
          DateTime.utc(2026, 10, day, 17, 45).toIso8601String(),
          DateTime.utc(2026, 10, day, 18, 15).toIso8601String(),
          id,
        ],
      );
    }
    seed('review', source: null, conflict: jsonEncode(rows()['added']));
    final before = rows();
    final expected = rows();
    // In Sydney the clocks jump from 02:00 to 03:00. A 01:45 start
    // with a 30-minute duration now ends at 03:15 local time.
    expected['added']!['pending_repeat_start'] = '2026-10-03T15:45:00.000Z';
    expected['added']!['due_at'] = '2026-10-03T16:15:00.000Z';
    expected['added']!['reminder_at'] = '2026-10-03T16:00:00.000Z';
    expected['review']!['conflict_data'] = jsonEncode(expected['added']);
    expect(cache.refreshTimeZone('Australia/Sydney'), isTrue);
    expect(cache.repairedReminderIds, {'added'});
    expect(rows(), expected);
    reopen(zone: 'Australia/Perth');
    expect(rows(), before);
  });

  test('a floating START alarm uses nominal days across a DST transition', () {
    reopen(zone: 'Australia/Perth');
    final alarm = display.replaceFirst(';RELATED=END:-PT15M', ':-P1D');
    seed(
      'start',
      source: _calendar(
        'BEGIN:VTODO\r\nUID:item\r\nDTSTART:20261004T090000\r\n'
        '${alarm}END:VTODO\r\n',
      ),
      reminder: '2026-10-03T01:00:00Z',
    );
    reopen(zone: 'Australia/Sydney');
    expect(rows()['start']!['reminder_at'], '2026-10-02T23:00:00.000Z');
    expect(rows()['start']!['due_at'], isNull);
  });

  test('correcting Hobart to Sydney keeps the floating task and alert', () {
    reopen(zone: 'Australia/Hobart');
    seed(
      'rename',
      source: _calendar(
        'BEGIN:VTODO\r\nUID:item\r\nDUE:20270120T090000\r\n'
        '${display}END:VTODO\r\n',
      ),
      status: 'pendingUpdate',
      reminder: '2027-01-19T21:45:00.000Z',
    );
    setDeadline('rename', DateTime.utc(2027, 1, 19, 22));
    final before = rows();

    expect(cache.refreshTimeZone('Australia/Sydney'), isTrue);
    expect(
      cache.raw
          .select('SELECT zone_id FROM caldav_alarm_zone')
          .single['zone_id'],
      'Australia/Sydney',
    );
    expect(cache.repairedReminderIds, isEmpty);
    expect(rows(), before);
    reopen(zone: 'Australia/Sydney');
    expect(rows(), before);
  });

  test('a failed zone update leaves the previous projection intact', () {
    reopen(zone: 'Australia/Perth');
    seed('local', source: _calendar(_todo('DUE:20261217T090000')));
    setDeadline('local', DateTime.utc(2026, 12, 17, 1));
    final before = rows();
    cache.raw.execute('''
CREATE TRIGGER interrupt BEFORE INSERT ON caldav_alarm_zone
BEGIN SELECT RAISE(ABORT, 'interrupted'); END
''');
    expect(() => cache.refreshTimeZone('Australia/Sydney'), throwsA(anything));
    expect(cache.localTimeZoneId, 'Australia/Perth');
    expect(rows(), before);
    cache.raw.execute('DROP TRIGGER interrupt');
    expect(cache.refreshTimeZone('Australia/Sydney'), isTrue);
    expect(rows()['local']!['due_at'], '2026-12-16T22:00:00.000Z');
  });

  test('does not modify a newer database version', () {
    cache.raw.userVersion = 9;
    seed('future', source: original);
    seed('future-status', source: _calendar(_todo('STATUS:FAILED')));
    seed('future-reminder', source: both, reminder: oldTime);
    final before = rows();
    reopen();
    expect(cache.raw.userVersion, 9);
    expect(rows(), before);
  });
}
