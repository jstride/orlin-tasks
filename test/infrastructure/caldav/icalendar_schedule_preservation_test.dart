import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

import '../../support/fake_caldav_server.dart';

void main() {
  late FakeCalDavServer server;
  late FakeCalDavTaskCollection remote;
  late HttpCalDavDiscoveryService service;
  late TaskCollection list;

  setUp(() async {
    server = await FakeCalDavServer.start();
    addTearDown(server.close);
    final client = server.createClient();
    addTearDown(client.close);
    service = HttpCalDavDiscoveryService(
      client: client,
      localTimeZoneId: 'Australia/Perth',
    );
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

  final sydney = buildVTimezoneLines(
    resolveCalendarZone('Australia/Sydney')!,
    fromYear: 2026,
    toYear: 2027,
  );

  Future<Task> seed(List<String> schedule, {List<String> zone = const []}) {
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
        'TRIGGER;RELATED=END:-PT15M',
        'END:VALARM',
        'END:VTODO',
        'END:VCALENDAR',
      ].join('\r\n'),
    );
    return load();
  }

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
      DateTime(2026, 10, 4, 9).toUtc(),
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
      DateTime.utc(2026, 10, 4, 16),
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
      DateTime.utc(2026, 10, 3, 16, 30),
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
        expected.subtract(const Duration(minutes: 15)),
      );
      expect(refreshed.recurrenceRule, task.recurrenceRule);
    });
  }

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

  test('a change cannot move a start in the missing hour', () async {
    final task = await seed(gapStart, zone: sydney);
    final changed = DateTime.utc(2026, 10, 3, 16);
    expect(await save(task.copyWith(dueAt: changed)), isA<Failure<Task>>());
    expect(server.requests.map((request) => request.method), ['REPORT']);
  });
}
