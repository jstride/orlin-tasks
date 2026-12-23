import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_advance.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

import '../../support/fake_caldav_server.dart';

const _east = 'Test/Eastern';
const _observances = [
  'BEGIN:DAYLIGHT',
  'DTSTART:20070311T020000',
  'RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=2SU',
  'TZOFFSETFROM:-0500',
  'TZOFFSETTO:-0400',
  'END:DAYLIGHT',
  'BEGIN:STANDARD',
  'DTSTART:20071104T020000',
  'RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=1SU',
  'TZOFFSETFROM:-0400',
  'TZOFFSETTO:-0500',
  'END:STANDARD',
];

void main() {
  late FakeCalDavServer server;
  late FakeCalDavTaskCollection remote;
  late HttpCalDavDiscoveryService service;

  HttpCalDavDiscoveryService clientIn(String zone) {
    final client = server.createClient();
    addTearDown(client.close);
    return HttpCalDavDiscoveryService(client: client, localTimeZoneId: zone);
  }

  setUp(() async {
    server = await FakeCalDavServer.start();
    addTearDown(server.close);
    service = clientIn('Australia/Perth');
    remote = server
        .addAccount(username: 'demo', password: 'secret')
        .addTaskCollection(id: 'tasks', displayName: 'Tasks');
  });

  Future<Task> load(HttpCalDavDiscoveryService client) async {
    final result = await client.loadTasks(
      accountId: 'demo',
      serverUrl: server.accountUrl('demo'),
      collections: [
        TaskCollection(
          accountId: 'demo',
          collectionId: 'tasks',
          collectionUrl: remote.collectionUrl(server.origin),
          displayName: 'Tasks',
        ),
      ],
      username: 'demo',
      password: 'secret',
    );
    expect(result, isA<Success<List<Task>>>());
    return (result as Success<List<Task>>).value.single;
  }

  Future<Task> seed(
    String due, {
    String id = _east,
    List<String> observances = _observances,
    String trigger = 'TRIGGER;RELATED=END:-PT15M',
    List<String> schedule = const [],
  }) {
    remote.addTask(
      objectName: 'task.ics',
      calendarData: [
        'BEGIN:VCALENDAR',
        'VERSION:2.0',
        'PRODID:-//Example//Tests//EN',
        'BEGIN:VTIMEZONE',
        'TZID:$id',
        ...observances,
        'END:VTIMEZONE',
        'BEGIN:VTODO',
        'UID:task',
        'DTSTAMP:20260101T000000Z',
        'SUMMARY:Original',
        ...schedule,
        'DUE;TZID="$id":$due',
        'BEGIN:VALARM',
        'ACTION:DISPLAY',
        'DESCRIPTION:Reminder',
        trigger,
        'END:VALARM',
        'END:VTODO',
        'END:VCALENDAR',
      ].join('\r\n'),
    );
    return load(service);
  }

  Future<void> save(Task task) async {
    final result = await service.updateTask(
      serverUrl: server.accountUrl('demo'),
      task: task.copyWith(syncStatus: TaskSyncStatus.pendingUpdate),
      username: 'demo',
      password: 'secret',
    );
    expect(result, isA<Success<Task>>());
    final put = server.requests.singleWhere((r) => r.method == 'PUT');
    expect(put.headers['if-match'], task.etag);
  }

  test('a fixed definition overrides IANA only in its own resource', () async {
    const fixed = [
      'BEGIN:STANDARD',
      'DTSTART:19700101T000000',
      'TZOFFSETFROM:+0545',
      'TZOFFSETTO:+0545',
      'END:STANDARD',
    ];
    const id = 'Australia/Perth';
    final task = await seed('20261216T090000', id: id, observances: fixed);
    expect(task.dueAt, DateTime.utc(2026, 12, 16, 3, 15));
    expect(task.reminderAt, DateTime.utc(2026, 12, 16, 3));
    // The next revision can change the offset without changing the TZID.
    final other = await seed(
      '20261216T090000',
      id: id,
      observances: [
        for (final line in fixed) line.replaceAll('+0545', '+0800'),
      ],
    );
    expect(other.dueAt, DateTime.utc(2026, 12, 16, 1));
  });

  test('finite observances include the last onset and then stop', () async {
    for (final end in ['UNTIL=20090308T070000Z', 'COUNT=2']) {
      final changes = [
        for (final line in _observances)
          if (line.contains('BYMONTH=3;')) '$line;INTERVAL=2;$end' else line,
      ];
      for (final year in [2006, 2007, 2008, 2009, 2011, 2045]) {
        final task = await seed('${year}0710T090000', observances: changes);
        final daylight = year == 2007 || year == 2009;
        expect(task.dueAt, DateTime.utc(year, 7, 10, daylight ? 13 : 14));
      }
    }
  });

  test('unsupported definitions cannot fall back to a matching city or erase a due', () async {
    final task = await seed(
      '20260701T090000',
      id: 'Australia/Perth',
      observances: [
        ..._observances,
        'BEGIN:STANDARD',
        'TZOFFSETFROM:+9999',
        'END:STANDARD',
      ],
    );
    expect(task.dueAt, isNull);
    expect(task.reminderAt, isNull);
    final result = await service.updateTask(
      serverUrl: server.accountUrl('demo'),
      task: task.copyWith(
        title: 'Rename',
        syncStatus: TaskSyncStatus.pendingUpdate,
      ),
      username: 'demo',
      password: 'secret',
    );
    expect(result, isA<Failure<Task>>());
    expect(server.requests.where((r) => r.method == 'PUT'), isEmpty);
  });

  test('only an exact old Orlin series table gains continuing rules', () {
    const id = 'Australia/Sydney';
    final original = buildVTimezoneLines(
      resolveCalendarZone(id)!,
      fromYear: 2025,
      toYear: 2037,
    );
    SourceCalendarParts read({bool own = true, bool modified = false}) =>
        SourceCalendarParts.parse(
          [
            'BEGIN:VCALENDAR',
            'VERSION:2.0',
            if (own)
              'PRODID:-//Orlin//Orlin Tasks//EN'
            else
              'PRODID:-//Example//Tests//EN',
            for (final line in original)
              if (modified && line.startsWith('TZNAME:'))
                'TZNAME:Custom'
              else
                line,
            'BEGIN:VTODO',
            'UID:series',
            'DTSTART;TZID=$id:20261201T085900',
            'DUE;TZID=$id:20261201T090000',
            'RRULE:FREQ=DAILY',
            'END:VTODO',
            'END:VCALENDAR',
          ].join('\r\n'),
        );
    final upgraded = read();
    expect(
      upgraded.timezones.single.lines,
      contains('RRULE:FREQ=YEARLY;BYMONTH=4;BYDAY=1SU'),
    );
    expect(
      calendarInstant(upgraded.resolveZone(id)!, DateTime.utc(2040, 7, 2, 9)),
      DateTime.utc(2040, 7, 1, 23),
    );
    expect(read(own: false).timezones.single.lines, original);
    final modified = read(modified: true).timezones.single.lines;
    expect(modified, contains('TZNAME:Custom'));
    expect(modified.where((line) => line.startsWith('RRULE:')), isEmpty);
  });

  for (final (caseName, due, expected) in [
    (
      'gap uses the offset before the jump',
      '20260308T023000',
      DateTime.utc(2026, 3, 8, 7, 30),
    ),
    (
      'fold uses the first occurrence',
      '20261101T013000',
      DateTime.utc(2026, 11, 1, 5, 30),
    ),
  ]) {
    test('a rename preserves the custom zone when a $caseName', () async {
      final task = await seed(due);
      expect(task.dueAt, expected);
      expect(task.reminderAt, expected.subtract(const Duration(minutes: 15)));
      // Recover a legacy row by GET and force another GET after the PUT.
      server.normalizeUpload = (body) => body.replaceFirst(
        'VERSION:2.0\r\n',
        'VERSION:2.0\r\nX-WR-CALNAME:Test\r\n',
      );
      await save(
        task.copyWith(title: 'Renamed', clearSourceCalendarData: true),
      );
      expect(server.requests.map((r) => r.method), [
        'REPORT',
        'GET',
        'PUT',
        'GET',
      ]);
      final body = remote.objects.values.single.calendarData;
      expect(body, contains(_observances.join('\r\n')));
      expect(body, contains('DUE;TZID="$_east":$due'));
      expect(body, contains('TRIGGER;RELATED=END:-PT15M'));
      final refreshed = await load(clientIn('Europe/London'));
      expect(refreshed.title, 'Renamed');
      expect(refreshed.dueAt, expected);
      expect(refreshed.reminderAt, task.reminderAt);
    });
  }

  test(
    'RDATE and a calendar-day alarm follow a positive offset change',
    () async {
      final task = await seed(
        '20261004T090000',
        id: 'Test/South',
        observances: const [
          'BEGIN:STANDARD',
          'DTSTART:20250406T030000',
          'RDATE:20260405T030000,20270404T030000',
          'TZOFFSETFROM:+1100',
          'TZOFFSETTO:+1000',
          'END:STANDARD',
          'BEGIN:DAYLIGHT',
          'DTSTART:20251005T020000',
          'RDATE:20261004T020000,20271003T020000',
          'TZOFFSETFROM:+1000',
          'TZOFFSETTO:+1100',
          'END:DAYLIGHT',
        ],
        trigger: 'TRIGGER;RELATED=END:-P1D',
      );
      expect(task.dueAt, DateTime.utc(2026, 10, 3, 22));
      expect(task.reminderAt, DateTime.utc(2026, 10, 2, 23));
    },
  );

  test(
    'completion keeps a custom 09:00 deadline across a 23-hour day',
    () async {
      final task = await seed(
        '20260307T090000',
        schedule: const [
          'DTSTART;TZID=$_east:20260307T085900',
          'RRULE:FREQ=DAILY',
        ],
      );
      expect(task.dueAt, DateTime.utc(2026, 3, 7, 14));
      final next = advanceCalendarTask(task)!;
      expect(next.dueAt, DateTime.utc(2026, 3, 8, 13));
      expect(next.reminderAt, DateTime.utc(2026, 3, 8, 12, 45));
      await save(next);
      final refreshed = await load(clientIn('UTC'));
      expect(refreshed.sourceCalendarData, contains(_observances.join('\r\n')));
      expect(
        refreshed.sourceCalendarData,
        contains('DTSTART;TZID=$_east:20260308T085900'),
      );
      expect(refreshed.dueAt, next.dueAt);
      expect(refreshed.reminderAt, next.reminderAt);
    },
  );

  test('a day-before reminder stays at 09:00 across a clock change', () async {
    const trigger = 'TRIGGER;RELATED=END:-P1D';
    final task = await seed(
      '20260307T090000',
      schedule: const [
        'DTSTART;TZID=$_east:20260307T085900',
        'RRULE:FREQ=DAILY',
      ],
      trigger: trigger,
    );
    final next = advanceCalendarTask(task)!;
    expect(next.reminderAt, DateTime.utc(2026, 3, 7, 14));
    server.normalizeUpload = (body) => body.replaceFirst(
      'VERSION:2.0\r\n',
      'VERSION:2.0\r\nX-WR-CALNAME:Test\r\n',
    );
    await save(next);
    final refreshed = await load(clientIn('UTC'));
    expect(refreshed.sourceCalendarData, contains(trigger));
    expect(refreshed.reminderAt, next.reminderAt);
  });
}
