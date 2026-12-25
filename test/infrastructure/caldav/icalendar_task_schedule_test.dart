import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_advance.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_attachments.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_task_schedule.dart';

void main() {
  final today = DateTime.utc(2026, 12, 24);
  final server = Uri.parse('https://example.test/');
  Task task(String fields, {String before = '', int? index}) => Task(
    localId: 'one',
    accountId: 'demo',
    collectionId: 'list',
    remoteUri: server.resolve('tasks/one.ics'),
    etag: '"one"',
    uid: 'one',
    title: 'Example',
    status: TaskStatus.needsAction,
    createdAt: today,
    updatedAt: today,
    syncStatus: TaskSyncStatus.synced,
    sourceTodoIndex: index,
    sourceCalendarData: [
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      if (before.isNotEmpty) before,
      'BEGIN:VTODO',
      'UID:one',
      'DTSTAMP:20261224T000000Z',
      'SUMMARY:Example',
      fields,
      'END:VTODO',
      'END:VCALENDAR',
    ].join('\r\n'),
  );

  test(
    'G02–G05 import fixture selects only the reference or dates for each UID',
    () {
      final data = File('test/fixtures/phase5-followup.ics').readAsStringSync();
      Task example(int number) => task('').copyWith(
        uid: 'phase5-g0$number@orlin.invalid',
        sourceCalendarData: data,
        sourceTodoIndex: number - 2,
      );
      final file =
          readTaskAttachments(example(2)).single as LinkedTaskAttachment;
      expect(file.name, 'CalDAV.txt');
      expect(
        file.downloadUri,
        Uri.parse('https://www.rfc-editor.org/rfc/rfc4791.txt'),
      );
      expect(readTaskAttachments(example(3)), isEmpty);
      expect(readImportedTaskSchedule(example(3)), (
        start: DateTime.utc(2040, 1, 20),
        dateOnly: true,
        derivedDue: null,
      ));
      expect(readImportedTaskSchedule(example(4)), (
        start: DateTime.utc(2040, 1, 20, 1),
        dateOnly: false,
        derivedDue: DateTime.utc(2040, 1, 20, 2, 30),
      ));
      expect(readImportedTaskSchedule(example(5)), (
        start: DateTime.utc(2040, 1, 20),
        dateOnly: true,
        derivedDue: DateTime.utc(2040, 1, 22),
      ));
    },
  );

  const day = 'DTSTART;VALUE=DATE:20261224';
  const utc = 'DTSTART:20261224T230000Z';
  for (final (fields, start, dateOnly, end) in [
    (day, today, true, null),
    ('$day\r\nDURATION:P1W', today, true, DateTime.utc(2026, 12, 31)),
    (utc, DateTime.utc(2026, 12, 24, 23), false, null),
    (
      '$utc\r\nDURATION:PT1H15M',
      DateTime.utc(2026, 12, 24, 23),
      false,
      DateTime.utc(2026, 12, 25, 0, 15),
    ),
  ]) {
    test(
      'rename and verification GET preserve ${fields.replaceAll('\r\n', ' ')}',
      () async {
        final original = task(fields);
        final expected = (start: start, dateOnly: dateOnly, derivedDue: end);
        expect(readImportedTaskSchedule(original), expected);
        late String uploaded;
        final service = HttpCalDavDiscoveryService(
          localTimeZoneId: 'Australia/Perth',
          client: MockClient((request) async {
            if (request.method == 'PUT') {
              uploaded = request.body;
              return http.Response('', 204);
            }
            expect(request.method, 'GET');
            return http.Response(uploaded, 200, headers: {'etag': '"two"'});
          }),
        );
        final result = await service.updateTask(
          serverUrl: server,
          task: original.copyWith(
            title: 'Renamed',
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
          username: 'demo',
          password: 'test',
        );
        final saved = (result as Success<Task>).value;
        expect(uploaded, contains('SUMMARY:Renamed'));
        expect(uploaded, contains(fields));
        expect(uploaded, isNot(contains('\r\nDUE')));
        expect(saved.dueAt, isNull);
        expect(readImportedTaskSchedule(saved), expected);
      },
    );
  }

  test('a pending all-day advance supersedes the saved series start', () {
    final series = task('$day\r\nDURATION:P2D\r\nRRULE:FREQ=DAILY').copyWith(
      recurrenceRule: 'FREQ=DAILY',
      repeatStartDate: today,
      syncStatus: TaskSyncStatus.pendingUpdate,
    );
    final next = advanceCalendarTask(series, localTimeZoneId: 'UTC')!;
    expect(next.dueAt, isNull);
    expect(readImportedTaskSchedule(next), (
      start: DateTime.utc(2026, 12, 25),
      dateOnly: true,
      derivedDue: DateTime.utc(2026, 12, 27),
    ));
  });

  test(
    'nominal days and elapsed hours differ across Sydney daylight saving',
    () {
      const start = 'DTSTART;TZID="Australia/Sydney":20261003T090000';
      final nominal = readImportedTaskSchedule(task('$start\r\nDURATION:P1D'))!;
      final elapsed = readImportedTaskSchedule(
        task('$start\r\nDURATION:PT24H'),
      )!;
      expect(nominal.start, DateTime.utc(2026, 10, 2, 23));
      expect(nominal.derivedDue, DateTime.utc(2026, 10, 3, 22));
      expect(elapsed.derivedDue, DateTime.utc(2026, 10, 3, 23));
    },
  );

  test('floating times use the device clock and embedded zones stay local to their resource', () {
    expect(
      readImportedTaskSchedule(task('DTSTART:20261224T090000'))!.start,
      DateTime(2026, 12, 24, 9).toUtc(),
    );
    final embedded = task(
      'DTSTART;TZID=Custom:20261224T090000\r\nDURATION:PT15M',
      before:
          'BEGIN:VTIMEZONE\r\nTZID:Custom\r\nBEGIN:STANDARD\r\n'
          'DTSTART:19700101T000000\r\nTZOFFSETFROM:+0545\r\n'
          'TZOFFSETTO:+0545\r\nEND:STANDARD\r\nEND:VTIMEZONE',
    );
    expect(readImportedTaskSchedule(embedded), (
      start: DateTime.utc(2026, 12, 24, 3, 15),
      dateOnly: false,
      derivedDue: DateTime.utc(2026, 12, 24, 3, 30),
    ));
    expect(
      readImportedTaskSchedule(task('DTSTART;TZID=Custom:20261224T090000')),
      isNull,
    );
  });

  test('only direct properties of the identified VTODO count', () {
    const other =
        'BEGIN:VTODO\r\nUID:one\r\nRECURRENCE-ID:20261224T230000Z\r\n'
        '$utc\r\nDURATION:PT1H\r\nEND:VTODO';
    final fields =
        '$day\r\nBEGIN:VALARM\r\nREPEAT:3\r\nDURATION:PT5M\r\nEND:VALARM';
    final selected = task(fields, before: other, index: 1);
    expect(readImportedTaskSchedule(selected), (
      start: today,
      dateOnly: true,
      derivedDue: null,
    ));
    expect(readImportedTaskSchedule(task(fields, before: other)), isNull);
    expect(readImportedTaskSchedule(selected.copyWith(uid: 'wrong')), isNull);
    expect(
      readImportedTaskSchedule(selected.copyWith(sourceTodoIndex: 3)),
      isNull,
    );
  });

  test('explicit and pending deadlines suppress imported start details', () {
    final explicit = task('$day\r\nDUE;VALUE=DATE:20261225');
    expect(readImportedTaskSchedule(explicit), isNull);
    expect(readImportedTaskSchedule(task(day).copyWith(dueAt: today)), isNull);
    expect(
      readImportedTaskSchedule(task(day).copyWith(pendingRepeatStart: today)),
      isNull,
    );
  });

  test('malformed and ambiguous schedules have no projection', () {
    for (final fields in [
      'DURATION:P1D',
      'DTSTART;VALUE=DATE:20260229',
      'DTSTART;VALUE=DATE:20261224T000000Z',
      'DTSTART;VALUE=DATE-TIME:20261224',
      'DTSTART;TZID=Australia/Perth:20261224T090000Z',
      'DTSTART;VALUE=DATE;VALUE=DATE:20261224',
      '$day\r\n$utc',
      '$day\r\nDURATION:P1D\r\nDURATION:P2D',
      '$day\r\nDURATION:PT24H',
      '$day\r\nDURATION:P1DT',
      '$utc\r\nDURATION:PT0S',
      '$utc\r\nDURATION:-PT1H',
      '$utc\r\nDURATION:P999999999999999999W',
      '$utc\r\nDURATION:P9999999D',
    ]) {
      expect(readImportedTaskSchedule(task(fields)), isNull, reason: fields);
    }
  });
}
