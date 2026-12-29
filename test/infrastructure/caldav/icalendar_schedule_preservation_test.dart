import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_advance.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

import '../../support/fake_caldav_server.dart';

void main() {
  late FakeCalDavServer server;
  late FakeCalDavTaskCollection remote;
  late HttpCalDavDiscoveryService service;
  late TaskCollection list;

  void useZone(String id) {
    final client = server.createClient();
    addTearDown(client.close);
    service = HttpCalDavDiscoveryService(client: client, localTimeZoneId: id);
  }

  setUp(() async {
    server = await FakeCalDavServer.start();
    addTearDown(server.close);
    useZone('Australia/Perth');
    remote = server
        .addAccount(username: 'demo', password: 'secret')
        .addTaskCollection(id: 'tasks', displayName: 'Tasks');
    list = TaskCollection(
      accountId: 'demo',
      collectionId: 'tasks',
      collectionUrl: remote.collectionUrl(server.origin),
      displayName: 'Tasks',
    );
  });

  Future<Task> load() async {
    final result = await service.loadTasks(
      accountId: list.accountId,
      serverUrl: server.accountUrl('demo'),
      collections: [list],
      username: 'demo',
      password: 'secret',
    );
    return (result as Success<List<Task>>).value.single;
  }

  Future<Result<Task>> save(Task task) => service.updateTask(
    serverUrl: server.accountUrl('demo'),
    task: task.copyWith(syncStatus: TaskSyncStatus.pendingUpdate),
    username: 'demo',
    password: 'secret',
  );

  for (final (batch, id, due, field, replacement) in [
    ('6AH', 'H33', DateTime.utc(2027, 1, 20, 1), 'X-ORLIN-TEST:H33\r\n', ''),
    (
      '6AI',
      'H34',
      DateTime.utc(2027, 1, 20, 3),
      'DTSTART:20270120T020000Z\r\n',
      '',
    ),
    (
      '6AJ',
      'H35',
      DateTime.utc(2027, 1, 20, 5, 30),
      'DUE:20270120T133000',
      'DUE:20270120T053000Z',
    ),
  ]) {
    for (final changed in [false, true]) {
      final outcome = changed ? 'flags a changed field' : 'keeps the details';
      test('Batch $batch $id rename $outcome on GET and REPORT', () async {
        // The import file bundles three UIDs. CalDAV stores each separately.
        final uid = 'phase6aj-${id.toLowerCase()}@orlin.invalid';
        final calendar = File('test/fixtures/phase6aj-verification.ics')
            .readAsStringSync()
            .replaceAllMapped(
              RegExp(r'BEGIN:VTODO.*?END:VTODO\r?\n', dotAll: true),
              (match) => match[0]!.contains('UID:$uid') ? match[0]! : '',
            );
        remote.addTask(objectName: '$id.ics', calendarData: calendar);
        final task = await load();
        expect(task.uid, uid);
        expect(task.dueAt, due);
        expect(
          task.reminderAt,
          id == 'H33' ? DateTime.utc(2027, 1, 20, 0, 45) : null,
        );
        expect(task.recurrenceRule, id == 'H35' ? 'FREQ=DAILY;COUNT=3' : null);
        final draft = task.copyWith(
          title: '$id Renamed',
          syncStatus: TaskSyncStatus.pendingUpdate,
        );
        server.normalizeUpload = (body) => changed
            ? body.replaceFirst(field, replacement)
            : body.replaceFirst('DUE:', 'DUE;VALUE=DATE-TIME:');
        final result = await save(draft);
        if (changed) {
          expect(
            (result as Failure<Task>).error.code,
            AppErrorCode.syncConflict,
          );
        } else {
          expect(result, isA<Success<Task>>());
        }
        final stored = await load();
        expect(server.requests.map((r) => r.method), [
          'REPORT',
          'PUT',
          'GET',
          'REPORT',
        ]);
        final uploaded = server.requests[1].body;
        expect(uploaded, contains(field));
        if (id == 'H33') {
          expect(uploaded, contains('DESCRIPTION:Check the label'));
          expect(uploaded, contains('TRIGGER;RELATED=END:-PT15M'));
          expect(uploaded, contains('REPEAT:2'));
          expect(uploaded, contains('DURATION:PT5M'));
        }
        if (id == 'H35') {
          expect(uploaded, contains('DTSTART:20270120T130000\r\n'));
          expect(uploaded, contains('DUE:20270120T133000\r\n'));
        }
        expect(stored.title, draft.title);
        expect(stored.dueAt, due);
        expect(stored.reminderAt, task.reminderAt);
        expect(
          serverHasTaskUpdate(
            stored,
            draft,
            localTimeZoneId: 'Australia/Perth',
          ),
          !changed,
        );
      });
    }
  }

  final sydney = buildVTimezoneLines(
    resolveCalendarZone('Australia/Sydney')!,
    fromYear: 2026,
    toYear: 2027,
  );

  Future<Task> seed(
    List<String> schedule, {
    List<String> zone = const [],
    String trigger = 'TRIGGER;RELATED=END:-PT15M',
    List<String> alarmDetails = const [],
  }) {
    remote.addTask(
      objectName: 'series.ics',
      calendarData: [
        'BEGIN:VCALENDAR',
        'VERSION:2.0',
        'PRODID:-//Example//Tests//EN',
        ...zone,
        'BEGIN:VTODO',
        'UID:series',
        'DTSTAMP:20261001T010000Z',
        'SUMMARY:Original',
        ...schedule,
        'BEGIN:VALARM',
        'ACTION:DISPLAY',
        'DESCRIPTION:Reminder',
        trigger,
        ...alarmDetails,
        'END:VALARM',
        'END:VTODO',
        'END:VCALENDAR',
      ].join('\r\n'),
    );
    return load();
  }

  group('Batch 6AN separate start and deadline zones', () {
    const perth = 'Australia/Perth';
    const trigger = 'TRIGGER;RELATED=END:-P1D';
    const details = ['REPEAT:2', 'DURATION:PT5M', 'X-ALARM:Keep'];

    for (final day in [4, 5]) {
      test('offline advance to $day October preserves both zones', () async {
        final task = await seed(
          [
            'DTSTART;TZID=$perth:20261003T160000',
            'DUE;TZID=Australia/Sydney:20261003T190000',
            'RRULE:FREQ=DAILY;COUNT=3',
          ],
          zone: sydney,
          trigger: trigger,
          alarmDetails: details,
        );
        Task advance(Task task) =>
            advanceCalendarTask(task, localTimeZoneId: perth)!;
        // The task lasts one hour. Sydney's clock moves ahead on 4 October,
        // so the reminder one local day before that deadline is 23 hours early.
        final second = advance(task);
        expect(second.reminderAt, DateTime.utc(2026, 10, 3, 10));
        final pending = (day == 4 ? second : advance(second)).copyWith(
          syncStatus: TaskSyncStatus.pendingUpdate,
        );
        expect(pending.pendingRepeatStart, DateTime.utc(2026, 10, day, 8));
        expect(pending.dueAt, DateTime.utc(2026, 10, day, 9));
        if (day == 5) {
          expect(pending.reminderAt, DateTime.utc(2026, 10, 4, 9));
          expect(advanceCalendarTask(pending, localTimeZoneId: perth), isNull);
        }
        server.normalizeUpload = (body) => body.replaceFirst(
          'VERSION:2.0\r\n',
          'VERSION:2.0\r\nX-WR-CALNAME:Test\r\n',
        );
        final result = await save(pending);
        final body = server.requests.singleWhere((r) => r.method == 'PUT').body;
        expect(body, contains('DTSTART;TZID=$perth:2026100${day}T160000'));
        final due = 'DUE;TZID=Australia/Sydney:2026100${day}T200000';
        expect(body, contains(due));
        expect(body, contains('RRULE:FREQ=DAILY;COUNT=${6 - day}'));
        expect(
          body,
          contains(['DESCRIPTION:Reminder', trigger, ...details].join('\r\n')),
        );
        expect(result, isA<Success<Task>>());
        final stored = await load();
        expect(stored.reminderAt, pending.reminderAt);
        expect(stored.dueAt, pending.dueAt);
        expect(
          serverHasTaskUpdate(stored, pending, localTimeZoneId: perth),
          isTrue,
        );
        final changed = stored.copyWith(
          sourceCalendarData: stored.sourceCalendarData!.replaceFirst(
            due,
            'DUE;TZID=$perth:2026100${day}T170000',
          ),
          sourceTodoIndex: stored.sourceTodoIndex,
        );
        expect(
          serverHasTaskUpdate(changed, pending, localTimeZoneId: perth),
          isFalse,
        );
      });
    }

    test('reject the second pass through a repeated deadline hour', () async {
      final task = await seed([
        'DTSTART;TZID=$perth:20260403T233000',
        'DUE;TZID=Australia/Sydney:20260404T033000',
        'RRULE:FREQ=DAILY;COUNT=2',
      ], zone: sydney);
      // On 5 April the next deadline is 16:30Z on 4 April, the second
      // 02:30 in Sydney. A local timestamp would select the first 02:30.
      expect(
        () => advanceCalendarTask(task, localTimeZoneId: perth),
        throwsFormatException,
      );
    });

    test('a fold in the start zone need not affect the deadline', () async {
      final task = await seed([
        'DTSTART;TZID=Australia/Sydney:20260404T013000',
        'DUE;TZID=$perth:20260404T003000',
        'RRULE:FREQ=DAILY;COUNT=2',
      ], zone: sydney);
      // This deadline is also the second 02:30 in Sydney, but is
      // unambiguous in its own zone. Keep the two-hour elapsed span.
      final next = advanceCalendarTask(task, localTimeZoneId: perth)!;
      expect(next.pendingRepeatStart, DateTime.utc(2026, 4, 4, 14, 30));
      expect(next.dueAt, DateTime.utc(2026, 4, 4, 16, 30));
      expect(await save(next), isA<Success<Task>>());
      final body = remote.objects.values.single.calendarData;
      expect(body, contains('DTSTART;TZID=Australia/Sydney:20260405T013000'));
      expect(body, contains('DUE;TZID=$perth:20260405T003000'));
    });
  });

  group('Batch 6AP mixed UTC and named times', () {
    const zone = 'Australia/Sydney';
    const perth = 'Australia/Perth';
    const trigger = 'TRIGGER;RELATED=END:-P1D';

    for (final utcStart in [true, false]) {
      final start = utcStart
          ? 'DTSTART:20261003T080000Z'
          : 'DTSTART;TZID=$zone:20261003T180000';
      final due = utcStart
          ? 'DUE;TZID=$zone:20261003T190000'
          : 'DUE:20261003T090000Z';
      for (final day in [3, 4, 5]) {
        final action = day == 3 ? 'rename' : 'advance to $day October';
        test('$action preserves the time basis of $start and $due', () async {
          final task = await seed(
            [start, due, 'RRULE:FREQ=DAILY;COUNT=3'],
            zone: sydney,
            trigger: trigger,
          );
          expect(task.dueAt, DateTime.utc(2026, 10, 3, 9));
          expect(task.reminderAt, DateTime.utc(2026, 10, 2, 9));
          var draft = task.copyWith(
            title: 'Renamed',
            syncStatus: TaskSyncStatus.pendingUpdate,
          );
          for (var i = 3; i < day; i++) {
            draft = advanceCalendarTask(draft, localTimeZoneId: perth)!;
          }
          // Sydney moves ahead on 4 October. The task still lasts an hour.
          // A nominal day before the Sydney deadline is then only 23 hours.
          final hour = day == 3 || utcStart ? 9 : 8;
          expect(draft.dueAt, DateTime.utc(2026, 10, day, hour));
          expect(
            draft.reminderAt,
            DateTime.utc(2026, 10, day - 1, utcStart && day == 4 ? 10 : hour),
          );
          server.normalizeUpload = (body) => body.replaceFirst(
            'VERSION:2.0\r\n',
            'VERSION:2.0\r\nX-WR-CALNAME:Test\r\n',
          );
          expect(await save(draft), isA<Success<Task>>());
          final body = server.requests
              .singleWhere((r) => r.method == 'PUT')
              .body;
          expect(body, contains(start.replaceFirst('20261003', '2026100$day')));
          final nextDue = utcStart
              ? 'DUE;TZID=$zone:2026100${day}T200000'
              : 'DUE:2026100${day}T080000Z';
          expect(body, contains(day == 3 ? due : nextDue));
          expect(body, contains('RRULE:FREQ=DAILY;COUNT=${6 - day}'));
          expect(body, contains(trigger));
          final stored = await load();
          expect(stored.dueAt, draft.dueAt);
          expect(stored.reminderAt, draft.reminderAt);
          expect(
            serverHasTaskUpdate(stored, draft, localTimeZoneId: perth),
            isTrue,
          );
        });
      }
    }

    test('a UTC start still rejects a second-pass Sydney deadline', () async {
      final task = await seed([
        'DTSTART:20260403T153000Z',
        'DUE;TZID=$zone:20260404T033000',
        'RRULE:FREQ=DAILY;COUNT=2',
      ], zone: sydney);
      // 16:30Z on 4 April is the second 02:30 in Sydney on 5 April.
      expect(
        () => advanceCalendarTask(task, localTimeZoneId: perth),
        throwsFormatException,
      );
    });

    test('a UTC deadline is unambiguous during the Sydney fold', () async {
      final task = await seed([
        'DTSTART;TZID=$zone:20260404T013000',
        'DUE:20260403T163000Z',
        'RRULE:FREQ=DAILY;COUNT=2',
      ], zone: sydney);
      final next = advanceCalendarTask(task, localTimeZoneId: perth)!;
      expect(next.dueAt, DateTime.utc(2026, 4, 4, 16, 30));
      expect(await save(next), isA<Success<Task>>());
      expect(
        remote.objects.values.single.calendarData,
        contains('DUE:20260404T163000Z'),
      );
    });
  });

  group('Batch 6AP and 6AQ fixture', () {
    const perth = 'Australia/Perth';
    DateTime at(int day, int hour) => DateTime.utc(2027, 10, day, hour - 8);
    final fixture = File('test/fixtures/caldav_6ap_6aq.ics').readAsStringSync();
    for (final (id, firstReminder, day, due, reminder) in const [
      ('6ap-h40', 17, 3, 17, 18),
      ('6ap-h41', 17, 3, 16, 16),
      ('6aq-h42', 18, 4, 17, 17),
    ]) {
      test('rename and complete $id once in Perth', () async {
        // Each CalDAV resource holds one UID and both supplied VTIMEZONEs.
        final uid = 'orlin-$id@example.invalid';
        final data = fixture.replaceAllMapped(
          RegExp(r'BEGIN:VTODO.*?END:VTODO\r?\n', dotAll: true),
          (match) => match[0]!.contains('UID:$uid') ? match[0]! : '',
        );
        remote.addTask(objectName: '$id.ics', calendarData: data);
        final original = await load();
        expect(original.uid, uid);
        expect(original.dueAt, at(day - 1, 17));
        expect(original.reminderAt, at(day - 2, firstReminder));
        final rename = await save(original.copyWith(title: 'Renamed'));
        final renamed = (rename as Success<Task>).value;
        final next = advanceCalendarTask(renamed, localTimeZoneId: perth)!;
        expect(await save(next), isA<Success<Task>>());
        final saved = await load();
        expect(saved.title, 'Renamed');
        expect(saved.dueAt, at(day, due));
        expect(saved.reminderAt, at(day - 1, reminder));
        expect(
          saved.recurrenceRule,
          id == '6aq-h42' ? 'FREQ=DAILY;COUNT=3' : 'FREQ=DAILY;COUNT=2',
        );
        expect(saved.sourceCalendarData, contains('TRIGGER;RELATED=END:-P1D'));
        if (id == '6aq-h42') {
          expect(
            saved.sourceCalendarData,
            contains('EXDATE;TZID=$perth:20271003T160000'),
          );
        }
      });
    }
  });

  group('Batch 6AS timed repeats with START alarms', () {
    const perth = 'Australia/Perth';
    final fixture = File('test/fixtures/caldav_6as.ics').readAsStringSync();
    Future<Task> h43() {
      remote.addTask(objectName: 'h43.ics', calendarData: fixture);
      return load();
    }

    Task advance(Task task) => advanceCalendarTask(
      task,
      localTimeZoneId: perth,
    )!.copyWith(syncStatus: TaskSyncStatus.pendingUpdate);

    for (final day in [3, 4]) {
      test(
        'H43 offline advance to $day October keeps the Sydney day',
        () async {
          final task = await h43();
          expect(task.uid, 'orlin-6as-h43@example.invalid');
          expect(task.dueAt, DateTime.utc(2027, 10, 2, 9));
          expect(task.reminderAt, DateTime.utc(2027, 10, 1, 8));
          final rename = await save(task.copyWith(title: 'Renamed'));
          final next = advance((rename as Success<Task>).value);
          // At 18:00 on 3 October Sydney is on daylight time. The previous
          // 18:00 is just 23 hours earlier, even with a deadline in UTC.
          expect(next.reminderAt, DateTime.utc(2027, 10, 2, 8));
          final draft = day == 3 ? next : advance(next);
          expect(draft.pendingRepeatStart, DateTime.utc(2027, 10, day, 7));
          expect(draft.dueAt, DateTime.utc(2027, 10, day, 8));
          if (day == 4) {
            expect(draft.reminderAt, DateTime.utc(2027, 10, 3, 7));
            expect(advanceCalendarTask(draft, localTimeZoneId: perth), isNull);
          }
          server.normalizeUpload = (body) =>
              body.replaceFirst('DUE:', 'DUE;VALUE=DATE-TIME:');
          expect(await save(draft), isA<Success<Task>>());
          final body = server.requests.lastWhere((r) => r.method == 'PUT').body;
          expect(
            body,
            contains('DTSTART;TZID=Australia/Sydney:2027100${day}T180000'),
          );
          expect(body, contains('DUE:2027100${day}T080000Z'));
          expect(body, contains('RRULE:FREQ=DAILY;COUNT=${5 - day}'));
          expect(
            body,
            contains('DESCRIPTION:Check the Sydney start\r\nTRIGGER:-P1D'),
          );
          final saved = await load();
          expect(saved.title, 'Renamed');
          expect(saved.dueAt, draft.dueAt);
          expect(saved.reminderAt, draft.reminderAt);
          expect(
            serverHasTaskUpdate(saved, draft, localTimeZoneId: perth),
            isTrue,
          );
        },
      );
    }

    for (final (trigger, matches) in [
      ('TRIGGER;VALUE=DURATION;RELATED=START:-P1D', true),
      ('TRIGGER:-PT23H', false),
      ('TRIGGER;RELATED=END:-P1D', false),
      ('TRIGGER;VALUE=DATE-TIME:20271002T080000Z', false),
    ]) {
      test(
        'H43 GET and REPORT verify the same instant with $trigger',
        () async {
          final draft = advance(await h43());
          server.normalizeUpload = (body) =>
              body.replaceFirst('TRIGGER:-P1D', trigger);
          final result = await save(draft);
          if (matches) {
            expect(result, isA<Success<Task>>());
          } else {
            expect(
              (result as Failure<Task>).error.code,
              AppErrorCode.syncConflict,
            );
          }
          final saved = await load();
          expect(saved.reminderAt, draft.reminderAt);
          expect(
            serverHasTaskUpdate(saved, draft, localTimeZoneId: perth),
            matches,
          );
        },
      );
    }

    for (final (start, due, device) in [
      (
        'DTSTART;TZID=Australia/Sydney:20271002T180000',
        'DUE;TZID=$perth:20271002T170000',
        perth,
      ),
      ('DTSTART:20271002T180000', 'DUE:20271002T190000', 'Australia/Sydney'),
      (
        'DTSTART:20271002T080000Z',
        'DUE;TZID=Australia/Sydney:20271002T190000',
        perth,
      ),
    ]) {
      test('explicit START uses the clock of $start with $due', () async {
        useZone(device);
        const trigger = 'TRIGGER;RELATED=START:-P1D';
        final original = await seed(
          [start, due, 'RRULE:FREQ=DAILY;COUNT=2'],
          trigger: trigger,
          alarmDetails: ['X-ALARM:Keep'],
        );
        final draft = advanceCalendarTask(
          original,
          localTimeZoneId: device,
        )!.copyWith(syncStatus: TaskSyncStatus.pendingUpdate);
        expect(draft.reminderAt, DateTime.utc(2027, 10, 2, 8));
        server.normalizeUpload = (body) =>
            body.replaceFirst('DUE', 'DUE;VALUE=DATE-TIME');
        expect(await save(draft), isA<Success<Task>>());
        final saved = await load();
        expect(saved.sourceCalendarData, contains('$trigger\r\nX-ALARM:Keep'));
        expect(
          serverHasTaskUpdate(saved, draft, localTimeZoneId: device),
          isTrue,
        );
      });
    }

    for (final remove in [false, true]) {
      test(
        'an offline reminder edit survives completion (remove: $remove)',
        () async {
          final task = await h43();
          final draft = advance(
            task.copyWith(
              reminderAt: remove ? null : DateTime.utc(2027, 10, 2, 8, 45),
              clearReminderAt: remove,
            ),
          );
          expect(
            draft.reminderAt,
            remove ? null : DateTime.utc(2027, 10, 3, 7, 45),
          );
          expect(await save(draft), isA<Success<Task>>());
          final saved = await load();
          expect(
            saved.sourceCalendarData,
            remove
                ? isNot(contains('BEGIN:VALARM'))
                : contains('TRIGGER;RELATED=END:-PT15M'),
          );
          expect(
            serverHasTaskUpdate(saved, draft, localTimeZoneId: perth),
            isTrue,
          );
        },
      );
    }

    test('an elapsed START offset keeps its original parameters', () async {
      const trigger = 'TRIGGER;RELATED=START;X-TEST="a:b":-PT15M';
      final task = await seed([
        'DTSTART:20271002T080000Z',
        'DUE:20271002T090000Z',
        'RRULE:FREQ=DAILY;COUNT=2',
      ], trigger: trigger);
      final draft = advance(task);
      expect(draft.reminderAt, DateTime.utc(2027, 10, 3, 7, 45));
      expect(await save(draft), isA<Success<Task>>());
      final saved = await load();
      expect(saved.sourceCalendarData, contains(trigger));
      expect(serverHasTaskUpdate(saved, draft, localTimeZoneId: perth), isTrue);
    });

    test('a moved or realigned start must not drag its alarm along', () async {
      final task = await h43();
      final next = advance(task);
      for (final edit in [
        task.copyWith(dueAt: DateTime.utc(2027, 10, 2, 7)),
        task.copyWith(recurrenceRule: 'FREQ=WEEKLY;BYDAY=MO'),
        next.copyWith(pendingRepeatStart: DateTime.utc(2027, 10, 3, 6)),
        next.copyWith(recurrenceRule: 'FREQ=WEEKLY;BYDAY=MO'),
      ]) {
        expect(() => advance(edit), throwsFormatException);
        expect((await save(edit) as Failure<Task>).error, invalidTaskSchedule);
      }
      expect(server.requests.map((r) => r.method), ['REPORT']);
    });
  });

  group('Batch 6AU all-day repeats with START alarms', () {
    const perth = 'Australia/Perth';
    final fixture = File('test/fixtures/caldav_6au.ics').readAsStringSync();
    Future<Task> h44() {
      remote.addTask(objectName: 'h44.ics', calendarData: fixture);
      return load();
    }

    Task advance(Task task, {String zone = perth}) => advanceCalendarTask(
      task,
      localTimeZoneId: zone,
    )!.copyWith(syncStatus: TaskSyncStatus.pendingUpdate);

    for (final (trigger, matches) in [
      ('TRIGGER;RELATED=START:-PT360M', true),
      ('TRIGGER;RELATED=END:-P2DT6H', false),
      ('TRIGGER;VALUE=DATE-TIME:20271003T100000Z', false),
    ]) {
      test('H44 GET and REPORT check the anchor for $trigger', () async {
        final original = await h44();
        expect(original.uid, 'orlin-6au-h44@example.invalid');
        expect(original.dueAt, DateTime.utc(2027, 10, 5));
        expect(original.reminderAt, DateTime.utc(2027, 10, 2, 10));
        final draft = advance(original);
        expect(draft.pendingRepeatStart, DateTime.utc(2027, 10, 4));
        expect(draft.dueAt, DateTime.utc(2027, 10, 6));
        expect(draft.reminderAt, DateTime.utc(2027, 10, 3, 10));
        server.normalizeUpload = (body) =>
            body.replaceFirst('TRIGGER:-PT6H', trigger);
        final result = await save(draft);
        if (matches) {
          expect(result, isA<Success<Task>>());
        } else {
          expect(
            (result as Failure<Task>).error.code,
            AppErrorCode.syncConflict,
          );
        }
        final body = server.requests.singleWhere((r) => r.method == 'PUT').body;
        expect(body, contains('DTSTART;VALUE=DATE:20271004'));
        expect(body, contains('DUE;VALUE=DATE:20271006'));
        expect(body, contains('RRULE:FREQ=DAILY;COUNT=2'));
        expect(
          body,
          contains('DESCRIPTION:Check the all-day start\r\nTRIGGER:-PT6H'),
        );
        final saved = await load();
        expect(saved.dueIsDateOnly, isTrue);
        expect(saved.reminderAt, draft.reminderAt);
        expect(
          serverHasTaskUpdate(saved, draft, localTimeZoneId: perth),
          matches,
        );
      });
    }

    for (final (start, due, secondAlarm, thirdAlarm) in [
      (
        '20271003',
        '20271005',
        DateTime.utc(2027, 10, 2, 14),
        DateTime.utc(2027, 10, 3, 13),
      ),
      (
        '20270404',
        '20270406',
        DateTime.utc(2027, 4, 3, 13),
        DateTime.utc(2027, 4, 4, 14),
      ),
    ]) {
      test(
        'two offline completions span the Sydney clock change on $start',
        () async {
          const zone = 'Australia/Sydney';
          useZone(zone);
          const trigger = 'TRIGGER;RELATED=START:-P1D';
          final original = await seed([
            'DTSTART;VALUE=DATE:$start',
            'DUE;VALUE=DATE:$due',
            'RRULE:FREQ=DAILY;COUNT=3',
          ], trigger: trigger);
          final second = advance(original, zone: zone);
          final third = advance(second, zone: zone);
          // Resolve each midnight separately. The alarms are 23 or 25 hours apart.
          expect(second.reminderAt, secondAlarm);
          expect(third.reminderAt, thirdAlarm);
          expect(advanceCalendarTask(third, localTimeZoneId: zone), isNull);
          expect(await save(third), isA<Success<Task>>());
          final saved = await load();
          expect(saved.dueAt, original.dueAt!.add(const Duration(days: 2)));
          expect(saved.reminderAt, third.reminderAt);
          expect(saved.sourceCalendarData, contains(trigger));
          expect(
            serverHasTaskUpdate(saved, third, localTimeZoneId: zone),
            isTrue,
          );
        },
      );
    }

    test('two START alarms remain ambiguous', () async {
      final extra = fixture.replaceFirst(
        'END:VTODO',
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Another reminder\r\n'
            'TRIGGER;RELATED=START:-P1D\r\nEND:VALARM\r\nEND:VTODO',
      );
      remote.addTask(objectName: 'h44.ics', calendarData: extra);
      final task = await load();
      expect(() => advance(task), throwsFormatException);
      expect(server.requests.map((r) => r.method), ['REPORT']);
    });

    for (final due in ['20271003', '20271002', '20271005T090000Z']) {
      test('cannot repair an unsafe deadline $due using START', () async {
        final task = await seed([
          'DTSTART;VALUE=DATE:20271003',
          due.endsWith('Z') ? 'DUE:$due' : 'DUE;VALUE=DATE:$due',
          'RRULE:FREQ=DAILY;COUNT=3',
        ], trigger: 'TRIGGER:-PT6H');
        expect(() => advance(task), throwsFormatException);
        expect((await save(task) as Failure<Task>).error, invalidTaskSchedule);
        expect(server.requests.map((r) => r.method), ['REPORT']);
      });
    }

    test('a changed pending interval cannot move a START reminder', () async {
      final changed = advance(await h44())
          .copyWith(pendingRepeatStart: DateTime.utc(2027, 10, 5));
      expect(() => advance(changed), throwsFormatException);
      expect((await save(changed) as Failure<Task>).error, invalidTaskSchedule);
      expect(server.requests.map((r) => r.method), ['REPORT']);
    });
  });

  const allDay = [
    'DTSTART;X-SOURCE=client;VALUE=DATE:20261004',
    'DUE;VALUE=DATE:20261005',
    'RRULE:FREQ=DAILY;COUNT=5',
    'EXDATE;VALUE=DATE:20261004,20261005',
  ];
  const gapDue = [
    'DTSTART;TZID=Australia/Sydney:20261004T013000',
    'DUE;TZID=Australia/Sydney:20261004T023000',
    'RRULE:FREQ=DAILY;COUNT=5',
  ];
  const gapStart = [
    'DTSTART;TZID=Australia/Sydney:20261004T023000',
    'DUE;TZID=Australia/Sydney:20261004T043000',
    'RRULE:FREQ=DAILY;COUNT=5',
  ];

  for (final (label, schedule, expected, zone) in [
    (
      'floating',
      [
        'DTSTART;X-SOURCE=client:20261004T083000',
        'DUE;VALUE=DATE-TIME:20261004T090000',
        'RRULE:FREQ=DAILY;UNTIL=20261008T090000',
        'EXDATE:20261004T083000',
      ],
      DateTime.utc(2026, 10, 5, 1),
      <String>[],
    ),
    (
      'UTC across Perth midnight',
      [
        'DTSTART:20261004T155900Z',
        'DUE;X-SOURCE=client:20261004T160000Z',
        'RRULE:FREQ=DAILY;UNTIL=20261008T160000Z',
        'EXDATE:20261004T155900Z',
      ],
      DateTime.utc(2026, 10, 5, 16),
      <String>[],
    ),
    (
      'Sydney across the start of daylight saving',
      [
        'DTSTART;TZID="Australia/Sydney":20261004T013000',
        'DUE;X-SOURCE=client;TZID=Australia/Sydney:20261004T033000',
        'RRULE:FREQ=DAILY;UNTIL=20261008T160000Z',
        'EXDATE;TZID=Australia/Sydney:20261004T013000',
      ],
      // First open start is 01:30 AEDT on 5 October. The original
      // 01:30–03:30 interval spans a missing hour, so it lasts one hour.
      DateTime.utc(2026, 10, 4, 15, 30),
      sydney,
    ),
    (
      'Sydney deadline in the missing hour',
      gapDue,
      DateTime.utc(2026, 10, 3, 16, 30),
      sydney,
    ),
    (
      'Sydney start in the missing hour',
      [...gapStart, 'EXDATE;TZID=Australia/Sydney:20261004T023000'],
      DateTime.utc(2026, 10, 3, 17, 30),
      sydney,
    ),
    (
      'all-day with the first two occurrences excluded',
      allDay,
      DateTime.utc(2026, 10, 7),
      <String>[],
    ),
  ]) {
    test('a notes edit preserves the full $label schedule', () async {
      final task = await seed(schedule, zone: zone);
      expect(task.dueAt, expected);
      final result = await save(task.copyWith(description: 'Edited notes'));
      expect(result, isA<Success<Task>>());
      final body = remote.objects.values.single.calendarData;
      expect(body, contains('DESCRIPTION:Edited notes'));
      expect(body, isNot(contains('Australia/Perth')));
      if (zone.isNotEmpty) expect(body, contains(zone.join('\r\n')));
      final fields = body.split('BEGIN:VTODO').last.split('\r\n');
      expect(
        fields.where(RegExp(r'^(DTSTART|DUE|RRULE|EXDATE)[:;]').hasMatch),
        schedule,
      );
      expect(fields, contains('TRIGGER;RELATED=END:-PT15M'));
      final refreshed = await load();
      expect(refreshed.dueAt, expected);
      expect(refreshed.dueIsDateOnly, task.dueIsDateOnly);
      expect(
        refreshed.reminderAt,
        task.dueIsDateOnly
            ? DateTime.utc(2026, 10, 6, 15, 45)
            : expected.subtract(const Duration(minutes: 15)),
      );
      expect(refreshed.recurrenceRule, task.recurrenceRule);
    });
  }

  group('relative alarms on calendar dates', () {
    test(
      'Perth midnight survives GET, renamed PUT and removing the due date',
      () async {
        const due = 'DUE;VALUE=DATE:20261216';
        const trigger = 'TRIGGER;RELATED=END:PT0S';
        final task = await seed([due], trigger: trigger);
        final reminder = DateTime.utc(2026, 12, 15, 16);
        expect(task.dueAt, DateTime.utc(2026, 12, 16));
        expect(task.reminderAt, reminder);
        server.normalizeUpload = (body) => body.replaceFirst(
          'VERSION:2.0\r\n',
          'VERSION:2.0\r\nX-WR-CALNAME:Test\r\n',
        );
        final result = await save(
          task.copyWith(title: 'Renamed', clearSourceCalendarData: true),
        );
        final renamed = (result as Success<Task>).value;
        expect(server.requests.map((r) => r.method), [
          'REPORT',
          'GET',
          'PUT',
          'GET',
        ]);
        expect(renamed.reminderAt, reminder);
        expect(renamed.sourceCalendarData, contains(due));
        expect(renamed.sourceCalendarData, contains(trigger));
        server.normalizeUpload = null;
        expect(
          await save(renamed.copyWith(clearDueAt: true)),
          isA<Success<Task>>(),
        );
        final cleared = await load();
        expect(cleared.reminderAt, reminder);
        expect(cleared.dueAt, isNull);
        expect(
          cleared.sourceCalendarData,
          contains('TRIGGER;VALUE=DATE-TIME:20261215T160000Z'),
        );
      },
    );

    for (final zone in ['UTC', 'Etc/UTC', 'Unknown/Zone']) {
      test('falls back to UTC for $zone', () async {
        useZone(zone);
        final task = await seed([
          'DTSTART;VALUE=DATE:20261216',
        ], trigger: 'TRIGGER:-PT15M');
        expect(task.reminderAt, DateTime.utc(2026, 12, 15, 23, 45));
      });
    }

    for (final (date, trigger, expected) in [
      ('20261004', 'P1D', DateTime.utc(2026, 10, 4, 13)),
      ('20261004', 'PT24H', DateTime.utc(2026, 10, 4, 14)),
      ('20261005', '-P1DT15M', DateTime.utc(2026, 10, 3, 13, 45)),
      ('20260405', 'P1D', DateTime.utc(2026, 4, 5, 14)),
      ('20260405', 'PT24H', DateTime.utc(2026, 4, 5, 13)),
      ('20260406', '-P1W', DateTime.utc(2026, 3, 29, 13)),
    ]) {
      test('Sydney start $date with $trigger', () async {
        useZone('Australia/Sydney');
        final task = await seed([
          'DTSTART;VALUE=DATE:$date',
        ], trigger: 'TRIGGER:$trigger');
        expect(task.reminderAt, expected);
      });
    }

    test('END uses calendar days for DTSTART plus DURATION', () async {
      useZone('Australia/Sydney');
      final task = await seed(['DTSTART;VALUE=DATE:20261004', 'DURATION:P1D']);
      expect(task.reminderAt, DateTime.utc(2026, 10, 4, 12, 45));
    });

    for (final excluded in [false, true]) {
      test(
        'a Sydney repeat advances across DST (exclusion: $excluded)',
        () async {
          const zone = 'Australia/Sydney';
          useZone(zone);
          final task = await seed([
            if (excluded) ...[
              'DTSTART;VALUE=DATE:20261002',
              'DUE;VALUE=DATE:20261003',
              'EXDATE;VALUE=DATE:20261002',
            ] else ...[
              'DTSTART;VALUE=DATE:20261003',
              'DUE;VALUE=DATE:20261004',
            ],
            'RRULE:FREQ=DAILY',
          ]);
          expect(task.dueAt, DateTime.utc(2026, 10, 4));
          expect(task.reminderAt, DateTime.utc(2026, 10, 3, 13, 45));
          final next = advanceCalendarTask(task, localTimeZoneId: zone)!;
          expect(next.dueAt, DateTime.utc(2026, 10, 5));
          expect(next.reminderAt, DateTime.utc(2026, 10, 4, 12, 45));
          server.normalizeUpload = (body) => body.replaceFirst(
            'VERSION:2.0\r\n',
            'VERSION:2.0\r\nX-WR-CALNAME:Test\r\n',
          );
          expect(await save(next), isA<Success<Task>>());
          final loaded = await load();
          expect(loaded.reminderAt, next.reminderAt);
          expect(loaded.dueAt, next.dueAt);
          expect(
            loaded.sourceCalendarData,
            contains('TRIGGER;RELATED=END:-PT15M'),
          );
          if (excluded) {
            expect(
              loaded.sourceCalendarData,
              contains('EXDATE;VALUE=DATE:20261003'),
            );
          }
        },
      );
    }

    test('an absolute alarm on a DATE task keeps its UTC time', () async {
      final task = await seed([
        'DUE;VALUE=DATE:20261216',
      ], trigger: 'TRIGGER;VALUE=DATE-TIME:20261216T010000Z');
      expect(task.reminderAt, DateTime.utc(2026, 12, 16, 1));
    });
  });

  test('an intentional deadline change replaces the gap time', () async {
    final task = await seed(gapDue, zone: sydney);
    final changed = DateTime.utc(2026, 10, 3, 18);
    expect(await save(task.copyWith(dueAt: changed)), isA<Success<Task>>());
    final body = remote.objects.values.single.calendarData;
    expect(body, contains(gapDue.first));
    expect(body, isNot(contains(gapDue[1])));
    expect((await load()).dueAt, changed);
  });

  test('a deadline change cannot move an excluded master', () async {
    final task = await seed(allDay);
    final result = await save(
      task.copyWith(dueAt: DateTime.utc(2026, 10, 3), dueIsDateOnly: true),
    );
    expect(result, isA<Failure<Task>>());
    expect(server.requests.map((request) => request.method), ['REPORT']);
  });

  test(
    'Batch 6C a reordered rule preserves an imported gap start on rename',
    () async {
      final task = await seed(gapStart, zone: sydney);
      final pending = task.copyWith(
        title: 'Renamed',
        recurrenceRule: 'COUNT=5;FREQ=DAILY',
      );
      expect(await save(pending), isA<Success<Task>>());
      final data = remote.objects.values.single.calendarData;
      for (final line in gapStart) {
        expect(data, contains(line));
      }
    },
  );

  test('a change cannot move a start in the missing hour', () async {
    final task = await seed(gapStart, zone: sydney);
    final changed = DateTime.utc(2026, 10, 3, 16);
    expect(await save(task.copyWith(dueAt: changed)), isA<Failure<Task>>());
    expect(server.requests.map((request) => request.method), ['REPORT']);
  });
}
