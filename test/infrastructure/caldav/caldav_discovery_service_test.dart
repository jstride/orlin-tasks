import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';

void main() {
  test('sends authenticated propfind and returns principal url', () async {
    late http.Request capturedRequest;
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        capturedRequest = request;
        return http.Response('''
<?xml version="1.0" encoding="utf-8" ?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/caldav/</d:href>
    <d:propstat>
      <d:prop>
        <d:current-user-principal>
          <d:href>/principals/users/demo/</d:href>
        </d:current-user-principal>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''', 207);
      }),
    );

    final result = await service.validateAccount(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      username: 'demo',
      password: 'secret',
    );

    expect(capturedRequest.method, 'PROPFIND');
    expect(capturedRequest.headers['depth'], '0');
    expect(
      capturedRequest.headers['authorization'],
      'Basic ${base64Encode(utf8.encode('demo:secret'))}',
    );

    final success = result as Success<CalDavDiscoveryResult>;
    expect(
      success.value.principalUrl,
      Uri.parse('https://example.com/principals/users/demo/'),
    );
  });

  test('maps unauthorized responses to authentication failure', () async {
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        return http.Response('', 401);
      }),
    );

    final result = await service.validateAccount(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      username: 'demo',
      password: 'wrong',
    );

    final failure = result as Failure<CalDavDiscoveryResult>;
    expect(failure.error.code, AppErrorCode.authenticationFailed);
  });

  test('logs HTTP status and duration without the request target', () async {
    hierarchicalLoggingEnabled = true;
    Logger.root.level = Level.ALL;
    final store = AppLogStore(printToConsole: false);
    final subscription = Logger.root.onRecord.listen(store.addRecord);
    addTearDown(() async {
      await subscription.cancel();
      store.dispose();
    });

    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        return http.Response('', 408);
      }),
    );

    final result = await service.validateAccount(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      username: 'demo',
      password: 'secret',
    );

    final error = (result as Failure<CalDavDiscoveryResult>).error;
    expect(error.code, AppErrorCode.serverUnavailable);
    expect(error.message, contains('408'));
    final logs = store.entries.map((entry) => entry.format()).join('\n');
    expect(logs, contains(RegExp(r'PROPFIND status=408 duration=\d+ms')));
    expect(logs, isNot(contains('example.com')));
    expect(logs, isNot(contains('/caldav/')));
    expect(logs, isNot(contains('secret')));
  });

  test(
    'transport errors omit private data from the original records',
    () async {
      final records = <LogRecord>[];
      final subscription = Logger.root.onRecord.listen(records.add);
      addTearDown(subscription.cancel);
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          throw http.ClientException('private-error', request.url);
        }),
      );
      final result = await service.validateAccount(
        serverUrl: Uri.parse('https://private-host.test/private-path/'),
        username: 'private-login',
        password: 'private-password',
      );
      expect(
        (result as Failure<CalDavDiscoveryResult>).error.code,
        AppErrorCode.serverUnavailable,
      );
      final logs = records.map((record) => record.message).join('\n');
      expect(logs, contains('PROPFIND retrying read before headers'));
      expect(logs, contains(RegExp(r'PROPFIND failed .*duration=\d+ms')));
      expect(logs, isNot(contains('private-')));
      expect(records.map((record) => record.error), everyElement(isNull));
    },
  );

  test('discovers task collections from the calendar home set', () async {
    final requests = <http.Request>[];
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        requests.add(request);

        if (request.url.path == '/principals/users/demo/') {
          return http.Response('''
<?xml version="1.0" encoding="utf-8" ?>
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>/principals/users/demo/</d:href>
    <d:propstat>
      <d:prop>
        <c:calendar-home-set>
          <d:href>/calendars/demo/</d:href>
        </c:calendar-home-set>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''', 207);
        }

        return http.Response('''
<?xml version="1.0" encoding="utf-8" ?>
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:ical="http://apple.com/ns/ical/">
  <d:response>
    <d:href>/calendars/demo/</d:href>
    <d:propstat>
      <d:prop>
        <d:resourcetype><d:collection /></d:resourcetype>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/calendars/demo/tasks/</d:href>
    <d:propstat>
      <d:prop>
        <d:displayname>Tasks</d:displayname>
        <d:resourcetype><d:collection /><c:calendar /></d:resourcetype>
        <c:supported-calendar-component-set>
          <c:comp name="VTODO" />
        </c:supported-calendar-component-set>
        <cs:getctag>abc</cs:getctag>
        <ical:calendar-color>#3d5a47ff</ical:calendar-color>
        <d:sync-token>sync-1</d:sync-token>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/calendars/demo/events/</d:href>
    <d:propstat>
      <d:prop>
        <d:displayname>Calendar</d:displayname>
        <d:resourcetype><d:collection /><c:calendar /></d:resourcetype>
        <c:supported-calendar-component-set>
          <c:comp name="VEVENT" />
        </c:supported-calendar-component-set>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''', 207);
      }),
    );

    final result = await service.discoverTaskCollections(
      accountId: 'account-1',
      serverUrl: Uri.parse('https://example.com/caldav/'),
      principalUrl: Uri.parse('https://example.com/principals/users/demo/'),
      username: 'demo',
      password: 'secret',
    );

    expect(requests, hasLength(2));
    expect(requests.first.headers['depth'], '0');
    expect(requests.last.headers['depth'], '1');

    final success = result as Success<CalDavTaskCollectionDiscoveryResult>;
    final collections = success.value.collections;
    expect(
      success.value.homeSetUrl,
      Uri.parse('https://example.com/calendars/demo/'),
    );
    expect(collections, hasLength(1));
    expect(collections.single.displayName, 'Tasks');
    expect(
      collections.single.collectionUrl,
      Uri.parse('https://example.com/calendars/demo/tasks/'),
    );
    expect(collections.single.ctag, 'abc');
    expect(collections.single.syncToken, 'sync-1');
    expect(collections.single.calendarColorHex, '#3D5A47');
  });

  test('loads vtodo tasks from discovered collections', () async {
    late http.Request capturedRequest;
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        capturedRequest = request;
        return http.Response('''
<?xml version="1.0" encoding="utf-8" ?>
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>/calendars/demo/tasks/task-1.ics</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>"etag-1"</d:getetag>
        <c:calendar-data>BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:task-1
SUMMARY:Review CalDAV sync
DESCRIPTION:Check list discovery\\nand vTODO parsing
STATUS:COMPLETED
DUE:20260623T090000Z
COMPLETED:20260622T120000Z
CREATED:20260620T100000Z
LAST-MODIFIED:20260622T130000Z
RRULE:FREQ=WEEKLY
PRIORITY:1
BEGIN:VALARM
TRIGGER;VALUE=DATE-TIME:20260623T083000Z
ACTION:DISPLAY
DESCRIPTION:Reminder
END:VALARM
END:VTODO
END:VCALENDAR</c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''', 207);
      }),
    );

    final result = await service.loadTasks(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      accountId: 'account-1',
      collections: [
        TaskCollection(
          collectionId: 'collection-1',
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: Uri.parse('https://example.com/calendars/demo/tasks/'),
        ),
      ],
      username: 'demo',
      password: 'secret',
    );

    expect(capturedRequest.method, 'REPORT');
    expect(capturedRequest.headers['depth'], '1');
    expect(capturedRequest.body, contains('calendar-query'));
    expect(capturedRequest.body, contains('VTODO'));

    final success = result as Success;
    final tasks = success.value;
    expect(tasks, hasLength(1));
    expect(tasks.single.uid, 'task-1');
    expect(tasks.single.title, 'Review CalDAV sync');
    expect(tasks.single.description, 'Check list discovery\nand vTODO parsing');
    expect(tasks.single.status, TaskStatus.completed);
    expect(tasks.single.dueAt, DateTime.utc(2026, 6, 23, 9));
    expect(tasks.single.completedAt, DateTime.utc(2026, 6, 22, 12));
    expect(tasks.single.createdAt, DateTime.utc(2026, 6, 20, 10));
    expect(tasks.single.updatedAt, DateTime.utc(2026, 6, 22, 13));
    expect(tasks.single.reminderAt, DateTime.utc(2026, 6, 23, 8, 30));
    expect(tasks.single.recurrenceRule, 'FREQ=WEEKLY');
    expect(tasks.single.priority, 1);
    expect(tasks.single.etag, '"etag-1"');
    expect(
      tasks.single.remoteUri,
      Uri.parse('https://example.com/calendars/demo/tasks/task-1.ics'),
    );
  });

  test('parses timezone and floating vtodo due date-times', () async {
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        return http.Response('''
<?xml version="1.0" encoding="utf-8" ?>
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>/calendars/demo/tasks/beach.ics</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>"etag-beach"</d:getetag>
        <c:calendar-data>BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:beach
SUMMARY:Go to Beach
DUE;TZID=Australia/Perth:20260627T080000
CREATED:20260620T100000Z
LAST-MODIFIED:20260622T130000Z
END:VTODO
END:VCALENDAR</c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/calendars/demo/tasks/floating.ics</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>"etag-floating"</d:getetag>
        <c:calendar-data>BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:floating
SUMMARY:Floating local task
DUE:20260627T080000
CREATED:20260620T100000Z
LAST-MODIFIED:20260622T130000Z
END:VTODO
END:VCALENDAR</c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''', 207);
      }),
    );

    final result = await service.loadTasks(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      accountId: 'account-1',
      collections: [
        TaskCollection(
          collectionId: 'collection-1',
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: Uri.parse('https://example.com/calendars/demo/tasks/'),
        ),
      ],
      username: 'demo',
      password: 'secret',
    );

    final tasks = (result as Success<List<Task>>).value;
    final beach = tasks.singleWhere((task) => task.uid == 'beach');
    final floating = tasks.singleWhere((task) => task.uid == 'floating');

    expect(beach.dueAt, DateTime.utc(2026, 6, 27));
    // 08:00 in Perth is midnight UTC, but it has a time: it is not a date.
    expect(beach.dueIsDateOnly, isFalse);
    expect(floating.dueAt, DateTime(2026, 6, 27, 8).toUtc());
    expect(floating.dueIsDateOnly, isFalse);
  });

  test(
    'ignores malformed optional vtodo dates without failing refresh',
    () async {
      const calendarData = '''BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:task-with-bad-dates
SUMMARY:Task with malformed dates
DTSTAMP:20260620T100000Z
CREATED:2026ABCD
LAST-MODIFIED:202606XXT130000Z
DUE:202606XXT090000Z
COMPLETED:NOTADATE
BEGIN:VALARM
TRIGGER:20260623T08XX00Z
ACTION:DISPLAY
END:VALARM
END:VTODO
END:VCALENDAR''';
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          return http.Response('''
<?xml version="1.0" encoding="utf-8" ?>
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>/calendars/demo/tasks/bad-dates.ics</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>"etag-bad-dates"</d:getetag>
        <c:calendar-data>$calendarData</c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''', 207);
        }),
      );

      final result = await service.loadTasks(
        serverUrl: Uri.parse('https://example.com/caldav/'),
        accountId: 'account-1',
        collections: [
          TaskCollection(
            collectionId: 'collection-1',
            accountId: 'account-1',
            displayName: 'Tasks',
            collectionUrl: Uri.parse(
              'https://example.com/calendars/demo/tasks/',
            ),
          ),
        ],
        username: 'demo',
        password: 'secret',
      );

      final task = (result as Success<List<Task>>).value.single;
      expect(task.createdAt, DateTime.utc(2026, 6, 20, 10));
      expect(task.updatedAt, task.createdAt);
      expect(task.dueAt, isNull);
      expect(task.completedAt, isNull);
      expect(task.reminderAt, isNull);
      expect(task.sourceCalendarData, calendarData);
    },
  );

  test(
    'resolves END alarms from DTSTART and DURATION with folded properties',
    () async {
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          return http.Response('''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
<d:response><d:href>/tasks/duration.ics</d:href><d:propstat><d:prop>
<d:getetag>"etag-duration"</d:getetag>
<c:calendar-data>BEGIN:VCALENDAR
BEGIN:VTODO
UID:duration-task
DTSTART;TZID=Australia/Perth:20261120T100000
DURATION:PT2H
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=END:
 -PT30M
END:VALARM
END:VTODO
END:VCALENDAR</c:calendar-data>
</d:prop><d:status>HTTP/1.1 200 OK</d:status>
</d:propstat></d:response></d:multistatus>''', 207);
        }),
      );
      final result = await service.loadTasks(
        serverUrl: Uri.parse('https://example.com/caldav/'),
        accountId: 'account-1',
        collections: [
          TaskCollection(
            collectionId: 'collection-1',
            accountId: 'account-1',
            displayName: 'Tasks',
            collectionUrl: Uri.parse('https://example.com/tasks/'),
          ),
        ],
        username: 'test',
        password: 'test',
      );
      final task = (result as Success<List<Task>>).value.single;
      expect(task.reminderAt, DateTime.utc(2026, 11, 20, 3, 30));
      expect(
        hasResolvableCalDavRelativeReminder(task.sourceCalendarData!),
        isTrue,
      );
    },
  );

  test('resolves nominal duration days across daylight saving', () async {
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        return http.Response('''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
<d:response><d:href>/tasks/duration.ics</d:href><d:propstat><d:prop>
<d:getetag>"etag-duration"</d:getetag>
<c:calendar-data>BEGIN:VCALENDAR
BEGIN:VTODO
UID:duration-task
DTSTART;TZID=Europe/London:20260328T100000
DURATION:P1D
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=END:
 -PT30M
END:VALARM
END:VTODO
END:VCALENDAR</c:calendar-data>
</d:prop><d:status>HTTP/1.1 200 OK</d:status>
</d:propstat></d:response></d:multistatus>''', 207);
      }),
    );
    final result = await service.loadTasks(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      accountId: 'account-1',
      collections: [
        TaskCollection(
          collectionId: 'collection-1',
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: Uri.parse('https://example.com/tasks/'),
        ),
      ],
      username: 'test',
      password: 'test',
    );
    final task = (result as Success<List<Task>>).value.single;
    expect(task.reminderAt, DateTime.utc(2026, 3, 29, 8, 30));
    expect(
      hasResolvableCalDavRelativeReminder(task.sourceCalendarData!),
      isTrue,
    );
  });

  test('resolves nominal days with supported timezone aliases', () async {
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        return http.Response('''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
<d:response><d:href>/tasks/duration.ics</d:href><d:propstat><d:prop>
<d:getetag>"etag-duration"</d:getetag>
<c:calendar-data>BEGIN:VCALENDAR
BEGIN:VTODO
UID:duration-task
DTSTART;TZID=AWST:20260328T100000
DURATION:P1D
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=END:
 -PT30M
END:VALARM
END:VTODO
END:VCALENDAR</c:calendar-data>
</d:prop><d:status>HTTP/1.1 200 OK</d:status>
</d:propstat></d:response></d:multistatus>''', 207);
      }),
    );
    final result = await service.loadTasks(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      accountId: 'account-1',
      collections: [
        TaskCollection(
          collectionId: 'collection-1',
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: Uri.parse('https://example.com/tasks/'),
        ),
      ],
      username: 'test',
      password: 'test',
    );
    final task = (result as Success<List<Task>>).value.single;
    expect(task.reminderAt, DateTime.utc(2026, 3, 29, 1, 30));
    expect(
      hasResolvableCalDavRelativeReminder(task.sourceCalendarData!),
      isTrue,
    );
  });

  test('relative reminder recovery rejects unsupported and invalid anchors', () {
    for (final fields in [
      'DURATION:PT2H',
      'DTSTART:invalid\nDURATION:PT2H',
      'DTSTART:20261120T100000Z\nDURATION:garbage',
      'DTSTART:20261120T100000Z\nDURATION:P999999999999999999999999W',
      'DTSTART:20261120T100000Z\nDURATION:-PT2H',
    ]) {
      expect(
        hasResolvableCalDavRelativeReminder(
          'BEGIN:VCALENDAR\nBEGIN:VTODO\n$fields\nBEGIN:VALARM\n'
          'ACTION:DISPLAY\nTRIGGER;RELATED=END:-PT30M\n'
          'END:VALARM\nEND:VTODO\nEND:VCALENDAR',
        ),
        isFalse,
      );
    }
  });

  test('resolves relative vtodo alarm durations to editable times', () async {
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        return http.Response('''
<?xml version="1.0" encoding="utf-8" ?>
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>/calendars/demo/tasks/relative-end.ics</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>"etag-relative-end"</d:getetag>
        <c:calendar-data>BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:relative-end
SUMMARY:Relative end alarm
DUE;TZID=Australia/Perth:20261117T090000
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=END:PT80172S
END:VALARM
END:VTODO
END:VCALENDAR</c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/calendars/demo/tasks/relative-start.ics</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>"etag-relative-start"</d:getetag>
        <c:calendar-data>BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:relative-start
SUMMARY:Relative start alarm
DTSTART:20261120T100000Z
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER:-P1DT2H30M
END:VALARM
END:VTODO
END:VCALENDAR</c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''', 207);
      }),
    );

    final result = await service.loadTasks(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      accountId: 'account-1',
      collections: [
        TaskCollection(
          collectionId: 'collection-1',
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: Uri.parse('https://example.com/calendars/demo/tasks/'),
        ),
      ],
      username: 'demo',
      password: 'secret',
    );

    final tasks = (result as Success<List<Task>>).value;
    expect(
      tasks.singleWhere((task) => task.uid == 'relative-end').reminderAt,
      DateTime.utc(2026, 11, 17, 23, 16, 12),
    );
    expect(
      tasks.singleWhere((task) => task.uid == 'relative-start').reminderAt,
      DateTime.utc(2026, 11, 19, 7, 30),
    );
  });

  test('creates vtodo tasks with safe PUT serialization', () async {
    late http.Request capturedRequest;
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        capturedRequest = request;
        return http.Response('', 201, headers: {'etag': '"etag-created"'});
      }),
      localTimeZoneId: 'Australia/Perth',
    );
    final now = DateTime.utc(2026, 6, 23, 10);

    final result = await service.createTask(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      task: Task(
        localId: 'local-1',
        accountId: 'account-1',
        collectionId: 'collection-1',
        uid: 'task-1',
        title: 'Draft roadmap',
        description: 'Line one\nLine two',
        status: TaskStatus.needsAction,
        dueAt: DateTime.utc(2026, 6, 24, 14),
        reminderAt: DateTime.utc(2026, 6, 24, 9),
        recurrenceRule: 'FREQ=WEEKLY',
        priority: 1,
        createdAt: now,
        updatedAt: now,
        syncStatus: TaskSyncStatus.pendingCreate,
      ),
      collection: TaskCollection(
        collectionId: 'collection-1',
        accountId: 'account-1',
        displayName: 'Tasks',
        collectionUrl: Uri.parse('https://example.com/calendars/demo/tasks/'),
      ),
      username: 'demo',
      password: 'secret',
    );

    expect(capturedRequest.method, 'PUT');
    expect(
      capturedRequest.url.path,
      matches(RegExp(r'^/calendars/demo/tasks/[0-9a-f]{64}\.ics$')),
    );
    expect(capturedRequest.headers['if-none-match'], '*');
    expect(capturedRequest.headers['content-type'], contains('text/calendar'));
    expect(capturedRequest.body, contains('BEGIN:VTODO'));
    expect(capturedRequest.body, contains('UID:task-1'));
    expect(capturedRequest.body, contains('SUMMARY:Draft roadmap'));
    expect(capturedRequest.body, contains(r'DESCRIPTION:Line one\nLine two'));
    // A repeating task keeps its zone, so the object must carry the VTIMEZONE
    // that its TZID refers to (RFC 5545 §3.2.19).
    expect(
      capturedRequest.body,
      contains('DUE;TZID=Australia/Perth:20260624T220000'),
    );
    expect(capturedRequest.body, contains('BEGIN:VTIMEZONE'));
    expect(capturedRequest.body, contains('TZID:Australia/Perth'));
    expect(
      capturedRequest.body.indexOf('BEGIN:VTIMEZONE'),
      lessThan(capturedRequest.body.indexOf('BEGIN:VTODO')),
    );
    expect(capturedRequest.body, contains('RRULE:FREQ=WEEKLY'));
    expect(capturedRequest.body, contains('PRIORITY:1'));
    expect(capturedRequest.body, contains('BEGIN:VALARM'));
    // With a timed due the reminder is an offset from it (14:00Z due, 09:00Z
    // reminder); an absolute trigger would have to be UTC, never a TZID.
    expect(capturedRequest.body, contains('TRIGGER;RELATED=END:-PT5H'));
    expect(capturedRequest.body, isNot(contains('TRIGGER;TZID')));

    final success = result as Success<Task>;
    expect(success.value.syncStatus, TaskSyncStatus.synced);
    expect(success.value.etag, '"etag-created"');
    expect(success.value.remoteUri, capturedRequest.url);
  });

  test(
    'serializes date-only due dates without adding a timezone time',
    () async {
      late http.Request capturedRequest;
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          capturedRequest = request;
          return http.Response('', 201, headers: {'etag': '"etag-created"'});
        }),
        localTimeZoneId: 'Australia/Perth',
      );
      final now = DateTime.utc(2026, 6, 23, 10);

      await service.createTask(
        serverUrl: Uri.parse('https://example.com/caldav/'),
        task: Task(
          localId: 'local-1',
          accountId: 'account-1',
          collectionId: 'collection-1',
          uid: 'task-date-only',
          title: 'Sort donated books',
          status: TaskStatus.needsAction,
          dueAt: DateTime.utc(2026, 7, 3),
          dueIsDateOnly: true,
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.pendingCreate,
        ),
        collection: TaskCollection(
          collectionId: 'collection-1',
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: Uri.parse('https://example.com/calendars/demo/tasks/'),
        ),
        username: 'demo',
        password: 'secret',
      );

      expect(capturedRequest.body, contains('DUE;VALUE=DATE:20260703'));
      expect(capturedRequest.body, isNot(contains('DUE:20260703T000000Z')));
    },
  );

  test('reads DATE dues as date-only and DATE-TIME dues as timed', () async {
    String todo(String uid, String due) =>
        '''
  <d:response>
    <d:href>/calendars/demo/tasks/$uid.ics</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>"etag-$uid"</d:getetag>
        <c:calendar-data>BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:$uid
SUMMARY:$uid
$due
CREATED:20260620T100000Z
LAST-MODIFIED:20260622T130000Z
END:VTODO
END:VCALENDAR</c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>''';
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        return http.Response('''
<?xml version="1.0" encoding="utf-8" ?>
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
${todo('value-date', 'DUE;VALUE=DATE:20260703')}
${todo('bare-date', 'DUE:20260703')}
${todo('utc-midnight', 'DUE:20260703T000000Z')}
${todo('perth-8am', 'DUE;TZID=Australia/Perth:20260703T080000')}
${todo('no-due', 'PRIORITY:5')}
</d:multistatus>
''', 207);
      }),
    );

    final result = await service.loadTasks(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      accountId: 'account-1',
      collections: [
        TaskCollection(
          collectionId: 'collection-1',
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: Uri.parse('https://example.com/calendars/demo/tasks/'),
        ),
      ],
      username: 'demo',
      password: 'secret',
    );

    final tasks = {
      for (final task in (result as Success<List<Task>>).value) task.uid: task,
    };
    expect(tasks['value-date']!.dueIsDateOnly, isTrue);
    expect(tasks['value-date']!.dueAt, DateTime.utc(2026, 7, 3));
    expect(tasks['bare-date']!.dueIsDateOnly, isTrue);
    // A DATE-TIME at exactly 00:00Z is still a time, not a date.
    expect(tasks['utc-midnight']!.dueIsDateOnly, isFalse);
    expect(tasks['utc-midnight']!.dueAt, DateTime.utc(2026, 7, 3));
    expect(tasks['perth-8am']!.dueIsDateOnly, isFalse);
    expect(tasks['perth-8am']!.dueAt, DateTime.utc(2026, 7, 3));
    expect(tasks['no-due']!.dueAt, isNull);
    expect(tasks['no-due']!.dueIsDateOnly, isFalse);
  });

  test(
    'a timed due at 00:00 UTC keeps its time when written to the server',
    () async {
      late http.Request capturedRequest;
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          capturedRequest = request;
          return http.Response('', 201, headers: {'etag': '"etag-created"'});
        }),
        localTimeZoneId: 'Australia/Perth',
      );
      final now = DateTime.utc(2026, 6, 23, 10);

      await service.createTask(
        serverUrl: Uri.parse('https://example.com/caldav/'),
        task: Task(
          localId: 'local-1',
          accountId: 'account-1',
          collectionId: 'collection-1',
          uid: 'task-perth-8am',
          title: 'Early start',
          status: TaskStatus.needsAction,
          // 08:00 AWST is exactly 00:00 UTC.
          dueAt: DateTime.utc(2026, 7, 3),
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.pendingCreate,
        ),
        collection: TaskCollection(
          collectionId: 'collection-1',
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: Uri.parse('https://example.com/calendars/demo/tasks/'),
        ),
        username: 'demo',
        password: 'secret',
      );

      // Written as wall-clock time in the device zone, never as a DATE.
      expect(
        capturedRequest.body,
        contains('DUE;TZID=Australia/Perth:20260703T080000'),
      );
      expect(capturedRequest.body, isNot(contains('VALUE=DATE:')));
    },
  );

  const etagSource = '''BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Example//Tasks//EN
BEGIN:VTODO
UID:task-1
DTSTAMP:20260623T100000Z
SUMMARY:Original roadmap
STATUS:NEEDS-ACTION
X-CLIENT;X-ID=42:Keep this
END:VTODO
END:VCALENDAR
''';

  Task etagTestTask(DateTime now) => Task(
    localId: 'https://example.com/calendars/demo/tasks/task-1.ics',
    accountId: 'account-1',
    collectionId: 'collection-1',
    remoteUri: Uri.parse('https://example.com/calendars/demo/tasks/task-1.ics'),
    uid: 'task-1',
    etag: '"etag-1"',
    title: 'Updated roadmap',
    status: TaskStatus.needsAction,
    sourceCalendarData: etagSource,
    createdAt: now,
    updatedAt: now,
    syncStatus: TaskSyncStatus.pendingUpdate,
  );

  test('restores the status of a legacy edit from a verified GET', () async {
    final requests = <http.Request>[];
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') {
          return http.Response(
            etagSource.replaceFirst('NEEDS-ACTION', 'FAILED'),
            200,
            headers: {'etag': '"etag-1"'},
          );
        }
        return http.Response('', 204, headers: {'etag': '"etag-2"'});
      }),
    );
    final result = await service.updateTask(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      task: etagTestTask(DateTime.utc(2026, 6, 23, 10))
          .copyWith(clearSourceCalendarData: true),
      username: 'demo',
      password: 'secret',
    );
    expect(requests.map((r) => r.method), ['GET', 'PUT']);
    expect(requests.last.body, contains('STATUS:FAILED\r\n'));
    expect((result as Success<Task>).value.status, TaskStatus.failed);
  });

  test('updates a legacy VTODO only after verifying the source ETag', () async {
    final requests = <http.Request>[];
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') {
          return http.Response(etagSource, 200, headers: {'etag': '"etag-1"'});
        }
        return http.Response('', 204, headers: {'etag': '"etag-2"'});
      }),
    );
    final edit = etagTestTask(DateTime.utc(2026, 6, 23, 10)).copyWith(
      clearSourceCalendarData: true,
      status: TaskStatus.completed,
      completedAt: DateTime.utc(2026, 6, 23, 11),
    );
    final result = await service.updateTask(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      task: edit,
      username: 'demo',
      password: 'secret',
    );

    expect(requests.map((r) => r.method), ['GET', 'PUT']);
    expect(requests.map((r) => r.url), everyElement(edit.remoteUri));
    final put = requests.last;
    expect(put.headers['if-match'], edit.etag);
    expect(put.body, contains('SUMMARY:Updated roadmap'));
    expect(put.body, contains('STATUS:COMPLETED'));
    expect(put.body, contains('COMPLETED:20260623T110000Z'));
    expect(put.body, contains('X-CLIENT;X-ID=42:Keep this'));
    final saved = (result as Success<Task>).value;
    expect(saved.syncStatus, TaskSyncStatus.synced);
    expect(saved.etag, '"etag-2"');
    expect(saved.sourceCalendarData, put.body);
  });

  for (final (reason, tag, body) in [
    ('changed ETag', '"newer"', etagSource),
    ('weak ETag', 'W/"etag-1"', etagSource),
    ('different UID', '"etag-1"', etagSource.replaceFirst('task-1', 'other')),
    (
      'series without a cached component index',
      '"etag-1"',
      etagSource.replaceFirst('END:VCALENDAR', '''BEGIN:VTODO
UID:task-1
DTSTAMP:20260623T100000Z
RECURRENCE-ID:20260625T100000Z
SUMMARY:Override
END:VTODO
END:VCALENDAR'''),
    ),
  ]) {
    test('no PUT for a legacy VTODO after a GET with a $reason', () async {
      final methods = <String>[];
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          methods.add(request.method);
          return http.Response(body, 200, headers: {'etag': tag});
        }),
      );
      final result = await service.updateTask(
        serverUrl: Uri.parse('https://example.com/caldav/'),
        task: etagTestTask(
          DateTime.utc(2026, 6, 23, 10),
        ).copyWith(clearSourceCalendarData: true),
        username: 'demo',
        password: 'secret',
      );
      expect(methods, ['GET']);
      expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
    });
  }

  test(
    'loads the complete server copy when a PUT does not return an ETag',
    () async {
      final methods = <String>[];
      late String stored;
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          methods.add(request.method);
          if (request.method == 'PUT') {
            stored = request.body.replaceFirst(
              'END:VTODO',
              'X-SERVER:normalised\r\nEND:VTODO',
            );
            return http.Response('', 204);
          }
          return http.Response(stored, 200, headers: {'etag': '"etag-2"'});
        }),
      );

      final result = await service.updateTask(
        serverUrl: Uri.parse('https://example.com/caldav/'),
        task: etagTestTask(DateTime.utc(2026, 6, 23, 10)),
        username: 'demo',
        password: 'secret',
      );

      expect(methods, ['PUT', 'GET']);
      final saved = (result as Success<Task>).value;
      expect(saved.etag, '"etag-2"');
      expect(saved.sourceCalendarData, stored);
    },
  );

  test('failed GET after PUT leaves a conflict for review', () async {
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        return request.method == 'PUT'
            ? http.Response('', 204)
            : http.Response('', 405);
      }),
    );

    final result = await service.updateTask(
      serverUrl: Uri.parse('https://example.com/caldav/'),
      task: etagTestTask(DateTime.utc(2026, 6, 23, 10)),
      username: 'demo',
      password: 'secret',
    );

    expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
  });

  test(
    'describes etag conflicts without asking the user to sync again',
    () async {
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          expect(request.method, 'PUT');
          expect(request.headers['if-match'], '"etag-1"');
          return http.Response('', 412);
        }),
      );
      final now = DateTime.utc(2026, 6, 23, 10);

      final result = await service.updateTask(
        serverUrl: Uri.parse('https://example.com/caldav/'),
        task: etagTestTask(now),
        username: 'demo',
        password: 'secret',
      );

      final failure = result as Failure<Task>;
      expect(failure.error.message, isNot(contains('Sync again')));
      expect(failure.error.message, contains('Review the latest version'));
    },
  );

  group('queued DELETE', () {
    final pending = etagTestTask(DateTime.utc(2026))
        .copyWith(syncStatus: TaskSyncStatus.pendingDelete);
    final legacy = pending.copyWith(clearSourceCalendarData: true);
    final siblings = etagSource.replaceFirst(
      'END:VCALENDAR',
      'BEGIN:VTODO\nUID:other\nEND:VTODO\nEND:VCALENDAR',
    );
    final requests = <http.Request>[];
    late http.Response original;

    Future<Result<void>> delete(Task task) {
      requests.clear();
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          requests.add(request);
          return request.method == 'GET' ? original : http.Response('', 204);
        }),
      );
      return service.deleteTask(
        serverUrl: Uri.parse('https://example.com/caldav/'),
        task: task,
        username: 'demo',
        password: 'secret',
      );
    }

    test('deletes vtodo tasks with etag precondition', () async {
      expect(await delete(pending), isA<Success<void>>());
      expect(requests.single.method, 'DELETE');
      expect(requests.single.headers['if-match'], pending.etag);
    });

    test('refuses unsafe cached tasks before any request', () async {
      for (final task in [
        pending.copyWith(remoteCollectionId: 'other-list'),
        pending.copyWith(sourceCalendarData: siblings, sourceTodoIndex: 0),
        pending.copyWith(
          sourceCalendarData: etagSource.replaceFirst(
            'END:VTODO',
            'RDATE:20260701T100000Z\nEND:VTODO',
          ),
        ),
      ]) {
        expect((await delete(task) as Failure<void>).error, unsafeCalendarEdit);
        expect(requests, isEmpty);
      }
    });

    test(
      'recovers only a verified and safe original for a legacy row',
      () async {
        for (final (source, tag, error) in [
          (siblings, pending.etag, AppErrorCode.validationFailed),
          (
            etagSource.replaceFirst('UID:task-1', 'UID:new'),
            pending.etag,
            AppErrorCode.validationFailed,
          ),
          (etagSource, '"changed"', AppErrorCode.syncConflict),
          (etagSource, null, AppErrorCode.syncConflict),
        ]) {
          original = http.Response(source, 200, headers: {'etag': ?tag});
          expect((await delete(legacy) as Failure<void>).error.code, error);
          expect(requests.single.method, 'GET');
        }
        for (final status in [404, 410]) {
          original = http.Response('', status);
          expect(await delete(legacy), isA<Success<void>>());
          expect(requests.single.method, 'GET');
        }
        original = http.Response(
          etagSource,
          200,
          headers: {'etag': pending.etag!},
        );
        expect(await delete(legacy), isA<Success<void>>());
        expect(requests.map((r) => r.method), ['GET', 'DELETE']);
        expect(requests.last.headers['if-match'], pending.etag);
      },
    );
  });
}
