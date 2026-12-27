import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_advance.dart';

import '../../support/fake_caldav_server.dart';

void main() {
  const sydney = 'Australia/Sydney';
  for (final (label, basis, device, until, before) in const [
    ('floating', '', sydney, '20261005T023000', '20261005T022959'),
    (
      'named zone',
      ';TZID=$sydney',
      'Australia/Perth',
      '20261004T153000Z',
      '20261004T152959Z',
    ),
  ]) {
    group('Batch 6V $label', () {
      late FakeCalDavServer server;
      late HttpCalDavDiscoveryService service;

      Future<Task> series(
        String rule, {
        String trigger = 'TRIGGER;RELATED=END:-PT15M',
        String? deviceOverride,
      }) async {
        server = await FakeCalDavServer.start();
        addTearDown(server.close);
        final client = server.createClient();
        addTearDown(client.close);
        service = HttpCalDavDiscoveryService(
          client: client,
          localTimeZoneId: deviceOverride ?? device,
        );
        final list = server
            .addAccount(username: 'demo', password: 'secret')
            .addTaskCollection(id: 'tasks', displayName: 'Tasks');
        list.addTask(
          objectName: 'daily.ics',
          calendarData: [
            'BEGIN:VCALENDAR',
            'VERSION:2.0',
            'BEGIN:VTODO',
            'UID:daily',
            'SUMMARY:Daily',
            'DTSTAMP:20261001T010000Z',
            'DTSTART$basis:20261003T023000',
            'DUE$basis:20261003T030000',
            'RRULE:$rule',
            'BEGIN:VALARM',
            'ACTION:DISPLAY',
            'DESCRIPTION:Reminder',
            trigger,
            'END:VALARM',
            'END:VTODO',
            'END:VCALENDAR',
          ].join('\r\n'),
        );
        final result = await service.loadTasks(
          accountId: 'demo',
          serverUrl: server.accountUrl('demo'),
          collections: [
            TaskCollection(
              accountId: 'demo',
              collectionId: 'tasks',
              collectionUrl: list.collectionUrl(server.origin),
              displayName: 'Tasks',
            ),
          ],
          username: 'demo',
          password: 'secret',
        );
        return (result as Success<List<Task>>).value.single;
      }

      Task? advance(Task task) =>
          advanceCalendarTask(task, localTimeZoneId: device);

      test(
        'a missing start preserves COUNT and the calendar-day alarm',
        () async {
          const trigger = 'TRIGGER;RELATED=END:-P2D';
          final task = await series('FREQ=DAILY;COUNT=3', trigger: trigger);
          expect(task.dueAt, DateTime.utc(2026, 10, 2, 17));
          expect(task.reminderAt, DateTime.utc(2026, 9, 30, 17));
          // Sydney skips 02:30 on 4 October. Keep the 30-minute task on
          // 5 October, with its alarm two local days (47 hours) earlier.
          final pending = advance(task)!
              .copyWith(syncStatus: TaskSyncStatus.pendingUpdate);
          expect(pending.pendingRepeatStart, DateTime.utc(2026, 10, 4, 15, 30));
          expect(pending.dueAt, DateTime.utc(2026, 10, 4, 16));
          expect(pending.reminderAt, DateTime.utc(2026, 10, 2, 17));
          expect(pending.recurrenceRule, 'FREQ=DAILY;COUNT=2');
          final last = advance(pending)!;
          expect(last.pendingRepeatStart, DateTime.utc(2026, 10, 5, 15, 30));
          expect(last.recurrenceRule, 'FREQ=DAILY;COUNT=1');
          expect(advance(last), isNull);

          // Force a GET and compare the returned schedule in the same zone.
          server.normalizeUpload = (body) => body.replaceFirst(
            'VERSION:2.0\r\n',
            'VERSION:2.0\r\nX-WR-CALNAME:Tasks\r\n',
          );
          final result = await service.updateTask(
            serverUrl: server.accountUrl('demo'),
            task: pending,
            username: 'demo',
            password: 'secret',
          );
          expect(result, isA<Success<Task>>());
          final saved = (result as Success<Task>).value;
          expect(
            saved.sourceCalendarData,
            contains('DTSTART$basis:20261005T023000'),
          );
          expect(
            saved.sourceCalendarData,
            contains('DUE$basis:20261005T030000'),
          );
          expect(saved.sourceCalendarData, contains(trigger));
          expect(saved.reminderAt, pending.reminderAt);
          expect(
            serverHasTaskUpdate(saved, pending, localTimeZoneId: device),
            isTrue,
          );
          final changed = saved.copyWith(
            sourceCalendarData: saved.sourceCalendarData!.replaceFirst(
              'DTSTART$basis:20261005T023000',
              'DTSTART$basis:20261005T024500',
            ),
            sourceTodoIndex: saved.sourceTodoIndex,
          );
          expect(
            serverHasTaskUpdate(changed, pending, localTimeZoneId: device),
            isFalse,
          );
        },
      );

      test('UNTIL includes the next valid start but never the gap', () async {
        final task = await series('FREQ=DAILY;UNTIL=$until');
        final last = advance(task)!;
        expect(last.pendingRepeatStart, DateTime.utc(2026, 10, 4, 15, 30));
        expect(last.reminderAt, DateTime.utc(2026, 10, 4, 15, 45));
        expect(advance(last), isNull);
        expect(
          advance(task.copyWith(recurrenceRule: 'FREQ=DAILY;UNTIL=$before')),
          isNull,
        );
      });

      if (basis.isNotEmpty) {
        test('UTC UNTIL includes 03:00 after two missing starts', () async {
          final task = await series(
            'FREQ=DAILY;BYHOUR=2,3;BYMINUTE=0,30;UNTIL=20261003T160000Z',
          );
          final atThree = advance(task)!;
          final atThreeThirty = advance(atThree)!;
          // The next day, neither 02:00 nor 02:30 exists. Interpreting
          // 02:30 with the old offset would put it past UNTIL.
          final last = advance(atThreeThirty)!;
          expect(last.pendingRepeatStart, DateTime.utc(2026, 10, 3, 16));
          expect(last.dueAt, DateTime.utc(2026, 10, 3, 16, 30));
          expect(advance(last), isNull);
        });
      } else {
        test('a UTC device has no floating gap on 4 October', () async {
          final task = await series(
            'FREQ=DAILY;COUNT=2',
            deviceOverride: 'UTC',
          );
          expect(task.dueAt, DateTime.utc(2026, 10, 3, 3));
          final next = advanceCalendarTask(task, localTimeZoneId: 'UTC')!;
          expect(next.pendingRepeatStart, DateTime.utc(2026, 10, 4, 2, 30));
          final result = await service.updateTask(
            serverUrl: server.accountUrl('demo'),
            task: next.copyWith(syncStatus: TaskSyncStatus.pendingUpdate),
            username: 'demo',
            password: 'secret',
          );
          final saved = (result as Success<Task>).value;
          expect(
            saved.sourceCalendarData,
            contains('DTSTART:20261004T023000\r\n'),
          );
          expect(saved.sourceCalendarData, contains('DUE:20261004T030000\r\n'));
        });
      }

      test('an absolute alarm does not follow the skipped day', () async {
        final task = await series(
          'FREQ=DAILY;COUNT=2',
          trigger: 'TRIGGER;VALUE=DATE-TIME:20261002T163000Z',
        );
        final next = advance(task)!;
        expect(next.reminderAt, DateTime.utc(2026, 10, 2, 16, 30));
        expect(advance(next), isNull);
      });
    });
  }
}
