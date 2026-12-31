import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

void main() {
  final server = Uri.parse('https://dav.example.test/');
  final list = TaskCollection(
    accountId: 'demo',
    collectionId: 'list',
    displayName: 'Tasks',
    collectionUrl: server.resolve('/tasks/'),
  );
  final draft = Task(
    localId: 'draft',
    accountId: list.accountId,
    collectionId: list.collectionId,
    uid: 'task',
    title: 'Café 📋',
    status: TaskStatus.needsAction,
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 2),
    syncStatus: TaskSyncStatus.pendingCreate,
    manualOrder: 3,
  );
  final edit = draft.copyWith(
    localId: 'existing',
    remoteUri: list.collectionUrl.resolve('existing.ics'),
    etag: '"old"',
    syncStatus: TaskSyncStatus.pendingUpdate,
    sourceCalendarData:
        'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:task\r\n'
        'SUMMARY:Original\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
  );
  final requests = <http.Request>[];
  late http.Response Function(http.Request request) respond;
  late CalDavDiscoveryService service;
  setUp(() {
    requests.clear();
    final client = MockClient((request) async {
      requests.add(request);
      return respond(request);
    });
    addTearDown(client.close);
    service = HttpCalDavDiscoveryService(client: client);
  });

  Future<Result<Task>> create() => service.createTask(
    serverUrl: server,
    task: draft,
    collection: list,
    username: 'demo',
    password: 'secret',
  );

  Future<Result<Task>> update(Task task) => service.updateTask(
    serverUrl: server,
    task: task,
    username: 'demo',
    password: 'secret',
  );

  Future<Result<void>> delete(Task task) => service.deleteTask(
    serverUrl: server,
    task: task,
    username: 'demo',
    password: 'secret',
  );

  Future<Result<List<Task>>> load() => service.loadTasks(
    serverUrl: server,
    accountId: list.accountId,
    collections: [list],
    username: 'demo',
    password: 'secret',
  );

  // The GET after a PUT without a validator and a fresh REPORT after
  // a stale conditional edit must agree about the same stored copy.
  Future<void> checkStoredCopy(
    Task pending,
    String sent,
    String returned, {
    required bool matches,
  }) async {
    late String stored;
    respond = (request) {
      if (request.method == 'PUT') {
        if (requests.length > 1) return http.Response('', 412);
        stored = request.body.replaceFirst(sent, returned);
        return http.Response('', 204);
      }
      if (request.method == 'GET') {
        return http.Response.bytes(
          utf8.encode(stored),
          200,
          headers: {'etag': '"stored"'},
        );
      }
      return http.Response.bytes(
        utf8.encode('''
<multistatus xmlns="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <response>
    <href>/tasks/existing.ics</href>
    <propstat><prop>
      <getetag>"stored"</getetag>
      <c:calendar-data><![CDATA[$stored]]></c:calendar-data>
    </prop><status>HTTP/1.1 200 OK</status></propstat>
  </response>
</multistatus>'''),
        207,
      );
    };
    final result = await update(pending);
    expect(requests.map((r) => r.method), ['PUT', 'GET']);
    expect(requests.first.body, contains(sent));
    if (matches) {
      expect((result as Success<Task>).value.sourceCalendarData, stored);
    } else {
      expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
    }
    final stale = await update(pending);
    expect((stale as Failure<Task>).error.code, AppErrorCode.syncConflict);
    final remote = ((await load()) as Success<List<Task>>).value.single;
    expect(requests.map((r) => r.method), ['PUT', 'GET', 'PUT', 'REPORT']);
    expect(remote.dueAt, pending.dueAt);
    expect(remote.reminderAt, pending.reminderAt);
    expect(serverHasTaskUpdate(remote, pending), matches);
  }

  group('Batch 6AO separate zones on an advance, GET and retry', () {
    const start = 'DTSTART;TZID=Australia/Perth:20261004T160000';
    const due = 'DUE;TZID=Australia/Sydney:20261004T200000';
    const alarm = 'TRIGGER;RELATED=END:-P1D';
    // Across the Sydney clock change this alarm fires 23 hours before
    // the deadline. Neither the start nor the duration has moved in Perth.
    final pending = edit.copyWith(
      pendingRepeatStart: DateTime.utc(2026, 10, 4, 8),
      dueAt: DateTime.utc(2026, 10, 4, 9),
      reminderAt: DateTime.utc(2026, 10, 3, 10),
      recurrenceRule: 'FREQ=DAILY;COUNT=2',
      sourceTodoIndex: 0,
      sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
        'END:VTODO',
        'DTSTART;TZID=Australia/Perth:20261003T160000\r\n'
            'DUE;TZID=Australia/Sydney:20261003T190000\r\n'
            'RRULE:FREQ=DAILY;COUNT=3\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\n'
            'DESCRIPTION:Alert\r\n$alarm\r\nEND:VALARM\r\nEND:VTODO',
      ),
    );

    for (final (sent, returned, matches) in [
      (start, 'DTSTART;TZID=Asia/Singapore:20261004T160000', false),
      (due, 'DUE;TZID=Australia/Melbourne:20261004T200000', false),
      (alarm, 'TRIGGER;RELATED=END:-PT23H', false),
      (alarm, 'TRIGGER;RELATED=START:-PT22H', false),
      (alarm, 'TRIGGER;VALUE=DATE-TIME:20261003T100000Z', false),
      (
        start,
        'DTSTART;VALUE=DATE-TIME;TZID=Australia/Perth:20261004T160000',
        true,
      ),
      (due, 'DUE;VALUE=DATE-TIME;TZID=Australia/Sydney:20261004T200000', true),
      (alarm, 'TRIGGER;VALUE=DURATION;RELATED=END:-P1D', true),
    ]) {
      test('same instants with $returned', () async {
        await checkStoredCopy(pending, sent, returned, matches: matches);
      });
    }
  });

  group('Batch 6AP mixed UTC and named times on GET and retry', () {
    const utc = 'DUE:20270102T090000Z';
    const named = 'DUE;TZID=Australia/Sydney:20270102T200000';
    for (final (start, due, changed) in [
      ('DTSTART:20270101T080000Z', named, utc),
      ('DTSTART;TZID=Australia/Sydney:20270101T190000', utc, named),
    ]) {
      final pending = edit.copyWith(
        pendingRepeatStart: DateTime.utc(2027, 1, 2, 8),
        dueAt: DateTime.utc(2027, 1, 2, 9),
        reminderAt: DateTime.utc(2027, 1, 1, 9),
        recurrenceRule: 'FREQ=DAILY;COUNT=2',
        sourceTodoIndex: 0,
        sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
          'END:VTODO',
          '$start\r\n${due.replaceFirst('20270102', '20270101')}\r\n'
              'RRULE:FREQ=DAILY;COUNT=3\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\n'
              'DESCRIPTION:Alert\r\nTRIGGER;RELATED=END:-P1D\r\nEND:VALARM\r\nEND:VTODO',
        ),
      );
      for (final (returned, matches) in [
        (changed, false),
        (due.replaceFirst('DUE', 'DUE;VALUE=DATE-TIME'), true),
      ]) {
        test('a pending advance verifies $due against $returned', () async {
          await checkStoredCopy(pending, due, returned, matches: matches);
        });
      }
    }
  });

  group('Batch 6AQ excluded starts on GET and retry', () {
    const start = 'DTSTART;TZID=Australia/Perth:20261003T160000';
    const due = 'DUE;TZID=Australia/Sydney:20261003T190000';
    const rule = 'FREQ=DAILY;COUNT=3';
    const first = 'EXDATE;TZID=Australia/Perth:20261003T160000';
    const second = 'EXDATE;TZID=Australia/Perth:20261004T160000';
    const alarm = 'TRIGGER;RELATED=END:-P1D';
    final rename = edit.copyWith(
      title: 'Renamed',
      dueAt: DateTime.utc(2026, 10, 4, 9),
      reminderAt: DateTime.utc(2026, 10, 3, 10),
      recurrenceRule: rule,
      sourceTodoIndex: 0,
      sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
        'END:VTODO',
        '$start\r\n$due\r\nRRULE:$rule\r\n$first\r\n'
            'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Alert\r\n'
            '$alarm\r\nEND:VALARM\r\nEND:VTODO',
      ),
    );
    for (final advance in [false, true]) {
      final action = advance ? 'completion' : 'rename';
      for (final (returned, matches) in [
        ('DUE;VALUE=DATE-TIME;TZID=Australia/Sydney:20261003T190000', true),
        ('DUE;TZID=Australia/Melbourne:20261003T190000', false),
      ]) {
        test('$action checks the original master against $returned', () async {
          final pending = advance ? advanceExcludedOccurrence(rename)! : rename;
          await checkStoredCopy(pending, due, returned, matches: matches);
          final fields = requests.first.body.split('\r\n');
          expect(fields, containsAll([start, first, 'RRULE:$rule', alarm]));
          expect(fields.contains(second), advance);
        });
      }
    }
  });

  group('Batch 6AL task progress on GET and REPORT', () {
    const progress = 'PERCENT-COMPLETE;X-CLIENT=desk:45';
    final pending = edit.copyWith(
      title: 'Renamed',
      status: TaskStatus.inProcess,
      sourceTodoIndex: 0,
      sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
        'END:VTODO',
        'STATUS:IN-PROCESS\r\n$progress\r\nEND:VTODO',
      ),
    );

    for (final (label, returned, matches) in [
      ('missing', '', false),
      ('reset', 'PERCENT-COMPLETE;X-CLIENT=desk:0', false),
      ('lost parameter', 'PERCENT-COMPLETE:45', false),
      ('ambiguous', '$progress\r\nPERCENT-COMPLETE:50', false),
      ('equivalent', 'percent-complete;VALUE=INTEGER;X-CLIENT=desk:045', true),
    ]) {
      test('a rename verifies partial progress ($label)', () async {
        await checkStoredCopy(
          pending,
          '$progress\r\n',
          returned.isEmpty ? '' : '$returned\r\n',
          matches: matches,
        );
      });
    }

    test('an exhausted series keeps its unfinished master progress', () async {
      const rule = 'FREQ=DAILY;COUNT=1';
      final exhausted = pending.copyWith(
        status: TaskStatus.completed,
        dueAt: DateTime.utc(2027, 1, 2),
        dueIsDateOnly: true,
        recurrenceRule: rule,
        sourceTodoIndex: 0,
        sourceCalendarData: pending.sourceCalendarData!.replaceFirst(
          'END:VTODO',
          'DTSTART;VALUE=DATE:20270101\r\nDUE;VALUE=DATE:20270102\r\n'
              'RRULE:$rule\r\nEXDATE;VALUE=DATE:20270101\r\nEND:VTODO',
        ),
      );
      await checkStoredCopy(
        exhausted,
        progress,
        'PERCENT-COMPLETE;X-CLIENT=desk:100',
        matches: false,
      );
    });

    for (final completing in [true, false]) {
      final percent = completing ? '100' : '0';
      test('changing completion writes $percent percent', () async {
        final change = pending.copyWith(
          status: completing ? TaskStatus.completed : TaskStatus.needsAction,
          completedAt: completing ? pending.updatedAt : null,
          sourceTodoIndex: 0,
          sourceCalendarData: completing
              ? pending.sourceCalendarData
              : pending.sourceCalendarData!
                    .replaceFirst('STATUS:IN-PROCESS', 'STATUS:COMPLETED')
                    .replaceFirst('desk:45', 'desk:100'),
        );
        await checkStoredCopy(
          change,
          'PERCENT-COMPLETE;X-CLIENT=desk:$percent',
          'PERCENT-COMPLETE;VALUE=INTEGER;X-CLIENT=desk:$percent',
          matches: true,
        );
      });
    }
  });

  group('Batch 6AJ recurring deadlines on GET and REPORT', () {
    const due = 'DUE:20270101T090000Z';
    final pending = edit.copyWith(
      dueAt: DateTime.utc(2027, 1, 1, 9),
      recurrenceRule: 'FREQ=DAILY',
      sourceTodoIndex: 0,
      sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
        'END:VTODO',
        'DTSTART:20270101T080000Z\r\n$due\r\nRRULE:FREQ=DAILY\r\nEND:VTODO',
      ),
    );
    for (final (returned, matches) in [
      ('DUE;TZID=Australia/Sydney:20270101T200000', false),
      ('DUE;VALUE=DATE-TIME:20270101T090000Z', true),
    ]) {
      test('same instant with $returned', () async {
        await checkStoredCopy(pending, due, returned, matches: matches);
      });
    }
  });

  group('Batch 6AF recurring display alarms without exceptions', () {
    const relative = 'TRIGGER;RELATED=END:-PT15M';
    const fixed = 'TRIGGER;VALUE=DATE-TIME:20270101T084500Z';
    final pending = edit.copyWith(
      title: 'Renamed',
      dueAt: DateTime.utc(2027, 1, 1, 9),
      recurrenceRule: 'FREQ=DAILY',
      reminderAt: DateTime.utc(2027, 1, 1, 8, 45),
      sourceTodoIndex: 0,
      sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
        'END:VTODO',
        'DTSTART:20270101T080000Z\r\nDUE:20270101T090000Z\r\n'
            'RRULE:FREQ=DAILY\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\n'
            'DESCRIPTION:Alert\r\n$relative\r\nEND:VALARM\r\nEND:VTODO',
      ),
    );

    for (final (label, sent, returned, matches) in [
      ('one-off alarm', relative, fixed, false),
      ('different anchor', relative, 'TRIGGER:PT45M', false),
      ('fixed to repeating', fixed, relative, false),
      (
        'same offset',
        relative,
        'TRIGGER;VALUE=DURATION;RELATED=END:-PT900S',
        true,
      ),
      ('implicit start', 'TRIGGER:PT45M', 'TRIGGER;RELATED=START:PT45M', true),
    ]) {
      test('rename checks the trigger on GET and REPORT ($label)', () async {
        await checkStoredCopy(
          pending.copyWith(
            sourceCalendarData: pending.sourceCalendarData!.replaceFirst(
              relative,
              sent,
            ),
          ),
          sent,
          returned,
          matches: matches,
        );
      });
    }

    test('an intentional change replaces the original offset', () async {
      await checkStoredCopy(
        pending.copyWith(reminderAt: DateTime.utc(2027, 1, 1, 8, 30)),
        'TRIGGER;RELATED=END:-PT30M',
        'TRIGGER;RELATED=END:-PT1800S',
        matches: true,
      );
    });

    test(
      'an intentional removal does not restore the original alarm',
      () async {
        await checkStoredCopy(
          pending.copyWith(clearReminderAt: true),
          'SUMMARY:Renamed',
          'SUMMARY:Rena\r\n med',
          matches: true,
        );
      },
    );
  });

  for (final line in [
    'CATEGORIES:Work,Home',
    'URL:https://example.test/task',
    'LOCATION:Office',
    'RELATED-TO;RELTYPE=CHILD:child',
  ]) {
    test('Batch 6AG missing $line triggers review on GET and REPORT', () async {
      await checkStoredCopy(
        edit.copyWith(
          title: 'Renamed',
          sourceTodoIndex: 0,
          sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
            'END:VTODO',
            '$line\r\nEND:VTODO',
          ),
        ),
        '$line\r\n',
        '',
        matches: false,
      );
    });
  }

  for (final (reason, properties) in [
    ('invalid date', 'DTSTART;VALUE=DATE:20260230'),
    ('ambiguous dates', 'DTSTART:20260101T080000Z\r\nDTSTART:20260101T090000Z'),
    ('unresolved zone', 'DTSTART;TZID=Unknown/City:20261217T090000'),
    ('inconsistent type', 'DTSTART;VALUE=DATE:20261217T090000Z'),
    ('exception', 'DTSTART:20261217T090000Z\r\nEXDATE:20261218T090000Z'),
    (
      'alarm',
      'DTSTART:20261217T090000Z\r\nBEGIN:VALARM\r\n'
          'ACTION:DISPLAY\r\nTRIGGER:-PT15M\r\nEND:VALARM',
    ),
  ]) {
    test('a start with $reason cannot be silently replaced', () async {
      final result = await update(
        edit.copyWith(
          sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
            'END:VTODO',
            '$properties\r\nEND:VTODO',
          ),
          dueAt: DateTime.utc(2026, 12, 17, 9),
          recurrenceRule: 'FREQ=DAILY',
        ),
      );
      expect(requests, isEmpty);
      expect((result as Failure<Task>).error, invalidTaskSchedule);
    });
  }

  test(
    'a cached edit with no component index cannot change a series',
    () async {
      final result = await update(
        edit.copyWith(
          sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
            'END:VTODO',
            'STATUS:FAILED\r\nEND:VTODO\r\nBEGIN:VTODO\r\nUID:task\r\n'
                'RECURRENCE-ID:20261217T090000Z\r\nEND:VTODO',
          ),
        ),
      );
      expect(requests, isEmpty);
      expect((result as Failure<Task>).error, unsafeCalendarEdit);
    },
  );

  group('relative alarms across date edits', () {
    const start = 'DTSTART:20261219T070000Z\r\n';
    const due = 'DUE:20261219T090000Z\r\n';
    const display =
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Leave soon\r\n'
        'TRIGGER;RELATED=END:-PT15M\r\nX-UID:keep\r\nEND:VALARM\r\n';
    const other =
        'BEGIN:VALARM\r\nACTION:EMAIL\r\nATTENDEE:mailto:a@example.test\r\n'
        'DESCRIPTION:Earlier\r\nSUMMARY:Earlier\r\n'
        'TRIGGER;X-NAME="a:b";VALUE=DURATION;RELATED=END:-PT1H\r\n'
        'END:VALARM\r\n';
    const fromStart =
        'BEGIN:VALARM\r\nACTION:AUDIO\r\nTRIGGER:-PT10M\r\nEND:VALARM\r\n';
    final instant = DateTime.utc(2026, 12, 19, 8, 45);

    Task source(String fields) => edit.copyWith(
      sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
        'END:VTODO',
        '${fields}END:VTODO',
      ),
    );

    setUp(() {
      respond = (_) => http.Response('', 204, headers: {'etag': '"new"'});
    });

    test(
      'clearing DUE preserves each alarm time, action and metadata',
      () async {
        final task = source('$start$due$fromStart$display$other')
            .copyWith(reminderAt: instant);
        final result = await update(task);
        expect(result, isA<Success<Task>>());
        final body = requests.single.body;
        expect(body, isNot(contains('DUE:')));
        expect(body, contains(fromStart));
        expect(
          body,
          contains(
            display.replaceFirst(
              'TRIGGER;RELATED=END:-PT15M',
              'TRIGGER;VALUE=DATE-TIME:20261219T084500Z',
            ),
          ),
        );
        expect(
          body,
          contains(
            other.replaceFirst(
              ';VALUE=DURATION;RELATED=END:-PT1H',
              ';VALUE=DATE-TIME:20261219T080000Z',
            ),
          ),
        );
        expect(
          calDavReminderFromSource(SourceCalendarParts.parse(body)),
          instant,
        );
      },
    );

    test('an edited reminder and a removed deadline travel together', () async {
      final task = source('$due$display$other')
          .copyWith(reminderAt: instant.add(const Duration(minutes: 5)));
      expect(await update(task), isA<Success<Task>>());
      expect(
        requests.single.body,
        contains('TRIGGER;VALUE=DATE-TIME:20261219T085000Z'),
      );
      expect(
        requests.single.body,
        contains('VALUE=DATE-TIME:20261219T080000Z'),
      );
      expect(requests.single.body, isNot(contains('RELATED=END')));
    });

    test('a moved deadline cannot move a fixed reminder', () async {
      final task = source('$due$display')
          .copyWith(dueAt: DateTime.utc(2026, 12, 19, 10), reminderAt: instant);
      expect(await update(task), isA<Success<Task>>());
      expect(
        calDavReminderFromSource(
          SourceCalendarParts.parse(requests.single.body),
        ),
        instant,
      );
      expect(requests.single.body, contains('X-UID:keep'));
    });

    test('START plus DURATION still anchors END without DUE', () async {
      final task = source('${start}DURATION:PT2H\r\n$display$other')
          .copyWith(reminderAt: instant);
      expect(await update(task), isA<Success<Task>>());
      final body = requests.single.body;
      expect(body, contains('$display$other'));
      expect(
        calDavReminderFromSource(SourceCalendarParts.parse(body)),
        instant,
      );
    });

    test(
      'a named-zone deadline is converted using its original offset',
      () async {
        final task = source(
          'DUE;TZID=Australia/Sydney:20261219T090000\r\n$other',
        );
        expect(await update(task), isA<Success<Task>>());
        expect(
          requests.single.body,
          contains('VALUE=DATE-TIME:20261218T210000Z'),
        );
      },
    );

    test('clearing DUE cannot turn a repeating alarm into one alert', () async {
      const rule = 'FREQ=DAILY';
      final task = source('$start${due}RRULE:$rule\r\n$display')
          .copyWith(recurrenceRule: rule, reminderAt: instant);
      final result = await update(task);
      expect((result as Failure<Task>).error, invalidTaskAlarm);
      expect(requests, isEmpty);
    });

    test('unresolved retained alarms block the write, including a move', () async {
      for (final fields in [
        fromStart,
        other,
        'DURATION:PT2H\r\n$display',
        '$start$other',
        'DUE;TZID=Unknown/Test:20261219T090000\r\n$other',
        '$due${other.replaceFirst('RELATED=END', 'RELATED=END;RELATED=START')}',
        '$due${other.replaceFirst('-PT1H', '-PTbogus')}',
        '$due${other.replaceFirst('-PT1H', '20261219T080000Z')}',
      ]) {
        final task = source(fields);
        final result = await update(task);
        expect((result as Failure<Task>).error, invalidTaskAlarm);
        final move = await (service as CalDavTaskMover).moveTask(
          serverUrl: server,
          task: task.copyWith(remoteUri: server.resolve('/old/task.ics')),
          destination: list,
          username: 'demo',
          password: 'secret',
        );
        expect((move as Failure<Task>).error, invalidTaskAlarm);
        expect(requests, isEmpty);
      }
    });
  });

  group('Batch 6Q custom repeat rename without exceptions', () {
    const day = 'DTSTART;VALUE=DATE:20270115\r\n';
    const time = 'DTSTART:20270115T090000Z\r\n';
    for (final (label, start, stored, matches) in [
      ('legacy date', day, 'DTSTART:20270115\r\n', true),
      ('missing start', day, '', false),
      ('shifted date', day, 'DTSTART;VALUE=DATE:20270114\r\n', false),
      ('duplicate start', day, '$day$day', false),
      (
        'contradictory type',
        day,
        'DTSTART;VALUE=DATE-TIME:20270115\r\n',
        false,
      ),
      (
        'explicit time',
        time,
        'DTSTART;VALUE=DATE-TIME:20270115T090000Z\r\n',
        true,
      ),
      ('shifted time', time, 'DTSTART:20270115T080000Z\r\n', false),
      ('floating time', time, 'DTSTART:20270115T090000\r\n', false),
    ]) {
      test('GET and retry compare the hidden start ($label)', () async {
        final allDay = start == day;
        final rule = allDay
            ? 'FREQ=YEARLY;BYMONTH=1,3;COUNT=4'
            : 'FREQ=MONTHLY;BYMONTHDAY=15,20;COUNT=4';
        final due = allDay ? 'DUE;VALUE=DATE:20270116' : 'DUE:20270115T100000Z';
        final pending = edit.copyWith(
          sourceTodoIndex: 0,
          sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
            'END:VTODO',
            '$start$due\r\nRRULE:$rule\r\nEND:VTODO',
          ),
          recurrenceRule: rule,
          dueAt: allDay
              ? DateTime.utc(2027, 1, 16)
              : DateTime.utc(2027, 1, 15, 10),
          dueIsDateOnly: allDay,
        );
        respond = (request) {
          if (request.method == 'PUT') return http.Response('', 204);
          final body = requests.first.body;
          expect(body, contains(start));
          return http.Response.bytes(
            utf8.encode(body.replaceFirst(start, stored)),
            200,
            headers: {'etag': '"stored"'},
          );
        };
        final result = await update(pending);
        expect(requests.map((r) => r.method), ['PUT', 'GET']);
        if (matches) {
          expect(result, isA<Success<Task>>());
        } else {
          expect(
            (result as Failure<Task>).error.code,
            AppErrorCode.syncConflict,
          );
        }
        final remote = pending.copyWith(
          sourceCalendarData: requests.first.body.replaceFirst(start, stored),
          sourceTodoIndex: 0,
          syncStatus: TaskSyncStatus.synced,
          etag: '"stored"',
        );
        expect(serverHasTaskUpdate(remote, pending), matches);
      });
    }

    test('a repairable one-second start still matches a custom week', () {
      const rule = 'FREQ=WEEKLY;WKST=SU;BYDAY=FR';
      final pending = edit.copyWith(
        sourceTodoIndex: 0,
        sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
          'END:VTODO',
          'DTSTART:20270115T085959Z\r\nDUE:20270115T090000Z\r\n'
              'RRULE:$rule\r\nEND:VTODO',
        ),
        recurrenceRule: rule,
        dueAt: DateTime.utc(2027, 1, 15, 9),
      );
      final remote = pending.copyWith(
        sourceCalendarData: pending.sourceCalendarData!.replaceFirst(
          'T085959Z',
          'T090000Z',
        ),
        sourceTodoIndex: 0,
        syncStatus: TaskSyncStatus.synced,
        etag: '"stored"',
      );
      expect(serverHasTaskUpdate(remote, pending), isTrue);
    });
  });

  group('D02 rename with a completed Betterbird occurrence', () {
    const dates = 'DTSTART;VALUE=DATE:20261216\r\nDUE;VALUE=DATE:20261217';
    const exclusion = 'EXDATE;VALUE=DATE:20261216';
    const completed =
        'BEGIN:VTODO\r\nUID:task\r\nRECURRENCE-ID;VALUE=DATE:20261216\r\n'
        'STATUS:COMPLETED\r\nCOMPLETED:20261217T110000Z\r\nEND:VTODO';
    final renamed = edit.copyWith(
      sourceTodoIndex: 0,
      sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
        'END:VTODO',
        '$dates\r\nRRULE:FREQ=DAILY;COUNT=3\r\n$exclusion\r\n'
            'END:VTODO\r\n$completed',
      ),
      dueAt: DateTime.utc(2026, 12, 18),
      dueIsDateOnly: true,
      recurrenceRule: 'FREQ=DAILY;COUNT=3',
    );

    test(
      'H01 a reordered server rule still matches a retry and queued rename',
      () async {
        const reordered = 'COUNT=3;FREQ=DAILY';
        respond = (request) {
          if (request.method == 'PUT') return http.Response('', 204);
          return http.Response.bytes(
            utf8.encode(
              requests.first.body.replaceFirst('FREQ=DAILY;COUNT=3', reordered),
            ),
            200,
            headers: {'etag': '"stored"'},
          );
        };
        final server = ((await update(renamed)) as Success<Task>).value;
        expect(server.recurrenceRule, reordered);
        expect(serverHasTaskUpdate(server, renamed), isTrue);
        for (final different in [
          'COUNT=4;FREQ=DAILY',
          '$reordered;INTERVAL=2',
          '$reordered;COUNT=3',
        ]) {
          expect(
            serverHasTaskUpdate(
              server,
              renamed.copyWith(recurrenceRule: different),
            ),
            isFalse,
          );
        }

        final pending = renamed.copyWith(
          sourceCalendarData: server.sourceCalendarData,
          sourceTodoIndex: server.sourceTodoIndex,
          title: 'Second rename',
          etag: server.etag,
        );
        respond = (request) =>
            http.Response('', 204, headers: {'etag': '"new"'});
        expect(await update(pending), isA<Success<Task>>());
        final body = requests.last.body;
        expect(body, contains('SUMMARY:Second rename'));
        expect(body, contains(dates));
        expect(body, contains(completed));
        expect(body, contains('RRULE:FREQ=DAILY;COUNT=3'));
      },
    );

    test('H01 grouped all-day exclusions retain history', () async {
      final pending = advanceExcludedOccurrence(renamed)!;
      const next = 'EXDATE;VALUE=DATE:20261217';
      const grouped = 'EXDATE;VALUE=DATE:20261217,20261216';
      respond = (request) {
        if (request.method == 'PUT') return http.Response('', 204);
        final body = requests.first.body;
        expect(body, contains('$exclusion\r\n'));
        expect(body, contains('$next\r\n'));
        return http.Response.bytes(
          utf8.encode(
            body.replaceFirst('$exclusion\r\n', '').replaceFirst(next, grouped),
          ),
          200,
          headers: {'etag': '"stored"'},
        );
      };
      final saved = await update(pending);
      expect(saved, isA<Success<Task>>());
      final server = (saved as Success<Task>).value;
      expect(server.dueAt, DateTime.utc(2026, 12, 19));
      expect(server.sourceCalendarData, contains(completed));
      expect(server.sourceCalendarData, contains(grouped));
      expect(serverHasTaskUpdate(server, pending), isTrue);
      for (final change in [
        next,
        exclusion,
        '$grouped,20261218',
        '$grouped,20261217',
        'EXDATE;VALUE=DATE;X-LOCAL=1:20261217,20261216',
        'EXDATE;VALUE=DATE:20261217,20260230',
        'EXDATE:20261217T000000Z,20261216T000000Z',
      ]) {
        final changed = server.copyWith(
          sourceCalendarData: server.sourceCalendarData!.replaceFirst(
            grouped,
            change,
          ),
          sourceTodoIndex: 0,
        );
        expect(serverHasTaskUpdate(changed, pending), isFalse, reason: change);
      }
      final missing = server.copyWith(
        sourceCalendarData: server.sourceCalendarData!.replaceFirst(
          completed,
          '',
        ),
        sourceTodoIndex: 0,
      );
      expect(serverHasTaskUpdate(missing, pending), isFalse);
    });

    for (final (label, from, to) in [
      ('unchanged', dates, dates),
      (
        'shifted master',
        dates,
        'DTSTART;VALUE=DATE:20261217\r\nDUE;VALUE=DATE:20261218',
      ),
      ('lost final day', exclusion, '$exclusion\r\nEXDATE;VALUE=DATE:20261218'),
    ]) {
      test(
        'GET verifies the full schedule with the same first open day ($label)',
        () async {
          respond = (request) {
            if (request.method == 'PUT') return http.Response('', 204);
            final body = requests.first.body;
            expect(body, contains(from));
            expect(body, contains(completed));
            return http.Response.bytes(
              utf8.encode(body.replaceFirst(from, to)),
              200,
              headers: {'etag': '"stored"'},
            );
          };
          final saved = await update(renamed);
          expect(requests.map((r) => r.method), ['PUT', 'GET']);
          if (from == to) {
            expect((saved as Success<Task>).value.dueAt, renamed.dueAt);
          } else {
            expect(
              (saved as Failure<Task>).error.code,
              AppErrorCode.syncConflict,
            );
          }
        },
      );
    }
  });

  group('D05 timed series returned by a second client', () {
    const trigger = 'TRIGGER;RELATED=START;X-TEST="a:b":-PT15M';
    const schedule =
        'DTSTART:20261219T090000Z\r\nDUE:20261219T090000Z\r\n'
        'RRULE:FREQ=DAILY\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\n'
        'DESCRIPTION:Leave soon\r\n$trigger\r\nEND:VALARM';
    Task timed([String fields = schedule]) => edit.copyWith(
      dueAt: DateTime.utc(2026, 12, 19, 9),
      reminderAt: DateTime.utc(2026, 12, 19, 8, 45),
      recurrenceRule: 'FREQ=DAILY',
      sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
        'END:VTODO',
        '$fields\r\nEND:VTODO',
      ),
    );
    Task advance() => timed().copyWith(
      pendingRepeatStart: DateTime.utc(2026, 12, 20, 8, 59, 59),
      dueAt: DateTime.utc(2026, 12, 20, 9),
      reminderAt: DateTime.utc(2026, 12, 20, 8, 45),
    );

    for (final alarm in [true, false]) {
      test(
        'GET accepts an equivalent zero-length advance (END alarm: $alarm)',
        () async {
          respond = (request) {
            if (request.method == 'PUT') return http.Response('', 204);
            final body = requests.first.body;
            expect(body, contains('DTSTART:20261220T085959Z'));
            expect(body.contains('RELATED=END:-PT15M'), alarm);
            return http.Response.bytes(
              utf8.encode(body.replaceFirst('T085959Z', 'T090000Z')),
              200,
              headers: {'etag': '"stored"'},
            );
          };
          final task = advance().copyWith(clearReminderAt: !alarm);
          final saved = await update(task);
          expect(saved, isA<Success<Task>>());
          final value = (saved as Success<Task>).value;
          expect(value.dueAt, task.dueAt);
          expect(value.reminderAt, task.reminderAt);
          expect(value.pendingRepeatStart, isNull);
        },
      );
    }

    test(
      'GET rejects a midnight rewrite that changes the monthly repeat day',
      () async {
        final monthEnd = advance().copyWith(
          pendingRepeatStart: DateTime.utc(2027, 1, 31, 23, 59, 59),
          dueAt: DateTime.utc(2027, 2, 1),
          recurrenceRule: 'FREQ=MONTHLY',
          clearReminderAt: true,
        );
        respond = (request) {
          if (request.method == 'PUT') return http.Response('', 204);
          final body = requests.first.body;
          expect(body, contains('DTSTART:20270131T235959Z'));
          return http.Response.bytes(
            utf8.encode(
              body.replaceFirst('20270131T235959Z', '20270201T000000Z'),
            ),
            200,
            headers: {'etag': '"stored"'},
          );
        };
        final saved = await update(monthEnd);
        expect(requests.map((r) => r.method), ['PUT', 'GET']);
        expect((saved as Failure<Task>).error.code, AppErrorCode.syncConflict);
      },
    );

    test('GET rejects a zero-length rewrite with a malformed alarm', () async {
      respond = (request) {
        if (request.method == 'PUT') return http.Response('', 204);
        final body = requests.first.body.replaceFirst('T085959Z', 'T090000Z');
        return http.Response.bytes(
          utf8.encode(
            body.replaceFirst(
              'END:VTODO',
              'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Alert\r\n'
                  'TRIGGER;RELATED=END:bogus\r\nEND:VALARM\r\nEND:VTODO',
            ),
          ),
          200,
          headers: {'etag': '"stored"'},
        );
      };
      final saved = await update(advance().copyWith(clearReminderAt: true));
      expect((saved as Failure<Task>).error.code, AppErrorCode.syncConflict);
    });

    test('GET cannot move a final start across an inclusive UNTIL', () async {
      final last = advance().copyWith(
        recurrenceRule: 'FREQ=DAILY;UNTIL=20261220T085959Z',
        clearReminderAt: true,
      );
      respond = (request) {
        if (request.method == 'PUT') return http.Response('', 204);
        final body = requests.first.body;
        expect(body, contains('UNTIL=20261220T085959Z'));
        return http.Response.bytes(
          utf8.encode(
            body.replaceFirst(
              'DTSTART:20261220T085959Z',
              'DTSTART:20261220T090000Z',
            ),
          ),
          200,
          headers: {'etag': '"stored"'},
        );
      };
      final saved = await update(last);
      expect(requests.map((r) => r.method), ['PUT', 'GET']);
      expect((saved as Failure<Task>).error.code, AppErrorCode.syncConflict);
    });

    test(
      'explicit START keeps trigger parameters and the exact offset',
      () async {
        respond = (_) => http.Response('', 204, headers: {'etag': '"new"'});
        expect(await update(timed()), isA<Success<Task>>());
        expect(
          requests.single.body,
          contains('TRIGGER;X-TEST="a:b";RELATED=END:-PT15M'),
        );
      },
    );

    test(
      'changing or removing the reminder before sync respects the edit',
      () async {
        respond = (_) => http.Response('', 204, headers: {'etag': '"new"'});
        expect(
          await update(advance().copyWith(clearReminderAt: true)),
          isA<Success<Task>>(),
        );
        expect(requests.last.body, isNot(contains('VALARM')));
        expect(
          await update(
            advance().copyWith(reminderAt: DateTime.utc(2026, 12, 20, 8, 30)),
          ),
          isA<Success<Task>>(),
        );
        expect(requests.last.body, contains('TRIGGER;RELATED=END:-PT30M'));
        expect(requests.last.body, isNot(contains('-PT15M')));
      },
    );

    test(
      'ambiguous or dependent schedules are never repaired by guesswork',
      () async {
        for (final fields in [
          schedule.replaceFirst(
            'DTSTART:20261219T090000Z',
            'DTSTART:20261219T091500Z',
          ),
          schedule.replaceFirst(trigger, '$trigger\r\nTRIGGER:-PT15M'),
          schedule.replaceFirst(
            trigger,
            'TRIGGER;RELATED=START;RELATED=END:-PT15M',
          ),
          schedule.replaceFirst(trigger, 'TRIGGER:-P1D'),
          '$schedule\r\nEXDATE:20261221T090000Z',
          '$schedule\r\nRDATE:20261221T090000Z',
          '$schedule\r\nEXRULE:FREQ=WEEKLY',
          '$schedule\r\nDURATION:PT1H',
          '$schedule\r\nBEGIN:VALARM\r\nTRIGGER:-PT15M\r\nEND:VALARM',
        ]) {
          final result = await update(timed(fields));
          expect((result as Failure<Task>).error, invalidTaskSchedule);
          expect(requests, isEmpty);
        }
      },
    );

    test('GET after PUT checks the start and recurring alarm, even with identical due and reminder times', () async {
      for (final (from, to) in [
        ('DTSTART:20261220T085959Z', 'DTSTART:20261220T080000Z'),
        (
          'TRIGGER;X-TEST="a:b";RELATED=END:-PT15M',
          'TRIGGER;VALUE=DATE-TIME:20261220T084500Z',
        ),
      ]) {
        requests.clear();
        respond = (request) {
          if (request.method == 'PUT') return http.Response('', 204);
          expect(requests.first.body, contains(from));
          return http.Response.bytes(
            utf8.encode(requests.first.body.replaceFirst(from, to)),
            200,
            headers: {'etag': '"other"'},
          );
        };
        final result = await update(advance());
        expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
      }
    });
  });

  test(
    'a strong PUT stores the normalized rule and preserves the next edit',
    () async {
      respond = (_) => http.Response('', 204, headers: {'etag': '"new"'});
      final result = await update(
        edit.copyWith(
          dueAt: DateTime.utc(2026, 12, 17),
          dueIsDateOnly: true,
          recurrenceRule: 'BYHOUR=9;COUNT=3;FREQ=DAILY',
        ),
      );
      final saved = (result as Success<Task>).value;
      expect(saved.recurrenceRule, 'FREQ=DAILY;COUNT=3');
      expect(saved.sourceCalendarData, contains('DTSTART;VALUE=DATE:20261216'));
      final second = await update(saved.copyWith(title: 'Renamed'));
      expect(second, isA<Success<Task>>());
      expect(requests.last.body, contains('DTSTART;VALUE=DATE:20261216'));
      expect(requests.last.body, contains('DUE;VALUE=DATE:20261217'));
      expect(requests.last.body, contains('RRULE:FREQ=DAILY;COUNT=3'));
    },
  );

  test('a repeated local hour round-trips as the first occurrence', () async {
    respond = (request) {
      if (request.method == 'PUT') {
        return http.Response('', 204, headers: {'etag': '"new"'});
      }
      return http.Response('''
<multistatus xmlns="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <response><href>/tasks/task.ics</href><propstat><prop><getetag>"fold"</getetag>
    <c:calendar-data>BEGIN:VCALENDAR
BEGIN:VTODO
UID:task
SUMMARY:Recurring
DTSTART;TZID=Australia/Sydney:20270404T022959
DUE;TZID=Australia/Sydney:20270404T023000
RRULE:COUNT=3;FREQ=DAILY
END:VTODO
END:VCALENDAR</c:calendar-data>
  </prop><status>HTTP/1.1 200 OK</status></propstat></response>
</multistatus>''', 207);
    };
    final original = (await load() as Success<List<Task>>).value.single;
    expect(original.dueAt, DateTime.utc(2027, 4, 3, 15, 30));
    final saved = (await update(
      original.copyWith(title: 'Renamed'),
    ) as Success<Task>).value;
    expect(
      saved.sourceCalendarData,
      contains('DTSTART;TZID=Australia/Sydney:20270404T022959'),
    );
    expect(saved.recurrenceRule, 'FREQ=DAILY;COUNT=3');
    expect(saved.dueAt, original.dueAt);
  });

  test('a verified rule can change order but not its count', () async {
    final repeat = edit.copyWith(
      repeatStartDate: DateTime.utc(2026, 12, 17),
      recurrenceRule: 'FREQ=DAILY;INTERVAL=2;COUNT=4',
    );
    for (final count in [4, 5]) {
      requests.clear();
      respond = (request) {
        if (request.method == 'PUT') return http.Response('', 204);
        final body = requests.first.body.replaceFirst(
          'FREQ=DAILY;INTERVAL=2;COUNT=4',
          'COUNT=$count;FREQ=DAILY;INTERVAL=2',
        );
        return http.Response.bytes(
          utf8.encode(body),
          200,
          headers: {'content-type': 'text/calendar', 'etag': '"changed"'},
        );
      };
      final result = await update(repeat);
      expect(requests.map((r) => r.method), ['PUT', 'GET']);
      if (count == 4) {
        expect((result as Success<Task>).value.etag, '"changed"');
      } else {
        expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
      }
    }
  });

  test('unsupported controls in local text block the PUT', () async {
    for (final task in [
      edit.copyWith(title: 'Title\u0000here'),
      edit.copyWith(description: 'Bad\u007fnotes'),
    ]) {
      final result = await update(task);
      expect(requests, isEmpty);
      expect((result as Failure<Task>).error, invalidTaskText);
    }
  });

  test('strong PUT ETags are stored with the exact submitted body', () async {
    respond = (_) => http.Response('', 201, headers: {'etag': '"new"'});
    final created = (await create() as Success<Task>).value;
    expect(created.etag, '"new"');
    expect(created.sourceCalendarData, requests.single.body);
    expect(created.sourceTodoIndex, 0);
    expect(requests.single.headers['if-none-match'], '*');

    respond = (_) => http.Response('', 204, headers: {'etag': '"updated"'});
    final saved = (await update(edit) as Success<Task>).value;
    expect(saved.etag, '"updated"');
    expect(saved.sourceCalendarData, requests.last.body);
    expect(saved.sourceCalendarData, isNot(edit.sourceCalendarData));
    expect(saved.localId, edit.localId);
    expect(requests.last.headers['if-match'], '"old"');
    expect(requests.map((request) => request.method), ['PUT', 'PUT']);
  });

  test(
    'weak create tag fetches and retains normalised data on the next edit',
    () async {
      late String stored;
      respond = (request) {
        if (request.method == 'PUT') {
          stored = request.body.replaceFirst(
            'END:VTODO',
            'X-SERVER:Normalisé\r\nEND:VTODO',
          );
          return http.Response('', 201, headers: {'etag': 'W/"weak"'});
        }
        return http.Response.bytes(
          utf8.encode(stored),
          200,
          headers: {'content-type': 'text/calendar', 'etag': '"canonical"'},
        );
      };
      final saved = (await create() as Success<Task>).value;
      expect(requests.map((r) => r.method), ['PUT', 'GET']);
      expect(requests.last.url, requests.first.url);
      expect(requests.last.followRedirects, isFalse);
      expect(requests.last.headers['cache-control'], 'no-cache');
      expect(saved.title, draft.title);
      expect(saved.manualOrder, draft.manualOrder);
      expect(saved.sourceCalendarData, stored);
      expect(saved.etag, '"canonical"');

      respond = (_) => http.Response('', 204, headers: {'etag': '"next"'});
      expect(
        await update(saved.copyWith(title: 'Edited')),
        isA<Success<Task>>(),
      );
      expect(requests.last.headers['if-match'], '"canonical"');
      expect(requests.last.body, contains('X-SERVER:Normalisé'));
    },
  );

  test('a fixed UTC+8 repeat survives PUT and GET with its early alarm', () async {
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'PUT') return http.Response('', 204);
      return http.Response.bytes(
        requests.first.bodyBytes,
        200,
        headers: {'etag': '"new"'},
      );
    });
    addTearDown(client.close);
    service = HttpCalDavDiscoveryService(
      client: client,
      localTimeZoneId: 'Etc/GMT-8',
    );
    final due = DateTime.utc(2026, 12, 24, 4, 15);
    final alarm = due.subtract(const Duration(minutes: 15));
    final result = await update(
      edit.copyWith(
        recurrenceRule: 'FREQ=DAILY',
        dueAt: due,
        reminderAt: alarm,
      ),
    );
    expect(requests.map((r) => r.method), ['PUT', 'GET']);
    final body = requests.first.body;
    expect(body, contains('BEGIN:VTIMEZONE'));
    expect(body, contains('TZID:Etc/GMT-8'));
    expect(body, contains('DTSTART;TZID=Etc/GMT-8:20261224T121459'));
    expect(body, contains('DUE;TZID=Etc/GMT-8:20261224T121500'));
    expect(body, contains('TRIGGER;RELATED=END:-PT15M'));
    final saved = (result as Success<Task>).value;
    expect(saved.dueAt, due);
    expect(saved.reminderAt, alarm);
  });

  test('verification must retain the start even without a due date', () async {
    const start = 'DTSTART:20261224T090000Z\r\n';
    final task = edit.copyWith(
      sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
        'END:VTODO',
        '${start}END:VTODO',
      ),
    );
    for (final replacement in ['', 'DTSTART:20261224T100000Z\r\n']) {
      requests.clear();
      respond = (request) {
        if (request.method == 'PUT') return http.Response('', 204);
        return http.Response.bytes(
          utf8.encode(requests.first.body.replaceFirst(start, replacement)),
          200,
          headers: {'etag': '"canonical"'},
        );
      };
      final result = await update(task);
      expect(requests.map((r) => r.method), ['PUT', 'GET']);
      expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
    }
  });

  test(
    'a verification GET dropping one attachment triggers review',
    () async {
      const binary = 'ATTACH;ENCODING=BASE64;VALUE=BINARY:SGVsbG8=\r\n';
      const link = 'ATTACH:https://files.example.test/plan.txt\r\n';
      const attachments = '$binary$link$binary';
      final task = edit.copyWith(
        sourceCalendarData: edit.sourceCalendarData!.replaceFirst(
          'END:VTODO',
          '${attachments}END:VTODO',
        ),
      );
      for (final (tag, dropped) in [(null, binary), ('W/"weak"', link)]) {
        requests.clear();
        respond = (request) {
          if (request.method == 'PUT') {
            return http.Response('', 204, headers: {'etag': ?tag});
          }
          final stored = requests.first.body.replaceFirst(dropped, '');
          return http.Response.bytes(
            utf8.encode(stored),
            200,
            headers: {'etag': '"canonical"'},
          );
        };
        final result = await update(task);
        expect(requests.map((r) => r.method), ['PUT', 'GET']);
        expect(requests.map((r) => r.url), everyElement(task.remoteUri));
        expect(requests.first.body, contains(attachments));
        expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
      }
    },
  );

  test(
    'a concurrent edit or different UID after PUT triggers review',
    () async {
      for (final (original, changedLine) in [
        ('SUMMARY:${edit.title}', 'SUMMARY:Changed'),
        ('UID:task', 'UID:different'),
        ('END:VTODO', 'PRIORITY:1\r\nEND:VTODO'),
      ]) {
        requests.clear();
        respond = (request) {
          if (request.method == 'PUT') return http.Response('', 204);
          final changed = requests.first.body.replaceFirst(
            original,
            changedLine,
          );
          return http.Response.bytes(
            utf8.encode(changed),
            200,
            headers: {'etag': '"other"'},
          );
        };
        final result = await update(edit);
        expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
        expect(requests.map((r) => r.method), ['PUT', 'GET']);
      }
    },
  );

  test(
    'failed reconciliation cannot retry a create or update unconditionally',
    () async {
      for (final isCreate in [true, false]) {
        requests.clear();
        respond = (request) {
          if (request.method == 'GET') return http.Response('', 503);
          return http.Response('', requests.length == 1 ? 201 : 412);
        };
        Future<Result<Task>> write() => isCreate ? create() : update(edit);
        expect(await write(), isA<Failure<Task>>());
        expect(await write(), isA<Failure<Task>>());
        expect(requests.map((r) => r.method), [
          'PUT',
          'GET',
          'PUT',
          if (isCreate) 'GET',
        ]);
        expect(requests.map((r) => r.url), everyElement(requests.first.url));
        for (final request in [requests.first, requests[2]]) {
          expect(
            request.headers[isCreate ? 'if-none-match' : 'if-match'],
            isCreate ? '*' : '"old"',
          );
        }
      }
    },
  );

  test('a create collision requires an exact body and strong ETag', () async {
    for (final (tag, extra) in [
      ('W/"weak"', ''),
      ('"other"', 'X-OTHER:server edit\r\n'),
    ]) {
      requests.clear();
      respond = (request) {
        if (request.method == 'PUT') return http.Response('', 412);
        return http.Response.bytes(
          utf8.encode(
            requests.first.body.replaceFirst('END:VTODO', '${extra}END:VTODO'),
          ),
          200,
          headers: {'etag': tag},
        );
      };
      final result = await create();
      expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
      expect(requests.map((r) => r.method), ['PUT', 'GET']);
      expect(requests.last.url, requests.first.url);
      expect(requests.first.headers['if-none-match'], '*');
    }
  });

  group('DAV write refusals', () {
    const invalid = '<c:valid-calendar-data/>';
    const collision =
        '<c:no-uid-conflict><d:href>/private.ics</d:href></c:no-uid-conflict>';
    for (final (status, condition, hint) in [
      (403, '', 'permission'),
      (403, '<d:need-privileges/>', 'permission'),
      (403, invalid, 'calendar data'),
      (409, invalid, 'calendar data'),
      (403, collision, 'identifier'),
      (409, collision, 'identifier'),
      (403, '<c:max-resource-size/>', 'large'),
      (413, '', 'large'),
      (422, '', 'calendar data'),
      (409, '', 'refused'),
      (403, '<d:valid-calendar-data/>', 'permission'),
      (403, '<d:wrapper>$invalid</d:wrapper>', 'permission'),
      (403, '<broken', 'permission'),
    ]) {
      test('HTTP $status with $condition gives a safe $hint action', () async {
        respond = (_) => http.Response(
          '<d:error xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">'
          '$condition<d:responsedescription>private</d:responsedescription>'
          '</d:error>',
          status,
        );
        for (final result in [await create(), await update(edit)]) {
          final error = (result as Failure<Task>).error;
          expect(error.code, AppErrorCode.writeRejected);
          expect(error.message, contains(hint));
          expect(error.message, isNot(contains('private')));
        }
        expect(requests.map((r) => r.method), ['PUT', 'PUT']);
      });
    }

    test('only a stale conditional edit gets version review', () async {
      respond = (_) => http.Response('', 412);
      final stale = await update(edit) as Failure<Task>;
      expect(stale.error.code, AppErrorCode.syncConflict);
      respond = (_) => http.Response('', 401);
      final denied = await update(edit) as Failure<Task>;
      expect(denied.error.code, AppErrorCode.authenticationFailed);
      respond = (_) => http.Response('', 403);
      final read = await load() as Failure<List<Task>>;
      expect(read.error.code, AppErrorCode.accessDenied);
      expect(read.error.message, contains('permission'));
    });

    test('a 404 on creation has no existing object to check', () async {
      respond = (_) => http.Response('', 404);
      final failed = await create() as Failure<Task>;
      expect(failed.error.code, AppErrorCode.taskCollectionNotFound);
      expect(requests.single.headers['if-none-match'], '*');
    });
  });

  group('HTTP 404 on an existing task', () {
    final source = edit.sourceCalendarData!;
    final replacement = source.replaceFirst('UID:task', 'UID:replacement');
    final ambiguous = replacement.replaceFirst(
      'SUMMARY:',
      'UID:task\r\nSUMMARY:',
    );
    const conflict = AppErrorCode.syncConflict;
    const missing = AppErrorCode.taskCollectionNotFound;
    const unavailable = AppErrorCode.serverUnavailable;
    for (final (outcome, status, tag, body, expected) in [
      ('same version', 200, '"old"', source, AppErrorCode.writeRejected),
      ('changed ETag', 200, '"new"', source, conflict),
      ('different UID', 200, '"old"', replacement, conflict),
      ('two UIDs', 200, '"old"', ambiguous, conflict),
      ('malformed data', 200, '"old"', 'BEGIN:VCALENDAR', conflict),
      ('weak ETag', 200, 'W/"old"', source, conflict),
      ('missing ETag', 200, null, source, conflict),
      ('missing', 404, null, '', missing),
      ('gone', 410, null, '', missing),
      ('partial response', 206, '"old"', source, unavailable),
      ('redirect', 302, null, '', unavailable),
      ('bad credentials', 401, null, '', AppErrorCode.authenticationFailed),
      ('denied read', 403, null, '', AppErrorCode.accessDenied),
      ('server error', 503, null, '', unavailable),
      ('storage full', 507, null, '', AppErrorCode.insufficientStorage),
      ('lost connection', null, null, '', unavailable),
    ]) {
      test('PUT and DELETE check once with GET ($outcome)', () async {
        respond = (request) {
          const other = 'https://other.example.test/object';
          if (request.method != 'GET') {
            return http.Response('', 404, headers: {'location': other});
          }
          if (status == null) throw http.ClientException('Connection lost');
          return http.Response(
            body,
            status,
            headers: {'etag': ?tag, if (status == 302) 'location': other},
          );
        };

        final put = await update(edit) as Failure<Task>;
        final removal = await delete(edit);
        expect(requests.map((r) => r.method), ['PUT', 'GET', 'DELETE', 'GET']);
        expect(requests.map((r) => r.url), everyElement(edit.remoteUri));
        for (final request in requests) {
          if (request.method == 'GET') {
            expect(request.followRedirects, isFalse);
            expect(request.headers['cache-control'], 'no-cache');
            expect(request.headers['if-match'], isNull);
          } else {
            expect(request.headers['if-match'], edit.etag);
          }
        }
        expect(put.error.code, expected);
        if (expected == missing) {
          expect(removal, isA<Success<void>>());
          return;
        }
        final failed = removal as Failure<void>;
        expect(
          failed.error.code,
          status == 302 || status == 206
              ? AppErrorCode.deleteUnconfirmed
              : expected,
        );
        if (expected == AppErrorCode.writeRejected) {
          expect(put.error.rejection, WriteRejection.permission);
          expect(failed.error.rejection, WriteRejection.permission);
        }
      });
    }
  });

  test(
    'DELETE accepts only a completed operation or an absent resource',
    () async {
      for (final status in [200, 204, 410, 201, 206, 207, 208]) {
        requests.clear();
        respond = (_) => http.Response('', status);
        final result = await delete(edit);
        if (const {200, 204, 410}.contains(status)) {
          expect(result, isA<Success<void>>(), reason: 'HTTP $status');
        } else {
          expect(
            (result as Failure<void>).error.code,
            AppErrorCode.deleteUnconfirmed,
            reason: 'HTTP $status',
          );
        }
        expect(requests.single.method, 'DELETE');
        expect(requests.single.headers['if-match'], edit.etag);
      }
    },
  );

  group('DELETE accepted for later processing', () {
    for (final (status, tag, error) in [
      (404, null, null),
      (410, null, null),
      (200, '"old"', AppErrorCode.deleteUnconfirmed),
      (200, null, AppErrorCode.deleteUnconfirmed),
      (200, 'W/"weak"', AppErrorCode.deleteUnconfirmed),
      (200, '"replacement"', AppErrorCode.syncConflict),
      (202, null, AppErrorCode.deleteUnconfirmed),
      (302, null, AppErrorCode.deleteUnconfirmed),
      (401, null, AppErrorCode.authenticationFailed),
      (403, null, AppErrorCode.accessDenied),
      (503, null, AppErrorCode.serverUnavailable),
      (507, null, AppErrorCode.insufficientStorage),
      (null, null, AppErrorCode.serverUnavailable),
    ]) {
      test(
        'checks the original resource once after 202 ($status, $tag)',
        () async {
          respond = (request) {
            if (request.method == 'DELETE') {
              return http.Response(
                '',
                202,
                headers: {'location': 'https://other.example.test/jobs/1'},
              );
            }
            if (status == null) throw http.ClientException('Connection lost');
            return http.Response(
              '',
              status,
              headers: {
                'etag': ?tag,
                if (status == 302) 'location': 'https://other.example.test/',
              },
            );
          };
          final result = await delete(edit);
          expect(requests.map((r) => r.method), ['DELETE', 'GET']);
          expect(requests.first.headers['if-match'], edit.etag);
          expect(requests.last.url, edit.remoteUri);
          expect(requests.last.followRedirects, isFalse);
          expect(requests.last.headers['cache-control'], 'no-cache');
          expect(requests.last.headers['if-match'], isNull);
          if (error == null) {
            expect(result, isA<Success<void>>());
          } else {
            expect((result as Failure<void>).error.code, error);
          }
        },
      );
    }
  });

  test(
    'missing or invalid validator prevents both update and delete',
    () async {
      respond = (_) => http.Response('', 204);
      for (final tag in [
        null,
        '',
        '*',
        'W/"old"',
        'old',
        '"a","b"',
        '"has space"',
      ]) {
        final task = edit.copyWith(etag: tag, clearEtag: tag == null);
        final put = await update(task);
        final removal = await delete(task);
        expect((put as Failure<Task>).error.code, AppErrorCode.syncConflict);
        expect(
          (removal as Failure<void>).error.code,
          AppErrorCode.syncConflict,
        );
      }
      expect(requests, isEmpty);
    },
  );

  test(
    'unusable server data or validator after PUT never reports success',
    () async {
      for (final (status, etag, malformed) in [
        (200, null, false),
        (200, 'W/"weak"', false),
        (200, '"strong"', true),
        (206, '"partial"', false),
      ]) {
        requests.clear();
        respond = (request) {
          if (request.method == 'PUT') return http.Response('', 204);
          return http.Response.bytes(
            malformed
                ? utf8.encode('BEGIN:VCALENDAR')
                : requests.first.bodyBytes,
            status,
            headers: {'etag': ?etag},
          );
        };
        expect(await update(edit), isA<Failure<Task>>());
        expect(requests.map((r) => r.method), ['PUT', 'GET']);
      }
    },
  );

  test('REPORT requires one quoted strong validator per task', () async {
    for (final tag in ['W/"weak"', '*', 'unquoted', '"a", "b"', '"a,b"']) {
      respond = (_) => http.Response('''
<multistatus xmlns="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <response>
    <href>/tasks/existing.ics</href>
    <propstat><prop>
      <getetag>$tag</getetag>
      <c:calendar-data>${edit.sourceCalendarData}</c:calendar-data>
    </prop><status>HTTP/1.1 200 OK</status></propstat>
  </response>
</multistatus>''', 207);
      final result = await load();
      if (tag == '"a,b"') {
        expect((result as Success<List<Task>>).value.single.etag, tag);
      } else {
        expect(result, isA<Failure<List<Task>>>());
      }
    }
  });
}
