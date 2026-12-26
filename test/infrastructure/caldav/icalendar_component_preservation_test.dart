import 'dart:io';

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

  test(
    'retains original text and property headers on a priority edit',
    () async {
      const fields = '''SUMMARY;LANGUAGE=de;ALTREP="cid:old":  Straße
DESCRIPTION;X-LABEL="a^'b^^c^nline":Notizen
STATUS;X-ID=2:IN-PROCESS
PERCENT-COMPLETE;X-ID=3:48
PRIORITY;X-ID=4:2''';
      final (:task, :body) = await _editTitle('''BEGIN:VTODO
UID;X-CLIENT=app:notes
DTSTAMP:20261201T000000Z
$fields
END:VTODO''', edit: (task) => task.copyWith(priority: 1));
      expect(task.title, 'Straße');
      expect(body, contains('UID;X-CLIENT=app:notes'));
      expect(body, contains(fields.replaceFirst('X-ID=4:2', 'X-ID=4:1')));
      expect(body, isNot(contains('CREATED:')));
    },
  );

  test(
    'a rename keeps LANGUAGE and drops only the stale title ALTREP',
    () async {
      final (:body, task: _) = await _editTitle('''BEGIN:VTODO
UID:notes
DTSTAMP:20261201T000000Z
SUMMARY;LANGUAGE=en;ALTREP="cid:a;b";X-NAME="t^'e^^st":Original
END:VTODO''');
      expect(body, contains('SUMMARY;LANGUAGE=en;X-NAME="t^\'e^^st":Edited'));
      expect(body, isNot(contains('ALTREP')));
      expect(body, isNot(contains('PERCENT-COMPLETE')));
      expect(body, isNot(contains('STATUS:')));
    },
  );

  test('keeps a blank summary distinct from a missing one', () async {
    final (:task, :body) = await _editTitle(
      'BEGIN:VTODO\nUID:notes\nSUMMARY;LANGUAGE=it:\nEND:VTODO',
      edit: (task) => task.copyWith(priority: 4),
    );
    expect(task.title, 'Untitled task');
    expect(body, contains('SUMMARY;LANGUAGE=it:\n'));
    expect(body, isNot(contains('Untitled task')));
  });

  test('a reopened task clears completion and resets progress', () async {
    final (:body, task: _) = await _editTitle(
      '''BEGIN:VTODO
UID:notes
STATUS;X-CLIENT=a:COMPLETED
PERCENT-COMPLETE;X-CLIENT=b:100
COMPLETED:20261201T000000Z
END:VTODO''',
      edit: (task) =>
          task.copyWith(status: TaskStatus.needsAction, clearCompletedAt: true),
    );
    expect(body, contains('STATUS;X-CLIENT=a:NEEDS-ACTION'));
    expect(body, contains('PERCENT-COMPLETE;X-CLIENT=b:0'));
    expect(body, isNot(contains('COMPLETED:')));
  });

  test(
    'normalizes pasted line endings and stores exactly one TEXT value',
    () async {
      final (:body, task: _) = await _editTitle(
        withNotes(description),
        edit: (task) => task.copyWith(
          title: 'Line 1\r\nLine 2',
          description: 'A\rB\r\nSUMMARY:extra\nC\\notes; 42, 🎨',
        ),
        checkSaved: (saved) {
          expect(saved.title, 'Line 1\nLine 2');
          expect(saved.description, 'A\nB\nSUMMARY:extra\nC\\notes; 42, 🎨');
        },
      );
      expect(body, contains(r'SUMMARY:Line 1\nLine 2'));
      expect(
        body,
        contains(r'DESCRIPTION:A\nB\nSUMMARY:extra\nC\\notes\; 42\, 🎨'),
      );
      expect(
        body.split('\n').where((line) => line.startsWith('SUMMARY:')),
        hasLength(1),
      );
    },
  );

  test('ambiguous properties and mixed calendar types prevent a PUT', () async {
    for (final fields in [
      'SUMMARY:One\nSUMMARY:Two',
      'DESCRIPTION:One\nDESCRIPTION:Two',
      'DUE:unreadable',
      'X-INFO:bad\u0000data',
      'STATUS:NEEDS-ACTION\nEND:VTODO\nBEGIN:VEVENT\nUID:extra\nEND:VEVENT\nBEGIN:VTODO\nUID:notes',
    ]) {
      await _expectBlockedUpdate(
        'notes',
        'BEGIN:VTODO\nUID:notes\n$fields\nEND:VTODO',
      );
    }
  });

  test('calendar fields stay separate from task fields', () async {
    final (:body, task: _) = await _editTitle('''UID:calendar-id
DESCRIPTION:Calendar description
NAME;LANGUAGE=en:Example
X-OTHER:First
X-OTHER:Second
BEGIN:VTODO
UID:notes
SUMMARY:Old
X-OTHER:Task
END:VTODO''');
    final [header, task] = body.split('BEGIN:VTODO');
    expect(
      header,
      contains('UID:calendar-id\nDESCRIPTION:Calendar description'),
    );
    expect(
      header,
      contains('NAME;LANGUAGE=en:Example\nX-OTHER:First\nX-OTHER:Second'),
    );
    expect(header, contains('PRODID:-//Example//Tests//EN'));
    expect('PRODID:'.allMatches(body), hasLength(1));
    expect('VERSION:'.allMatches(body), hasLength(1));
    expect(task, contains('UID:notes\nSUMMARY:Edited\nX-OTHER:Task'));
    expect(task, isNot(contains('DESCRIPTION:')));
  });

  for (final due in [
    'DUE;X-KEEP=1;VALUE=DATE:20270104',
    'DUE;X-KEEP=2:20270104T120000',
    'DUE;X-KEEP=3:20270104T120000Z',
    'DUE;X-KEEP=4;TZID="Australia/Perth":20270104T120000',
  ]) {
    test('a rename leaves $due unchanged', () async {
      final (:body, task: _) = await _editTitle(
        'BEGIN:VTODO\nUID:notes\nSUMMARY:Old\n$due\nEND:VTODO',
      );
      expect(body, contains('$due\n'));
      expect(
        body.split('\n').where((line) => line.startsWith('DUE')),
        hasLength(1),
      );
    });
  }

  test('a calendar scheduling message is never uploaded as a task', () async {
    await _expectBlockedUpdate(
      'notes',
      'METHOD:REQUEST\nBEGIN:VTODO\nUID:notes\nEND:VTODO',
    );
  });

  test('reads Betterbird notes and preserves ALTREP on a rename', () async {
    final (:task, :body) = await _editTitle(withNotes(description));
    expect(task.description, 'Notes Added');
    expect(body, contains('SUMMARY:Edited\n$description\n'));
    expect('DESCRIPTION'.allMatches(body), hasLength(1));
  });

  test(
    'a rename preserves folded attachments in their original components',
    () async {
      const binary =
          'ATTACH;VALUE=BINARY;ENCODING=BASE64;FMTTYPE=text/plain:'
          'VGhlIHF1aWNrIGJyb3duIGZveA==';
      const link =
          'ATTACH;FILENAME="Plan: notes; draft.txt";FMTTYPE=text/plain:'
          'https://files.example.test/plan%20notes.txt?a=1&b=2';
      const audio = '''BEGIN:VALARM
ACTION:AUDIO
TRIGGER:-PT5M
ATTACH;FMTTYPE=audio/basic:cid:chime
END:VALARM''';
      final override = _firstOverride.replaceFirst(
        'BEGIN:VALARM',
        'ATTACH:https://files.example.test/moved.txt\nBEGIN:VALARM',
      );
      final master = _master.replaceFirst(
        _alarm,
        '${foldContentLine(binary)}\n${foldContentLine(link)}\n$_alarm\n$audio',
      );

      void checkAttachments(Task task) {
        expect(task.title, 'Edited');
        expect(task.sourceTodoIndex, 1);
        final source = SourceCalendarParts.parse(
          task.sourceCalendarData,
          todoIndex: task.sourceTodoIndex,
        );
        expect(source.properties.where((line) => line.startsWith('ATTACH')), [
          binary,
          link,
        ]);
        expect(source.todosBefore.join('\n'), override);
        expect(source.children, [_alarm.split('\n'), audio.split('\n')]);
      }

      await _editTitle(
        '$override\n$master',
        checkSaved: checkAttachments,
        checkReloaded: checkAttachments,
      );
    },
  );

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
    expect(
      body,
      contains(
        '$properties\nLAST-MODIFIED:20261201T000000Z\n$_alarm\nEND:VTODO',
      ),
    );
  });

  test(
    'Reminders retains a separate completed item and active series',
    () async {
      final active = await _editTitle('''BEGIN:VTODO
UID:daily
DTSTAMP:20261217T110000Z
SUMMARY:Read a chapter
DTSTART;VALUE=DATE:20261218
DUE;VALUE=DATE:20261218
RRULE:FREQ=DAILY
END:VTODO''');
      final history = await _editTitle('''BEGIN:VTODO
UID:completed
DTSTAMP:20261217T110000Z
SUMMARY:Read a chapter
DTSTART;VALUE=DATE:20261217
DUE;VALUE=DATE:20261217
STATUS:COMPLETED
COMPLETED:20261217T110000Z
END:VTODO''', resource: 'completed.ics');
      expect(active.task.title, history.task.title);
      expect(active.task.uid, isNot(history.task.uid));
      expect(active.task.localId, isNot(history.task.localId));
      expect(active.task.dueAt, DateTime.utc(2026, 12, 18));
      expect(active.task.isCompleted, isFalse);
      expect(history.task.dueAt, DateTime.utc(2026, 12, 17));
      expect(history.task.isCompleted, isTrue);
      // Correct the equal imported dates on write without shifting either due.
      expect(active.body, contains('DTSTART;VALUE=DATE:20261217'));
      expect(active.body, contains('DUE;VALUE=DATE:20261218'));
      expect(active.body, contains('RRULE:FREQ=DAILY'));
      expect(history.body, contains('DTSTART;VALUE=DATE:20261216'));
      expect(history.body, contains('DUE;VALUE=DATE:20261217'));
      expect(history.body, contains('STATUS:COMPLETED'));
      expect(history.body, isNot(contains('RRULE:')));
    },
  );

  group('Batch 6C Reminders comparison', () {
    // Betterbird imports one file. CalDAV stores one resource per UID,
    // including any completed override alongside its master.
    final fixture = File('test/fixtures/phase6c-recurrence.ics')
        .readAsStringSync();
    final components = RegExp(r'BEGIN:VTODO\n.*?\nEND:VTODO', dotAll: true)
        .allMatches(unfoldContentLines(fixture).join('\n'))
        .map((match) => match[0]!);
    for (final (id, excluded, completed) in [
      ('H06', true, true),
      ('H07', true, false),
      ('H08', false, true),
      ('H09', false, false),
    ]) {
      test(
        '$id keeps the first open deadline through a rename and two syncs',
        () async {
          final uid = 'phase6c-${id.toLowerCase()}@orlin.invalid';
          final series = components
              .where((todo) => todo.contains('UID:$uid\n'))
              .toList();
          expect(series, hasLength(completed ? 2 : 1));
          final control = !excluded && !completed;
          void check(Task task) {
            expect(task.uid, uid);
            expect(task.isCompleted, isFalse);
            expect(task.dueIsDateOnly, isTrue);
            expect(task.dueAt, DateTime.utc(2027, 1, 21));
            expect(task.recurrenceRule, 'FREQ=DAILY;COUNT=${control ? 2 : 3}');
          }

          void renamed(Task task) {
            check(task);
            expect(task.title, 'Edited');
          }

          final (:task, :body) = await _editTitle(
            series.join('\n'),
            checkSaved: renamed,
            checkReloaded: renamed,
          );
          check(task);
          expect(task.title, startsWith('$id '));
          final master = SourceCalendarParts.parse(body).properties;
          expect(
            master,
            contains('DTSTART;VALUE=DATE:${control ? 20270120 : 20270119}'),
          );
          expect(
            master,
            contains('DUE;VALUE=DATE:${control ? 20270121 : 20270120}'),
          );
          expect('EXDATE;'.allMatches(body), hasLength(excluded ? 1 : 0));
          if (excluded) expect(master, contains('EXDATE;VALUE=DATE:20270119'));
          expect(
            'RECURRENCE-ID;'.allMatches(body),
            hasLength(completed ? 1 : 0),
          );
          if (completed) expect(body, contains(series.last));
        },
      );
    }
  });

  group('D02 Betterbird title-only sync', () {
    const schedule = '''DTSTART;VALUE=DATE:20261216
DUE;VALUE=DATE:20261217
RRULE:FREQ=DAILY
EXDATE;VALUE=DATE:20261216''';
    const master =
        '''BEGIN:VTODO
UID:daily
DTSTAMP:20261216T110000Z
SUMMARY:Read a chapter
STATUS:NEEDS-ACTION
$schedule
END:VTODO''';
    const completed = '''BEGIN:VTODO
UID:daily
DTSTAMP:20261217T110000Z
RECURRENCE-ID;VALUE=DATE:20261216
SUMMARY:Read a chapter
DTSTART;VALUE=DATE:20261216
DUE;VALUE=DATE:20261217
STATUS:COMPLETED
PERCENT-COMPLETE:100
COMPLETED:20261217T110000Z
END:VTODO''';

    for (final masterFirst in [true, false]) {
      test(
        'keeps 18 December open across two REPORTs (master first: $masterFirst)',
        () async {
          void checkSeries(Task task) {
            expect(task.uid, 'daily');
            expect(task.sourceTodoIndex, masterFirst ? 0 : 1);
            expect(task.status, TaskStatus.needsAction);
            expect(task.completedAt, isNull);
            expect(task.dueIsDateOnly, isTrue);
            expect(task.dueAt, DateTime.utc(2026, 12, 18));
            expect(task.recurrenceRule, 'FREQ=DAILY');
            expect(task.pendingRepeatStart, isNull);
            expect(task.syncStatus, TaskSyncStatus.synced);
            final source = unfoldContentLines(task.sourceCalendarData!)
                .join('\n');
            expect(source, contains(schedule));
            expect(source, contains(completed));
          }

          void checkRenamed(Task task) {
            checkSeries(task);
            expect(task.title, 'Edited');
            expect(task.etag, '"edited"');
          }

          final (:task, :body) = await _editTitle(
            masterFirst ? '$master\n$completed' : '$completed\n$master',
            checkSaved: checkRenamed,
            checkReloaded: checkRenamed,
          );
          checkSeries(task);
          expect(task.title, 'Read a chapter');
          expect(
            body,
            contains('SUMMARY:Edited\nSTATUS:NEEDS-ACTION\n$schedule'),
          );
          expect(body, contains(completed));
          expect('BEGIN:VTODO'.allMatches(body), hasLength(2));
          expect('EXDATE;'.allMatches(body), hasLength(1));
          expect('RECURRENCE-ID;'.allMatches(body), hasLength(1));
          expect(body, isNot(contains('DUE;VALUE=DATE:20261218')));
        },
      );
    }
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
  String resource = 'task.ics',
  bool legacyFirstOverride = false,
  Task Function(Task task)? edit,
  void Function(Task task)? checkSaved,
  void Function(Task task)? checkReloaded,
}) async {
  final serverUrl = Uri.parse('https://example.com/');
  final requests = <String>[];
  var etag = '"original"';
  var calendarData = '''BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Example//Tests//EN
$todos
END:VCALENDAR''';
  final service = HttpCalDavDiscoveryService(
    localTimeZoneId: 'UTC',
    client: MockClient((request) async {
      requests.add(request.method);
      if (request.method == 'REPORT') {
        return http.Response(
          '''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>/tasks/$resource</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>$etag</d:getetag>
        <c:calendar-data><![CDATA[$calendarData]]></c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>''',
          207,
          headers: {'content-type': 'application/xml; charset=utf-8'},
        );
      }
      expect(request.method, 'PUT');
      expect(request.url, serverUrl.resolve('tasks/$resource'));
      expect(request.headers['if-match'], '"original"');
      calendarData = request.body;
      etag = '"edited"';
      return http.Response('', 204, headers: {'etag': etag});
    }),
  );
  Future<Task> load() async {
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
    return (loaded as Success<List<Task>>).value.single;
  }

  final fetched = await load();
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
  if (checkReloaded != null) {
    checkReloaded(await load());
    checkReloaded(await load());
    expect(requests, ['REPORT', 'PUT', 'REPORT', 'REPORT']);
  }
  return (task: task, body: unfoldContentLines(calendarData).join('\n'));
}
