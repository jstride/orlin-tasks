import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

import '../../support/fake_caldav_server.dart';

const _display =
    'BEGIN:VALARM\r\nTRIGGER;RELATED=END:-PT15M\r\n'
    'action;X-ID="a:b":display\r\nDESCRIPTION:Show this\r\nEND:VALARM\r\n';
const _email =
    'BEGIN:VALARM\r\nACTION:EMAIL\r\nTRIGGER;RELATED=END:-PT30M\r\n'
    'DESCRIPTION:Mail this\r\nSUMMARY:Message\r\n'
    'ATTENDEE:mailto:demo@example.test\r\nEND:VALARM\r\n';
const _audio =
    'BEGIN:VALARM\r\nACTION:AUDIO\r\nTRIGGER;RELATED=END:-PT45M\r\n'
    'ATTACH:cid:chime\r\nEND:VALARM\r\n';
const _unknown =
    'BEGIN:VALARM\r\nACTION:X-OTHER\r\nTRIGGER;VALUE=DATE-TIME:20261120T060000Z\r\n'
    'X-INFO:Keep me\r\nEND:VALARM\r\n';
const _other = '$_email$_audio$_unknown';

String _calendar(String alarms) =>
    'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Example//Tests//EN\r\n'
    'BEGIN:VTODO\r\nUID:example\r\nDTSTAMP:20261119T120000Z\r\n'
    'SUMMARY:Task\r\nDUE:20261120T100000Z\r\n'
    '${alarms}END:VTODO\r\nEND:VCALENDAR\r\n';

void main() {
  test('anchor checks see all direct triggers of any alarm action', () {
    const fields = [
      'ACTION:EMAIL',
      'trigger;RELATED=END:-PT1H',
      'BEGIN:X-CHILD',
      'TRIGGER;RELATED=START:-PT15M',
      'END:X-CHILD',
      'TRIGGER;RELATED=START:-PT15M',
    ];
    final triggers = directAlarmTriggers([
      'begin:valarm',
      ...fields,
      'END:VALARM',
    ]);
    expect(triggers.map((trigger) => trigger.line), [fields[1], fields.last]);
    expect(
      directAlarmTriggers(['BEGIN:X-OTHER', ...fields, 'END:X-OTHER']),
      isEmpty,
    );
  });

  test('a matching nested trigger cannot make a DISPLAY ambiguous', () {
    const trigger = 'TRIGGER;RELATED=END:-PT5M';
    const alarm =
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Reminder\r\n'
        '$trigger\r\nBEGIN:X-CHILD\r\nACTION:EMAIL\r\n$trigger\r\n'
        'END:X-CHILD\r\nEND:VALARM\r\n';
    final parts = SourceCalendarParts.parse(_calendar(alarm));
    expect(parts.reminderChildIndex, 0);
    expect(parts.reminderTriggerLine, trigger);
    expect(directAlarmTriggers(parts.children.single).single.line, trigger);
    expect(parts.children.single.join('\r\n'), alarm.trimRight());
  });

  test('a stray trigger on the VTODO cannot schedule an alarm', () {
    final data = _calendar('TRIGGER;RELATED=END:-PT5M\r\n');
    expect(hasResolvableCalDavRelativeReminder(data), isFalse);
  });

  test('only the last unambiguous direct DISPLAY can be edited', () {
    const first =
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nTRIGGER;RELATED=END:-PT1H\r\n'
        'DESCRIPTION:First\r\nEND:VALARM\r\n';
    for (final fields in [
      'TRIGGER;RELATED=END:-PT5M',
      'ACTION:DISPLAY',
      'ACTION:DISPLAY\r\nTRIGGER:',
      'ACTION:DISPLAY\r\nACTION:EMAIL\r\nTRIGGER;RELATED=END:-PT5M',
      'ACTION:DISPLAY\r\nTRIGGER;RELATED=END:-PT5M\r\nTRIGGER;RELATED=END:-PT6M',
      'TRIGGER;RELATED=END:-PT5M\r\nBEGIN:X-CHILD\r\nACTION:DISPLAY\r\nEND:X-CHILD',
      'ACTION:DISPLAY\r\nBEGIN:X-CHILD\r\nTRIGGER;RELATED=END:-PT5M\r\nEND:X-CHILD',
    ]) {
      final ignored = 'BEGIN:VALARM\r\n$fields\r\nEND:VALARM\r\n';
      final parts = SourceCalendarParts.parse(
        _calendar('$first$_display$_other$ignored'),
      );
      expect(parts.reminderChildIndex, 1, reason: fields);
      expect(parts.reminderTriggerLine, 'TRIGGER;RELATED=END:-PT15M');
      expect(parts.children.last.join('\r\n'), ignored.trimRight());
    }
  });

  late FakeCalDavServer server;
  late FakeCalDavTaskCollection remote;
  late HttpCalDavDiscoveryService service;
  late TaskCollection list;

  setUp(() async {
    server = await FakeCalDavServer.start();
    addTearDown(server.close);
    final client = server.createClient();
    addTearDown(client.close);
    service = HttpCalDavDiscoveryService(client: client);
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

  Future<Task> save(Task task) async {
    final result = await service.updateTask(
      serverUrl: server.accountUrl('demo'),
      task: task.copyWith(syncStatus: TaskSyncStatus.pendingUpdate),
      username: 'demo',
      password: 'secret',
    );
    expect(result, isA<Success<Task>>());
    final put = server.requests.lastWhere((r) => r.method == 'PUT');
    expect(put.headers['if-match'], task.etag);
    return (result as Success<Task>).value;
  }

  test('GET, edit, refresh and clear preserve all other actions', () async {
    remote.addTask(
      objectName: 'example.ics',
      calendarData: _calendar('$_display$_other'),
    );
    final task = await load();
    expect(task.reminderAt, DateTime.utc(2026, 11, 20, 9, 45));
    expect(
      hasResolvableCalDavRelativeReminder(task.sourceCalendarData!),
      isTrue,
    );

    // Recover a missing source before a conditional rename.
    final renamed = await save(
      task.copyWith(title: 'Renamed', clearSourceCalendarData: true),
    );
    expect(server.requests.map((r) => r.method), ['REPORT', 'GET', 'PUT']);
    expect(renamed.sourceCalendarData, contains('$_display$_other'));

    // A server without a strong PUT tag also requires a fresh GET.
    server.normalizeUpload = (body) => body.replaceFirst(
      'VERSION:2.0\r\n',
      'VERSION:2.0\r\nX-WR-CALNAME:Tasks\r\n',
    );
    final reminder = DateTime.utc(2026, 11, 20, 9, 50);
    final edited = await save(renamed.copyWith(reminderAt: reminder));
    expect(server.requests.last.method, 'GET');
    expect(edited.reminderAt, reminder);
    expect(edited.sourceCalendarData, contains(_other));
    expect(edited.sourceCalendarData, contains('TRIGGER;RELATED=END:-PT10M'));
    expect((await load()).reminderAt, reminder);

    server.normalizeUpload = null;
    final cleared = await save(edited.copyWith(clearReminderAt: true));
    expect(cleared.reminderAt, isNull);
    expect(cleared.sourceCalendarData, contains(_other));
    expect(
      'BEGIN:VALARM'.allMatches(cleared.sourceCalendarData!),
      hasLength(3),
    );
    expect((await load()).reminderAt, isNull);
  });

  test('an unsupported or missing action never becomes a reminder', () async {
    const missing =
        'BEGIN:VALARM\r\nTRIGGER;RELATED=END:-PT10M\r\nEND:VALARM\r\n';
    const alarms = '$_other$missing';
    remote.addTask(objectName: 'example.ics', calendarData: _calendar(alarms));
    final task = await load();
    expect(task.reminderAt, isNull);
    expect(
      hasResolvableCalDavRelativeReminder(task.sourceCalendarData!),
      isFalse,
    );
    final renamed = await save(task.copyWith(title: 'Renamed'));
    expect(renamed.sourceCalendarData, contains(alarms));
    final reminder = DateTime.utc(2026, 11, 20, 9, 40);
    final added = await save(renamed.copyWith(reminderAt: reminder));
    expect(added.sourceCalendarData, contains(alarms));
    expect(added.sourceCalendarData, contains('ACTION:DISPLAY'));
    expect((await load()).reminderAt, reminder);
  });
}
