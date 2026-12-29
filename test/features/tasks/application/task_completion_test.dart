import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/task_completion.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/completed_occurrence_uid.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_advance.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_schedule.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

void main() {
  final now = DateTime.utc(2026, 12, 17, 10);
  final day = DateTime.utc(2026, 12, 17);
  final original = Task(
    localId: 'series',
    accountId: 'account',
    collectionId: 'list',
    uid: 'series@example.com',
    title: 'Read a chapter',
    description: 'Notes',
    priority: 3,
    dueAt: day,
    dueIsDateOnly: true,
    status: TaskStatus.needsAction,
    recurrenceRule: 'FREQ=DAILY;COUNT=3',
    createdAt: now,
    updatedAt: now,
    syncStatus: TaskSyncStatus.pendingCreate,
  );

  group('recurring task transaction', () {
    late AppDatabase db;
    late String path;
    late SqliteTaskRepository repo;

    setUp(() async {
      final dir = Directory.systemTemp.createTempSync('orlin-repeat-');
      addTearDown(() => dir.deleteSync(recursive: true));
      path = '${dir.path}/test.sqlite';
      db = AppDatabase.open(path);
      addTearDown(() => db.close());
      repo = SqliteTaskRepository(database: db);
      await SqliteAccountRepository(database: db).saveAccount(
        CalDavAccount(
          accountId: 'account',
          displayName: 'Test',
          serverUrl: Uri.parse('https://example.com/'),
          createdAt: now,
          updatedAt: now,
        ),
      );
      await repo.saveRemoteSnapshot(
        collections: [
          TaskCollection(
            accountId: 'account',
            collectionId: 'list',
            displayName: 'Books',
            collectionUrl: Uri.parse('https://example.com/list/'),
          ),
        ],
        tasks: [],
      );
    });

    Future<List<Task>> rows() async =>
        (await repo.loadTasks() as Success<List<Task>>).value;
    Future<Result<Task>> tick(Task task) =>
        setTaskCompletion(repo, task, completed: true, now: now);

    for (final completed in [false, true]) {
      test('Batch 6AX cannot reopen an excluded sole start '
          '(master completed = $completed)', () async {
        const rule = 'FREQ=DAILY;COUNT=1';
        final task = original.copyWith(
          recurrenceRule: rule,
          syncStatus: TaskSyncStatus.synced,
          status: completed ? TaskStatus.completed : TaskStatus.needsAction,
          completedAt: completed ? now : null,
          sourceCalendarData: [
            'BEGIN:VCALENDAR',
            'BEGIN:VTODO',
            'UID:${original.uid}',
            'DTSTART;VALUE=DATE:20261216',
            'DUE;VALUE=DATE:20261217',
            'RRULE:$rule',
            'EXDATE;VALUE=DATE:20261216',
            if (completed) ...[
              'STATUS:COMPLETED',
              'COMPLETED:20261217T100000Z',
            ],
            'END:VTODO',
            'END:VCALENDAR',
          ].join('\r\n'),
        );
        await repo.createTask(task);
        final displayed = (await rows()).single;
        expect(displayed.isCompleted, isTrue);
        final result = await setTaskCompletion(
          repo,
          displayed,
          completed: false,
          now: now,
        );
        expect(result, isA<Failure<Task>>());
        expect(
          (result as Failure<Task>).error.code,
          AppErrorCode.validationFailed,
        );
        final saved = (await rows()).single;
        expect(saved.isCompleted, isTrue);
        expect(saved.syncStatus, TaskSyncStatus.synced);
        expect(saved.sourceCalendarData, task.sourceCalendarData);
      });
    }

    test(
      'offline restart, stale event and reopening history do not advance twice',
      () async {
        await repo.createTask(original);
        expect(await tick(original), isA<Success<Task>>());
        db.close();
        db = AppDatabase.open(path);
        repo = SqliteTaskRepository(database: db);
        expect(await tick(original), isA<Failure<Task>>());
        final tasks = await rows();
        expect(tasks, hasLength(2));
        final series = tasks.singleWhere((t) => !t.isCompleted);
        final history = tasks.singleWhere((t) => t.isCompleted);
        expect(series.uid, original.uid);
        expect(series.pendingRepeatStart, day);
        expect(series.dueAt, DateTime.utc(2026, 12, 18));
        expect(series.recurrenceRule, 'FREQ=DAILY;COUNT=2');
        expect(series.syncStatus, TaskSyncStatus.pendingCreate);
        expect(history.dueAt, day);
        expect(history.uid, isNot(series.uid));
        expect(history.createdAt, now);
        expect(history.description, original.description);
        expect(history.priority, original.priority);
        expect(history.recurrenceRule, isNull);
        expect(history.reminderAt, isNull);
        expect(history.remoteUri, isNull);
        expect(history.etag, isNull);
        expect(history.sourceCalendarData, isNull);
        await setTaskCompletion(repo, history, completed: false, now: now);
        expect((await rows()).every((t) => !t.isCompleted), isTrue);
        final active = (await rows()).singleWhere((t) => t.uid == series.uid);
        expect(active.dueAt, series.dueAt);
        expect(active.recurrenceRule, series.recurrenceRule);
      },
    );

    test(
      'a partial completion from an older client reuses its history',
      () async {
        final uid = legacyCompletedOccurrenceUid(original.uid, day)!;
        final previous = original.copyWith(
          uid: uid,
          localId: 'previous',
          remoteUri: Uri.parse(
            'https://example.com/list/${Uri.encodeComponent(uid)}.ics',
          ),
          syncStatus: TaskSyncStatus.synced,
          clearRecurrenceRule: true,
          status: TaskStatus.completed,
          completedAt: now,
        );
        await repo.createTask(original);
        await repo.createTask(previous);
        expect(await tick(original), isA<Success<Task>>());
        final saved = await rows();
        expect(saved.singleWhere((t) => t.isCompleted).uid, uid);
        expect(
          saved.singleWhere((t) => !t.isCompleted).dueAt,
          DateTime.utc(2026, 12, 18),
        );
      },
    );

    test('a failed series update rolls back the history insert', () async {
      await repo.createTask(original);
      db.raw.execute("""
CREATE TRIGGER interrupt BEFORE UPDATE ON tasks WHEN NEW.local_id = 'series'
BEGIN SELECT RAISE(ABORT, 'interrupted'); END
""");
      expect(await tick(original), isA<Failure<Task>>());
      expect((await rows()).single.dueAt, day);
      db.raw.execute('DROP TRIGGER interrupt');
      expect(await tick(original), isA<Success<Task>>());
      expect((await rows()).length, 2);
    });

    for (final completed in [false, true]) {
      test(
        'RDATE without RRULE blocks setting completed to $completed',
        () async {
          final task = original.copyWith(
            clearRecurrenceRule: true,
            sourceCalendarData:
                'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:series@example.com\r\n'
                'DTSTART;VALUE=DATE:20261216\r\nDUE;VALUE=DATE:20261217\r\n'
                'rd\r\n ate;VALUE=DATE:20261219\r\n'
                'END:VTODO\r\nEND:VCALENDAR\r\n',
            status: completed ? TaskStatus.needsAction : TaskStatus.completed,
            completedAt: completed ? null : now,
            syncStatus: TaskSyncStatus.synced,
          );
          await repo.createTask(task);
          expect(
            await setTaskCompletion(repo, task, completed: completed, now: now),
            isA<Failure<Task>>(),
          );
          final saved = (await rows()).single;
          expect(saved.status, task.status);
          expect(saved.completedAt, task.completedAt);
          expect(saved.syncStatus, TaskSyncStatus.synced);
          expect(saved.sourceCalendarData, task.sourceCalendarData);
        },
      );
    }

    test('only RDATE on the selected VTODO prevents completion', () async {
      final task = original.copyWith(
        clearRecurrenceRule: true,
        sourceTodoIndex: 1,
        sourceCalendarData:
            'BEGIN:VCALENDAR\r\nBEGIN:VTIMEZONE\r\nTZID:Test\r\n'
            'BEGIN:STANDARD\r\nRDATE:20261025T020000\r\n'
            'END:STANDARD\r\nEND:VTIMEZONE\r\n'
            'BEGIN:VTODO\r\nUID:other\r\nRDATE;VALUE=DATE:20261219\r\n'
            'END:VTODO\r\nBEGIN:VTODO\r\nUID:series@example.com\r\n'
            'BEGIN:VALARM\r\nRDATE:20261216T090000Z\r\nEND:VALARM\r\n'
            'END:VTODO\r\nEND:VCALENDAR\r\n',
      );
      await repo.createTask(task);
      expect(await tick(task), isA<Success<Task>>());
      expect((await rows()).single.isCompleted, isTrue);
    });

    for (final hasDates in [false, true]) {
      test(
        'completion after removing RRULE, RDATE present = $hasDates',
        () async {
          final dates = hasDates ? 'RDATE;VALUE=DATE:20261219\r\n' : '';
          final task = original.copyWith(
            clearRecurrenceRule: true,
            sourceCalendarData:
                'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:series@example.com\r\n'
                'DTSTART;VALUE=DATE:20261216\r\nDUE;VALUE=DATE:20261217\r\n'
                'RRULE:FREQ=DAILY;COUNT=3\r\n'
                '$dates'
                'END:VTODO\r\nEND:VCALENDAR\r\n',
          );
          await repo.createTask(task);
          expect(
            await tick(task),
            hasDates ? isA<Failure<Task>>() : isA<Success<Task>>(),
          );
          expect((await rows()).single.isCompleted, !hasDates);
        },
      );
    }

    test(
      'an unsupported selector leaves the task and queue unchanged',
      () async {
        final complex = original.copyWith(
          recurrenceRule: 'FREQ=MONTHLY;BYDAY=-1MO',
        );
        await repo.createTask(complex);
        expect(await tick(complex), isA<Failure<Task>>());
        final saved = (await rows()).single;
        expect(saved.isCompleted, isFalse);
        expect(saved.recurrenceRule, complex.recurrenceRule);
        expect(saved.dueAt, day);
      },
    );

    test(
      'two queued completions advance one day each even when overdue',
      () async {
        final overdue = original.copyWith(
          dueAt: DateTime.utc(2026, 12, 1),
          dueIsDateOnly: true,
        );
        await repo.createTask(overdue);
        final next = (await tick(overdue) as Success<Task>).value;
        final last = (await tick(next) as Success<Task>).value;
        expect(last.dueAt, DateTime.utc(2026, 12, 3));
        expect(last.pendingRepeatStart, DateTime.utc(2026, 12, 2));
        expect(last.recurrenceRule, 'FREQ=DAILY;COUNT=1');
        expect((await tick(last) as Success<Task>).value.isCompleted, isTrue);
        final saved = await rows();
        expect(saved, hasLength(3));
        expect(saved.every((t) => t.isCompleted), isTrue);
      },
    );
  });

  for (final (basis, device) in const [
    (';TZID=Australia/Sydney', 'Australia/Perth'),
    ('', 'Australia/Sydney'),
  ]) {
    group('Batch 6AE Sydney repeated hour for DTSTART$basis', () {
      Task daily(String due) => original.copyWith(
        dueAt: DateTime.parse('$due+1100'),
        sourceCalendarData:
            'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:series@example.com\r\n'
            'DTSTART$basis:20270403T013000\r\nDUE$basis:$due\r\n'
            'RRULE:FREQ=DAILY;COUNT=3\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
      );

      test('a two-hour duration would end at the second 02:30', () {
        expect(
          () => advanceCalendarTask(
            daily('20270403T033000'),
            localTimeZoneId: device,
          ),
          throwsFormatException,
        );
      });

      test('a one-hour duration keeps the first 02:30 on write', () {
        final next = advanceCalendarTask(
          daily('20270403T023000'),
          localTimeZoneId: device,
        )!;
        expect(next.pendingRepeatStart, DateTime.utc(2027, 4, 3, 14, 30));
        expect(next.dueAt, DateTime.utc(2027, 4, 3, 15, 30));
        expect(next.recurrenceRule, 'FREQ=DAILY;COUNT=2');
        final schedule = CalendarSchedule.forTask(
          next,
          SourceCalendarParts.parse(next.sourceCalendarData),
          deviceZone: resolveCalendarZone(device),
        );
        expect(schedule.start, 'DTSTART$basis:20270404T013000');
        expect(schedule.due, 'DUE$basis:20270404T023000');
      });
    });
  }

  test('named timezone keeps 09:00 across DST and carries the reminder', () {
    const data =
        'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:series@example.com\r\n'
        'DTSTART;TZID=America/New_York:20260307T085959\r\n'
        'DUE;TZID=America/New_York:20260307T090000\r\n'
        'RRULE:FREQ=DAILY\r\nEND:VTODO\r\nEND:VCALENDAR\r\n';
    final task = original.copyWith(
      dueAt: DateTime.utc(2026, 3, 7, 14),
      reminderAt: DateTime.utc(2026, 3, 7, 13, 45),
      sourceCalendarData: data,
      recurrenceRule: 'FREQ=DAILY',
    );
    final next = advanceCalendarTask(task)!;
    expect(next.dueAt, DateTime.utc(2026, 3, 8, 13));
    expect(next.reminderAt, DateTime.utc(2026, 3, 8, 12, 45));
    final schedule = CalendarSchedule.forTask(
      next,
      SourceCalendarParts.parse(data),
      deviceZone: null,
    );
    expect(schedule.start, 'DTSTART;TZID=America/New_York:20260308T085959');
    expect(schedule.due, 'DUE;TZID=America/New_York:20260308T090000');
  });

  test('changing the weekdays before sync realigns the pending start', () {
    final next = advanceCalendarTask(original)!;
    final edited = next.copyWith(recurrenceRule: 'FREQ=WEEKLY;BYDAY=FR');
    final schedule = CalendarSchedule.forTask(
      edited,
      SourceCalendarParts.parse(null),
      deviceZone: null,
    );
    expect(schedule.start, 'DTSTART;VALUE=DATE:20261211');
    expect(schedule.due, 'DUE;VALUE=DATE:20261218');
    expect(advanceCalendarTask(edited)!.dueAt, DateTime.utc(2026, 12, 25));
  });

  test('monthly deadlines on the first include March after February', () {
    final task = original.copyWith(
      dueAt: DateTime.utc(2027, 1, 1),
      dueIsDateOnly: true,
      recurrenceRule: 'FREQ=MONTHLY',
    );
    final february = advanceCalendarTask(task)!;
    expect(february.dueAt, DateTime.utc(2027, 2, 1));
    expect(february.recurrenceRule, 'FREQ=MONTHLY;BYMONTHDAY=-1');
    final march = advanceCalendarTask(february)!;
    expect(march.pendingRepeatStart, DateTime.utc(2027, 2, 28));
    expect(march.dueAt, DateTime.utc(2027, 3, 1));
  });

  test(
    'an imported start-only series advances without inventing a deadline',
    () {
      final task = original.copyWith(clearDueAt: true, repeatStartDate: day);
      final next = advanceCalendarTask(task)!;
      expect(next.repeatStartDate, DateTime.utc(2026, 12, 18));
      expect(next.dueAt, isNull);
    },
  );
}
