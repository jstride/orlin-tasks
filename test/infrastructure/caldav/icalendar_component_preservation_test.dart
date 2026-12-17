import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

const _alarm = '''BEGIN:VALARM
ACTION:DISPLAY
DESCRIPTION:Reminder
TRIGGER;VALUE=DATE-TIME:20270104T080000Z
END:VALARM''';

const _master =
    '''BEGIN:VTODO
UID:series
DTSTAMP:20261201T000000Z
SUMMARY:Series
DTSTART:20270104T090000Z
RRULE:FREQ=WEEKLY
EXDATE:20270125T090000Z
$_alarm
END:VTODO''';

const _firstOverride = '''BEGIN:VTODO
UID:series
DTSTAMP:20261202T120000Z
RECURRENCE-ID:20270111T090000Z
SUMMARY:Moved
DTSTART:20270111T120000Z
BEGIN:VALARM
ACTION:DISPLAY
DESCRIPTION:Later reminder
TRIGGER:-PT30M
END:VALARM
END:VTODO''';

const _secondOverride = '''BEGIN:VTODO
UID:series
DTSTAMP:20261203T120000Z
RECURRENCE-ID:20270118T090000Z
SUMMARY:Cancelled
STATUS:CANCELLED
X-OTHER:Retain
END:VTODO''';

void main() {
  const alternate =
      'data:text/html,%3Cbody%20id%3D%22calendar-item-body%22%3E'
      'Notes%20Added%3C%2Fbody%3E';
  const description = 'DESCRIPTION;ALTREP="$alternate":Notes Added';
  const damaged =
      r'text/html\,%3Cbody%20id%3D%22calendar-item-body%22%3E'
      'Notes%20Added%3C%2Fbody%3E":Notes Added';
  String withNotes(String line) =>
      '''BEGIN:VTODO
UID:notes
DTSTAMP:20261201T000000Z
SUMMARY:Original
${foldContentLine(line)}
END:VTODO''';

  test('reads Betterbird notes and preserves ALTREP on a rename', () async {
    final (:task, :body) = await _editTitle(withNotes(description));
    expect(task.description, 'Notes Added');
    expect(body, contains('SUMMARY:Edited\n$description\n'));
    expect('DESCRIPTION'.allMatches(body), hasLength(1));
  });

  test('a rename queued by an older parser keeps the valid ALTREP', () async {
    final (:body, task: _) = await _editTitle(
      withNotes(description),
      edit: (task) => task.copyWith(
        title: 'Queued rename',
        description: damaged.replaceFirst(r'\,', ','),
        syncStatus: TaskSyncStatus.pendingUpdate,
      ),
      checkSaved: (task) => expect(task.description, 'Notes Added'),
    );
    expect(body, contains('SUMMARY:Queued rename\n$description\n'));
  });

  test('editing plain notes removes only the stale representation', () async {
    const line =
        'DESCRIPTION;LANGUAGE=en;altrep="data:text/html;charset=UTF-8,Old";'
        'X-OTHER="a:b;c":Old: notes';
    final (:task, :body) = await _editTitle(
      withNotes(line),
      edit: (task) => task.copyWith(description: 'New, note;\nMore: text'),
    );
    expect(task.description, 'Old: notes');
    expect(
      body,
      contains(
        r'DESCRIPTION;LANGUAGE=en;X-OTHER="a:b;c":New\, note\;\nMore: text',
      ),
    );
    expect(body.toUpperCase(), isNot(contains('ALTREP')));
    expect(body, isNot(contains('Old')));
  });

  test('clearing notes removes the description and alternate text', () async {
    final (:body, task: _) = await _editTitle(
      withNotes(description),
      edit: (task) => task.copyWith(clearDescription: true),
    );
    expect(body, isNot(contains('DESCRIPTION')));
    expect(body, isNot(contains('ALTREP')));
  });

  test('recovers the plain suffix from a damaged Betterbird note', () async {
    final (:task, :body) = await _editTitle(
      withNotes(
        'DESCRIPTION:$damaged'
        r': 50%20done\nMore\, text',
      ),
    );
    expect(task.description, 'Notes Added: 50%20done\nMore, text');
    expect(body, contains(r'DESCRIPTION:Notes Added: 50%20done\nMore\, text'));
    expect(body, isNot(contains('text/html')));
  });

  test('leaves other HTML-like text and incomplete markers unchanged', () {
    final encoded = alternate.substring('data:'.length);
    for (final notes in [
      null,
      'text/html,%3Cbody%3ENotes%3C%2Fbody%3E":Text',
      'Quoted $encoded":Notes Added',
      '$encoded"',
      '${encoded.replaceFirst('Notes', 'Raw text')}":Text',
      '${encoded.replaceFirst('body', 'other')}":Text',
    ]) {
      expect(recoverBetterbirdDescription(notes), notes);
    }
  });

  test('unescapes only the note text, once', () {
    const line = r'DESCRIPTION;ALTREP="cid:a;b":C:\\notes\nLine 2\; "quoted"';
    final note = parseContentLine(line)!;
    expect(note.parameter('ALTREP'), 'cid:a;b');
    expect(note.value, 'C:\\notes\nLine 2; "quoted"');
  });

  test('an unterminated quoted parameter blocks a destructive edit', () async {
    await _expectBlockedUpdate(
      'notes',
      withNotes('DESCRIPTION;ALTREP="data:text/html,Open:Notes'),
    );
  });

  test('quoted parameter delimiters do not affect date parsing', () {
    const line =
        'DTSTART;X-OTHER="data:a;VALUE=DATE";TZID="Australia/Perth":'
        '20270104T090000';
    final date = parseDateLine(line)!;
    expect(date.kind, ICalDateKind.zoned);
    expect(date.tzid, 'Australia/Perth');
    expect(date.value, '20270104T090000');
  });

  test('refuses a legacy cache row with a nested component UID', () async {
    await _expectBlockedUpdate('location', '''BEGIN:VTODO
UID:parent
DTSTAMP:20261201T000000Z
SUMMARY:Parent
BEGIN:VLOCATION
UID:location
NAME:Library
END:VLOCATION
END:VTODO''');
  });

  test('refuses a cached UID that differs from the selected master', () async {
    await _expectBlockedUpdate('wrong', '$_firstOverride\n$_master');
  });

  test(
    'a malformed component cannot provide a partial source for a PUT',
    () async {
      for (final broken in [
        'BEGIN:VTODO\nUID:parent\nBEGIN:VLOCATION\nEND:VTODO',
        'BEGIN:VTODO\nUID:parent\nBEGIN:VALARM\nTRIGGER:-PT5M\nEND:VALARM',
      ]) {
        expect(() => SourceCalendarParts.parse(broken), throwsFormatException);
        expect(hasResolvableCalDavRelativeReminder(broken), isFalse);
        await _expectBlockedUpdate('parent', broken);
      }
    },
  );

  test('nested component properties cannot replace task fields', () async {
    const children = '''BEGIN:VLOCATION
UID:location
NAME:Library
DESCRIPTION:Location notes
END:VLOCATION
BEGIN:X-CUSTOM
UID:extension
SUMMARY:Custom summary
DTSTART:20280101T000000Z
BEGIN:X-CHILD
UID:inner
DESCRIPTION:Nested notes
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;VALUE=DATE-TIME:20280101T010000Z
DESCRIPTION:Nested reminder
END:VALARM
END:X-CHILD
END:X-CUSTOM''';
    final (:task, :body) = await _editTitle('''BEGIN:VTODO
UID:parent
DTSTAMP:20261201T000000Z
SUMMARY:Parent
DESCRIPTION:Parent notes
$_alarm
$children
END:VTODO''');
    expect(task.uid, 'parent');
    expect(task.title, 'Parent');
    expect(task.description, 'Parent notes');
    expect(task.reminderAt, DateTime.utc(2027, 1, 4, 8));
    expect(body, contains('BEGIN:VTODO\nUID:parent\n'));
    expect(body, contains('SUMMARY:Edited\nDESCRIPTION:Parent notes'));
    expect(body, contains(children));
    expect(body, contains(_alarm));
    expect('DTSTART:'.allMatches(body), hasLength(1));
  });

  test('all direct VTODO properties precede its child components', () async {
    const properties = '''CATEGORIES:Work,Errands
SEQUENCE:4
X-OTHER;X-TYPE=LIST:Keep''';
    final (:body, task: _) = await _editTitle('''BEGIN:VTODO
UID:parent
DTSTAMP:20261201T000000Z
SUMMARY:Parent
$properties
$_alarm
END:VTODO''');
    expect(body, contains('$properties\n$_alarm\nEND:VTODO'));
  });

  for (final masterFirst in [true, false]) {
    test('edits only the master when masterFirst is $masterFirst', () async {
      final (:task, :body) = await _editTitle(
        [
          if (masterFirst) _master,
          _firstOverride,
          if (!masterFirst) _master,
          _secondOverride,
        ].join('\n'),
      );
      expect(task.title, 'Series');
      expect(task.sourceTodoIndex, masterFirst ? 0 : 1);
      expect(
        task.copyWith(clearSourceCalendarData: true).sourceTodoIndex,
        isNull,
      );
      expect(
        task.copyWith(sourceCalendarData: _master).sourceTodoIndex,
        isNull,
      );
      expect(task.recurrenceRule, 'FREQ=WEEKLY');
      expect(task.reminderAt, DateTime.utc(2027, 1, 4, 8));
      expect('BEGIN:VTODO'.allMatches(body), hasLength(3));
      expect(body, contains(_firstOverride));
      expect(body, contains(_secondOverride));
      expect(body, contains('SUMMARY:Edited'));
      expect(body, contains('DTSTART:20270104T090000Z'));
      expect(body, contains('EXDATE:20270125T090000Z'));
      expect(body, contains(_alarm));
    });
  }

  test(
    'a queued edit to an older first override leaves the master intact',
    () async {
      final (:body, task: _) = await _editTitle(
        '$_firstOverride\n$_master\n$_secondOverride',
        legacyFirstOverride: true,
      );
      expect(body, contains(_master));
      expect(body, contains(_secondOverride));
      expect(body, contains('SUMMARY:Edited'));
      expect(body, isNot(contains('SUMMARY:Moved')));
      expect(body, contains('RECURRENCE-ID:20270111T090000Z'));
      expect('BEGIN:VTODO'.allMatches(body), hasLength(3));
    },
  );

  test('an invalid cached component index prevents the upload', () async {
    await _expectBlockedUpdate('series', _master, todoIndex: 1);
    await _expectBlockedUpdate('series', _master, todoIndex: -1);
  });

  test('an override-only resource stays override-only after an edit', () async {
    final (:task, :body) = await _editTitle(
      '$_firstOverride\n$_secondOverride',
    );
    expect(task.title, 'Moved');
    expect(task.recurrenceRule, isNull);
    expect(task.reminderAt, DateTime.utc(2027, 1, 11, 11, 30));
    expect('BEGIN:VTODO'.allMatches(body), hasLength(2));
    expect('RECURRENCE-ID:'.allMatches(body), hasLength(2));
    expect(body, contains('RECURRENCE-ID:20270111T090000Z'));
    expect(body, contains('SUMMARY:Edited'));
    expect(body, contains(_secondOverride));
    expect(body, isNot(contains('RRULE:')));
  });
}

Future<void> _expectBlockedUpdate(
  String uid,
  String todos, {
  int? todoIndex,
}) async {
  final serverUrl = Uri.parse('https://example.com/');
  var requests = 0;
  final service = HttpCalDavDiscoveryService(
    client: MockClient((request) async {
      requests++;
      return http.Response('', 204, headers: {'etag': '"edited"'});
    }),
    localTimeZoneId: 'UTC',
  );
  final result = await service.updateTask(
    serverUrl: serverUrl,
    task: Task(
      localId: 'l',
      accountId: 'a',
      collectionId: 'c',
      remoteUri: serverUrl.resolve('tasks/task.ics'),
      uid: uid,
      etag: '"original"',
      title: 'Edited',
      status: TaskStatus.needsAction,
      createdAt: DateTime.utc(2026, 12),
      updatedAt: DateTime.utc(2026, 12, 10),
      syncStatus: TaskSyncStatus.pendingUpdate,
      sourceTodoIndex: todoIndex,
      sourceCalendarData:
          '''BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Example//Tests//EN
$todos
END:VCALENDAR''',
    ),
    username: 'demo',
    password: 'test',
  );
  expect(requests, 0);
  expect((result as Failure<Task>).error.code, AppErrorCode.validationFailed);
}

Future<({Task task, String body})> _editTitle(
  String todos, {
  bool legacyFirstOverride = false,
  Task Function(Task task)? edit,
  void Function(Task task)? checkSaved,
}) async {
  final serverUrl = Uri.parse('https://example.com/');
  late String body;
  final service = HttpCalDavDiscoveryService(
    localTimeZoneId: 'UTC',
    client: MockClient((request) async {
      if (request.method == 'REPORT') {
        return http.Response('''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>/tasks/task.ics</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>"original"</d:getetag>
        <c:calendar-data><![CDATA[BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Example//Tests//EN
$todos
END:VCALENDAR]]></c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>''', 207);
      }
      expect(request.method, 'PUT');
      expect(request.url, serverUrl.resolve('tasks/task.ics'));
      expect(request.headers['if-match'], '"original"');
      body = unfoldContentLines(request.body).join('\n');
      return http.Response('', 204, headers: {'etag': '"edited"'});
    }),
  );
  final loaded = await service.loadTasks(
    serverUrl: serverUrl,
    accountId: 'a',
    collections: [
      TaskCollection(
        accountId: 'a',
        collectionId: 'c',
        collectionUrl: serverUrl.resolve('tasks/'),
        displayName: 'Tasks',
      ),
    ],
    username: 'demo',
    password: 'test',
  );
  final fetched = (loaded as Success<List<Task>>).value.single;
  final task = legacyFirstOverride
      ? fetched.copyWith(
          sourceTodoIndex: 0,
          title: 'Moved',
          clearRecurrenceRule: true,
          reminderAt: DateTime.utc(2027, 1, 11, 11, 30),
          createdAt: DateTime.utc(2026, 12, 2, 12),
        )
      : fetched;
  final updated = await service.updateTask(
    serverUrl: serverUrl,
    task: edit?.call(task) ?? task.copyWith(title: 'Edited'),
    username: 'demo',
    password: 'test',
  );
  expect(updated, isA<Success<Task>>());
  checkSaved?.call((updated as Success<Task>).value);
  return (task: task, body: body);
}
