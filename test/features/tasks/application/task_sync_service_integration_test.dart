import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/task_completion.dart';
import 'package:orlin_tasks/features/tasks/application/task_list_removal_service.dart';
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_identity.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_advance.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

import '../../../support/fake_caldav_server.dart';

void main() {
  late _SyncHarness harness;

  setUp(() async {
    harness = await _SyncHarness.start();
  });

  tearDown(() async {
    await harness.close();
  });

  Future<_AccountFixture> demoAccount() => harness.addAccount(
    accountId: 'account-1',
    username: 'demo',
    password: 'secret',
    collectionId: 'tasks',
    collectionName: 'Tasks',
  );

  for (final status in ['PENDING', 'FAILED']) {
    test('preserves $status and standalone DURATION through edits', () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      const duration = 'DURATION;X-CLIENT=keep:PT2H\r\n';
      final state = 'STATUS;X-CLIENT=keep:$status\r\n';
      remote.addTask(
        objectName: 'work.ics',
        calendarData:
            'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
            'UID:work\r\nSUMMARY:Work\r\n$state$duration'
            'END:VTODO\r\nEND:VCALENDAR\r\n',
      );
      await harness.syncService.syncAccount(fixture.account);
      final task = _singleTask(await harness.taskRepository.loadTasks());
      expect(task.status.name, status.toLowerCase());
      expect(task.isCompleted, isFalse);
      expect(task.syncStatus, TaskSyncStatus.synced);
      expect(task.dueAt, isNull);
      await harness.taskRepository.updateTask(
        task.copyWith(
          description: 'New notes',
          updatedAt: DateTime.utc(2026, 12, 23),
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      final (repo, sync) = harness.restartFromDisk();
      for (final pushes in [1, 0]) {
        final result = await sync.syncAccount(fixture.account);
        expect(
          (result as Success<TaskSyncSummary>).value.pushedChanges,
          pushes,
        );
        final saved = _singleTask(await repo.loadTasks());
        expect(saved.status, task.status);
        expect(saved.description, 'New notes');
        final body = remote.objects['work.ics']!.calendarData;
        expect(body, contains(state));
        expect(body, contains(duration));
        expect(body, isNot(contains('DTSTART')));
        expect(body, isNot(contains('DUE')));
      }
      final latest = _singleTask(await repo.loadTasks());
      await repo.updateTask(
        latest.copyWith(
          dueAt: DateTime.utc(2026, 12, 24),
          dueIsDateOnly: true,
          updatedAt: DateTime.utc(2026, 12, 23, 1),
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      await sync.syncAccount(fixture.account);
      final body = remote.objects['work.ics']!.calendarData;
      expect(body, contains(state));
      expect(body, contains('DUE;VALUE=DATE:20261224\r\n'));
      expect(body, isNot(contains('DURATION')));
    });
  }

  test(
    'removed list recovery retries the entire calendar after restart',
    () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      final old = fixture.remoteAccount.addTaskCollection(
        id: 'removed',
        displayName: 'Old',
      );
      const zone =
          'BEGIN:VTIMEZONE\r\nTZID:Custom\r\nBEGIN:STANDARD\r\n'
          'DTSTART:19700101T000000\r\nTZOFFSETFROM:+0800\r\n'
          'TZOFFSETTO:+0800\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n';
      const override =
          'BEGIN:VTODO\r\nUID:series\r\nSUMMARY:Previous\r\n'
          'RECURRENCE-ID;VALUE=DATE:20261216\r\n'
          'DTSTART;VALUE=DATE:20261216\r\nDUE;VALUE=DATE:20261217\r\n'
          'STATUS:COMPLETED\r\nCOMPLETED:20261217T110006Z\r\nEND:VTODO\r\n';
      const schedule =
          'DTSTART;VALUE=DATE:20261216\r\nDUE;VALUE=DATE:20261217\r\n'
          'RRULE:FREQ=DAILY;COUNT=3\r\nEXDATE;VALUE=DATE:20261216\r\n';
      const alarms =
          'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Early\r\n'
          'TRIGGER;RELATED=END:-PT1H\r\nX-ALARM:keep\r\nEND:VALARM\r\n'
          'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Later\r\n'
          'TRIGGER;RELATED=END:-PT15M\r\nEND:VALARM\r\n';
      old.addTask(
        objectName: 'old.ics',
        calendarData:
            'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nX-CALENDAR:keep\r\n'
            '$zone$override'
            'BEGIN:VTODO\r\nUID:series\r\nSUMMARY:Master\r\nX-TASK:keep\r\n'
            '$schedule$alarms'
            'END:VTODO\r\nEND:VCALENDAR\r\n',
      );
      final repository = harness.taskRepository;
      await harness.syncService.syncAccount(fixture.account);
      final task = _singleTask(await repository.loadTasks());
      expect(task.sourceTodoIndex, 1);
      expect(task.dueAt, DateTime.utc(2026, 12, 18));
      final collections = await repository.loadTaskCollections(
        fixture.account.accountId,
      );
      final removed = (collections as Success<List<TaskCollection>>).value
          .singleWhere((c) => c.collectionId == task.collectionId);
      fixture.remoteAccount.collections.remove('removed');
      await repository.updateTask(
        task.copyWith(
          title: 'Edited offline',
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      final recovery = await TaskListRemovalService(taskRepository: repository)
          .moveTasks(removed: removed, target: fixture.collection);
      expect((recovery as Success<int>).value, 1);
      final draft = _singleTask(await repository.loadPendingSyncTasks());
      final name = calDavCreateFileName(draft);
      final path = '${remote.path}$name';
      harness.server.fail(method: 'PUT', path: path, statusCode: 503);
      final failed = await harness.syncService.syncAccount(fixture.account);
      expect(
        (failed as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.serverUnavailable,
      );
      expect(remote.objects, isEmpty);
      harness.server.clearFailures();

      final (repo, sync) = harness.restartFromDisk();
      final retry = _singleTask(await repo.loadPendingSyncTasks());
      expect(retry.sourceCalendarData, task.sourceCalendarData);
      expect(retry.sourceTodoIndex, 1);
      expect(retry.remoteUri, isNull);
      expect(retry.etag, isNull);
      expect(retry.syncStatus, TaskSyncStatus.pendingCreate);
      for (final pushes in [1, 0]) {
        final result = await sync.syncAccount(fixture.account);
        final summary = (result as Success<TaskSyncSummary>).value;
        expect(summary.hasWarnings, isFalse);
        expect(summary.pushedChanges, pushes);
        final saved = _singleTask(await repo.loadTasks());
        expect(saved.uid, task.uid);
        expect(saved.title, 'Edited offline');
        expect(saved.sourceTodoIndex, 1);
        expect(saved.dueAt, task.dueAt);
        expect(saved.reminderAt, task.reminderAt);
        expect(saved.remoteUri?.path, path);
        expect(saved.syncStatus, TaskSyncStatus.synced);
      }
      final writes = harness.server.requests.where(
        (r) => ['PUT', 'MOVE', 'DELETE'].contains(r.method),
      );
      expect(writes.map((r) => r.path), [path, path]);
      for (final write in writes) {
        expect(write.method, 'PUT');
        expect(write.headers['if-none-match'], '*');
        expect(write.headers, isNot(contains('if-match')));
      }
      expect(remote.objects.keys, [name]);
      final body = remote.objects[name]!.calendarData;
      for (final part in [
        zone,
        override,
        schedule,
        alarms,
        'X-CALENDAR:keep',
        'X-TASK:keep',
      ]) {
        expect(body, contains(part));
      }
      expect(body, contains('SUMMARY:Edited offline\r\n'));
      expect('BEGIN:VTODO'.allMatches(body), hasLength(2));
      expect('BEGIN:VALARM'.allMatches(body), hasLength(2));
    },
  );

  test(
    'interrupted verification of a normalised PUT preserves a concurrent edit across restart',
    () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      const file = 'ATTACH;ENCODING=BASE64;VALUE=BINARY:AAEC';
      const stamp = 'X-SERVER:accepted';
      remote.addTask(
        objectName: 'item.ics',
        calendarData: _vtodo(
          uid: 'item',
          summary: 'Initial',
          customProperties: [file],
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      final repo = harness.taskRepository;
      final initial = _singleTask(await repo.loadTasks());
      final submitted = initial.copyWith(
        title: 'Submitted',
        syncStatus: TaskSyncStatus.pendingUpdate,
      );
      await repo.updateTask(submitted);

      // The server stores the upload with extra metadata and no PUT ETag.
      // A second local edit lands before the verification GET times out.
      final path = initial.remoteUri!.path;
      harness.server.normalizeUpload = (body) =>
          body.replaceFirst('END:VTODO', '$stamp\r\nEND:VTODO');
      harness.server.fail(method: 'GET', path: path, statusCode: 504);
      final interrupted = TaskSyncService(
        taskRepository: repo,
        credentialStore: harness.credentialStore,
        calDavService: HttpCalDavDiscoveryService(
          client: _BeforePutResponse(harness.client, () async {
            await repo.updateTask(submitted.copyWith(description: 'Later'));
          }),
        ),
      );
      final failed = await interrupted.syncAccount(fixture.account);
      expect(
        (failed as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.serverUnavailable,
      );
      final accepted = remote.objects.values.single;
      expect(accepted.etag, isNot(initial.etag));
      expect(accepted.calendarData, contains(stamp));
      expect(accepted.calendarData, isNot(contains('DESCRIPTION:Later')));

      final (reopened, sync) = harness.restartFromDisk();
      final queued = _singleTask(await reopened.loadPendingSyncTasks());
      expect(queued.syncStatus, TaskSyncStatus.pendingUpdate);
      expect(queued.description, 'Later');
      expect(queued.etag, initial.etag);
      harness.server.normalizeUpload = null;
      harness.server.clearFailures();
      final retry = await sync.syncAccount(fixture.account);
      expect((retry as Success<TaskSyncSummary>).value.warnings, hasLength(1));
      expect(remote.objects.values.single, same(accepted));
      final review = _singleTask(await reopened.loadTasks());
      expect(review.syncStatus, TaskSyncStatus.syncConflict);
      expect(review.title, 'Submitted');
      expect(review.etag, accepted.etag);
      expect(review.sourceCalendarData, contains(stamp));
      expect(review.conflictDraft?.description, 'Later');

      await reopened.resolveTaskConflict(review, keepLocal: true);
      for (final pushes in [1, 0]) {
        final result = await sync.syncAccount(fixture.account);
        final summary = (result as Success<TaskSyncSummary>).value;
        expect(summary.hasWarnings, isFalse);
        expect(summary.pushedChanges, pushes);
        final stored = remote.objects.values.single;
        final saved = _singleTask(await reopened.loadTasks());
        expect(saved.syncStatus, TaskSyncStatus.synced);
        expect(saved.conflictDraft, isNull);
        expect(saved.etag, stored.etag);
        expect(saved.description, 'Later');
        for (final data in [saved.sourceCalendarData!, stored.calendarData]) {
          expect(data, contains('SUMMARY:Submitted'));
          expect(data, contains('DESCRIPTION:Later'));
          expect(data, contains(stamp));
          expect(data, contains(file));
        }
      }
      final puts = harness.server.requests.where((r) => r.method == 'PUT');
      expect(puts.map((r) => r.path), [path, path, path]);
      expect(puts.map((r) => r.headers['if-match']), [
        initial.etag,
        initial.etag,
        accepted.etag,
      ]);
    },
  );

  test(
    'a stripped attachment survives review, restart and a conditional retry',
    () async {
      final fixture = await demoAccount();
      const file = 'ATTACH;ENCODING=BASE64;VALUE=BINARY:AAEC';
      fixture.remoteCollection.addTask(
        objectName: 'example.ics',
        calendarData: _vtodo(
          uid: 'example',
          summary: 'Example',
          customProperties: [file],
        ),
      );
      final repo = harness.taskRepository;
      await harness.syncService.syncAccount(fixture.account);
      final task = _singleTask(await repo.loadTasks());
      await repo.updateTask(
        task.copyWith(
          title: 'Renamed',
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      harness.server.normalizeUpload = (body) =>
          body.replaceFirst('$file\r\n', '');
      await harness.syncService.syncAccount(fixture.account);

      final (reopened, sync) = harness.restartFromDisk();
      await sync.syncAccount(fixture.account);
      final review = _singleTask(await reopened.loadTasks());
      expect(review.syncStatus, TaskSyncStatus.syncConflict);
      expect(review.title, 'Renamed');
      expect(review.sourceCalendarData, isNot(contains(file)));
      expect(review.conflictDraft?.sourceCalendarData, contains(file));

      harness.server.normalizeUpload = null;
      await reopened.resolveTaskConflict(review, keepLocal: true);
      await sync.syncAccount(fixture.account);
      final saved = _singleTask(await reopened.loadTasks());
      expect(saved.syncStatus, TaskSyncStatus.synced);
      expect(saved.conflictDraft, isNull);
      expect(saved.sourceCalendarData, contains(file));
      expect(
        fixture.remoteCollection.objects.values.single.calendarData,
        contains(file),
      );
    },
  );

  group('unrelated edits with unchanged due and reminder times', () {
    const start = 'DTSTART:20270121T080000Z\r\n';
    const repeat = 'REPEAT:2\r\nDURATION:PT5M\r\n';
    const trigger = 'TRIGGER;RELATED=END:-PT15M';
    const original =
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
        'UID:item\r\nSUMMARY:Original\r\n'
        '${start}DUE:20270121T090000Z\r\n'
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Alert\r\n'
        '$trigger\r\n${repeat}END:VALARM\r\n'
        'END:VTODO\r\nEND:VCALENDAR\r\n';

    for (final (detail, dropped) in [
      ('DISPLAY alarm repeats', repeat),
      ('non-recurring DTSTART', start),
    ]) {
      for (final stale in [false, true]) {
        final path = stale ? 'stale ETag' : 'verification GET';
        test('$path keeps missing $detail in review until restored', () async {
          final fixture = await demoAccount();
          final remote = fixture.remoteCollection;
          final repo = harness.taskRepository;
          remote.addTask(objectName: 'item.ics', calendarData: original);
          await harness.syncService.syncAccount(fixture.account);
          final task = _singleTask(await repo.loadTasks());
          expect(task.dueAt, DateTime.utc(2027, 1, 21, 9));
          expect(task.reminderAt, DateTime.utc(2027, 1, 21, 8, 45));
          await repo.updateTask(
            task.copyWith(
              title: 'Renamed',
              syncStatus: TaskSyncStatus.pendingUpdate,
            ),
          );

          if (stale) {
            // A second client saved the same rename first, causing a 412.
            remote.putObject(
              objectName: 'item.ics',
              calendarData: original
                  .replaceFirst('SUMMARY:Original', 'SUMMARY:Renamed')
                  .replaceFirst(dropped, ''),
            );
          } else {
            // The rewritten PUT succeeds without an ETag, forcing a GET.
            harness.server.normalizeUpload = (body) =>
                body.replaceFirst(dropped, '');
          }
          final result = await harness.syncService.syncAccount(fixture.account);
          final summary = (result as Success<TaskSyncSummary>).value;
          expect(summary.hasWarnings, isTrue);
          expect(summary.pushedChanges, 0);
          final requests = harness.server.requests.where(
            (request) => request.path == task.remoteUri!.path,
          );
          expect(requests.map((r) => r.method), ['PUT', if (!stale) 'GET']);
          expect(requests.first.headers['if-match'], task.etag);
          expect(requests.first.body, contains(dropped));
          final stored = remote.objects.values.single;
          expect(stored.calendarData, contains(trigger));
          expect(stored.calendarData, isNot(contains(dropped)));

          harness.server.normalizeUpload = null;
          final (reopened, sync) = harness.restartFromDisk();
          await sync.syncAccount(fixture.account);
          final review = _singleTask(await reopened.loadTasks());
          expect(review.syncStatus, TaskSyncStatus.syncConflict);
          expect(review.etag, stored.etag);
          expect(review.title, 'Renamed');
          expect(review.dueAt, task.dueAt);
          expect(review.reminderAt, task.reminderAt);
          expect(review.conflictDraft?.title, review.title);
          expect(
            review.conflictDraft?.sourceCalendarData,
            task.sourceCalendarData,
          );
          expect(remote.objects.values.single, same(stored));

          await reopened.resolveTaskConflict(review, keepLocal: true);
          await sync.syncAccount(fixture.account);
          final saved = _singleTask(await reopened.loadTasks());
          expect(saved.syncStatus, TaskSyncStatus.synced);
          expect(saved.conflictDraft, isNull);
          expect(saved.title, 'Renamed');
          final body = remote.objects.values.single.calendarData;
          expect(body, contains(start));
          expect(body, contains(trigger));
          expect(body, contains(repeat));
          final puts = requests.where((r) => r.method == 'PUT');
          expect(puts.map((r) => r.headers['if-match']), [
            task.etag,
            stored.etag,
          ]);
        });
      }
    }
  });

  test(
    'a server that strips recovered data leaves both copies for review',
    () async {
      final fixture = await demoAccount();
      final old = fixture.remoteAccount.addTaskCollection(
        id: 'old',
        displayName: 'Old',
      );
      const extra = 'X-CLIENT:preserve';
      old.addTask(
        objectName: 'example.ics',
        calendarData: _vtodo(
          uid: 'example',
          summary: 'Example',
          customProperties: [extra],
        ),
      );
      final repo = harness.taskRepository;
      final sync = harness.syncService;
      await sync.syncAccount(fixture.account);
      final task = _singleTask(await repo.loadTasks());
      final lists = await repo.loadTaskCollections(fixture.account.accountId);
      final removed = (lists as Success<List<TaskCollection>>).value
          .singleWhere((c) => c.collectionId == task.collectionId);
      fixture.remoteAccount.collections.remove('old');
      await TaskListRemovalService(taskRepository: repo)
          .moveTasks(removed: removed, target: fixture.collection);
      harness.server.normalizeUpload = (body) =>
          body.replaceFirst('$extra\r\n', '');
      await sync.syncAccount(fixture.account);
      final review = _singleTask(await repo.loadTasks());
      expect(review.syncStatus, TaskSyncStatus.syncConflict);
      expect(review.sourceCalendarData, isNot(contains(extra)));
      expect(review.conflictDraft?.sourceCalendarData, contains(extra));
      await repo.resolveTaskConflict(review, keepLocal: true);
      await sync.syncAccount(fixture.account);
      final again = _singleTask(await repo.loadTasks());
      expect(again.syncStatus, TaskSyncStatus.syncConflict);
      expect(again.conflictDraft?.sourceCalendarData, contains(extra));
      harness.server.normalizeUpload = null;
      await repo.resolveTaskConflict(again, keepLocal: true);
      await sync.syncAccount(fixture.account);
      expect(
        _singleTask(await repo.loadTasks()).syncStatus,
        TaskSyncStatus.synced,
      );
      expect(
        fixture.remoteCollection.objects.values.single.calendarData,
        contains(extra),
      );
    },
  );

  test(
    'H01 renames a Betterbird series and completes just the two remaining days',
    () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      const dates =
          'DTSTART;VALUE=DATE:20261224\r\nDUE;VALUE=DATE:20261225\r\n';
      const override =
          'BEGIN:VTODO\r\nUID:series\r\nSUMMARY:H01\r\n'
          'RECURRENCE-ID;VALUE=DATE:20261224\r\n$dates'
          'STATUS:COMPLETED\r\nCOMPLETED:20261225T050000Z\r\nEND:VTODO\r\n';
      const reordered = 'COUNT=3;FREQ=DAILY';
      remote.addTask(
        objectName: 'series.ics',
        calendarData:
            'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n$override'
            'BEGIN:VTODO\r\nUID:series\r\nSUMMARY:H01\r\n'
            'STATUS:NEEDS-ACTION\r\n$dates'
            'RRULE:FREQ=DAILY;COUNT=3\r\nEXDATE;VALUE=DATE:20261224\r\n'
            'END:VTODO\r\nEND:VCALENDAR\r\n',
      );

      Future<void> sync(TaskSyncService service, int pushes) async {
        final result = await service.syncAccount(fixture.account);
        final summary = (result as Success<TaskSyncSummary>).value;
        expect(summary.hasWarnings, isFalse);
        expect(summary.pushedChanges, pushes);
      }

      void checkMaster(int exclusions) {
        final data = remote.objects['series.ics']!.calendarData;
        expect(data, contains(override));
        final master = data.split(override).last;
        expect(master, contains('SUMMARY:H01 Renamed\r\n'));
        expect(master, contains('DTSTART;VALUE=DATE:20261224\r\n'));
        expect(master, contains('DUE;VALUE=DATE:20261225\r\n'));
        expect(master, contains('RRULE:$reordered\r\n'));
        expect(master, contains('EXDATE;VALUE=DATE:20261224\r\n'));
        expect('EXDATE;'.allMatches(master), hasLength(exclusions));
        if (exclusions == 2) {
          expect(master, contains('EXDATE;VALUE=DATE:20261225\r\n'));
        }
      }

      await sync(harness.syncService, 0);
      final repo = harness.taskRepository;
      final task = _singleTask(await repo.loadTasks());
      expect(task.dueAt, DateTime.utc(2026, 12, 26));
      await repo.updateTask(
        task.copyWith(
          title: 'H01 Renamed',
          syncStatus: TaskSyncStatus.pendingUpdate,
          clearLastSyncedAt: true,
        ),
      );
      // A normalised PUT omits the ETag, forcing verification by GET.
      harness.server.normalizeUpload = (body) =>
          body.replaceFirst('FREQ=DAILY;COUNT=3', reordered);
      await sync(harness.syncService, 1);
      await sync(harness.syncService, 0);
      checkMaster(1);
      final (reopened, service) = harness.restartFromDisk();
      var series = _singleTask(await reopened.loadTasks());
      expect(series.title, 'H01 Renamed');
      expect(series.sourceTodoIndex, 1);
      expect(series.recurrenceRule, reordered);

      // The 25th stays in the override. The 26th gets one history resource
      // and the 27th finishes the series in place.
      for (final day in [26, 27]) {
        expect(series.isCompleted, isFalse);
        expect(series.dueAt, DateTime.utc(2026, 12, day));
        final result = await setTaskCompletion(
          reopened,
          series,
          completed: true,
          now: DateTime.utc(2026, 12, day, 9),
        );
        expect(result, isA<Success<Task>>());
        await sync(service, day == 26 ? 2 : 1);
        await sync(service, 0);
        final tasks = (await reopened.loadTasks() as Success<List<Task>>).value;
        expect(tasks, hasLength(2));
        series = tasks.singleWhere((t) => t.uid == 'series');
        expect(series.dueAt, DateTime.utc(2026, 12, 27));
        expect(series.isCompleted, day == 27);
        final history = tasks.singleWhere((t) => t.uid != 'series');
        expect(history.isCompleted, isTrue);
        expect(history.dueAt, DateTime.utc(2026, 12, 26));
        expect(remote.objects, hasLength(2));
        checkMaster(2);
      }
    },
  );

  // Each series has four starts. All-day tasks are due the following day.
  void checkCalendarSeries({
    required String batch,
    required String id,
    String frequency = 'MONTHLY',
    String? fixtureFile,
    String? selector,
    String? reordered,
    required String competingSelector,
    required List<String> starts,
    List<String>? timedDues,
    String? tzid,
  }) {
    final uid = 'phase$batch-$id@orlin.invalid';
    final objectName = '$id.ics';
    final allDay = timedDues == null;
    final dates = [
      for (final start in starts)
        DateTime.parse(allDay ? '${start}T000000Z' : start),
    ];
    final deadlines =
        timedDues?.map(DateTime.parse).toList() ??
        dates.map((day) => day.add(const Duration(days: 1))).toList();
    // The numeric offset in each test value pins the expected instant.
    // The calendar itself transmits local clock readings with a TZID.
    String field(String name, String value) {
      if (allDay) return '$name;VALUE=DATE:$value';
      if (tzid == null) return '$name:$value';
      return '$name;TZID=$tzid:${value.substring(0, 15)}';
    }

    String startLine(int index) => field('DTSTART', starts[index]);
    String dueLine(int index) {
      if (timedDues != null) return field('DUE', timedDues[index]);
      final day = deadlines[index].toIso8601String().substring(0, 10);
      return field('DUE', day.replaceAll('-', ''));
    }

    final rule = selector == null
        ? 'FREQ=$frequency'
        : 'FREQ=$frequency;$selector';
    final normalized = reordered == null
        ? 'COUNT=2;FREQ=$frequency'
        : 'FREQ=$frequency;$reordered;COUNT=2';
    late _AccountFixture fixture;

    setUp(() async {
      fixture = await demoAccount();
      final file = fixtureFile ?? 'phase$batch-monthly.ics';
      // The device import can contain several UIDs. CalDAV stores each
      // series in its own resource.
      final calendar = File('test/fixtures/$file')
          .readAsStringSync()
          .replaceAllMapped(
            RegExp(r'BEGIN:VTODO.*?END:VTODO\r?\n', dotAll: true),
            (match) => match[0]!.contains('UID:$uid') ? match[0]! : '',
          );
      fixture.remoteCollection.addTask(
        objectName: objectName,
        calendarData: calendar,
      );
      await harness.syncService.syncAccount(fixture.account);
    });

    Future<void> complete(SqliteTaskRepository repo, DateTime due) async {
      final series = _taskByUid(await repo.loadTasks(), uid);
      expect(series.dueAt, due);
      expect(series.dueIsDateOnly, allDay);
      expect(series.isCompleted, isFalse);
      expect(
        await setTaskCompletion(repo, series, completed: true, now: due),
        isA<Success<Task>>(),
      );
    }

    test(
      'two offline completions survive restart and reordered rule parts',
      () async {
        final history = deadlines.take(2);
        for (final date in history) {
          await complete(harness.taskRepository, date);
        }
        final (repo, service) = harness.restartFromDisk();
        final queued = _taskByUid(await repo.loadTasks(), uid);
        expect(queued.pendingRepeatStart, dates[2]);
        expect(queued.dueAt, deadlines[2]);
        expect(queued.recurrenceRule, '$rule;COUNT=2');
        harness.server.normalizeUpload = (body) =>
            body.replaceFirst('RRULE:$rule;COUNT=2', 'RRULE:$normalized');
        final remote = fixture.remoteCollection;
        for (final pushes in [3, 0]) {
          final result = await service.syncAccount(fixture.account);
          final summary = (result as Success<TaskSyncSummary>).value;
          expect(summary.hasWarnings, isFalse);
          expect(summary.pushedChanges, pushes);
          final rows = (await repo.loadTasks() as Success<List<Task>>).value;
          final saved = rows.singleWhere((t) => !t.isCompleted);
          expect(saved.uid, uid);
          expect(saved.dueAt, deadlines[2]);
          expect(saved.pendingRepeatStart, isNull);
          expect(saved.conflictDraft, isNull);
          expect(
            rows.where((t) => t.isCompleted).map((t) => t.dueAt),
            unorderedEquals(history),
          );
          expect(remote.objects, hasLength(3));
          final body = remote.objects[objectName]!.calendarData;
          expect(body, contains(startLine(2)));
          expect(body, contains(dueLine(2)));
          if (tzid != null) expect(body, contains('TZID:$tzid'));
          expect(body, contains('RRULE:$normalized'));
        }

        // Continue with the server's order until the count runs out.
        await complete(repo, deadlines[2]);
        await complete(repo, deadlines[3]);
        for (final pushes in [2, 0]) {
          final result = await service.syncAccount(fixture.account);
          final summary = (result as Success<TaskSyncSummary>).value;
          expect(summary.hasWarnings, isFalse);
          expect(summary.pushedChanges, pushes);
          final rows = (await repo.loadTasks() as Success<List<Task>>).value;
          expect(rows.every((task) => task.isCompleted), isTrue);
          expect(rows.map((task) => task.dueAt), unorderedEquals(deadlines));
          expect(remote.objects, hasLength(4));
        }
      },
    );

    test(
      'a changed selector needs review despite an identical next date',
      () async {
        await complete(harness.taskRepository, deadlines[0]);
        final remote = fixture.remoteCollection;
        final competing = remote.putObject(
          objectName: objectName,
          calendarData: remote.objects[objectName]!.calendarData
              .replaceFirst(dueLine(0), dueLine(1))
              .replaceFirst(startLine(0), startLine(1))
              .replaceFirst(
                'RRULE:$rule;COUNT=4',
                'RRULE:FREQ=$frequency;$competingSelector;COUNT=3',
              ),
        );
        final result = await harness.syncService.syncAccount(fixture.account);
        expect((result as Success<TaskSyncSummary>).value.hasWarnings, isTrue);
        final saved = _taskByUid(await harness.taskRepository.loadTasks(), uid);
        expect(saved.dueAt, deadlines[1]);
        expect(saved.recurrenceRule, contains(competingSelector));
        expect(saved.conflictDraft!.recurrenceRule, '$rule;COUNT=3');
        expect(remote.objects[objectName], same(competing));
      },
    );
  }

  group('Batch 6N multiple monthly weekdays', () {
    checkCalendarSeries(
      batch: '6n',
      id: 'h13',
      selector: 'INTERVAL=2;BYDAY=MO,WE;BYSETPOS=1,-1',
      reordered: 'INTERVAL=2;BYSETPOS=-1,1;BYDAY=WE,MO',
      competingSelector: 'INTERVAL=2;BYDAY=TU,WE;BYSETPOS=1,-1',
      starts: ['20270104', '20270127', '20270301', '20270331'],
    );
  });

  group('Batch 6O monthly calendar days', () {
    checkCalendarSeries(
      batch: '6o',
      id: 'h14',
      selector: 'BYMONTHDAY=30,-1',
      reordered: 'BYMONTHDAY=-1,30',
      competingSelector: 'BYMONTHDAY=29,-1',
      starts: ['20270130', '20270131', '20270228', '20270330'],
    );
  });

  const calendarFixture = 'phase6pqr-repeats.ics';
  group('Batch 6P selected months', () {
    checkCalendarSeries(
      batch: '6p',
      id: 'h15',
      fixtureFile: calendarFixture,
      selector: 'BYMONTH=1,4,7,10;BYMONTHDAY=15',
      reordered: 'BYMONTHDAY=15;BYMONTH=10,7,4,1',
      competingSelector: 'BYMONTH=1,4,8,10;BYMONTHDAY=15',
      starts: ['20270115', '20270415', '20270715', '20271015'],
    );
  });

  group('Batch 6Q yearly first and last positions', () {
    checkCalendarSeries(
      batch: '6q',
      id: 'h16',
      frequency: 'YEARLY',
      fixtureFile: calendarFixture,
      selector: 'BYMONTH=3,6,9,12;BYDAY=1MO;BYSETPOS=1,-1',
      reordered: 'BYDAY=1MO;BYMONTH=12,9,6,3;BYSETPOS=-1,1',
      competingSelector: 'BYMONTH=4,6,9,12;BYDAY=1MO;BYSETPOS=1,-1',
      starts: ['20270301', '20271206', '20280306', '20281204'],
    );
  });

  group('Batch 6R leap years and signed year days', () {
    checkCalendarSeries(
      batch: '6r',
      id: 'h17',
      frequency: 'YEARLY',
      fixtureFile: calendarFixture,
      selector: 'BYYEARDAY=60,-1',
      reordered: 'BYYEARDAY=-1,60',
      competingSelector: 'BYYEARDAY=59,-1',
      starts: ['20270301', '20271231', '20280229', '20281231'],
    );
  });

  const dailyWeeklyFixture = 'phase6stu-repeats.ics';
  group('Batch 6S daily month and month day filters', () {
    checkCalendarSeries(
      batch: '6s',
      id: 'h18',
      frequency: 'DAILY',
      fixtureFile: dailyWeeklyFixture,
      selector: 'BYMONTH=1,3;BYMONTHDAY=1,-1',
      reordered: 'BYMONTHDAY=-1,1;BYMONTH=3,1',
      competingSelector: 'BYMONTH=1,4;BYMONTHDAY=1,-1',
      starts: ['20270101', '20270131', '20270301', '20270331'],
    );
  });

  group('Batch 6T weekly weekdays in selected months', () {
    checkCalendarSeries(
      batch: '6t',
      id: 'h19',
      frequency: 'WEEKLY',
      fixtureFile: dailyWeeklyFixture,
      selector: 'BYMONTH=1,3;BYDAY=MO,FR',
      reordered: 'BYDAY=FR,MO;BYMONTH=3,1',
      competingSelector: 'BYMONTH=1,3;BYDAY=TU,FR',
      starts: ['20270125', '20270129', '20270301', '20270305'],
    );
  });

  group('Batch 6U weekly first and last positions', () {
    checkCalendarSeries(
      batch: '6u',
      id: 'h20',
      frequency: 'WEEKLY',
      fixtureFile: dailyWeeklyFixture,
      selector: 'WKST=SU;BYDAY=SU,MO,FR;BYSETPOS=1,-1',
      reordered: 'BYSETPOS=-1,1;BYDAY=FR,MO,SU;WKST=SU',
      competingSelector: 'WKST=SU;BYDAY=SU,MO,FR;BYSETPOS=2,-1',
      starts: ['20270131', '20270205', '20270207', '20270212'],
    );
  });

  const vwxFixture = 'phase6vwx-repeats.ics';
  group('Batch 6V skips the Sydney gap without consuming a start', () {
    checkCalendarSeries(
      batch: '6v',
      id: 'h21',
      frequency: 'DAILY',
      fixtureFile: vwxFixture,
      competingSelector: 'INTERVAL=2',
      tzid: 'Australia/Sydney',
      // The 02:30 start on 3 October does not exist, even though its
      // deadline would be valid.
      starts: [
        '20271002T023000+1000',
        '20271004T023000+1100',
        '20271005T023000+1100',
        '20271006T023000+1100',
      ],
      timedDues: [
        '20271002T033000+1000',
        '20271004T033000+1100',
        '20271005T033000+1100',
        '20271006T033000+1100',
      ],
    );
  });

  group('Batch 6W twice daily in UTC', () {
    checkCalendarSeries(
      batch: '6w',
      id: 'h22',
      frequency: 'DAILY',
      fixtureFile: vwxFixture,
      selector: 'BYHOUR=1,7;BYMINUTE=0',
      reordered: 'BYMINUTE=0;BYHOUR=7,1',
      competingSelector: 'BYHOUR=2,7;BYMINUTE=0',
      starts: [
        '20270120T010000Z',
        '20270120T070000Z',
        '20270121T010000Z',
        '20270121T070000Z',
      ],
      timedDues: [
        '20270120T013000Z',
        '20270120T073000Z',
        '20270121T013000Z',
        '20270121T073000Z',
      ],
    );
  });

  group('Batch 6X signed week numbers', () {
    checkCalendarSeries(
      batch: '6x',
      id: 'h23',
      frequency: 'YEARLY',
      fixtureFile: vwxFixture,
      selector: 'BYWEEKNO=2,-2;BYDAY=MO',
      reordered: 'BYDAY=MO;BYWEEKNO=-2,2',
      competingSelector: 'BYWEEKNO=3,-2;BYDAY=MO',
      starts: ['20270111', '20271220', '20280110', '20281218'],
    );
  });

  const yzaaFixture = 'phase6yzaa-repeats.ics';
  group('Batch 6Y first and last times each day', () {
    checkCalendarSeries(
      batch: '6y',
      id: 'h24',
      frequency: 'DAILY',
      fixtureFile: yzaaFixture,
      selector: 'BYHOUR=1,4,7;BYSETPOS=1,-1',
      reordered: 'BYSETPOS=-1,1;BYHOUR=7,4,1',
      competingSelector: 'BYHOUR=1,4,7;BYSETPOS=2,-1',
      starts: [
        '20270120T010000Z',
        '20270120T070000Z',
        '20270121T010000Z',
        '20270121T070000Z',
      ],
      timedDues: [
        '20270120T013000Z',
        '20270120T073000Z',
        '20270121T013000Z',
        '20270121T073000Z',
      ],
    );
  });

  group('Batch 6Z middle two times across the whole week', () {
    checkCalendarSeries(
      batch: '6z',
      id: 'h25',
      frequency: 'WEEKLY',
      fixtureFile: yzaaFixture,
      selector: 'BYDAY=MO,FR;BYHOUR=1,7;BYSETPOS=2,-2',
      reordered: 'BYSETPOS=-2,2;BYHOUR=7,1;BYDAY=FR,MO',
      competingSelector: 'BYDAY=MO,FR;BYHOUR=1,7;BYSETPOS=1,-2',
      starts: [
        '20270118T070000Z',
        '20270122T010000Z',
        '20270125T070000Z',
        '20270129T010000Z',
      ],
      timedDues: [
        '20270118T073000Z',
        '20270122T013000Z',
        '20270125T073000Z',
        '20270129T013000Z',
      ],
    );
  });

  group('Batch 6AA numbered weeks filtered by month', () {
    checkCalendarSeries(
      batch: '6aa',
      id: 'h26',
      frequency: 'YEARLY',
      fixtureFile: yzaaFixture,
      selector: 'BYMONTH=1,12;BYWEEKNO=1,26,-1;BYDAY=FR',
      reordered: 'BYDAY=FR;BYWEEKNO=-1,26,1;BYMONTH=12,1',
      competingSelector: 'BYMONTH=1,6,12;BYWEEKNO=1,26,-1;BYDAY=FR',
      // Week 26 falls outside the selected months in both years.
      // The last Friday of 2027 has a deadline in 2028.
      starts: ['20270108', '20271231', '20280107', '20281229'],
    );
  });

  group('Batch 6AD first valid time', () {
    checkCalendarSeries(
      batch: '6ad',
      id: 'h27',
      frequency: 'DAILY',
      fixtureFile: 'phase6ad-repeats.ics',
      selector: 'BYHOUR=2,3;BYSETPOS=1',
      reordered: 'BYSETPOS=1;BYHOUR=3,2',
      competingSelector: 'BYHOUR=2,3,4;BYSETPOS=1',
      tzid: 'Australia/Sydney',
      starts: [
        '20271002T023000+1000',
        '20271003T033000+1100',
        '20271004T023000+1100',
        '20271005T023000+1100',
      ],
      timedDues: [
        '20271002T033000+1000',
        '20271003T043000+1100',
        '20271004T033000+1100',
        '20271005T033000+1100',
      ],
    );
  });

  group('Batch 6AD last valid time', () {
    checkCalendarSeries(
      batch: '6ad',
      id: 'h28',
      frequency: 'DAILY',
      fixtureFile: 'phase6ad-repeats.ics',
      selector: 'BYHOUR=1,2;BYSETPOS=-1',
      reordered: 'BYSETPOS=-1;BYHOUR=2,1',
      competingSelector: 'BYHOUR=1,2,4;BYSETPOS=-1',
      tzid: 'Australia/Sydney',
      starts: [
        '20271002T023000+1000',
        '20271003T013000+1000',
        '20271004T023000+1100',
        '20271005T023000+1100',
      ],
      timedDues: [
        '20271002T024500+1000',
        '20271003T014500+1000',
        '20271004T024500+1100',
        '20271005T024500+1100',
      ],
    );
  });

  group('Batch 6AD missing third time', () {
    checkCalendarSeries(
      batch: '6ad',
      id: 'h29',
      frequency: 'DAILY',
      fixtureFile: 'phase6ad-repeats.ics',
      selector: 'BYHOUR=1,2,3;BYSETPOS=3',
      reordered: 'BYSETPOS=3;BYHOUR=3,2,1',
      competingSelector: 'BYHOUR=1,2,3,4;BYSETPOS=3',
      tzid: 'Australia/Sydney',
      starts: [
        '20271002T033000+1000',
        '20271004T033000+1100',
        '20271005T033000+1100',
        '20271006T033000+1100',
      ],
      timedDues: [
        '20271002T043000+1000',
        '20271004T043000+1100',
        '20271005T043000+1100',
        '20271006T043000+1100',
      ],
    );
  });

  test('Batch 6AE second 02:30 leaves no queued change or history', () async {
    final fixture = await demoAccount();
    final remote = fixture.remoteCollection;
    remote.addTask(
      objectName: 'series.ics',
      calendarData: _vtodo(
        uid: 'series',
        summary: 'Sydney repeat',
        customProperties: const [
          'DTSTART;TZID=Australia/Sydney:20270403T013000',
          'DUE;TZID=Australia/Sydney:20270403T033000',
        ],
        recurrenceRule: 'FREQ=DAILY;COUNT=3',
      ),
    );
    final original = remote.objects.values.single;
    await harness.syncService.syncAccount(fixture.account);
    final repo = harness.taskRepository;
    final task = _singleTask(await repo.loadTasks());
    expect(task.dueAt, DateTime.utc(2027, 4, 2, 16, 30));

    final result = await setTaskCompletion(
      repo,
      task,
      completed: true,
      now: task.dueAt!,
    );
    expect((result as Failure<Task>).error.code, AppErrorCode.validationFailed);
    final (reopened, service) = harness.restartFromDisk();
    final pending = await reopened.loadPendingSyncTasks();
    expect((pending as Success<List<Task>>).value, isEmpty);
    final saved = _singleTask(await reopened.loadTasks());
    expect(saved.status, TaskStatus.needsAction);
    expect(saved.syncStatus, TaskSyncStatus.synced);
    expect(saved.pendingRepeatStart, isNull);
    expect(saved.dueAt, task.dueAt);
    expect(saved.recurrenceRule, task.recurrenceRule);
    expect(saved.sourceCalendarData, task.sourceCalendarData);
    final sync = await service.syncAccount(fixture.account);
    expect((sync as Success<TaskSyncSummary>).value.pushedChanges, 0);
    expect(remote.objects.values.single, same(original));
  });

  group('Batch 6M monthly weekdays', () {
    Future<_AccountFixture> importMonthly(
      String selector, {
      String? trigger,
    }) async {
      final fixture = await demoAccount();
      final dates = trigger == null
          ? 'DTSTART;VALUE=DATE:20270118\r\nDUE;VALUE=DATE:20270119'
          : 'DTSTART:20270118T085900Z\r\nDUE:20270118T090000Z';
      final alarm = trigger == null
          ? ''
          : 'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Original\r\n'
                '$trigger\r\nX-KEEP:yes\r\nEND:VALARM\r\n';
      fixture.remoteCollection.addTask(
        objectName: 'series.ics',
        calendarData:
            'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
            'UID:series\r\nSUMMARY:Series\r\nSTATUS:NEEDS-ACTION\r\n'
            '$dates\r\nRRULE:FREQ=MONTHLY;$selector;COUNT=3\r\n$alarm'
            'END:VTODO\r\nEND:VCALENDAR\r\n',
      );
      await harness.syncService.syncAccount(fixture.account);
      return fixture;
    }

    for (final selector in ['BYDAY=3MO', 'BYDAY=MO;BYSETPOS=3']) {
      test('offline third Monday through final sync with $selector', () async {
        final fixture = await importMonthly(selector);
        final remote = fixture.remoteCollection;
        final deadlines = [
          DateTime.utc(2027, 1, 19),
          DateTime.utc(2027, 2, 16),
          DateTime.utc(2027, 3, 16),
        ];
        var repo = harness.taskRepository;
        var service = harness.syncService;
        for (final (index, due) in deadlines.indexed) {
          final series = _taskByUid(await repo.loadTasks(), 'series');
          expect(series.dueAt, due);
          expect(series.isCompleted, isFalse);
          expect(
            await setTaskCompletion(repo, series, completed: true, now: due),
            isA<Success<Task>>(),
          );
          if (index == 0) {
            (repo, service) = harness.restartFromDisk();
            final queued = _taskByUid(await repo.loadTasks(), 'series');
            expect(queued.pendingRepeatStart, DateTime.utc(2027, 2, 15));
          }
          final finished = index == deadlines.length - 1;
          final current = finished ? index : index + 1;
          for (final pushes in [finished ? 1 : 2, 0]) {
            final result = await service.syncAccount(fixture.account);
            final summary = (result as Success<TaskSyncSummary>).value;
            expect(summary.hasWarnings, isFalse);
            expect(summary.pushedChanges, pushes);
            final rows = (await repo.loadTasks() as Success<List<Task>>).value;
            final saved = rows.singleWhere((task) => task.uid == 'series');
            expect(saved.isCompleted, finished);
            expect(saved.dueAt, deadlines[current]);
            expect(saved.dueIsDateOnly, isTrue);
            expect(saved.pendingRepeatStart, isNull);
            final history = rows.where((task) => task.uid != 'series');
            expect(
              history.every((t) => t.isCompleted && t.recurrenceRule == null),
              isTrue,
            );
            expect(
              history.map((task) => task.dueAt),
              unorderedEquals(deadlines.take(current)),
            );
            expect(remote.objects, hasLength(current + 1));
            final body = remote.objects['series.ics']!.calendarData;
            final start = current == 1 ? '20270215' : '20270315';
            expect(body, contains('DTSTART;VALUE=DATE:$start\r\n'));
            expect(
              body,
              contains('RRULE:FREQ=MONTHLY;$selector;COUNT=${3 - current}\r\n'),
            );
          }
        }
      });
    }

    const relative = 'TRIGGER;RELATED=END:-PT15M';
    const fixed = 'TRIGGER;VALUE=DATE-TIME:20270118T084500Z';
    for (final trigger in [relative, fixed]) {
      test(
        'third Monday keeps the original alarm on read-back: $trigger',
        () async {
          final fixture = await importMonthly('BYDAY=3MO', trigger: trigger);
          final repo = harness.taskRepository;
          final task = _singleTask(await repo.loadTasks());
          expect(task.reminderAt, DateTime.utc(2027, 1, 18, 8, 45));
          expect(
            await setTaskCompletion(
              repo,
              task,
              completed: true,
              now: task.dueAt!,
            ),
            isA<Success<Task>>(),
          );
          final expected = trigger == fixed
              ? task.reminderAt
              : DateTime.utc(2027, 2, 15, 8, 45);
          expect(
            _taskByUid(await repo.loadTasks(), 'series').reminderAt,
            expected,
          );
          // Reordering forces verification via GET without changing the rule.
          harness.server.normalizeUpload = (body) =>
              body.replaceFirst('BYDAY=3MO;COUNT=2', 'COUNT=2;BYDAY=3MO');
          final result = await harness.syncService.syncAccount(fixture.account);
          expect(
            (result as Success<TaskSyncSummary>).value.hasWarnings,
            isFalse,
          );
          final saved = _taskByUid(await repo.loadTasks(), 'series');
          expect(saved.dueAt, DateTime.utc(2027, 2, 15, 9));
          expect(saved.reminderAt, expected);
          expect(saved.pendingRepeatStart, isNull);
          final body =
              fixture.remoteCollection.objects['series.ics']!.calendarData;
          expect(body, contains('COUNT=2;BYDAY=3MO'));
          expect(
            body,
            contains('DESCRIPTION:Original\r\n$trigger\r\nX-KEEP:yes'),
          );
        },
      );
    }

    test('a competing change from fixed to repeating needs review even at the same time', () async {
      const future = 'TRIGGER;VALUE=DATE-TIME:20270215T084500Z';
      final fixture = await importMonthly('BYDAY=3MO', trigger: future);
      final repo = harness.taskRepository;
      final task = _singleTask(await repo.loadTasks());
      expect(
        await setTaskCompletion(repo, task, completed: true, now: task.dueAt!),
        isA<Success<Task>>(),
      );
      final remote = fixture.remoteCollection;
      final competing = remote.putObject(
        objectName: 'series.ics',
        calendarData: remote.objects['series.ics']!.calendarData
            .replaceAll('20270118T', '20270215T')
            .replaceFirst('COUNT=3', 'COUNT=2')
            .replaceFirst(future, relative),
      );
      final sync = await harness.syncService.syncAccount(fixture.account);
      expect((sync as Success<TaskSyncSummary>).value.hasWarnings, isTrue);
      final latest = _taskByUid(await repo.loadTasks(), 'series');
      expect(latest.reminderAt, DateTime.utc(2027, 2, 15, 8, 45));
      expect(latest.conflictDraft!.reminderAt, latest.reminderAt);
      expect(remote.objects['series.ics'], same(competing));
    });

    test('a mismatched weekday leaves the master and queue alone', () async {
      final fixture = await importMonthly('BYDAY=2MO');
      final remote = fixture.remoteCollection;
      final before = remote.objects['series.ics'];
      final repo = harness.taskRepository;
      final task = _singleTask(await repo.loadTasks());
      expect(
        await setTaskCompletion(repo, task, completed: true, now: task.dueAt!),
        isA<Failure<Task>>(),
      );
      final result = await harness.syncService.syncAccount(fixture.account);
      expect((result as Success<TaskSyncSummary>).value.pushedChanges, 0);
      expect(remote.objects['series.ics'], same(before));
      expect(_singleTask(await repo.loadTasks()).isCompleted, isFalse);
    });
  });

  group('Batch 6L additional dates', () {
    const added = 'RDATE:20270203T085900Z,20270122T085900Z';
    const split = 'RDATE:20270122T085900Z\r\nRDATE:20270203T085900Z';
    const dates = 'DTSTART:20270120T085900Z\r\nDUE:20270120T090000Z';
    const rule = 'RRULE:FREQ=WEEKLY;COUNT=2';
    const original =
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
        'UID:series\r\nSUMMARY:Series\r\nSTATUS:NEEDS-ACTION\r\n'
        '$dates\r\n$rule\r\n$added\r\n'
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Alert\r\n'
        'TRIGGER;RELATED=END:-PT15M\r\nEND:VALARM\r\n'
        'END:VTODO\r\nEND:VCALENDAR\r\n';

    Future<_AccountFixture> loadSeries() async {
      final fixture = await demoAccount();
      fixture.remoteCollection.addTask(
        objectName: 'series.ics',
        calendarData: original,
      );
      await harness.syncService.syncAccount(fixture.account);
      return fixture;
    }

    Future<void> complete(SqliteTaskRepository repo, DateTime due) async {
      final task = _taskByUid(await repo.loadTasks(), 'series');
      expect(task.dueAt, due);
      expect(task.reminderAt, due.subtract(const Duration(minutes: 15)));
      expect(
        await setTaskCompletion(repo, task, completed: true, now: due),
        isA<Success<Task>>(),
      );
    }

    test('offline completion, regrouped PUT and final extra date', () async {
      final fixture = await loadSeries();
      final remote = fixture.remoteCollection;
      final first = DateTime.utc(2027, 1, 20, 9);
      final extra = DateTime.utc(2027, 1, 22, 9);
      final regular = DateTime.utc(2027, 1, 27, 9);
      final last = DateTime.utc(2027, 2, 3, 9);
      await complete(harness.taskRepository, first);
      await complete(harness.taskRepository, extra);
      final (repo, service) = harness.restartFromDisk();
      final queued = _taskByUid(await repo.loadTasks(), 'series');
      expect(queued.pendingRepeatStart, DateTime.utc(2027, 1, 27, 8, 59));
      expect(queued.dueAt, regular);
      harness.server.normalizeUpload = (body) =>
          body.replaceFirst(added, split);

      Future<void> verify(
        DateTime due,
        List<DateTime> history,
        int changes, {
        bool finished = false,
      }) async {
        for (final pushes in [changes, 0]) {
          final sync = await service.syncAccount(fixture.account);
          final summary = (sync as Success<TaskSyncSummary>).value;
          expect(summary.hasWarnings, isFalse);
          expect(summary.pushedChanges, pushes);
          final rows = (await repo.loadTasks() as Success<List<Task>>).value;
          final series = rows.singleWhere((task) => task.uid == 'series');
          expect(series.dueAt, due);
          expect(series.isCompleted, finished);
          expect(series.pendingRepeatStart, isNull);
          final copies = rows.where((task) => task.uid != 'series');
          expect(
            copies.every((t) => t.isCompleted && t.recurrenceRule == null),
            isTrue,
          );
          expect(copies.map((t) => t.dueAt), unorderedEquals(history));
          expect(remote.objects, hasLength(history.length + 1));
          final data = remote.objects['series.ics']!.calendarData;
          expect(data, contains(dates));
          expect(data, contains(rule));
          expect(data, contains(split));
          expect('EXDATE:'.allMatches(data), hasLength(history.length));
          expect(data, contains('EXDATE:20270120T085900Z'));
          expect(data, contains('EXDATE:20270122T085900Z'));
          if (history.contains(regular)) {
            expect(data, contains('EXDATE:20270127T085900Z'));
          }
        }
      }

      await verify(regular, [first, extra], 3);
      await complete(repo, regular);
      await verify(last, [first, extra, regular], 2);
      await complete(repo, last);
      await verify(last, [first, extra, regular], 1, finished: true);
    });

    for (final changed in [false, true]) {
      test(
        'competing completion with a missing future date: $changed',
        () async {
          final fixture = await loadSeries();
          final remote = fixture.remoteCollection;
          final repo = harness.taskRepository;
          await complete(repo, DateTime.utc(2027, 1, 20, 9));
          final additions = changed ? 'RDATE:20270122T085900Z' : split;
          final other = remote.putObject(
            objectName: 'series.ics',
            calendarData: original.replaceFirst(
              added,
              '$additions\r\nEXDATE:20270120T085900Z',
            ),
          );
          final sync = await harness.syncService.syncAccount(fixture.account);
          expect((sync as Success<TaskSyncSummary>).value.hasWarnings, changed);
          final latest = _taskByUid(await repo.loadTasks(), 'series');
          expect(latest.dueAt, DateTime.utc(2027, 1, 22, 9));
          expect(latest.conflictDraft != null, changed);
          expect(remote.objects['series.ics'], same(other));
        },
      );
    }
  });

  group('Batch 6K local timed exceptions', () {
    const sydney = ';TZID=Australia/Sydney';
    const trigger = 'TRIGGER;RELATED=END:-PT15M';
    String calendar(String basis) =>
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
        'UID:series\r\nSUMMARY:Series\r\nSTATUS:NEEDS-ACTION\r\n'
        'DTSTART$basis:20261002T085932\r\nDUE$basis:20261002T090000\r\n'
        'RRULE:FREQ=DAILY;COUNT=3\r\nEXDATE$basis:20261002T085932\r\n'
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Alert\r\n'
        '$trigger\r\nEND:VALARM\r\nEND:VTODO\r\nEND:VCALENDAR\r\n';

    for (final basis in ['', sydney]) {
      test('offline completion and regrouped exclusions for DTSTART$basis', () async {
        final fixture = await demoAccount();
        final remote = fixture.remoteCollection;
        remote.addTask(objectName: 'series.ics', calendarData: calendar(basis));
        final repo = harness.taskRepository;
        // Use the same device clock before and after opening the on-disk copy.
        final initial = TaskSyncService(
          taskRepository: repo,
          credentialStore: harness.credentialStore,
          calDavService: HttpCalDavDiscoveryService(client: harness.client),
        );
        await initial.syncAccount(fixture.account);
        final task = _singleTask(await repo.loadTasks());
        final firstDue = basis.isEmpty
            ? DateTime(2026, 10, 3, 9).toUtc()
            : DateTime.utc(2026, 10, 2, 23);
        final lastDue = basis.isEmpty
            ? DateTime(2026, 10, 4, 9).toUtc()
            : DateTime.utc(2026, 10, 3, 22);
        expect(task.dueAt, firstDue);
        expect(task.reminderAt, firstDue.subtract(const Duration(minutes: 15)));
        expect(
          await setTaskCompletion(
            repo,
            task,
            completed: true,
            now: DateTime.utc(2026, 10, 3, 2),
          ),
          isA<Success<Task>>(),
        );
        final (reopened, service) = harness.restartFromDisk();
        final queued = _taskByUid(await reopened.loadTasks(), 'series');
        expect(
          queued.pendingRepeatStart,
          lastDue.subtract(const Duration(seconds: 28)),
        );
        expect(queued.dueAt, lastDue);
        expect(
          queued.reminderAt,
          lastDue.subtract(const Duration(minutes: 15)),
        );
        final excluded = 'EXDATE$basis:20261002T085932';
        final grouped = '$excluded,20261003T085932';
        harness.server.normalizeUpload = (body) => body
            .replaceFirst('$excluded\r\n', '$grouped\r\n')
            .replaceFirst('EXDATE$basis:20261003T085932\r\n', '');
        for (final pushes in [2, 0]) {
          final sync = await service.syncAccount(fixture.account);
          final summary = (sync as Success<TaskSyncSummary>).value;
          expect(summary.hasWarnings, isFalse);
          expect(summary.pushedChanges, pushes);
          final series = _taskByUid(await reopened.loadTasks(), 'series');
          expect(series.dueAt, lastDue);
          expect(series.pendingRepeatStart, isNull);
          expect(series.reminderAt, queued.reminderAt);
          final data = remote.objects['series.ics']!.calendarData;
          expect(data, contains('DTSTART$basis:20261002T085932'));
          expect(data, contains('DUE$basis:20261002T090000'));
          expect(data, contains(trigger));
          expect(data, contains('RRULE:FREQ=DAILY;COUNT=3'));
          expect(data, contains(grouped));
          expect(remote.objects, hasLength(2));
        }
      });
    }

    const fixedZone =
        'BEGIN:VTIMEZONE\r\nTZID:Australia/Sydney\r\nBEGIN:STANDARD\r\n'
        'DTSTART:19700101T000000\r\nTZOFFSETFROM:+1000\r\n'
        'TZOFFSETTO:+1000\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n';
    for (final variant in ['same zone', 'changed TZID', 'fixed offset']) {
      test(
        'competing completion in winter checks the zone ($variant)',
        () async {
          final changed = variant != 'same zone';
          final fixture = await demoAccount();
          final remote = fixture.remoteCollection;
          final original = calendar(sydney).replaceAll('202610', '202607');
          remote.addTask(objectName: 'series.ics', calendarData: original);
          await harness.syncService.syncAccount(fixture.account);
          final repo = harness.taskRepository;
          final task = _singleTask(await repo.loadTasks());
          await setTaskCompletion(
            repo,
            task,
            completed: true,
            now: DateTime.utc(2026, 7, 3, 2),
          );
          // Sydney, Brisbane and a fixed +10 agree in July only.
          final other = remote.putObject(
            objectName: 'series.ics',
            calendarData: original
                .replaceFirst(
                  'EXDATE$sydney:20260702T085932',
                  'EXDATE$sydney:20260702T085932,20260703T085932',
                )
                .replaceAll(
                  sydney,
                  variant == 'changed TZID'
                      ? ';TZID=Australia/Brisbane'
                      : sydney,
                )
                .replaceFirst(
                  'BEGIN:VTODO',
                  variant == 'fixed offset'
                      ? '${fixedZone}BEGIN:VTODO'
                      : 'BEGIN:VTODO',
                ),
          );
          final sync = await harness.syncService.syncAccount(fixture.account);
          expect((sync as Success<TaskSyncSummary>).value.hasWarnings, changed);
          final latest = _taskByUid(await repo.loadTasks(), 'series');
          expect(latest.dueAt, DateTime.utc(2026, 7, 3, 23));
          expect(latest.conflictDraft != null, changed);
          expect(remote.objects['series.ics'], same(other));
        },
      );
    }
  });

  group('Batch 6J UTC timed exceptions', () {
    const dates = 'DTSTART:20270120T235932Z\r\nDUE:20270121T000000Z\r\n';
    const excluded = 'EXDATE:20270120T235932Z';
    const grouped = 'EXDATE;VALUE=DATE-TIME:20270120T235932Z,20270121T235932Z';
    const override =
        'BEGIN:VTODO\r\nUID:series\r\nRECURRENCE-ID:20270120T235932Z\r\n'
        'STATUS:COMPLETED\r\nCOMPLETED:20270121T000010Z\r\nEND:VTODO\r\n';
    String calendar(String trigger) =>
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n$override'
        'BEGIN:VTODO\r\nUID:series\r\nSUMMARY:Series\r\n'
        'STATUS:NEEDS-ACTION\r\n$dates'
        'RRULE:FREQ=DAILY;COUNT=3\r\n$excluded\r\n'
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Alert\r\n'
        '$trigger\r\nEND:VALARM\r\nEND:VTODO\r\nEND:VCALENDAR\r\n';

    for (final (trigger, alert) in [
      ('TRIGGER;RELATED=END:-PT15M', DateTime.utc(2027, 1, 21, 23, 45)),
      ('TRIGGER:-PT1M', DateTime.utc(2027, 1, 21, 23, 58, 32)),
      (
        'TRIGGER;VALUE=DATE-TIME:20270119T170000Z',
        DateTime.utc(2027, 1, 19, 17),
      ),
    ]) {
      test(
        'offline completion, regrouped PUT and last occurrence with $trigger',
        () async {
          final fixture = await demoAccount();
          final remote = fixture.remoteCollection;
          remote.addTask(
            objectName: 'series.ics',
            calendarData: calendar(trigger),
          );
          await harness.syncService.syncAccount(fixture.account);
          final repo = harness.taskRepository;
          final task = _singleTask(await repo.loadTasks());
          expect(task.dueAt, DateTime.utc(2027, 1, 22));
          expect(task.dueIsDateOnly, isFalse);
          expect(task.reminderAt, alert);
          final result = await setTaskCompletion(
            repo,
            task,
            completed: true,
            now: DateTime.utc(2027, 1, 22, 1),
          );
          expect(result, isA<Success<Task>>());
          final (reopened, service) = harness.restartFromDisk();
          final queued = _taskByUid(await reopened.loadTasks(), 'series');
          expect(
            queued.pendingRepeatStart,
            DateTime.utc(2027, 1, 22, 23, 59, 32),
          );
          expect(queued.dueAt, DateTime.utc(2027, 1, 23));
          expect(queued.dueIsDateOnly, isFalse);
          expect(
            queued.reminderAt,
            trigger.contains('DATE-TIME')
                ? alert
                : alert.add(const Duration(days: 1)),
          );

          // The server groups plain UTC exclusions and returns no PUT ETag.
          harness.server.normalizeUpload = (body) => body
              .replaceFirst('$excluded\r\n', '$grouped\r\n')
              .replaceFirst('EXDATE:20270121T235932Z\r\n', '');
          Future<void> verifySync(int pushes) async {
            final sync = await service.syncAccount(fixture.account);
            final summary = (sync as Success<TaskSyncSummary>).value;
            expect(summary.hasWarnings, isFalse);
            expect(summary.pushedChanges, pushes);
            final series = _taskByUid(await reopened.loadTasks(), 'series');
            expect(series.dueAt, queued.dueAt);
            expect(series.pendingRepeatStart, isNull);
            expect(series.reminderAt, queued.reminderAt);
            final data = remote.objects['series.ics']!.calendarData;
            expect(data, contains(override));
            expect(data, contains(dates));
            expect(data, contains(trigger));
            expect(data, contains('RRULE:FREQ=DAILY;COUNT=3'));
            expect(data, contains(grouped));
            expect(remote.objects, hasLength(2));
          }

          await verifySync(2);
          await verifySync(0);
          final last = _taskByUid(await reopened.loadTasks(), 'series');
          expect(last.isCompleted, isFalse);
          expect(
            await setTaskCompletion(
              reopened,
              last,
              completed: true,
              now: DateTime.utc(2027, 1, 23, 1),
            ),
            isA<Success<Task>>(),
          );
          await verifySync(1);
          await verifySync(0);
          final tasks =
              (await reopened.loadTasks() as Success<List<Task>>).value;
          expect(tasks, hasLength(2));
          expect(tasks.every((task) => task.isCompleted), isTrue);
          expect(tasks.singleWhere((t) => t.uid != 'series').dueAt, task.dueAt);
        },
      );
    }

    test(
      'an exhausted series does not keep refreshing its cleared alarm',
      () async {
        final fixture = await demoAccount();
        final original = calendar('TRIGGER;RELATED=END:-PT15M')
            .replaceFirst('COUNT=3', 'COUNT=1');
        fixture.remoteCollection.addTask(
          objectName: 'series.ics',
          calendarData: original,
        );
        await harness.syncService.syncAccount(fixture.account);
        final task = _singleTask(await harness.taskRepository.loadTasks());
        expect(task.isCompleted, isTrue);
        expect(task.reminderAt, isNull);
        final sync = await harness.syncService.syncAccount(fixture.account);
        expect((sync as Success<TaskSyncSummary>).value.refreshedLists, 0);
      },
    );

    for (final fixed in [false, true]) {
      test(
        'a competing UTC completion checks the alarm type (fixed: $fixed)',
        () async {
          final fixture = await demoAccount();
          final remote = fixture.remoteCollection;
          const trigger = 'TRIGGER;RELATED=END:-PT15M';
          final original = calendar(trigger);
          remote.addTask(objectName: 'series.ics', calendarData: original);
          await harness.syncService.syncAccount(fixture.account);
          final repo = harness.taskRepository;
          final task = _singleTask(await repo.loadTasks());
          await setTaskCompletion(
            repo,
            task,
            completed: true,
            now: DateTime.utc(2027, 1, 22, 1),
          );
          final other = remote.putObject(
            objectName: 'series.ics',
            calendarData: original
                .replaceFirst(excluded, grouped)
                .replaceFirst(
                  trigger,
                  fixed ? 'TRIGGER;VALUE=DATE-TIME:20270122T234500Z' : trigger,
                ),
          );
          final sync = await harness.syncService.syncAccount(fixture.account);
          expect((sync as Success<TaskSyncSummary>).value.hasWarnings, fixed);
          final latest = _taskByUid(await repo.loadTasks(), 'series');
          expect(latest.dueAt, DateTime.utc(2027, 1, 23));
          expect(latest.reminderAt, DateTime.utc(2027, 1, 22, 23, 45));
          expect(latest.conflictDraft != null, fixed);
          expect(remote.objects['series.ics'], same(other));
        },
      );
    }

    test(
      'a normalised rename of a start-only series needs no deadline',
      () async {
        final fixture = await demoAccount();
        final remote = fixture.remoteCollection;
        final original = calendar('TRIGGER:-PT1M')
            .replaceFirst('DUE:20270121T000000Z\r\n', '');
        remote.addTask(objectName: 'series.ics', calendarData: original);
        await harness.syncService.syncAccount(fixture.account);
        final repo = harness.taskRepository;
        final task = _singleTask(await repo.loadTasks());
        await repo.updateTask(
          task.copyWith(
            title: 'Renamed',
            syncStatus: TaskSyncStatus.pendingUpdate,
            clearLastSyncedAt: true,
          ),
        );
        harness.server.normalizeUpload = (body) => body.replaceFirst(
          excluded,
          'EXDATE;VALUE=DATE-TIME:20270120T235932Z',
        );
        final sync = await harness.syncService.syncAccount(fixture.account);
        expect((sync as Success<TaskSyncSummary>).value.hasWarnings, isFalse);
        final saved = _singleTask(await repo.loadTasks());
        expect(saved.title, 'Renamed');
        expect(saved.dueAt, isNull);
        expect(saved.conflictDraft, isNull);
        expect(saved.syncStatus, TaskSyncStatus.synced);
      },
    );

    test(
      'the same visible deadline cannot confirm a shifted master on rename',
      () async {
        final fixture = await demoAccount();
        final remote = fixture.remoteCollection;
        final original = calendar('TRIGGER;RELATED=END:-PT15M');
        remote.addTask(objectName: 'series.ics', calendarData: original);
        await harness.syncService.syncAccount(fixture.account);
        final repo = harness.taskRepository;
        final task = _singleTask(await repo.loadTasks());
        await repo.updateTask(
          task.copyWith(
            title: 'Renamed',
            syncStatus: TaskSyncStatus.pendingUpdate,
            clearLastSyncedAt: true,
          ),
        );
        final other = remote.putObject(
          objectName: 'series.ics',
          calendarData: original
              .replaceFirst('SUMMARY:Series', 'SUMMARY:Renamed')
              .replaceFirst(
                dates,
                'DTSTART:20270121T235932Z\r\nDUE:20270122T000000Z\r\n',
              ),
        );
        final sync = await harness.syncService.syncAccount(fixture.account);
        expect((sync as Success<TaskSyncSummary>).value.hasWarnings, isTrue);
        final latest = _singleTask(await repo.loadTasks());
        expect(latest.dueAt, task.dueAt);
        expect(
          latest.conflictDraft?.sourceCalendarData,
          task.sourceCalendarData,
        );
        expect(remote.objects.values.single, same(other));
      },
    );
  });

  group('Batch 6D Reminders completion', () {
    const titles = {'h10': 'H10 Exclusion only', 'h11': 'H11 Control'};
    late _AccountFixture fixture;

    Future<void> sync(TaskSyncService service) async {
      final result = await service.syncAccount(fixture.account);
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.hasWarnings, isFalse);
      expect(summary.pushedChanges, 0);
    }

    setUp(() async {
      fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      final calendar = File('test/fixtures/phase6d-completion.ics')
          .readAsLinesSync()
          .join('\n');
      final todos = RegExp(
        r'BEGIN:VTODO\n.*?\nEND:VTODO',
        dotAll: true,
      ).allMatches(calendar).map((match) => match[0]!);
      expect(todos, hasLength(2));
      for (final id in titles.keys) {
        final todo = todos.singleWhere(
          (body) => body.contains('UID:phase6d-$id@orlin.invalid\n'),
        );
        expect(todo, contains('SUMMARY:${titles[id]}\n'));
        expect(todo.contains('EXDATE;VALUE=DATE:20270119'), id == 'h10');
        remote.addTask(
          objectName: '$id.ics',
          calendarData: 'BEGIN:VCALENDAR\nVERSION:2.0\n$todo\nEND:VCALENDAR\n',
        );
      }

      await sync(harness.syncService);
      final repo = harness.taskRepository;
      final initial = (await repo.loadTasks() as Success<List<Task>>).value;
      expect(initial, hasLength(2));
      for (final task in initial) {
        expect(task.isCompleted, isFalse);
        expect(task.dueAt, DateTime.utc(2027, 1, 21));
        expect(advanceCalendarTask(task)?.dueAt, DateTime.utc(2027, 1, 22));
      }
    });

    test('replays the H10 and H11 dates returned after one tap each', () async {
      final remote = fixture.remoteCollection;
      // Both series now start on their due date. H10 still excludes the
      // original start, and its separate history has the excluded deadline.
      for (final (id, day, count) in [('h10', 21, 2), ('h11', 22, 1)]) {
        final title = titles[id]!;
        remote.putObject(
          objectName: '$id.ics',
          calendarData: _vtodo(
            uid: 'phase6d-$id@orlin.invalid',
            summary: title,
            recurrenceRule: 'FREQ=DAILY;COUNT=$count',
            customProperties: [
              'DTSTART;VALUE=DATE:202701$day',
              'DUE;VALUE=DATE:202701$day',
              if (id == 'h10') 'EXDATE;VALUE=DATE:20270119',
            ],
          ),
        );
        remote.addTask(
          objectName: '$id-done.ics',
          calendarData: _vtodo(
            uid: '$id-done',
            summary: title,
            status: 'COMPLETED',
            completedAt: '20261226T040000Z',
            customProperties: [
              'DTSTART;VALUE=DATE:202701${day - 1}',
              'DUE;VALUE=DATE:202701${day - 1}',
              'PERCENT-COMPLETE:100',
            ],
          ),
        );
      }

      await sync(harness.syncService);
      await sync(harness.syncService);
      final (repo, service) = harness.restartFromDisk();
      final rows = (await repo.loadTasks() as Success<List<Task>>).value;
      expect(rows, hasLength(4));
      expect(
        rows.map((t) => t.syncStatus),
        everyElement(TaskSyncStatus.synced),
      );
      Task byUid(String uid) => rows.singleWhere((task) => task.uid == uid);
      final h10 = byUid('phase6d-h10@orlin.invalid');
      final h11 = byUid('phase6d-h11@orlin.invalid');
      expect(h10.isCompleted, isFalse);
      expect(h10.dueAt, DateTime.utc(2027, 1, 21));
      expect(h10.recurrenceRule, 'FREQ=DAILY;COUNT=2');
      expect(h10.sourceCalendarData, contains('EXDATE;VALUE=DATE:20270119'));
      expect(h11.isCompleted, isFalse);
      expect(h11.dueAt, DateTime.utc(2027, 1, 22));
      expect(advanceCalendarTask(h11), isNull);
      for (final (uid, day) in [('h10-done', 20), ('h11-done', 21)]) {
        final history = byUid(uid);
        expect(history.isCompleted, isTrue);
        expect(history.dueAt, DateTime.utc(2027, 1, day));
        expect(history.recurrenceRule, isNull);
      }

      // Reading the next deadline must leave both resources intact.
      expect(advanceCalendarTask(h10)?.dueAt, DateTime.utc(2027, 1, 22));
      expect(
        (await repo.loadPendingSyncTasks() as Success<List<Task>>).value,
        isEmpty,
      );
      await sync(service);
      expect(
        harness.server.requests.map((r) => r.method),
        everyElement(isIn(['PROPFIND', 'REPORT', 'GET'])),
      );
    });

    // Compare other possible server responses with the observed pair.
    for (final (scenario, embedded, h10Done, h10Open) in [
      ('separate history with both masters advanced', false, 21, 22),
      ('completed overrides advance both series', true, 21, 22),
      ('excluded date recorded and 21st still open', false, 20, 21),
      ('excluded date recorded despite advancing to 22nd', false, 20, 22),
    ]) {
      test(scenario, () async {
        final repo = harness.taskRepository;
        final remote = fixture.remoteCollection;

        for (final MapEntry(key: id, value: title) in titles.entries) {
          final master = remote.objects['$id.ics']!.calendarData;
          if (embedded) {
            final override =
                'BEGIN:VTODO\nUID:phase6d-$id@orlin.invalid\n'
                'DTSTAMP:20261226T040000Z\nSUMMARY:$title\n'
                'RECURRENCE-ID;VALUE=DATE:20270120\n'
                'DTSTART;VALUE=DATE:20270120\nDUE;VALUE=DATE:20270121\n'
                'STATUS:COMPLETED\nCOMPLETED:20261226T040000Z\nEND:VTODO\n';
            remote.putObject(
              objectName: '$id.ics',
              calendarData: master.replaceFirst(
                'END:VCALENDAR',
                '${override}END:VCALENDAR',
              ),
            );
          } else {
            remote.addTask(
              objectName: '$id-done.ics',
              calendarData: _vtodo(
                uid: '$id-done',
                summary: title,
                status: 'COMPLETED',
                completedAt: '20261226T040000Z',
                customProperties: [
                  'DUE;VALUE=DATE:202701${id == 'h10' ? h10Done : 21}',
                ],
              ),
            );
            // A separate history item cannot by itself advance the master.
            if (id == 'h10' && h10Open == 21) continue;
            remote.putObject(
              objectName: '$id.ics',
              calendarData: master.replaceFirst(
                'END:VTODO',
                'EXDATE;VALUE=DATE:20270120\nEND:VTODO',
              ),
            );
          }
        }

        Future<void> check(SqliteTaskRepository repository) async {
          final rows =
              (await repository.loadTasks() as Success<List<Task>>).value;
          expect(rows, hasLength(embedded ? 2 : 4));
          expect(
            rows.map((t) => t.syncStatus),
            everyElement(TaskSyncStatus.synced),
          );
          for (final id in titles.keys) {
            final active = rows.singleWhere(
              (t) => t.uid == 'phase6d-$id@orlin.invalid',
            );
            final day = id == 'h10' ? h10Open : 22;
            expect(active.isCompleted, isFalse);
            expect(active.dueIsDateOnly, isTrue);
            expect(active.dueAt, DateTime.utc(2027, 1, day));
            final next = advanceCalendarTask(active);
            if (day == 22) {
              expect(next, isNull);
            } else {
              expect(next?.dueAt, DateTime.utc(2027, 1, 22));
            }
            if (id == 'h10') {
              expect(
                active.sourceCalendarData,
                contains('EXDATE;VALUE=DATE:20270119'),
              );
            }
            if (embedded) {
              expect(
                active.sourceCalendarData,
                contains('RECURRENCE-ID;VALUE=DATE:20270120'),
              );
              expect(
                active.sourceCalendarData,
                contains('COMPLETED:20261226T040000Z'),
              );
            } else {
              final history = rows.singleWhere((t) => t.uid == '$id-done');
              expect(history.isCompleted, isTrue);
              expect(
                history.dueAt,
                DateTime.utc(2027, 1, id == 'h10' ? h10Done : 21),
              );
              expect(history.completedAt, DateTime.utc(2026, 12, 26, 4));
            }
          }
        }

        await sync(harness.syncService);
        await check(repo);
        await sync(harness.syncService);
        final (reopened, service) = harness.restartFromDisk();
        await check(reopened);
        await sync(service);
        await check(reopened);
        expect(
          harness.server.requests.map((r) => r.method),
          everyElement(isIn(['PROPFIND', 'REPORT', 'GET'])),
        );
      });
    }
  });

  group('Batch 6E equal all-day dates after a Reminders edit', () {
    late _AccountFixture fixture;

    Future<void> sync(TaskSyncService service, int pushes) async {
      final result = await service.syncAccount(fixture.account);
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.hasWarnings, isFalse);
      expect(summary.pushedChanges, pushes);
    }

    Future<Task> loadSeries(String id, int day, int count) async {
      fixture.remoteCollection.addTask(
        objectName: 'series.ics',
        calendarData: _vtodo(
          uid: id,
          summary: '$id Exclusion only',
          recurrenceRule: 'FREQ=DAILY;COUNT=$count',
          customProperties: [
            'DTSTART;VALUE=DATE:202701$day',
            'DUE;VALUE=DATE:202701$day',
            'EXDATE;VALUE=DATE:20270119',
            'X-APPLE-SORT-ORDER:42',
          ],
        ),
      );
      await sync(harness.syncService, 0);
      final series = _taskByUid(await harness.taskRepository.loadTasks(), id);
      expect(series.dueAt, DateTime.utc(2027, 1, day));
      expect(
        series.sourceCalendarData,
        contains('DTSTART;VALUE=DATE:202701$day'),
      );
      return series;
    }

    setUp(() async {
      fixture = await demoAccount();
    });

    for (final rename in [true, false]) {
      test(
        'H10 preserves both deadlines and history (rename first: $rename)',
        () async {
          final remote = fixture.remoteCollection;
          remote.addTask(
            objectName: 'done.ics',
            calendarData: _vtodo(
              uid: 'h10-done',
              summary: 'H10 Exclusion only',
              status: 'COMPLETED',
              completedAt: '20261226T040000Z',
              customProperties: const [
                'DTSTART;VALUE=DATE:20270120',
                'DUE;VALUE=DATE:20270120',
              ],
            ),
          );
          final history = remote.objects['done.ics']!;
          final repo = harness.taskRepository;
          var series = await loadSeries('H10', 21, 2);
          final title = rename ? 'H10 Renamed' : series.title;
          // Exercise GET verification of the rewritten master after a PUT.
          harness.server.normalizeUpload = (body) =>
              body.replaceFirst('FREQ=DAILY;COUNT=2', 'COUNT=2;FREQ=DAILY');

          void checkMaster({required bool advanced}) {
            expect(remote.objects['done.ics'], same(history));
            final body = remote.objects['series.ics']!.calendarData;
            expect(body, contains('SUMMARY:$title\r\n'));
            expect(body, contains('DTSTART;VALUE=DATE:20270120\r\n'));
            expect(body, contains('DUE;VALUE=DATE:20270121\r\n'));
            expect(body, contains('RRULE:COUNT=2;FREQ=DAILY\r\n'));
            expect(body, contains('X-APPLE-SORT-ORDER:42\r\n'));
            expect(body, contains('EXDATE;VALUE=DATE:20270119\r\n'));
            expect('EXDATE;'.allMatches(body), hasLength(advanced ? 2 : 1));
            if (advanced) {
              expect(body, contains('EXDATE;VALUE=DATE:20270120\r\n'));
            }
          }

          if (rename) {
            await repo.updateTask(
              series.copyWith(
                title: title,
                syncStatus: TaskSyncStatus.pendingUpdate,
                clearLastSyncedAt: true,
              ),
            );
            await sync(harness.syncService, 1);
            await sync(harness.syncService, 0);
            checkMaster(advanced: false);
            series = _taskByUid(await repo.loadTasks(), 'H10');
            expect(series.title, title);
            expect(series.dueAt, DateTime.utc(2027, 1, 21));
          }
          final result = await setTaskCompletion(
            repo,
            series,
            completed: true,
            now: DateTime.utc(2027, 1, 21, 9),
          );
          expect(result, isA<Success<Task>>());
          final (reopened, service) = harness.restartFromDisk();
          final pending = _taskByUid(await reopened.loadTasks(), 'H10');
          expect(pending.pendingRepeatStart, DateTime.utc(2027, 1, 21));
          expect(pending.dueAt, DateTime.utc(2027, 1, 22));
          for (final finished in [false, true]) {
            await sync(service, finished ? 1 : 2);
            await sync(service, 0);
            checkMaster(advanced: true);
            expect(remote.objects, hasLength(3));
            final rows =
                (await reopened.loadTasks() as Success<List<Task>>).value;
            expect(rows, hasLength(3));
            expect(
              rows.map((t) => t.syncStatus),
              everyElement(TaskSyncStatus.synced),
            );
            final done = rows.where((t) => t.uid != 'H10');
            expect(
              done.every((t) => t.isCompleted && t.recurrenceRule == null),
              isTrue,
            );
            expect(
              done.map((t) => t.dueAt),
              unorderedEquals([
                DateTime.utc(2027, 1, 20),
                DateTime.utc(2027, 1, 21),
              ]),
            );
            series = rows.singleWhere((t) => t.uid == 'H10');
            expect(series.dueAt, DateTime.utc(2027, 1, 22));
            expect(series.isCompleted, finished);
            expect(series.pendingRepeatStart, isNull);
            if (!finished) {
              expect(advanceCalendarTask(series), isNull);
              final last = await setTaskCompletion(
                reopened,
                series,
                completed: true,
                now: DateTime.utc(2027, 1, 22, 9),
              );
              expect(last, isA<Success<Task>>());
            }
          }
        },
      );
    }

    for (final (interrupted, stripped) in [
      (false, false),
      (true, false),
      (true, true),
    ]) {
      test(
        'Batch 6F keeps a reverted H10 start in review '
        '(lost GET: $interrupted, lost sort order: $stripped)',
        () async {
          final task = await loadSeries('H10', 21, 2);
          final remote = fixture.remoteCollection;
          await harness.taskRepository.updateTask(
            task.copyWith(
              title: 'H10 Renamed',
              syncStatus: TaskSyncStatus.pendingUpdate,
              clearLastSyncedAt: true,
            ),
          );
          const repaired = 'DTSTART;VALUE=DATE:20270120';
          const reverted = 'DTSTART;VALUE=DATE:20270121';
          const sortOrder = 'X-APPLE-SORT-ORDER:42\r\n';
          late String submitted;
          harness.server.normalizeUpload = (body) {
            submitted = body;
            final stored = body.replaceFirst(repaired, reverted);
            return stripped ? stored.replaceFirst(sortOrder, '') : stored;
          };
          if (interrupted) {
            harness.server.fail(
              method: 'GET',
              path: task.remoteUri!.path,
              statusCode: 504,
            );
          }
          final result = await harness.syncService.syncAccount(fixture.account);
          if (interrupted) {
            expect(
              (result as Failure<TaskSyncSummary>).error.code,
              AppErrorCode.serverUnavailable,
            );
          } else {
            final summary = (result as Success<TaskSyncSummary>).value;
            expect(summary.hasWarnings, isTrue);
          }
          expect(submitted, contains(repaired));
          final accepted = remote.objects.values.single;
          expect(accepted.calendarData, contains(reverted));
          if (stripped) expect(accepted.calendarData, isNot(contains(sortOrder)));
          harness.server.clearFailures();
          harness.server.normalizeUpload = null;

          final (reopened, service) = harness.restartFromDisk();
          for (var i = 0; i < 2; i++) {
            final retry = await service.syncAccount(fixture.account);
            expect(retry, isA<Success<TaskSyncSummary>>());
          }
          final review = _singleTask(await reopened.loadTasks());
          expect(review.syncStatus, TaskSyncStatus.syncConflict);
          expect(review.etag, accepted.etag);
          expect(review.title, 'H10 Renamed');
          expect(review.conflictDraft?.title, review.title);
          expect(review.conflictDraft?.etag, task.etag);
          expect(
            review.conflictDraft?.sourceCalendarData,
            task.sourceCalendarData,
          );
          expect(remote.objects.values.single, same(accepted));

          if (interrupted) {
            await reopened.resolveTaskConflict(review, keepLocal: true);
            await sync(service, 1);
          } else {
            remote.putObject(
              objectName: 'series.ics',
              calendarData: submitted.replaceFirst(
                'FREQ=DAILY;COUNT=2',
                'COUNT=2;FREQ=DAILY',
              ),
            );
          }
          await sync(service, 0);
          final saved = _singleTask(await reopened.loadTasks());
          expect(saved.syncStatus, TaskSyncStatus.synced);
          expect(saved.conflictDraft, isNull);
          expect(saved.sourceCalendarData, contains(repaired));
          expect(saved.sourceCalendarData, contains(sortOrder));
          expect(
            saved.sourceCalendarData,
            contains('EXDATE;VALUE=DATE:20270119'),
          );
          expect(saved.etag, remote.objects.values.single.etag);
          final puts = harness.server.requests.where((r) => r.method == 'PUT');
          expect(puts.map((r) => r.headers['if-match']), [
            task.etag,
            if (interrupted) task.etag,
            if (interrupted) accepted.etag,
          ]);
        },
      );
    }

    test('H07 cannot move the start onto its exclusion', () async {
      final task = await loadSeries('H07', 20, 3);
      final repo = harness.taskRepository;
      final result = await setTaskCompletion(
        repo,
        task,
        completed: true,
        now: DateTime.utc(2027, 1, 20, 9),
      );
      expect(
        (result as Failure<Task>).error.code,
        AppErrorCode.validationFailed,
      );
      expect(
        (await repo.loadPendingSyncTasks() as Success<List<Task>>).value,
        isEmpty,
      );
      await sync(harness.syncService, 0);
      expect(_singleTask(await repo.loadTasks()).isCompleted, isFalse);
      expect(
        harness.server.requests.map((r) => r.method),
        everyElement(isIn(['PROPFIND', 'REPORT', 'GET'])),
      );
    });

    Future<Task> blockRename() async {
      final task = await loadSeries('H07', 20, 3);
      await harness.taskRepository.updateTask(
        task.copyWith(
          title: 'H07 Renamed',
          syncStatus: TaskSyncStatus.pendingUpdate,
          clearLastSyncedAt: true,
        ),
      );
      final result = await harness.syncService.syncAccount(fixture.account);
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.pushedChanges, 0);
      expect(summary.rejected.single.message, invalidTaskSchedule.message);
      return task;
    }

    test('H07 keeps a blocked rename locally across a restart', () async {
      final task = await blockRename();
      final (reopened, _) = harness.restartFromDisk();
      final draft = _singleTask(await reopened.loadTasks());
      expect(draft.title, 'H07 Renamed');
      expect(draft.sourceCalendarData, task.sourceCalendarData);
      expect(draft.syncStatus, TaskSyncStatus.syncError);
      expect(
        harness.server.requests.map((r) => r.method),
        everyElement(isIn(['PROPFIND', 'REPORT', 'GET'])),
      );
    });

    String repaired(Task original) => original.sourceCalendarData!
        .replaceFirst(
          'DTSTART;VALUE=DATE:20270120',
          'DTSTART;VALUE=DATE:20270119',
        )
        .replaceFirst(
          'END:VTODO',
          'DESCRIPTION:New notes\r\nPRIORITY:1\r\nEND:VTODO',
        );

    group('Batch 6I reverting blocked details', () {
      Future<Task> undoRename() async {
        final original = await blockRename();
        final repo = harness.taskRepository;
        final draft = _singleTask(await repo.loadTasks());
        final saved = await repo.updateTask(
          draft.copyWith(
            title: original.title,
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        );
        expect(saved, isA<Success<Task>>());
        harness.server.requests.clear();
        return original;
      }

      void expectReadOnlyRefresh() {
        final methods = harness.server.requests.map((r) => r.method);
        expect(methods, contains('REPORT'));
        expect(methods, everyElement(isIn(['PROPFIND', 'REPORT', 'GET'])));
      }

      for (final automatic in [true, false]) {
        test('unchanged token after restart (automatic: $automatic)', () async {
          final original = await undoRename();
          final (repo, service) = harness.restartFromDisk();
          final result = automatic
              ? await service.pushAccountChanges(fixture.account)
              : await service.syncAccount(fixture.account);
          final summary = (result as Success<TaskSyncSummary>).value;
          expect(summary.hasWarnings, isFalse);
          expect(summary.pushedChanges, 0);
          expectReadOnlyRefresh();
          final restored = _singleTask(await repo.loadTasks());
          expect(restored.syncStatus, TaskSyncStatus.synced);
          expect(restored.conflictDraft, isNull);
          expect(restored.title, original.title);
          expect(restored.etag, original.etag);
          expect(restored.sourceCalendarData, original.sourceCalendarData);
          expect(restored.dueAt, original.dueAt);
          expect(
            (await repo.loadPendingSyncTasks() as Success<List<Task>>).value,
            isEmpty,
          );
          harness.server.requests.clear();
          await sync(service, 0);
          expect(
            harness.server.requests.map((r) => r.method),
            everyElement('PROPFIND'),
          );
        });
      }

      for (final corrected in [true, false]) {
        test('adopts newer details (corrected: $corrected)', () async {
          final original = await undoRename();
          final data = corrected
              ? repaired(original)
              : original.sourceCalendarData!;
          final latest = fixture.remoteCollection.putObject(
            objectName: 'series.ics',
            calendarData: data.replaceFirst(original.title, 'Server title'),
          );
          await sync(harness.syncService, 0);
          final current = _singleTask(await harness.taskRepository.loadTasks());
          expect(current.syncStatus, TaskSyncStatus.synced);
          expect(current.title, 'Server title');
          expect(current.etag, latest.etag);
          expect(current.description, corrected ? 'New notes' : null);
          expect(current.dueAt, DateTime.utc(2027, 1, corrected ? 21 : 20));
          expectReadOnlyRefresh();
        });
      }

      test('manual retry verifies an undo after REPORT fails', () async {
        final original = await undoRename();
        harness.server.fail(
          method: 'REPORT',
          path: fixture.remoteCollection.path,
          statusCode: 503,
        );
        final failed = await harness.syncService.pushAccountChanges(
          fixture.account,
        );
        expect(failed, isA<Failure<TaskSyncSummary>>());
        expectReadOnlyRefresh();
        harness.server.clearFailures();
        harness.server.requests.clear();
        final (repo, service) = harness.restartFromDisk();
        final draft = _singleTask(await repo.loadTasks());
        expect(draft.syncStatus, TaskSyncStatus.syncError);
        expect(draft.sourceCalendarData, original.sourceCalendarData);
        await sync(service, 0);
        expectReadOnlyRefresh();
        expect(
          _singleTask(await repo.loadTasks()).syncStatus,
          TaskSyncStatus.synced,
        );
      });

      test('keeps the rejection for an unexpected schedule', () async {
        final original = await undoRename();
        fixture.remoteCollection.putObject(
          objectName: 'series.ics',
          calendarData: repaired(original).replaceFirst('COUNT=3', 'COUNT=4'),
        );
        final result = await harness.syncService.syncAccount(fixture.account);
        expect(
          (result as Success<TaskSyncSummary>).value.rejected,
          hasLength(1),
        );
        final current = _singleTask(await harness.taskRepository.loadTasks());
        expect(current.syncStatus, TaskSyncStatus.syncError);
        expect(current.etag, original.etag);
        expectReadOnlyRefresh();
      });

      test('rejects changed data under the same validator', () async {
        final original = await undoRename();
        fixture.remoteCollection.objects['series.ics'] = FakeCalDavObject(
          objectName: 'series.ics',
          calendarData: original.sourceCalendarData!.replaceFirst(
            'ORDER:42',
            'ORDER:43',
          ),
          etag: original.etag!,
        );
        final result = await harness.syncService.syncAccount(fixture.account);
        expect(
          (result as Success<TaskSyncSummary>).value.rejected,
          hasLength(1),
        );
        final current = _singleTask(await harness.taskRepository.loadTasks());
        expect(current.syncStatus, TaskSyncStatus.syncError);
        expect(current.sourceCalendarData, original.sourceCalendarData);
        expectReadOnlyRefresh();
      });

      test('keeps notes entered while verifying the undo', () async {
        final original = await undoRename();
        final repo = harness.taskRepository;
        final pending = _singleTask(await repo.loadTasks());
        Future<Result<Task>>? saving;
        harness.server.beforeRequest = (request) {
          if (request.method == 'REPORT') {
            saving = repo.updateTask(pending.copyWith(description: 'New edit'));
          }
        };
        await harness.syncService.syncAccount(fixture.account);
        harness.server.beforeRequest = null;
        expect(await saving, isA<Success<Task>>());
        final current = _singleTask(await repo.loadTasks());
        expect(current.syncStatus, TaskSyncStatus.pendingUpdate);
        expect(current.description, 'New edit');
        expect(current.etag, original.etag);
        final retry = await harness.syncService.syncAccount(fixture.account);
        expect(
          (retry as Success<TaskSyncSummary>).value.rejected,
          hasLength(1),
        );
        expect(_singleTask(await repo.loadTasks()).description, 'New edit');
        expectReadOnlyRefresh();
      });
    });

    group('Batch 6G blocked rename after a server correction', () {
      for (final keepTitle in [false, true]) {
        test(
          'review survives restart and uses the latest ETag (keep title: $keepTitle)',
          () async {
            final original = await blockRename();
            final remote = fixture.remoteCollection;
            final repo = harness.taskRepository;
            // A new validator and a metadata change alone fix nothing.
            remote.putObject(
              objectName: 'series.ics',
              calendarData: original.sourceCalendarData!.replaceFirst(
                'ORDER:42',
                'ORDER:43',
              ),
            );
            await harness.syncService.syncAccount(
              fixture.account,
              userInitiated: false,
            );
            final blocked = _singleTask(await repo.loadTasks());
            expect(blocked.syncStatus, TaskSyncStatus.syncError);
            expect(blocked.title, 'H07 Renamed');
            expect(blocked.etag, original.etag);

            final fixed = remote.putObject(
              objectName: 'series.ics',
              calendarData: repaired(original),
            );
            final result = await harness.syncService.syncAccount(
              fixture.account,
              userInitiated: keepTitle,
            );
            final summary = (result as Success<TaskSyncSummary>).value;
            expect(summary.pushedChanges, 0);
            expect(summary.rejected, isEmpty);
            expect(summary.warnings.single.localId, blocked.localId);
            expect(
              summary.warnings.single.action,
              TaskSyncStatus.pendingUpdate,
            );
            final first = _singleTask(await repo.loadTasks());
            expect(first.syncStatus, TaskSyncStatus.syncConflict);
            expect(first.etag, fixed.etag);
            expect(first.title, original.title);
            expect(first.dueAt, DateTime.utc(2027, 1, 21));
            expect(first.conflictDraft?.title, blocked.title);
            expect(
              first.conflictDraft?.sourceCalendarData,
              original.sourceCalendarData,
            );

            final (reopened, service) = harness.restartFromDisk();
            await sync(service, 0);
            final latest = remote.putObject(
              objectName: 'series.ics',
              calendarData: fixed.calendarData.replaceFirst(
                'New notes',
                'Latest notes',
              ),
            );
            await sync(service, 0);
            expect(
              await reopened.resolveTaskConflict(first, keepLocal: keepTitle),
              isA<Failure<Task>>(),
            );
            final review = _singleTask(await reopened.loadTasks());
            expect(review.etag, latest.etag);
            expect(review.conflictDraft?.title, blocked.title);
            expect(
              harness.server.requests.map((r) => r.method),
              everyElement(isIn(['PROPFIND', 'REPORT', 'GET'])),
            );
            final resolved = await reopened.resolveTaskConflict(
              review,
              keepLocal: keepTitle,
            );
            final choice = (resolved as Success<Task>).value;
            expect(choice.dueAt, first.dueAt);
            expect(choice.description, 'Latest notes');
            expect(choice.priority, 1);
            expect(choice.sourceCalendarData, latest.calendarData);
            expect(choice.title, keepTitle ? blocked.title : original.title);
            await sync(service, keepTitle ? 1 : 0);
            await sync(service, 0);
            final saved = _singleTask(await reopened.loadTasks());
            expect(saved.conflictDraft, isNull);
            expect(saved.syncStatus, TaskSyncStatus.synced);
            expect(saved.dueAt, first.dueAt);
            final body = remote.objects.values.single.calendarData;
            expect(
              body.split(RegExp(r'\r?\n')),
              contains('SUMMARY:${choice.title}'),
            );
            expect(body, contains('DESCRIPTION:Latest notes'));
            expect(body, contains('PRIORITY:1'));
            expect(body, contains('DTSTART;VALUE=DATE:20270119'));
            expect(body, contains('DUE;VALUE=DATE:20270120'));
            expect(body, contains('EXDATE;VALUE=DATE:20270119'));
            final puts = harness.server.requests.where(
              (r) => r.method == 'PUT',
            );
            expect(puts.map((r) => r.headers['if-match']), [
              if (keepTitle) latest.etag,
            ]);
          },
        );
      }

      test(
        'a retry finds a correction behind an already cached token',
        () async {
          final original = await blockRename();
          final remote = fixture.remoteCollection;
          remote.putObject(
            objectName: 'series.ics',
            calendarData: repaired(original),
          );
          final cached = await harness.cachedCollection(fixture.account);
          await harness.taskRepository.saveTaskCollection(
            cached.copyWith(ctag: remote.ctag, syncToken: remote.syncToken),
          );
          final service = harness.syncService;
          final automatic = await service.syncAccount(
            fixture.account,
            userInitiated: false,
          );
          expect(
            (automatic as Success<TaskSyncSummary>).value.refreshedLists,
            0,
          );
          final retry = await service.syncAccount(fixture.account);
          final summary = (retry as Success<TaskSyncSummary>).value;
          expect(summary.refreshedLists, 1);
          expect(summary.warnings.single.localId, original.localId);
          expect(summary.rejected, isEmpty);
          expect(
            _singleTask(await harness.taskRepository.loadTasks())
                .conflictDraft
                ?.title,
            'H07 Renamed',
          );
        },
      );

      for (final duringReport in [false, true]) {
        test(
          'Batch 6H a matching title cannot hide edited notes '
          '(during REPORT: $duringReport)',
          () async {
            final original = await blockRename();
            final repo = harness.taskRepository;
            final blocked = _singleTask(await repo.loadTasks());
            final edit = blocked.copyWith(
              description: 'Offline notes',
              syncStatus: TaskSyncStatus.pendingUpdate,
            );
            fixture.remoteCollection.putObject(
              objectName: 'series.ics',
              calendarData: repaired(original)
                  .replaceFirst(original.title, blocked.title),
            );
            late Future<Result<Task>> saving;
            if (duringReport) {
              harness.server.beforeRequest = (request) {
                if (request.method == 'REPORT') saving = repo.updateTask(edit);
              };
            } else {
              saving = repo.updateTask(edit);
              await saving;
            }
            var result = await harness.syncService.syncAccount(
              fixture.account,
            );
            harness.server.beforeRequest = null;
            expect(await saving, isA<Success<Task>>());
            if (duringReport) {
              final pending = _singleTask(await repo.loadTasks());
              expect(pending.syncStatus, TaskSyncStatus.pendingUpdate);
              expect(pending.description, edit.description);
              expect(pending.etag, original.etag);
              expect(pending.conflictDraft, isNull);
              result = await harness.syncService.syncAccount(fixture.account);
            }
            final summary = (result as Success<TaskSyncSummary>).value;
            expect(summary.warnings.single.localId, blocked.localId);
            expect(summary.rejected, isEmpty);
            final (reopened, service) = harness.restartFromDisk();
            final review = _singleTask(await reopened.loadTasks());
            expect(review.syncStatus, TaskSyncStatus.syncConflict);
            expect(review.description, 'New notes');
            expect(review.conflictDraft?.description, edit.description);
            expect(review.conflictDraft?.title, edit.title);
            expect(review.conflictDraft?.etag, original.etag);
            expect(
              harness.server.requests.map((r) => r.method),
              everyElement(isIn(['PROPFIND', 'REPORT', 'GET'])),
            );
            await reopened.resolveTaskConflict(review, keepLocal: true);
            await sync(service, 1);
            await sync(service, 0);
            final body =
                fixture.remoteCollection.objects.values.single.calendarData;
            expect(body, contains('DESCRIPTION:Offline notes'));
            expect(body, contains('PRIORITY:1'));
            expect(body, contains('DTSTART;VALUE=DATE:20270119'));
          },
        );
      }

      test('Batch 6H explicit clears retain a server rename', () async {
        final task = await loadSeries('H07', 20, 3);
        final remote = fixture.remoteCollection;
        final repo = harness.taskRepository;
        final initial = repaired(task).replaceFirst(
          'DTSTART;VALUE=DATE:20270119',
          'DTSTART;VALUE=DATE:20270120',
        );
        remote.putObject(objectName: 'series.ics', calendarData: initial);
        await sync(harness.syncService, 0);
        final original = _singleTask(await repo.loadTasks());
        expect(original.description, 'New notes');
        expect(original.priority, 1);
        await repo.updateTask(
          original.copyWith(
            clearDescription: true,
            clearPriority: true,
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        );
        final fixed = remote.putObject(
          objectName: 'series.ics',
          calendarData: repaired(task).replaceFirst(task.title, 'Online title'),
        );
        await harness.syncService.syncAccount(fixture.account);
        final review = _singleTask(await repo.loadTasks());
        expect(review.syncStatus, TaskSyncStatus.syncConflict);
        expect(review.title, 'Online title');
        await repo.resolveTaskConflict(review, keepLocal: true);
        await sync(harness.syncService, 1);
        final body = remote.objects.values.single.calendarData;
        expect(body, contains('SUMMARY:Online title'));
        expect(body, isNot(contains('DESCRIPTION:')));
        expect(body, isNot(contains('PRIORITY:')));
        expect(body, contains('EXDATE;VALUE=DATE:20270119'));
        final puts = harness.server.requests.where((r) => r.method == 'PUT');
        expect(puts.single.headers['if-match'], fixed.etag);
      });

      test('Batch 6H adopt only after all edited fields match', () async {
        final original = await loadSeries('H07', 20, 3);
        final repo = harness.taskRepository;
        await repo.updateTask(
          original.copyWith(
            description: 'New notes',
            priority: 5,
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        );
        final body = repaired(original).replaceFirst(original.title, 'Online');
        final remote = fixture.remoteCollection;
        remote.putObject(objectName: 'series.ics', calendarData: body);
        await harness.syncService.syncAccount(fixture.account);
        final review = _singleTask(await repo.loadTasks());
        expect(review.conflictDraft?.priority, 5);
        remote.putObject(
          objectName: 'series.ics',
          calendarData: body.replaceFirst('PRIORITY:1', 'PRIORITY:5'),
        );
        await sync(harness.syncService, 0);
        final saved = _singleTask(await repo.loadTasks());
        expect(saved.syncStatus, TaskSyncStatus.synced);
        expect(saved.conflictDraft, isNull);
        expect(saved.title, 'Online');
        expect(saved.description, 'New notes');
        expect(saved.priority, 5);
        expect(saved.dueAt, DateTime.utc(2027, 1, 21));
        expect(harness.server.requests.any((r) => r.method == 'PUT'), isFalse);
      });

      test('Batch 6H a withdrawn correction keeps the review safe', () async {
        final original = await blockRename();
        final remote = fixture.remoteCollection;
        final repo = harness.taskRepository;
        remote.putObject(
          objectName: 'series.ics',
          calendarData: repaired(original),
        );
        await harness.syncService.syncAccount(fixture.account);
        final first = _singleTask(await repo.loadTasks());
        expect(first.conflictDraft?.title, 'H07 Renamed');
        remote.putObject(
          objectName: 'series.ics',
          calendarData: original.sourceCalendarData!,
        );
        await sync(harness.syncService, 0);
        final latest = _singleTask(await repo.loadTasks());
        expect(latest.etag, isNot(first.etag));
        expect(
          await repo.resolveTaskConflict(latest, keepLocal: true),
          isA<Failure<Task>>(),
        );
        final (reopened, service) = harness.restartFromDisk();
        await sync(service, 0);
        final review = _singleTask(await reopened.loadTasks());
        expect(review.conflictDraft?.title, 'H07 Renamed');
        await reopened.resolveTaskConflict(review, keepLocal: false);
        await sync(service, 0);
        expect(_singleTask(await reopened.loadTasks()).conflictDraft, isNull);
        expect(harness.server.requests.any((r) => r.method == 'PUT'), isFalse);
      });

      Future<Task> queueRecoveredTitle() async {
        final original = await blockRename();
        final remote = fixture.remoteCollection;
        final repo = harness.taskRepository;
        remote.putObject(
          objectName: 'series.ics',
          calendarData: repaired(original),
        );
        await harness.syncService.syncAccount(fixture.account);
        final first = _singleTask(await repo.loadTasks());
        final result = await repo.resolveTaskConflict(first, keepLocal: true);
        return (result as Success<Task>).value;
      }

      test('Batch 6H a second conflict preserves newer server fields', () async {
        final queued = await queueRecoveredTitle();
        final remote = fixture.remoteCollection;
        final latest = remote.putObject(
          objectName: 'series.ics',
          calendarData: queued.sourceCalendarData!
              .replaceFirst('New notes', 'Latest notes')
              .replaceFirst('PRIORITY:1', 'PRIORITY:5'),
        );
        await harness.syncService.syncAccount(fixture.account);
        final (reopened, service) = harness.restartFromDisk();
        final again = _singleTask(await reopened.loadTasks());
        expect(again.conflictDraft?.title, 'H07 Renamed');
        expect(again.etag, latest.etag);
        await reopened.resolveTaskConflict(again, keepLocal: true);
        await sync(service, 1);
        await sync(service, 0);
        final body = remote.objects.values.single.calendarData;
        expect(body, contains('SUMMARY:H07 Renamed'));
        expect(body, contains('DESCRIPTION:Latest notes'));
        expect(body, contains('PRIORITY:5'));
        final puts = harness.server.requests.where((r) => r.method == 'PUT');
        expect(puts.map((r) => r.headers['if-match']), [
          queued.etag,
          latest.etag,
        ]);
      });

      for (final lostOrder in [false, true]) {
        test(
          'Batch 6H a matching retry checks hidden details '
          '(lost sort order: $lostOrder)',
          () async {
            final queued = await queueRecoveredTitle();
            final remote = fixture.remoteCollection;
            final body = queued.sourceCalendarData!
                .replaceFirst('H07 Exclusion only', queued.title)
                .replaceFirst('New notes', 'Latest notes');
            final updated = lostOrder
                ? body.replaceFirst(RegExp(r'X-APPLE-SORT-ORDER:42\r?\n'), '')
                : body;
            expect(updated.contains('X-APPLE-SORT-ORDER'), !lostOrder);
            remote.putObject(objectName: 'series.ics', calendarData: updated);
            final result = await harness.syncService.syncAccount(fixture.account);
            final summary = (result as Success<TaskSyncSummary>).value;
            expect(summary.hasWarnings, lostOrder);
            final repo = harness.taskRepository;
            final saved = _singleTask(await repo.loadTasks());
            expect(saved.title, queued.title);
            expect(saved.description, 'Latest notes');
            expect(saved.conflictDraft != null, lostOrder);
            if (lostOrder) {
              expect(
                await repo.resolveTaskConflict(saved, keepLocal: true),
                isA<Failure<Task>>(),
              );
              expect(_singleTask(await repo.loadTasks()).conflictDraft, isNotNull);
            }
            expect(
              harness.server.requests.where((r) => r.method == 'PUT').single
                  .headers['if-match'],
              queued.etag,
            );
          },
        );
      }

      for (final deferred in [false, true]) {
        test(
          'the server already has the title (deferred: $deferred)',
          () async {
            final original = await blockRename();
            final remote = fixture.remoteCollection;
            final body = repaired(original);
            if (deferred) {
              remote.putObject(objectName: 'series.ics', calendarData: body);
              await harness.syncService.syncAccount(fixture.account);
            }
            remote.putObject(
              objectName: 'series.ics',
              calendarData: body.replaceFirst(original.title, 'H07 Renamed'),
            );
            await sync(harness.syncService, 0);
            final saved = _singleTask(await harness.taskRepository.loadTasks());
            expect(saved.syncStatus, TaskSyncStatus.synced);
            expect(saved.conflictDraft, isNull);
            expect(saved.title, 'H07 Renamed');
            expect(saved.dueAt, DateTime.utc(2027, 1, 21));
            expect(saved.description, 'New notes');
            expect(
              harness.server.requests.map((r) => r.method),
              everyElement(isIn(['PROPFIND', 'REPORT', 'GET'])),
            );
          },
        );
      }
    });
  });

  test(
    'D02 a competing rename cannot silently move the series anchor',
    () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      const dates = 'DTSTART;VALUE=DATE:20261216\r\nDUE;VALUE=DATE:20261217';
      const original =
          'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
          'UID:series\r\nSUMMARY:Original\r\n$dates\r\n'
          'RRULE:FREQ=DAILY;COUNT=3\r\nEXDATE;VALUE=DATE:20261216\r\n'
          'END:VTODO\r\nBEGIN:VTODO\r\nUID:series\r\n'
          'RECURRENCE-ID;VALUE=DATE:20261216\r\nSTATUS:COMPLETED\r\n'
          'COMPLETED:20261217T110000Z\r\nEND:VTODO\r\nEND:VCALENDAR\r\n';
      remote.addTask(objectName: 'series.ics', calendarData: original);
      await harness.syncService.syncAccount(fixture.account);
      final repo = harness.taskRepository;
      final task = _singleTask(await repo.loadTasks());
      expect(task.dueAt, DateTime.utc(2026, 12, 18));
      await repo.updateTask(
        task.copyWith(
          title: 'Renamed',
          syncStatus: TaskSyncStatus.pendingUpdate,
          clearLastSyncedAt: true,
        ),
      );
      final changed = remote.putObject(
        objectName: 'series.ics',
        calendarData: original
            .replaceFirst('Original', 'Renamed')
            .replaceFirst(
              dates,
              'DTSTART;VALUE=DATE:20261217\r\nDUE;VALUE=DATE:20261218',
            ),
      );
      final result = await harness.syncService.syncAccount(fixture.account);
      expect((result as Success<TaskSyncSummary>).value.hasWarnings, isTrue);
      final (reopened, sync) = harness.restartFromDisk();
      await sync.syncAccount(fixture.account);
      final latest = _singleTask(await reopened.loadTasks());
      expect(latest.dueAt, task.dueAt);
      expect(latest.conflictDraft?.sourceCalendarData, task.sourceCalendarData);
      expect(latest.conflictDraft?.title, latest.title);
      expect(remote.objects.values.single, same(changed));
    },
  );

  test(
    'C02 completes the next open day and keeps Betterbird history',
    () async {
      final fixture = await demoAccount();
      final repository = harness.taskRepository;
      const override =
          'BEGIN:VTODO\r\nUID:series\r\n'
          'RECURRENCE-ID;VALUE=DATE:20261216\r\n'
          'DTSTART;VALUE=DATE:20261216\r\nDUE;VALUE=DATE:20261217\r\n'
          'STATUS:COMPLETED\r\nCOMPLETED:20261217T110006Z\r\nEND:VTODO\r\n';
      fixture.remoteCollection.addTask(
        objectName: 'series.ics',
        calendarData:
            'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
            'UID:series\r\nSUMMARY:Series\r\nSTATUS:NEEDS-ACTION\r\n'
            'DTSTART;VALUE=DATE:20261216\r\nDUE;VALUE=DATE:20261217\r\n'
            'RRULE:FREQ=DAILY;COUNT=3\r\nEXDATE;VALUE=DATE:20261216\r\n'
            'END:VTODO\r\n${override}END:VCALENDAR\r\n',
      );
      await harness.syncService.syncAccount(fixture.account);
      final task = _taskByUid(await repository.loadTasks(), 'series');
      expect(task.dueAt, DateTime.utc(2026, 12, 18));
      final result = await setTaskCompletion(
        repository,
        task,
        completed: true,
        now: DateTime.utc(2026, 12, 18, 9),
      );
      expect(result, isA<Success<Task>>());
      for (final pushes in [2, 0]) {
        final sync = await harness.syncService.syncAccount(fixture.account);
        final summary = (sync as Success<TaskSyncSummary>).value;
        expect(summary.hasWarnings, isFalse);
        expect(summary.pushedChanges, pushes);
        final tasks =
            (await repository.loadTasks() as Success<List<Task>>).value;
        expect(tasks, hasLength(2));
        expect(tasks.singleWhere((t) => t.isCompleted).dueAt, task.dueAt);
        expect(
          tasks.singleWhere((t) => t.uid == 'series').dueAt,
          DateTime.utc(2026, 12, 19),
        );
        final data =
            fixture.remoteCollection.objects['series.ics']!.calendarData;
        expect(data, contains(override));
        expect(data, contains('RRULE:FREQ=DAILY;COUNT=3'));
        expect(data, contains('EXDATE;VALUE=DATE:20261216'));
        expect(data, contains('EXDATE;VALUE=DATE:20261217'));
        expect(data, contains('DUE;VALUE=DATE:20261217'));
      }
    },
  );

  test(
    'advancing keeps an existing due-relative alarm and its metadata',
    () async {
      final fixture = await demoAccount();
      final repository = harness.taskRepository;
      const alarm =
          'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Alert\r\n'
          'TRIGGER;RELATED=END:-PT15M\r\nX-ALARM-ID:keep\r\nEND:VALARM\r\n';
      fixture.remoteCollection.addTask(
        objectName: 'series.ics',
        calendarData:
            'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
            'UID:series\r\nSUMMARY:Series\r\nSTATUS:NEEDS-ACTION\r\n'
            'DTSTART:20261217T085959Z\r\nDUE:20261217T090000Z\r\n'
            'RRULE:FREQ=DAILY\r\n${alarm}END:VTODO\r\nEND:VCALENDAR\r\n',
      );
      await harness.syncService.syncAccount(fixture.account);
      final task = _taskByUid(await repository.loadTasks(), 'series');
      await setTaskCompletion(
        repository,
        task,
        completed: true,
        now: DateTime.utc(2026, 12, 17, 9),
      );
      final sync = await harness.syncService.syncAccount(fixture.account);
      expect((sync as Success<TaskSyncSummary>).value.pushedChanges, 2);
      final data = fixture.remoteCollection.objects['series.ics']!.calendarData;
      expect(data, contains(alarm));
      final saved = _taskByUid(await repository.loadTasks(), 'series');
      expect(saved.reminderAt, DateTime.utc(2026, 12, 18, 8, 45));
    },
  );

  for (final (renameFirst, remindersUploadedFirst) in [
    (true, false),
    (false, false),
    (false, true),
  ]) {
    test(
      'D05 concurrent Reminders completion '
      '(rename first: $renameFirst, Reminders uploaded first: $remindersUploadedFirst)',
      () async {
        final fixture = await demoAccount();
        final repository = harness.taskRepository;
        final remote = fixture.remoteCollection;
        final objects = remote.objects;
        const uid = 'timed-series';
        const zone = 'TZID=Australia/Perth';

        Future<void> sync(int pushes) async {
          final result = await harness.syncService.syncAccount(fixture.account);
          final summary = (result as Success<TaskSyncSummary>).value;
          expect(summary.rejected.map((w) => w.message), isEmpty);
          expect(summary.warnings.map((w) => w.message), isEmpty);
          expect(summary.pushedChanges, pushes);
        }

        Future<Task> active(int day) async {
          final rows =
              (await repository.loadTasks() as Success<List<Task>>).value;
          final task = rows.singleWhere((t) => !t.isCompleted);
          expect(task.uid, uid);
          expect(task.recurrenceRule, 'FREQ=DAILY');
          // Perth 09:00 due, 08:45 reminder.
          expect(task.dueAt, DateTime.utc(2026, 12, day, 1));
          expect(task.reminderAt, DateTime.utc(2026, 12, day, 0, 45));
          return task;
        }

        Future<void> tick(Task task, DateTime now) async {
          final result = await setTaskCompletion(
            repository,
            task,
            completed: true,
            now: now,
          );
          expect(result, isA<Success<Task>>());
        }

        await repository.createTask(
          _localTask(
            localId: 'draft',
            accountId: fixture.account.accountId,
            collectionId: fixture.collection.collectionId,
            uid: uid,
            title: 'D05',
            now: DateTime.utc(2026, 12, 17),
            dueAt: DateTime.utc(2026, 12, 18, 1),
            reminderAt: DateTime.utc(2026, 12, 18, 0, 45),
            recurrenceRule: 'FREQ=DAILY',
          ),
        );
        await sync(1);
        final path = objects.keys.single;
        await tick(await active(18), DateTime.utc(2026, 12, 17, 14, 39, 14));
        if (!remindersUploadedFirst) await sync(2);
        await active(19);

        // A second client also completed 18 December from its stale view.
        // Its separate history UID is not evidence to delete either resource.
        final other = remote.putObject(
          objectName: 'reminders-done.ics',
          calendarData: _vtodo(
            uid: 'reminders-done',
            summary: 'D05',
            status: 'COMPLETED',
            completedAt: '20261217T143939Z',
            customProperties: const [
              'DTSTART;$zone:20261218T090000',
              'DUE;$zone:20261218T090000',
            ],
          ),
        );
        final advanced = remote.putObject(
          objectName: path,
          calendarData: _vtodo(
            uid: uid,
            summary: 'D05',
            customProperties: const [
              'DTSTART;$zone:20261219T090000',
              'DUE;$zone:20261219T090000',
              'RRULE:FREQ=DAILY',
              'BEGIN:VALARM',
              'ACTION:DISPLAY',
              'DESCRIPTION:Leave soon',
              'TRIGGER:-PT15M',
              'X-WR-ALARMUID:preserve-me',
              'END:VALARM',
            ],
          ),
        );
        // If Reminders uploaded first, Orlin's master PUT gets 412. Its own
        // new history still has a distinct identity and must be preserved.
        if (remindersUploadedFirst) await sync(1);
        expect(objects[path], same(advanced));
        final first = objects.values.singleWhere(
          (o) => o.objectName != path && o.objectName != other.objectName,
        );
        final requests = harness.server.requests..clear();
        await sync(0);
        await sync(0);
        final series = await active(19);
        expect(series.sourceCalendarData, contains('TRIGGER:-PT15M'));
        expect(requests.where((r) => r.method == 'PUT'), isEmpty);
        final loaded =
            (await repository.loadTasks() as Success<List<Task>>).value;
        final history = loaded.where((task) => task.isCompleted);
        expect(history.map((task) => task.uid).toSet(), hasLength(2));
        for (final task in history) {
          expect(task.title, 'D05');
          expect(task.dueAt, DateTime.utc(2026, 12, 18, 1));
        }

        void checkMaster(int day) {
          final data = objects[path]!.calendarData;
          expect(data, contains('DTSTART;$zone:202612${day}T085959'));
          expect(data, contains('DUE;$zone:202612${day}T090000'));
          expect(data, contains('TRIGGER;RELATED=END:-PT15M'));
          expect(data, contains('ACTION:DISPLAY'));
          expect(data, contains('DESCRIPTION:Leave soon'));
          expect(data, contains('X-WR-ALARMUID:preserve-me'));
          expect('BEGIN:VALARM'.allMatches(data), hasLength(1));
        }

        if (renameFirst) {
          await repository.updateTask(
            series.copyWith(
              title: 'Renamed',
              syncStatus: TaskSyncStatus.pendingUpdate,
              clearLastSyncedAt: true,
            ),
          );
          await sync(1);
          checkMaster(19);
        }
        final before = await active(19);
        final count = requests.length;
        await tick(before, DateTime.utc(2026, 12, 19, 1));
        expect(requests, hasLength(count));
        expect((await active(20)).syncStatus, TaskSyncStatus.pendingUpdate);
        await sync(2);
        remote.bumpVersion();
        await sync(0);
        await sync(0);
        checkMaster(20);
        expect((await active(20)).title, renameFirst ? 'Renamed' : 'D05');
        expect(requests.where((r) => r.method == 'DELETE'), isEmpty);
        expect(
          requests.where((r) => r.method == 'PUT'),
          hasLength(renameFirst ? 3 : 2),
        );
        expect(objects, hasLength(4));
        expect(objects[first.objectName], same(first));
        expect(objects[other.objectName], same(other));
        final rows =
            (await repository.loadTasks() as Success<List<Task>>).value;
        expect(rows.map((t) => t.uid).toSet(), hasLength(4));
        expect(
          rows.every((t) => t.syncStatus == TaskSyncStatus.synced),
          isTrue,
        );
        expect(
          rows.where((t) => t.isCompleted).map((t) => t.dueAt),
          unorderedEquals([
            DateTime.utc(2026, 12, 18, 1),
            DateTime.utc(2026, 12, 18, 1),
            DateTime.utc(2026, 12, 19, 1),
          ]),
        );
      },
    );
  }

  test(
    'H02 Reminders replaces the Perth baseline on concurrent completion',
    () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      final repository = harness.taskRepository;
      const uid = 'h02';
      final due = DateTime.utc(2026, 12, 26, 1);
      const early = Duration(minutes: 15);
      await repository.createTask(
        _localTask(
          localId: 'offline',
          accountId: fixture.account.accountId,
          collectionId: fixture.collection.collectionId,
          uid: uid,
          title: 'H02',
          now: DateTime.utc(2026, 12, 25),
          dueAt: due,
          reminderAt: due.subtract(early),
          recurrenceRule: 'FREQ=DAILY',
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      final original = _singleTask(await repository.loadTasks());
      expect(original.sourceCalendarData, contains('DTSTART:19700101T000000'));
      await setTaskCompletion(
        repository,
        original,
        completed: true,
        now: DateTime.utc(2026, 12, 25, 6, 4, 35),
      );
      final pending = harness.database.raw.select(
        'SELECT * FROM tasks WHERE uid = ?',
        [uid],
      ).single;
      final snapshot = jsonEncode(Map<String, Object?>.from(pending));
      final path = remote.objects.keys.single;
      const perth =
          'BEGIN:VTIMEZONE\nTZID:Australia/Perth\nBEGIN:STANDARD\n'
          'DTSTART:20090329T030000\nTZNAME:AWST\nTZOFFSETFROM:+0900\n'
          'TZOFFSETTO:+0800\nEND:STANDARD\nEND:VTIMEZONE\n';
      String fromReminders(int day, {required bool done}) => _vtodo(
        uid: done ? 'ios-done' : uid,
        summary: 'H02',
        status: done ? 'COMPLETED' : 'NEEDS-ACTION',
        completedAt: done ? '20261225T060445Z' : null,
        customProperties: [
          'DTSTART;TZID=Australia/Perth:202612${day}T090000',
          'DUE;TZID=Australia/Perth:202612${day}T090000',
          if (!done) 'RRULE:FREQ=DAILY',
          'BEGIN:VALARM',
          'ACTION:DISPLAY',
          'DESCRIPTION:Reminder',
          'TRIGGER:-PT15M',
          'X-WR-ALARMUID:keep',
          'END:VALARM',
        ],
      ).replaceFirst('BEGIN:VTODO', '${perth}BEGIN:VTODO');
      remote.putObject(
        objectName: 'ios-done.ics',
        calendarData: fromReminders(26, done: true),
      );
      final advanced = remote.putObject(
        objectName: path,
        calendarData: fromReminders(27, done: false),
      );
      Future<void> check(SqliteTaskRepository repo) async {
        final rows = (await repo.loadTasks() as Success<List<Task>>).value;
        final active = rows.singleWhere((t) => !t.isCompleted);
        expect(active.syncStatus, TaskSyncStatus.synced);
        expect(active.conflictDraft, isNull);
        expect(active.pendingRepeatStart, isNull);
        expect(active.dueAt, due.add(const Duration(days: 1)));
        expect(active.reminderAt, active.dueAt!.subtract(early));
        expect(active.sourceCalendarData, contains('DTSTART:20090329T030000'));
        expect(active.sourceCalendarData, contains('X-WR-ALARMUID:keep'));
        expect(rows.where((t) => t.isCompleted).map((t) => t.dueAt), [
          due,
          due,
        ]);
        expect(remote.objects[path], same(advanced));
        expect(remote.objects, hasLength(3));
      }

      final result = await harness.syncService.syncAccount(fixture.account);
      await check(repository);
      expect((result as Success<TaskSyncSummary>).value.hasWarnings, isFalse);

      // Simulate the matching review left by an earlier build. Recheck it
      // against a fresh server read even though the collection token is unchanged.
      harness.database.raw.execute(
        "UPDATE tasks SET sync_status = 'syncConflict', conflict_data = ? WHERE uid = ?",
        [snapshot, uid],
      );
      final (reopened, sync) = harness.restartFromDisk();
      final requests = harness.server.requests..clear();
      for (var i = 0; i < 2; i++) {
        final next = await sync.syncAccount(fixture.account);
        expect((next as Success<TaskSyncSummary>).value.hasWarnings, isFalse);
        await check(reopened);
      }
      expect(requests.where((r) => r.method == 'REPORT'), isNotEmpty);
      expect(
        requests.where((r) => r.method == 'PUT' || r.method == 'DELETE'),
        isEmpty,
      );
    },
  );

  group('C03 daily completion', () {
    late _AccountFixture fixture;
    late SqliteTaskRepository repository;
    const uid = 'daily';
    late String masterName;

    Future<TaskSyncSummary> sync() async {
      final result = await harness.syncService.syncAccount(fixture.account);
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.hasWarnings, isFalse);
      return summary;
    }

    setUp(() async {
      fixture = await demoAccount();
      repository = harness.taskRepository;
      await repository.createTask(
        _localTask(
          localId: 'draft',
          accountId: fixture.account.accountId,
          collectionId: fixture.collection.collectionId,
          uid: uid,
          title: 'Three daily occurrences',
          now: DateTime.utc(2026, 12, 16),
          dueAt: DateTime.utc(2026, 12, 17),
          recurrenceRule: 'FREQ=DAILY;COUNT=3',
        ).copyWith(dueIsDateOnly: true),
      );
      expect((await sync()).pushedChanges, 1);
      masterName = fixture.remoteCollection.objects.keys.single;
      final data = fixture.remoteCollection.objects[masterName]!.calendarData;
      expect(data, contains('DTSTART;VALUE=DATE:20261216'));
      expect(data, contains('DUE;VALUE=DATE:20261217'));
      expect(data, contains('RRULE:FREQ=DAILY;COUNT=3'));
    });

    Future<Task> completeOffline(int day) async {
      final series = _taskByUid(await repository.loadTasks(), uid);
      expect(series.dueAt, DateTime.utc(2026, 12, day));
      expect(series.isCompleted, isFalse);
      harness.server.requests.clear();
      final result = await setTaskCompletion(
        repository,
        series,
        completed: true,
        now: DateTime.utc(2026, 12, day, 9),
      );
      expect(result, isA<Success<Task>>());
      expect(harness.server.requests, isEmpty);
      return series;
    }

    test(
      'sync advances once per tap and preserves all three completions',
      () async {
        final objects = fixture.remoteCollection.objects;
        final history = <int, String>{};
        for (var day = 17; day <= 19; day++) {
          final previous = await completeOffline(day);
          final finalDay = day == 19;
          final pending =
              (await repository.loadPendingSyncTasks() as Success<List<Task>>)
                  .value;
          expect(pending, hasLength(finalDay ? 1 : 2));
          final master = pending.singleWhere((task) => task.uid == uid);
          expect(master.syncStatus, TaskSyncStatus.pendingUpdate);
          expect(master.etag, previous.etag);
          expect(master.isCompleted, finalDay);
          if (!finalDay) {
            final done = pending.singleWhere((task) => task.uid != uid);
            expect(done.syncStatus, TaskSyncStatus.pendingCreate);
            expect(done.remoteUri, isNull);
            expect(done.isCompleted, isTrue);
            expect(done.dueAt, previous.dueAt);
            expect(done.recurrenceRule, isNull);
            history[day] = done.uid;
          }

          expect((await sync()).pushedChanges, pending.length);
          expect((await sync()).pushedChanges, 0);
          final puts = harness.server.requests.where((r) => r.method == 'PUT');
          expect(puts, hasLength(pending.length));
          final update = puts.singleWhere(
            (r) => r.path == previous.remoteUri!.path,
          );
          expect(update.headers['if-match'], previous.etag);
          if (!finalDay) {
            final create = puts.singleWhere((r) => r != update);
            expect(create.headers['if-none-match'], '*');
          }

          expect(objects, hasLength(history.length + 1));
          final data = objects[masterName]!.calendarData;
          final due = finalDay ? day : day + 1;
          expect(data, contains('UID:daily\r\n'));
          expect(data, contains('DTSTART;VALUE=DATE:202612${due - 1}'));
          expect(data, contains('DUE;VALUE=DATE:202612$due'));
          if (finalDay) {
            expect(data, contains('STATUS:COMPLETED'));
            expect(data, contains('COMPLETED:20261219T090000Z'));
          } else {
            expect(data, contains('STATUS:NEEDS-ACTION'));
            expect(data, contains('RRULE:FREQ=DAILY;COUNT=${19 - day}'));
            expect(data, isNot(contains('COMPLETED:')));
          }
          for (final entry in history.entries) {
            final copy = _objectByUid(
              fixture.remoteCollection,
              entry.value,
            ).calendarData;
            expect(copy, contains('UID:${entry.value}\r\n'));
            expect(copy, contains('DUE;VALUE=DATE:202612${entry.key}'));
            expect(copy, contains('STATUS:COMPLETED'));
            expect(copy, contains('COMPLETED:202612${entry.key}T090000Z'));
            expect(copy, isNot(contains('RRULE:')));
          }
          final saved =
              (await repository.loadTasks() as Success<List<Task>>).value;
          expect(
            saved.map((t) => t.uid),
            unorderedEquals([uid, ...history.values]),
          );
          expect(
            saved.every((t) => t.syncStatus == TaskSyncStatus.synced),
            isTrue,
          );
          expect(saved.where((t) => t.isCompleted), hasLength(day - 16));
          expect(
            saved.singleWhere((t) => t.uid == uid).pendingRepeatStart,
            isNull,
          );
        }
      },
    );

    test('reopening a synced copy leaves the daily series untouched', () async {
      await completeOffline(17);
      await sync();
      final objects = fixture.remoteCollection.objects;
      final advanced = objects[masterName]!;
      final tasks = (await repository.loadTasks() as Success<List<Task>>).value;
      final copy = tasks.singleWhere((task) => task.isCompleted);
      expect(
        await setTaskCompletion(
          repository,
          copy,
          completed: false,
          now: DateTime.utc(2026, 12, 18),
        ),
        isA<Success<Task>>(),
      );
      expect((await sync()).pushedChanges, 1);
      fixture.remoteCollection.bumpVersion();
      expect((await sync()).pushedChanges, 0);
      final reopened = _taskByUid(await repository.loadTasks(), copy.uid);
      expect(reopened.isCompleted, isFalse);
      expect(reopened.recurrenceRule, isNull);
      expect(reopened.dueAt, copy.dueAt);
      expect(objects[masterName], same(advanced));
      expect(objects, hasLength(2));
    });

    test(
      'D05 two Orlin devices complete the same day 25 seconds apart',
      () async {
        final database = AppDatabase.inMemory();
        addTearDown(database.close);
        final client = harness.server.createClient();
        addTearDown(client.close);
        final other = SqliteTaskRepository(database: database);
        await SqliteAccountRepository(database: database)
            .saveAccount(fixture.account);
        await other.saveRemoteSnapshot(
          collections: [fixture.collection],
          tasks: const [],
        );
        final service = TaskSyncService(
          taskRepository: other,
          calDavService: HttpCalDavDiscoveryService(
            client: client,
            localTimeZoneId: 'Australia/Perth',
          ),
          credentialStore: harness.credentialStore,
        );
        Future<void> syncOther() async {
          final result = await service.syncAccount(fixture.account);
          expect(
            (result as Success<TaskSyncSummary>).value.hasWarnings,
            isFalse,
          );
        }

        await syncOther();
        final before = await completeOffline(17);
        final second = _taskByUid(await other.loadTasks(), uid);
        expect(second.etag, before.etag);
        expect(
          await setTaskCompletion(
            other,
            second,
            completed: true,
            now: DateTime.utc(2026, 12, 17, 9, 0, 25),
          ),
          isA<Success<Task>>(),
        );
        expect(harness.server.requests, isEmpty);
        await sync();
        final remote = fixture.remoteCollection.objects;
        final tags = remote.map((name, object) => MapEntry(name, object.etag));
        harness.server.requests.clear();
        await syncOther();
        final puts = harness.server.requests.where((r) => r.method == 'PUT');
        expect(
          puts.map((r) => r.headers['if-match'] ?? r.headers['if-none-match']),
          unorderedEquals([before.etag, '*']),
        );
        harness.server.requests.clear();
        for (var i = 0; i < 2; i++) {
          await sync();
          await syncOther();
        }
        expect(
          harness.server.requests.where(
            (r) => const {'PUT', 'DELETE'}.contains(r.method),
          ),
          isEmpty,
        );
        expect(remote.map((name, object) => MapEntry(name, object.etag)), tags);
        expect(remote, hasLength(2));
        for (final device in [repository, other]) {
          final tasks = (await device.loadTasks() as Success<List<Task>>).value;
          expect(tasks, hasLength(2));
          expect(
            tasks.every(
              (t) =>
                  t.syncStatus == TaskSyncStatus.synced &&
                  t.conflictDraft == null,
            ),
            isTrue,
          );
          final done = tasks.singleWhere((t) => t.isCompleted);
          expect(done.dueAt, before.dueAt);
          expect(done.completedAt, DateTime.utc(2026, 12, 17, 9));
          expect(
            tasks.singleWhere((t) => !t.isCompleted).dueAt,
            DateTime.utc(2026, 12, 18),
          );
        }
      },
    );

    for (final (seconds, edited) in [(0, false), (25, false), (25, true)]) {
      test(
        'D05 retry checks cached history ($seconds seconds apart, edited: $edited)',
        () async {
          await completeOffline(17);
          final pending =
              (await repository.loadPendingSyncTasks() as Success<List<Task>>)
                  .value;
          final history = pending.singleWhere((t) => t.isCompleted);
          await sync();
          // Older caches could contain both a paused local create and the
          // copy downloaded in a subsequent REPORT, under different local IDs.
          final timestamp = history.createdAt.add(Duration(seconds: seconds));
          await repository.createTask(
            history.copyWith(
              title: edited ? 'Local edit' : history.title,
              createdAt: timestamp,
              completedAt: timestamp,
              updatedAt: timestamp,
              storageBlocked: true,
            ),
          );
          expect(
            (await repository.loadTasks() as Success<List<Task>>).value,
            hasLength(3),
          );
          final objects = fixture.remoteCollection.objects;
          if (seconds != 0) {
            // Another client refreshed the resource since it was cached.
            final name = calDavCreateFileName(history);
            fixture.remoteCollection.putObject(
              objectName: name,
              calendarData: objects[name]!.calendarData,
            );
          }
          final etags = objects.map(
            (name, object) => MapEntry(name, object.etag),
          );
          final (reopened, service) = harness.restartFromDisk();
          harness.server.requests.clear();
          final retry = await service.syncAccount(fixture.account);
          expect(retry, isA<Success<TaskSyncSummary>>());
          expect((retry as Success<TaskSyncSummary>).value.hasWarnings, edited);
          await service.syncAccount(fixture.account);
          final rows =
              (await reopened.loadTasks() as Success<List<Task>>).value;
          expect(rows, hasLength(2));
          final done = rows.singleWhere((t) => t.isCompleted);
          expect(done.completedAt, history.completedAt);
          expect(done.title, history.title);
          expect(
            done.syncStatus,
            edited ? TaskSyncStatus.syncConflict : TaskSyncStatus.synced,
          );
          expect(done.conflictDraft?.title, edited ? 'Local edit' : null);
          expect(
            objects.map((name, object) => MapEntry(name, object.etag)),
            etags,
          );
          final writes = harness.server.requests.where(
            (r) => ['PUT', 'DELETE'].contains(r.method),
          );
          expect(writes.single.headers['if-none-match'], '*');
        },
      );
    }

    test(
      'D05 a cached history row with its own edit cannot be replaced',
      () async {
        await completeOffline(17);
        final pending =
            (await repository.loadPendingSyncTasks() as Success<List<Task>>)
                .value;
        final history = pending.singleWhere((t) => t.isCompleted);
        await sync();
        final uploaded = _taskByUid(await repository.loadTasks(), history.uid);
        await repository.createTask(history.copyWith(storageBlocked: true));
        await repository.updateTask(
          uploaded.copyWith(
            title: 'Keep this pending edit',
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        );
        final result = await repository.applyUploadedTask(
          submitted: history,
          uploaded: uploaded,
        );
        expect(result, isA<Failure<Task>>());
        final (reopened, _) = harness.restartFromDisk();
        final rows =
            (await reopened.loadPendingSyncTasks() as Success<List<Task>>)
                .value;
        expect(rows, hasLength(2));
        expect(
          rows.singleWhere((t) => t.localId == history.localId).storageBlocked,
          isTrue,
        );
        expect(
          rows.singleWhere((t) => t.localId == uploaded.localId).title,
          'Keep this pending edit',
        );
      },
    );

    for (final status in [507, 403]) {
      test(
        'D05 a fresh matching history copy resolves HTTP $status without a second upload',
        () async {
          await completeOffline(17);
          final remote = fixture.remoteCollection;
          final pending =
              (await repository.loadPendingSyncTasks() as Success<List<Task>>)
                  .value;
          final history = pending.singleWhere((t) => t.isCompleted);
          final name = calDavCreateFileName(history);
          final path = '${remote.path}$name';
          harness.server.beforeRequest = (request) {
            if (request.method != 'PUT' || request.path != path) return;
            harness.server.fail(method: 'PUT', path: path, statusCode: status);
            // A second Orlin device uploaded this occurrence while our PUT failed.
            remote.putObject(
              objectName: name,
              calendarData: request.body.replaceAll(
                '20261217T090000Z',
                '20261217T090025Z',
              ),
            );
          };
          final result = await harness.syncService.syncAccount(fixture.account);
          expect(result, isA<Success<TaskSyncSummary>>());
          expect(
            (result as Success<TaskSyncSummary>).value.hasWarnings,
            isFalse,
          );
          harness.server.beforeRequest = null;
          harness.server.clearFailures();
          final first = remote.objects[name]!;
          final initial =
              (await repository.loadTasks() as Success<List<Task>>).value;
          final (reopened, syncService) = harness.restartFromDisk();
          harness.server.requests.clear();
          for (var i = 0; i < 2; i++) {
            final retry = await syncService.syncAccount(fixture.account);
            expect(retry, isA<Success<TaskSyncSummary>>());
            expect(
              (retry as Success<TaskSyncSummary>).value.hasWarnings,
              isFalse,
            );
            final rows =
                (await reopened.loadTasks() as Success<List<Task>>).value;
            expect(rows, hasLength(2));
            expect(
              rows.singleWhere((t) => !t.isCompleted).dueAt,
              DateTime.utc(2026, 12, 18),
            );
            final done = rows.singleWhere((t) => t.isCompleted);
            expect(done.completedAt, DateTime.utc(2026, 12, 17, 9, 0, 25));
            expect(done.conflictDraft, isNull);
            expect(done.syncStatus, TaskSyncStatus.synced);
            expect(remote.objects[name], same(first));
          }
          expect(initial, hasLength(2));
          expect(
            harness.server.requests.where(
              (r) => ['PUT', 'DELETE'].contains(r.method),
            ),
            isEmpty,
          );
        },
      );
    }

    test(
      'keeping a conflicting master allows retry without new history',
      () async {
        await completeOffline(17);
        final remote = fixture.remoteCollection;
        final original = remote.objects[masterName]!.calendarData;
        remote.putObject(
          objectName: masterName,
          calendarData: original.replaceFirst('SUMMARY:', 'SUMMARY:Edited '),
        );
        final failed = await harness.syncService.syncAccount(fixture.account);
        expect((failed as Success<TaskSyncSummary>).value.hasWarnings, isTrue);
        final conflict = _taskByUid(await repository.loadTasks(), uid);
        expect(conflict.conflictDraft, isNotNull);
        final done = remote.objects.keys.singleWhere(
          (key) => key != masterName,
        );
        final tag = remote.objects[done]!.etag;
        await repository.resolveTaskConflict(conflict, keepLocal: false);
        await completeOffline(17);
        expect((await sync()).pushedChanges, 1);
        expect(remote.objects, hasLength(2));
        expect(remote.objects[done]!.etag, tag);
        expect(
          _taskByUid(await repository.loadTasks(), uid).dueAt,
          DateTime.utc(2026, 12, 18),
        );
      },
    );

    for (final changed in [false, true]) {
      test('lost history PUT response with server edit = $changed', () async {
        await completeOffline(17);
        final remote = fixture.remoteCollection;
        final pending =
            (await repository.loadPendingSyncTasks() as Success<List<Task>>)
                .value;
        final history = pending.singleWhere((t) => t.isCompleted);
        final name = calDavCreateFileName(history);
        harness.server.beforeRequest = (request) {
          if (request.method != 'PUT' ||
              request.path != '${remote.path}$name') {
            return;
          }
          harness.server.fail(
            method: 'PUT',
            path: request.path,
            statusCode: 504,
          );
          remote.putObject(
            objectName: name,
            calendarData: changed
                ? request.body.replaceFirst('SUMMARY:', 'SUMMARY:Edited ')
                : request.body,
          );
        };
        expect(
          await harness.syncService.syncAccount(fixture.account),
          isA<Failure<TaskSyncSummary>>(),
        );
        harness.server.beforeRequest = null;
        harness.server.clearFailures();
        final applied = remote.objects[name]!;
        final retry = await harness.syncService.syncAccount(fixture.account);
        expect((retry as Success<TaskSyncSummary>).value.hasWarnings, changed);
        expect(remote.objects, hasLength(2));
        expect(remote.objects[name]!.etag, applied.etag);
        final saved = _taskByUid(await repository.loadTasks(), history.uid);
        expect(saved.conflictDraft != null, changed);
        expect(saved.isCompleted, isTrue);
        expect(
          _taskByUid(await repository.loadTasks(), uid).dueAt,
          DateTime.utc(2026, 12, 18),
        );
      });
    }

    test('a lost series PUT response cannot advance a second time', () async {
      final previous = await completeOffline(17);
      final remote = fixture.remoteCollection;
      final path = previous.remoteUri!.path;
      // The origin stored the update, but its gateway timed out replying.
      harness.server.fail(method: 'PUT', path: path, statusCode: 504);
      harness.server.beforeRequest = (request) {
        if (request.method == 'PUT' && request.path == path) {
          remote.putObject(objectName: masterName, calendarData: request.body);
        }
      };
      expect(
        await harness.syncService.syncAccount(fixture.account),
        isA<Failure<TaskSyncSummary>>(),
      );
      harness.server.beforeRequest = null;
      harness.server.clearFailures();
      final applied = remote.objects[masterName]!;
      expect(applied.calendarData, contains('DUE;VALUE=DATE:20261218'));
      expect(applied.calendarData, contains('RRULE:FREQ=DAILY;COUNT=2'));

      await sync();
      expect((await sync()).pushedChanges, 0);
      expect(remote.objects, hasLength(2));
      expect(remote.objects[masterName]!.etag, applied.etag);
      final saved = (await repository.loadTasks() as Success<List<Task>>).value;
      expect(saved, hasLength(2));
      expect(saved.every((t) => t.syncStatus == TaskSyncStatus.synced), isTrue);
      expect(
        saved.singleWhere((t) => !t.isCompleted).dueAt,
        DateTime.utc(2026, 12, 18),
      );
      expect(
        saved.singleWhere((t) => t.isCompleted).dueAt,
        DateTime.utc(2026, 12, 17),
      );
    });
  });

  test(
    'a repeat without a deadline keeps its chosen start across sync',
    () async {
      final fixture = await demoAccount();
      final firstDay = DateTime.utc(2026, 12, 17);
      final draft = _localTask(
        localId: 'draft',
        accountId: fixture.account.accountId,
        collectionId: fixture.collection.collectionId,
        uid: 'repeat',
        title: 'Test Recurring',
        now: DateTime.utc(2026, 12, 13, 18),
        recurrenceRule: 'FREQ=DAILY',
      ).copyWith(repeatStartDate: firstDay);
      await harness.taskRepository.createTask(draft);
      expect(
        _singleTask(await harness.taskRepository.loadTasks()).repeatStartDate,
        firstDay,
      );
      final sync = await harness.syncService.syncAccount(fixture.account);
      expect((sync as Success<TaskSyncSummary>).value.pushedChanges, 1);
      final object = fixture.remoteCollection.objects.values.single;
      final remote = object.calendarData;
      expect(remote, contains('DTSTART;VALUE=DATE:20261217'));
      expect(remote, contains('RRULE:FREQ=DAILY'));
      expect(remote, isNot(contains('DUE')));
      fixture.remoteCollection.putObject(
        objectName: object.objectName,
        calendarData: remote.replaceFirst(
          'Test Recurring',
          'Renamed elsewhere',
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      final read = _singleTask(await harness.taskRepository.loadTasks());
      expect(read.title, 'Renamed elsewhere');
      expect(read.dueAt, isNull);
      expect(read.repeatStartDate, firstDay);
    },
  );

  test(
    'an unanchored legacy repeat cannot block another queued task',
    () async {
      final fixture = await demoAccount();
      for (final uid in ['a', 'b']) {
        await harness.taskRepository.createTask(
          _localTask(
            localId: uid,
            accountId: fixture.account.accountId,
            collectionId: fixture.collection.collectionId,
            uid: uid,
            title: uid,
            now: DateTime.utc(2026, 12, 13),
            recurrenceRule: uid == 'a' ? 'FREQ=DAILY' : null,
          ),
        );
      }
      final result = await harness.syncService.syncAccount(fixture.account);
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.rejected.single.message, contains('due date'));
      expect(summary.pushedChanges, 1);
      expect(
        fixture.remoteCollection.objects.values.single.calendarData,
        contains('UID:b\r\n'),
      );
      final draft = _taskByUid(await harness.taskRepository.loadTasks(), 'a');
      expect(draft.syncStatus, TaskSyncStatus.syncError);
      await harness.taskRepository.updateTask(
        draft.copyWith(
          syncStatus: draft.syncStatusAfterEdit,
          dueAt: DateTime.utc(2026, 12, 17),
          dueIsDateOnly: true,
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      final data = _objectByUid(fixture.remoteCollection, 'a').calendarData;
      expect(data, contains('DTSTART;VALUE=DATE:20261216'));
      expect(data, contains('DUE;VALUE=DATE:20261217'));
      expect(data, contains('RRULE:FREQ=DAILY'));
    },
  );

  test('an ambiguous repeat stays local while a valid repeat syncs', () async {
    final fixture = await demoAccount();
    final due = DateTime.utc(2026, 12, 17, 1);
    for (final uid in ['invalid', 'valid']) {
      await harness.taskRepository.createTask(
        _localTask(
          localId: uid,
          accountId: fixture.account.accountId,
          collectionId: fixture.collection.collectionId,
          uid: uid,
          title: uid,
          now: DateTime.utc(2026, 12, 13),
          dueAt: due,
          recurrenceRule: uid == 'invalid'
              ? 'FREQ=DAILY;UNTIL=20261231;COUNT=3'
              : 'UNTIL=20261231;FREQ=DAILY',
        ),
      );
    }
    final sync = await harness.syncService.syncAccount(fixture.account);
    final summary = (sync as Success<TaskSyncSummary>).value;
    expect(summary.rejected.single.message, invalidTaskSchedule.message);
    expect(summary.pushedChanges, 1);
    final object = fixture.remoteCollection.objects.values.single;
    expect(object.calendarData, contains('UID:valid\r\n'));
    final tasks = await harness.taskRepository.loadTasks();
    final rejected = _taskByUid(tasks, 'invalid');
    expect(rejected.syncStatus, TaskSyncStatus.syncError);
    expect(rejected.recurrenceRule, 'FREQ=DAILY;UNTIL=20261231;COUNT=3');
    final saved = _taskByUid(tasks, 'valid');
    expect(saved.recurrenceRule, 'FREQ=DAILY;UNTIL=20261231T155959Z');
    expect(saved.dueAt, due);
    final next = await harness.syncService.syncAccount(fixture.account);
    expect((next as Success<TaskSyncSummary>).value.pushedChanges, 0);
    expect(fixture.remoteCollection.objects.values.single, same(object));
  });

  test(
    'an earlier server clock or missing LAST-MODIFIED cannot hide a new ETag',
    () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      const uid = 'clock';
      remote.addTask(
        objectName: 'clock.ics',
        calendarData: _vtodo(uid: uid, summary: 'Before'),
      );
      await harness.syncService.syncAccount(fixture.account);
      for (final stamp in ['LAST-MODIFIED:20200101T000000Z', '']) {
        final title = stamp.isEmpty ? 'Missing timestamp' : 'Older timestamp';
        remote.putObject(
          objectName: 'clock.ics',
          calendarData: _vtodo(
            uid: uid,
            summary: title,
          ).replaceFirst('LAST-MODIFIED:20260624T100000Z', stamp),
        );
        expect(
          await harness.syncService.syncAccount(fixture.account),
          isA<Success<TaskSyncSummary>>(),
        );
        final next = await harness.syncService.syncAccount(fixture.account);
        expect((next as Success<TaskSyncSummary>).value.refreshedLists, 0);
        final task = _singleTask(await harness.taskRepository.loadTasks());
        expect(task.title, title);
        expect(task.etag, remote.objects['clock.ics']!.etag);
      }
    },
  );

  for (final (status, remove) in [
    (404, false),
    (404, true),
    (507, false),
    (507, true),
  ]) {
    test(
      'HTTP $status on a draft preserves a newer ${remove ? "deletion" : "edit"}',
      () async {
        final fixture = await demoAccount();
        final repository = harness.taskRepository;
        final draft = _localTask(
          localId: 'obsolete',
          accountId: fixture.account.accountId,
          collectionId: fixture.collection.collectionId,
          uid: 'rejected',
          title: 'Before',
          now: DateTime.utc(2026),
        );
        await repository.createTask(draft);
        harness.server.fail(
          method: 'PUT',
          path:
              '${fixture.remoteCollection.path}${calDavCreateFileName(draft)}',
          statusCode: status,
        );
        final sync = TaskSyncService(
          taskRepository: repository,
          credentialStore: harness.credentialStore,
          calDavService: HttpCalDavDiscoveryService(
            client: _BeforePutResponse(harness.client, () async {
              if (remove) {
                await repository.deleteTask(draft.localId);
              } else {
                await repository.updateTask(draft.copyWith(title: 'After'));
              }
            }),
          ),
        );
        expect(
          await sync.syncAccount(fixture.account),
          isA<Failure<TaskSyncSummary>>(),
        );
        final tasks =
            (await repository.loadTasks() as Success<List<Task>>).value;
        if (remove) {
          expect(tasks, isEmpty);
        } else {
          expect(tasks.single.title, 'After');
          expect(tasks.single.syncStatus, TaskSyncStatus.pendingCreate);
          expect(tasks.single.storageBlocked, isFalse);
        }
      },
    );
  }

  for (final operation in [
    'create',
    'PUT',
    'legacy PUT',
    'legacy PUT with a deadline edit',
  ]) {
    final create = operation == 'create';
    final legacy = operation.startsWith('legacy PUT');
    final changeDue = operation == 'legacy PUT with a deadline edit';
    const deadline = 'DUE;TZID=Australia/Sydney:20450719T090000';
    final expectedDue = DateTime.utc(2045, 7, 18, changeDue ? 21 : 23);
    test('a newer edit stays queued while a $operation finishes on the server', () async {
      final fixture = await demoAccount();
      final repository = harness.taskRepository;
      if (create) {
        await repository.createTask(
          _localTask(
            localId: 'draft',
            accountId: fixture.account.accountId,
            collectionId: fixture.collection.collectionId,
            uid: 'during',
            title: 'Submitted',
            now: DateTime.utc(2026, 1, 1),
          ),
        );
      } else {
        fixture.remoteCollection.addTask(
          objectName: 'during.ics',
          calendarData: _vtodo(
            uid: 'during',
            summary: 'Initial',
            status: legacy ? 'PENDING' : 'NEEDS-ACTION',
            customProperties: [
              if (legacy) ...[
                deadline,
                'BEGIN:VALARM',
                'ACTION:AUDIO',
                'TRIGGER;VALUE=DATE-TIME:20261219T090000Z',
                'END:VALARM',
              ],
            ],
          ),
        );
        await harness.syncService.syncAccount(fixture.account);
        final old = _singleTask(await repository.loadTasks());
        await repository.updateTask(
          old.copyWith(
            title: 'Submitted',
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        );
        if (legacy) {
          // The old zone table kept Sydney on summer time past 2037.
          harness.database.raw.execute(
            "UPDATE tasks SET source_calendar_data=NULL, status='needsAction', "
            "due_at='2045-07-18T22:00:00.000Z', "
            "reminder_at='2026-12-19T09:00:00.000Z'",
          );
        }
      }
      final sync = TaskSyncService(
        taskRepository: repository,
        credentialStore: harness.credentialStore,
        calDavService: HttpCalDavDiscoveryService(
          client: _BeforePutResponse(harness.client, () async {
            final pending = _singleTask(
              await repository.loadPendingSyncTasks(),
            );
            // Also exercise two edits with the same timestamp.
            await repository.updateTask(
              pending.copyWith(
                title: 'Later',
                description: 'New local notes',
                dueAt: changeDue ? expectedDue : null,
              ),
            );
          }),
        ),
      );
      expect(
        await sync.syncAccount(fixture.account),
        isA<Success<TaskSyncSummary>>(),
      );
      final edited = _singleTask(await repository.loadPendingSyncTasks());
      final stored = fixture.remoteCollection.objects.values.single;
      expect(edited.title, 'Later');
      expect(edited.description, 'New local notes');
      expect(edited.syncStatus, TaskSyncStatus.pendingUpdate);
      expect(edited.sourceCalendarData, contains('SUMMARY:Submitted'));
      if (legacy) {
        expect(edited.status, TaskStatus.pending);
        expect(stored.calendarData, contains(deadline));
        expect(edited.dueAt, expectedDue);
        expect(edited.reminderAt, isNull);
        expect(stored.calendarData, isNot(contains('ACTION:DISPLAY')));
      }
      expect(edited.etag, stored.etag);
      expect(edited.remoteUri, isNotNull);
      expect(edited.localId, isNot('draft'));
      expect(
        await harness.syncService.syncAccount(fixture.account),
        isA<Success<TaskSyncSummary>>(),
      );
      expect(
        fixture.remoteCollection.objects.values.single.calendarData,
        contains('SUMMARY:Later'),
      );
      if (legacy) {
        final data =
            fixture.remoteCollection.objects.values.single.calendarData;
        expect(data, contains('STATUS:PENDING'));
        expect(data, contains('ACTION:AUDIO'));
        expect(data, isNot(contains('ACTION:DISPLAY')));
        if (!changeDue) expect(data, contains(deadline));
        expect(_singleTask(await repository.loadTasks()).dueAt, expectedDue);
      }
      expect(
        _singleTask(await repository.loadTasks()).syncStatus,
        TaskSyncStatus.synced,
      );
    });
  }

  test('an interrupted create rekey rolls back and retry cannot duplicate the task', () async {
    final fixture = await demoAccount();
    await harness.taskRepository.createTask(
      _localTask(
        localId: 'draft',
        accountId: fixture.account.accountId,
        collectionId: fixture.collection.collectionId,
        uid: 'once',
        title: 'Queued',
        now: DateTime.utc(2026),
      ),
    );
    harness.database.raw.execute("""
CREATE TRIGGER interrupt BEFORE INSERT ON tasks WHEN NEW.local_id != 'draft'
BEGIN SELECT RAISE(ABORT, 'interrupted'); END
""");
    expect(
      await harness.syncService.syncAccount(fixture.account),
      isA<Failure<TaskSyncSummary>>(),
    );
    expect(
      _singleTask(await harness.taskRepository.loadPendingSyncTasks()).localId,
      'draft',
    );
    expect(fixture.remoteCollection.objects, hasLength(1));
    harness.database.raw.execute('DROP TRIGGER interrupt');
    expect(
      await harness.syncService.syncAccount(fixture.account),
      isA<Success<TaskSyncSummary>>(),
    );
    expect(fixture.remoteCollection.objects, hasLength(1));
    final recovered = _singleTask(await harness.taskRepository.loadTasks());
    expect(recovered.title, 'Queued');
    expect(recovered.remoteUri, isNotNull);
    expect(recovered.syncStatus, TaskSyncStatus.synced);
    expect(recovered.conflictDraft, isNull);
  });

  group('converging completions', () {
    late _AccountFixture fixture;
    late Task original;
    final completedAt = DateTime.utc(2026, 6, 24, 10);

    setUp(() async {
      fixture = await demoAccount();
      fixture.remoteCollection.addTask(
        objectName: 'shared.ics',
        calendarData: _vtodo(
          uid: 'shared',
          summary: 'Buy groceries',
          customProperties: ['SEQUENCE:1'],
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      original = _singleTask(await harness.taskRepository.loadTasks());
    });

    FakeCalDavObject completeOnServer({String? notes, int sequence = 2}) {
      return fixture.remoteCollection.putObject(
        objectName: 'shared.ics',
        calendarData: _vtodo(
          uid: 'shared',
          summary: original.title,
          description: notes,
          status: 'COMPLETED',
          completedAt: '20260624T100000Z',
          customProperties: ['SEQUENCE:$sequence', 'X-SERVER:Keep'],
        ),
      );
    }

    Future<TaskSyncSummary> completeLocally(String notes) async {
      final later = completedAt.add(const Duration(seconds: 28));
      await harness.taskRepository.updateTask(
        original.copyWith(
          description: notes,
          status: TaskStatus.completed,
          completedAt: later,
          updatedAt: later,
          manualOrder: 7,
          clearLastSyncedAt: true,
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      final result = await harness.syncService.pushAccountChanges(
        fixture.account,
      );
      return (result as Success<TaskSyncSummary>).value;
    }

    void expectConverged(Task saved, FakeCalDavObject server) {
      expect(saved.syncStatus, TaskSyncStatus.synced);
      expect(saved.conflictDraft, isNull);
      expect(saved.status, TaskStatus.completed);
      expect(saved.completedAt, completedAt);
      expect(saved.etag, server.etag);
      expect(saved.manualOrder, 7);
      expect(saved.sourceCalendarData, contains('X-SERVER:Keep'));
    }

    test('two clients completing the same task need no second PUT', () async {
      final server = completeOnServer();
      expect(server.etag, isNot(original.etag));
      expect((await completeLocally('')).hasWarnings, isFalse);
      final saved = _singleTask(await harness.taskRepository.loadTasks());
      expectConverged(saved, server);
      expect(saved.description, isNull);
      expect(saved.sourceCalendarData, contains('SEQUENCE:2'));
      final next = await harness.syncService.syncAccount(fixture.account);
      expect((next as Success<TaskSyncSummary>).value.hasWarnings, isFalse);
      final put = harness.server.requests.singleWhere((r) => r.method == 'PUT');
      expect(put.headers['if-match'], original.etag);
      expect(fixture.remoteCollection.objects.values.single.etag, server.etag);
    });

    test(
      'restart clears a matching draft despite an unchanged token',
      () async {
        final server = completeOnServer();
        expect(
          (await completeLocally('Different note')).warnings,
          hasLength(1),
        );
        final token = (await harness.cachedCollection(fixture.account))
            .syncToken;
        expect(token, fixture.remoteCollection.syncToken);
        // Reproduce an older build retaining a draft with empty notes.
        final row = harness.database.raw
            .select('SELECT conflict_data FROM tasks')
            .single;
        final draft =
            jsonDecode(row['conflict_data'] as String) as Map<String, Object?>;
        draft['description'] = '';
        harness.database.raw.execute('UPDATE tasks SET conflict_data = ?', [
          jsonEncode(draft),
        ]);
        final (reopened, sync) = harness.restartFromDisk();
        harness.server.requests.clear();
        final result = await sync.syncAccount(fixture.account);
        expect((result as Success<TaskSyncSummary>).value.hasWarnings, isFalse);
        expectConverged(_singleTask(await reopened.loadTasks()), server);
        expect(fixture.remoteCollection.syncToken, token);
        expect(
          harness.server.requests.where((r) => r.method == 'PUT'),
          isEmpty,
        );
      },
    );

    test('a newer local edit prevents automatic resolution', () async {
      completeOnServer();
      final repository = harness.taskRepository;
      final draft = original.copyWith(
        status: TaskStatus.completed,
        completedAt: completedAt,
        syncStatus: TaskSyncStatus.pendingUpdate,
      );
      await repository.updateTask(draft);
      final sync = TaskSyncService(
        taskRepository: repository,
        credentialStore: harness.credentialStore,
        calDavService: HttpCalDavDiscoveryService(
          client: _BeforePutResponse(harness.client, () async {
            await repository.updateTask(draft.copyWith(description: 'Later'));
          }),
        ),
      );
      final result = await sync.pushAccountChanges(fixture.account);
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.warnings.single.localId, draft.localId);
      final saved = _singleTask(await repository.loadTasks());
      expect(saved.syncStatus, TaskSyncStatus.syncConflict);
      expect(saved.conflictDraft?.description, 'Later');
    });

    test('a note conflict clears when the server matches the draft', () async {
      completeOnServer();
      expect((await completeLocally('Oats')).warnings, hasLength(1));
      final pair = _singleTask(await harness.taskRepository.loadTasks());
      expect(pair.syncStatus, TaskSyncStatus.syncConflict);
      expect(pair.conflictDraft?.description, 'Oats');
      expect(pair.description, isNull);
      final server = completeOnServer(notes: 'Oats', sequence: 3);
      harness.server.requests.clear();
      final result = await harness.syncService.syncAccount(fixture.account);
      expect((result as Success<TaskSyncSummary>).value.hasWarnings, isFalse);
      final saved = _singleTask(await harness.taskRepository.loadTasks());
      expectConverged(saved, server);
      expect(saved.description, 'Oats');
      expect(saved.sourceCalendarData, contains('SEQUENCE:3'));
      expect(harness.server.requests.where((r) => r.method == 'PUT'), isEmpty);
    });
  });

  for (final keepLocal in [true, false]) {
    test(
      'a failed snapshot and restart preserve a 412 until explicit resolution (local $keepLocal)',
      () async {
        final fixture = await demoAccount();
        final remote = fixture.remoteCollection;
        remote.addTask(
          objectName: 'both.ics',
          calendarData: _vtodo(uid: 'both', summary: 'Initial'),
        );
        await harness.syncService.syncAccount(fixture.account);
        final original = _singleTask(await harness.taskRepository.loadTasks());
        remote.putObject(
          objectName: 'both.ics',
          calendarData: _vtodo(
            uid: 'both',
            summary: 'Their first change',
            customProperties: ['X-TEST:Keep'],
          ),
        );
        await harness.taskRepository.updateTask(
          original.copyWith(
            title: 'Mine',
            description: 'Offline changes',
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        );
        harness.database.raw.execute("""
CREATE TRIGGER interrupted BEFORE UPDATE OF conflict_data ON tasks
WHEN NEW.conflict_data IS NOT NULL BEGIN SELECT RAISE(ABORT, 'interrupted'); END
""");
        expect(
          await harness.syncService.syncAccount(fixture.account),
          isA<Failure<TaskSyncSummary>>(),
        );
        expect(
          _singleTask(await harness.taskRepository.loadPendingSyncTasks())
              .title,
          'Mine',
        );
        harness.database.raw.execute('DROP TRIGGER interrupted');
        final result = await harness.syncService.syncAccount(fixture.account);
        expect(
          (result as Success<TaskSyncSummary>).value.warnings.single.action,
          TaskSyncStatus.pendingUpdate,
        );
        final stalePair = _singleTask(await harness.taskRepository.loadTasks());
        expect(stalePair.title, 'Their first change');
        remote.putObject(
          objectName: 'both.ics',
          calendarData: _vtodo(
            uid: 'both',
            summary: 'Theirs',
            customProperties: ['X-TEST:Keep'],
          ),
        );
        await harness.syncService.syncAccount(fixture.account);
        expect(
          await harness.taskRepository.resolveTaskConflict(
            stalePair,
            keepLocal: keepLocal,
          ),
          isA<Failure<Task>>(),
        );
        final (reopened, sync) = harness.restartFromDisk();
        final pair = _taskByUid(await reopened.loadTasks(), 'both');
        expect(pair.syncStatus, TaskSyncStatus.syncConflict);
        expect(pair.title, 'Theirs');
        expect(pair.conflictDraft?.title, 'Mine');
        expect(pair.conflictDraft?.description, 'Offline changes');
        expect(pair.conflictDraft?.etag, original.etag);
        expect(await reopened.deleteTask(pair.localId), isA<Failure<void>>());
        expect(
          await reopened.updateTask(pair.copyWith(title: 'Accidental')),
          isA<Failure<Task>>(),
        );
        final resolution = await reopened.resolveTaskConflict(
          pair,
          keepLocal: keepLocal,
        );
        final saved = (resolution as Success<Task>).value;
        expect(saved.conflictDraft, isNull);
        expect(saved.title, keepLocal ? 'Mine' : 'Theirs');
        expect(saved.sourceCalendarData, contains('X-TEST:Keep'));
        expect(saved.etag, remote.objects['both.ics']!.etag);
        expect(
          saved.syncStatus,
          keepLocal ? TaskSyncStatus.pendingUpdate : TaskSyncStatus.synced,
        );
        expect(
          _taskByUid(await reopened.loadTasks(), 'both').conflictDraft,
          isNull,
        );
        expect(
          await reopened.resolveTaskConflict(pair, keepLocal: !keepLocal),
          isA<Failure<Task>>(),
        );
        expect(
          await sync.syncAccount(fixture.account),
          isA<Success<TaskSyncSummary>>(),
        );
        final body = remote.objects['both.ics']!.calendarData;
        expect(body, contains(keepLocal ? 'SUMMARY:Mine' : 'SUMMARY:Theirs'));
        expect(body, contains('X-TEST:Keep'));
      },
    );
  }

  for (final (problem, href, failedResult) in [
    (
      'resource in another list',
      '/home/sibling/task.ics',
      '''
      <d:propstat>
        <d:prop>
          <d:getetag>"etag-sibling"</d:getetag>
          <c:calendar-data>${_vtodo(uid: 'sibling', summary: 'Other task')}</c:calendar-data>
        </d:prop>
        <d:status>HTTP/1.1 200 OK</d:status>
      </d:propstat>''',
    ),
    ('failed resource', null, '<d:status>HTTP/1.1 403 Forbidden</d:status>'),
    (
      'failed calendar data',
      null,
      '''
      <d:propstat>
        <d:prop><d:getetag>"etag-cached"</d:getetag></d:prop>
        <d:status>HTTP/1.1 200 OK</d:status>
      </d:propstat>
      <d:propstat>
        <d:prop><c:calendar-data /></d:prop>
        <d:status>HTTP/1.1 403 Forbidden</d:status>
      </d:propstat>''',
    ),
    (
      'missing required ETag',
      null,
      '''
      <d:propstat>
        <d:prop>
          <c:calendar-data>${_vtodo(uid: 'cached', summary: 'Partial edit')}</c:calendar-data>
        </d:prop>
        <d:status>HTTP/1.1 200 OK</d:status>
      </d:propstat>
      <d:propstat>
        <d:prop><d:getetag /></d:prop>
        <d:status>HTTP/1.1 404 Not Found</d:status>
      </d:propstat>''',
    ),
  ]) {
    test('mixed REPORT with $problem keeps cached tasks and markers', () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      remote.addTask(
        objectName: 'cached.ics',
        calendarData: _vtodo(uid: 'cached', summary: 'Original'),
      );
      expect(
        await harness.syncService.syncAccount(fixture.account),
        isA<Success<TaskSyncSummary>>(),
      );
      final previous = await harness.cachedCollection(fixture.account);
      expect(previous.syncToken, remote.syncToken);
      expect(previous.ctag, remote.ctag);

      remote.displayName = 'Renamed';
      final added = remote.addTask(
        objectName: 'added.ics',
        calendarData: _vtodo(uid: 'added', summary: 'New task'),
      );
      harness.server.fail(
        method: 'REPORT',
        path: remote.path,
        statusCode: 207,
        body:
            '''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>${remote.path}added.ics</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>${added.etag}</d:getetag>
        <c:calendar-data>${added.calendarData}</c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>${href ?? '${remote.path}cached.ics'}</d:href>
    $failedResult
  </d:response>
</d:multistatus>''',
      );

      final result = await harness.syncService.syncAccount(fixture.account);
      expect(result, isA<Failure<TaskSyncSummary>>());
      expect(harness.server.requests.last.method, 'REPORT');
      final cached = _singleTask(await harness.taskRepository.loadTasks());
      expect(cached.uid, 'cached');
      expect(cached.title, 'Original');
      final unchanged = await harness.cachedCollection(fixture.account);
      expect(unchanged.displayName, previous.displayName);
      expect(unchanged.syncToken, previous.syncToken);
      expect(unchanged.ctag, previous.ctag);

      harness.server.clearFailures();
      final retry = await harness.syncService.syncAccount(fixture.account);
      expect((retry as Success<TaskSyncSummary>).value.refreshedTasks, 2);
      final refreshed = await harness.cachedCollection(fixture.account);
      expect(refreshed.syncToken, remote.syncToken);
      expect(refreshed.ctag, remote.ctag);
      expect(refreshed.displayName, 'Renamed');
      final tasks = await harness.taskRepository.loadTasks();
      expect(
        (tasks as Success<List<Task>>).value.map((task) => task.uid),
        unorderedEquals(['cached', 'added']),
      );
    });
  }

  test(
    'an empty successful REPORT prunes tasks and advances the token',
    () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      remote.addTask(
        objectName: 'gone.ics',
        calendarData: _vtodo(uid: 'gone', summary: 'To be deleted'),
      );
      await harness.syncService.syncAccount(fixture.account);
      expect(_singleTask(await harness.taskRepository.loadTasks()).uid, 'gone');
      remote.removeObject('gone.ics');

      final result = await harness.syncService.syncAccount(fixture.account);
      expect((result as Success<TaskSyncSummary>).value.refreshedTasks, 0);
      expect(harness.server.requests.last.method, 'REPORT');
      final tasks = await harness.taskRepository.loadTasks();
      expect((tasks as Success<List<Task>>).value, isEmpty);
      final cached = await harness.cachedCollection(fixture.account);
      expect(cached.syncToken, remote.syncToken);
      expect(cached.ctag, remote.ctag);
    },
  );

  test(
    'discovery accepts an optional 404 and ignores extension values',
    () async {
      final fixture = await demoAccount();
      harness.server.fail(
        method: 'PROPFIND',
        path: harness.server.homeSetUrl('demo').path,
        statusCode: 207,
        body:
            '''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"
    xmlns:ical="http://apple.com/ns/ical/" xmlns:x="urn:example">
  <d:response>
    <d:href>/calendars/demo/</d:href>
    <d:propstat>
      <d:prop><d:resourcetype><d:collection /></d:resourcetype></d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>${fixture.remoteCollection.path}</d:href>
    <d:propstat>
      <d:prop>
        <x:displayname>Wrong namespace</x:displayname>
        <x:other><d:displayname>Wrong parent</d:displayname></x:other>
        <d:displayname>Actual name</d:displayname>
        <d:resourcetype><d:collection /><c:calendar /></d:resourcetype>
        <c:supported-calendar-component-set>
          <c:comp name="VTODO" />
        </c:supported-calendar-component-set>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
    <d:propstat>
      <d:prop><ical:calendar-color /><d:sync-token /></d:prop>
      <d:status>HTTP/1.1 404 Not Found</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>''',
      );
      final result = await harness.syncService.syncAccount(fixture.account);
      expect(result, isA<Success<TaskSyncSummary>>());
      final cached = await harness.cachedCollection(fixture.account);
      expect(cached.displayName, 'Actual name');
      expect(cached.calendarColorHex, isNull);
      expect(cached.syncToken, isNull);
    },
  );

  for (final (problem, body) in [
    (
      '403 and dependent 424',
      '''
<d:multistatus xmlns:d="DAV:" xmlns:ical="http://apple.com/ns/ical/">
  <d:response>
    <d:href>/calendars/demo/tasks/</d:href>
    <d:propstat>
      <d:prop><ical:calendar-color /></d:prop>
      <d:status>HTTP/1.1 403 Forbidden</d:status>
    </d:propstat>
    <d:propstat>
      <d:prop><d:displayname /></d:prop>
      <d:status>HTTP/1.1 424 Failed Dependency</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>''',
    ),
    ('malformed XML', '<not-xml'),
    (
      'missing colour result',
      '''
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/calendars/demo/tasks/</d:href>
    <d:propstat>
      <d:prop><d:displayname /></d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>''',
    ),
  ]) {
    test('PROPPATCH with $problem keeps edits pending for retry', () async {
      final fixture = await demoAccount();
      await harness.taskRepository.saveTaskCollection(
        fixture.collection.copyWith(
          displayName: 'Updated',
          calendarColorHex: '#8DD7A5',
          metadataSyncStatus: TaskCollectionMetadataSyncStatus.pendingUpdate,
        ),
      );
      harness.server.fail(
        method: 'PROPPATCH',
        path: fixture.remoteCollection.path,
        statusCode: 207,
        body: body,
      );

      final failed = await harness.syncService.syncAccount(fixture.account);
      final denied = problem == '403 and dependent 424';
      if (denied) {
        final summary = (failed as Success<TaskSyncSummary>).value;
        expect(summary.hasWarnings, isTrue);
        expect(summary.rejectedListName, 'Updated');
        await harness.syncService.syncAccount(
          fixture.account,
          userInitiated: false,
        );
        expect(
          harness.server.requests.where((r) => r.method == 'PROPPATCH'),
          hasLength(1),
        );
      } else {
        expect(failed, isA<Failure<TaskSyncSummary>>());
        expect(harness.server.requests.single.method, 'PROPPATCH');
      }
      final cached = await harness.cachedCollection(fixture.account);
      expect(cached.displayName, 'Updated');
      expect(cached.calendarColorHex, '#8DD7A5');
      expect(
        cached.metadataSyncStatus,
        denied
            ? TaskCollectionMetadataSyncStatus.writeRejected
            : TaskCollectionMetadataSyncStatus.pendingUpdate,
      );

      harness.server.clearFailures();
      final retry = await harness.syncService.syncAccount(fixture.account);
      expect((retry as Success<TaskSyncSummary>).value.pushedChanges, 1);
      expect(fixture.remoteCollection.displayName, 'Updated');
      expect(fixture.remoteCollection.color, '#8DD7A5');
      final saved = await harness.cachedCollection(fixture.account);
      expect(saved.metadataSyncStatus, TaskCollectionMetadataSyncStatus.synced);
    });
  }

  test('retrying a refused rename cannot overwrite a newer name', () async {
    final fixture = await demoAccount();
    final repo = harness.taskRepository;
    final first = fixture.collection.copyWith(
      displayName: 'First edit',
      metadataSyncStatus: TaskCollectionMetadataSyncStatus.pendingUpdate,
    );
    await repo.saveTaskCollection(first);
    harness.server.fail(
      method: 'PROPPATCH',
      path: fixture.remoteCollection.path,
      statusCode: 403,
    );
    await harness.syncService.pushAccountChanges(fixture.account);
    harness.server.clearFailures();
    late Future<Result<TaskCollection>> saving;
    harness.server.beforeRequest = (request) {
      if (request.method == 'PROPPATCH') {
        saving = repo.saveTaskCollection(
          first.copyWith(displayName: 'Latest edit'),
        );
      }
    };
    await harness.syncService.syncAccount(fixture.account);
    harness.server.beforeRequest = null;
    expect(await saving, isA<Success<TaskCollection>>());
    expect(fixture.remoteCollection.displayName, 'First edit');
    final saved = await harness.cachedCollection(fixture.account);
    expect(saved.displayName, 'Latest edit');
    expect(
      saved.metadataSyncStatus,
      TaskCollectionMetadataSyncStatus.pendingUpdate,
    );
    await harness.syncService.pushAccountChanges(fixture.account);
    expect(fixture.remoteCollection.displayName, 'Latest edit');
  });

  test('HTTP 507 on a list survives discovery and restart', () async {
    final fixture = await demoAccount();
    final account = fixture.account;
    await harness.taskRepository.saveTaskCollection(
      fixture.collection.copyWith(
        displayName: 'Updated',
        calendarColorHex: '#8DD7A5',
        metadataSyncStatus: TaskCollectionMetadataSyncStatus.pendingUpdate,
      ),
    );
    harness.server.fail(
      method: 'PROPPATCH',
      path: fixture.remoteCollection.path,
      statusCode: 207,
      body: '''
<d:multistatus xmlns:d="DAV:" xmlns:ical="http://apple.com/ns/ical/">
  <d:response>
    <d:href>${fixture.remoteCollection.path}</d:href>
    <d:propstat>
      <d:prop><d:displayname /></d:prop>
      <d:status>HTTP/1.1 424 Failed Dependency</d:status>
    </d:propstat>
    <d:propstat>
      <d:prop><ical:calendar-color /></d:prop>
      <d:status>HTTP/1.1 507 Insufficient Storage</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>''',
    );
    final first = await harness.syncService.pushAccountChanges(account);
    expect((first as Success<TaskSyncSummary>).value.storageBlockedCount, 1);
    harness.server.clearFailures();
    final (repo, sync) = harness.restartFromDisk();
    final patches = harness.server.requests.where(
      (r) => r.method == 'PROPPATCH',
    );
    final automatic = await sync.syncAccount(account, userInitiated: false);
    expect((automatic as Success<TaskSyncSummary>).value.hasWarnings, isTrue);
    await sync.pushAccountChanges(account);
    expect(patches, hasLength(1));
    final pending = await repo.loadPendingSyncCollections();
    final list = (pending as Success<List<TaskCollection>>).value.single;
    expect(
      list.metadataSyncStatus,
      TaskCollectionMetadataSyncStatus.storageBlocked,
    );
    expect(list.displayName, 'Updated');
    expect(list.calendarColorHex, '#8DD7A5');
    final retry = await sync.syncAccount(account);
    expect((retry as Success<TaskSyncSummary>).value.hasWarnings, isFalse);
    expect(patches, hasLength(2));
    expect(fixture.remoteCollection.displayName, 'Updated');
    expect(fixture.remoteCollection.color, '#8DD7A5');
    final after = await repo.loadPendingSyncCollections();
    expect((after as Success<List<TaskCollection>>).value, isEmpty);
  });

  test('runs CRUD sync for two configured accounts', () async {
    final personal = await harness.addAccount(
      accountId: 'personal-account',
      username: 'personal',
      password: 'secret',
      collectionId: 'tasks',
      collectionName: 'Personal',
    );
    final work = await harness.addAccount(
      accountId: 'work-account',
      username: 'work',
      password: 'secret',
      collectionId: 'tasks',
      collectionName: 'Work',
    );
    final now = DateTime.utc(2026, 6, 24, 10);

    await harness.taskRepository.createTask(
      _localTask(
        localId: 'local-personal-1',
        accountId: personal.account.accountId,
        collectionId: personal.collection.collectionId,
        uid: 'personal-task-1',
        title: 'Personal task',
        now: now,
      ),
    );
    await harness.taskRepository.createTask(
      _localTask(
        localId: 'local-work-1',
        accountId: work.account.accountId,
        collectionId: work.collection.collectionId,
        uid: 'work-task-1',
        title: 'Work task',
        now: now,
      ),
    );

    final personalSync = await harness.syncService.syncAccount(
      personal.account,
    );
    final workSync = await harness.syncService.syncAccount(work.account);

    expect((personalSync as Success<TaskSyncSummary>).value.pushedChanges, 1);
    expect((workSync as Success<TaskSyncSummary>).value.pushedChanges, 1);
    expect(
      personal.remoteCollection.objects.values.single.calendarData,
      contains('UID:personal-task-1\r\n'),
    );
    expect(
      work.remoteCollection.objects.values.single.calendarData,
      contains('UID:work-task-1\r\n'),
    );

    final tasks =
        (await harness.taskRepository.loadTasks() as Success<List<Task>>).value;
    expect(tasks.map((task) => task.accountId).toSet(), {
      'personal-account',
      'work-account',
    });
    expect(
      tasks.every((task) => task.syncStatus == TaskSyncStatus.synced),
      true,
    );
  });

  test(
    'pushes local create edit complete uncomplete and delete to CalDAV',
    () async {
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );
      final now = DateTime.utc(2026, 6, 24, 10);

      final draft = _localTask(
        localId: 'local-1',
        accountId: fixture.account.accountId,
        collectionId: fixture.collection.collectionId,
        uid: 'task-1',
        title: 'Draft roadmap',
        now: now,
        description: 'Line one\nLine two',
        dueAt: DateTime.utc(2026, 6, 25, 14),
        reminderAt: DateTime.utc(2026, 6, 25, 9),
        recurrenceRule: 'FREQ=WEEKLY',
        priority: 1,
      );
      await harness.taskRepository.createTask(draft);

      final createSync = await harness.syncService.syncAccount(fixture.account);
      expect((createSync as Success<TaskSyncSummary>).value.pushedChanges, 1);
      var remoteObject = fixture.remoteCollection.objects.values.single;
      final name = remoteObject.objectName;
      expect(name, isNot(contains(draft.uid)));
      expect(remoteObject.calendarData, contains('UID:${draft.uid}\r\n'));
      expect(remoteObject.calendarData, contains('SUMMARY:Draft roadmap'));
      expect(
        remoteObject.calendarData,
        contains(r'DESCRIPTION:Line one\nLine two'),
      );
      expect(
        remoteObject.calendarData,
        contains('DUE;TZID=Australia/Perth:20260625T220000'),
      );
      expect(remoteObject.calendarData, contains('TZID:Australia/Perth'));
      // The 09:00Z reminder is five hours before the 14:00Z due.
      expect(remoteObject.calendarData, contains('TRIGGER;RELATED=END:-PT5H'));
      expect(remoteObject.calendarData, isNot(contains('TRIGGER;TZID')));
      expect(remoteObject.calendarData, contains('RRULE:FREQ=WEEKLY'));
      expect(remoteObject.calendarData, contains('PRIORITY:1'));

      var cached = _singleTask(await harness.taskRepository.loadTasks());
      expect(cached.remoteUri?.pathSegments.last, name);
      expect(cached.title, 'Draft roadmap');
      expect(cached.description, 'Line one\nLine two');
      expect(cached.dueAt, DateTime.utc(2026, 6, 25, 14));
      expect(cached.reminderAt, DateTime.utc(2026, 6, 25, 9));
      expect(cached.recurrenceRule, 'FREQ=WEEKLY');
      expect(cached.priority, 1);

      await harness.taskRepository.updateTask(
        cached.copyWith(
          title: 'Edited roadmap',
          description: 'Updated notes',
          updatedAt: now.add(const Duration(minutes: 1)),
          clearLastSyncedAt: true,
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      remoteObject = fixture.remoteCollection.objects[name]!;
      expect(remoteObject.calendarData, contains('SUMMARY:Edited roadmap'));
      expect(remoteObject.calendarData, contains('DESCRIPTION:Updated notes'));

      cached = _singleTask(await harness.taskRepository.loadTasks());
      await harness.taskRepository.updateTask(
        cached.copyWith(
          status: TaskStatus.completed,
          completedAt: DateTime.utc(2026, 6, 25, 15),
          updatedAt: now.add(const Duration(minutes: 2)),
          clearLastSyncedAt: true,
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      remoteObject = fixture.remoteCollection.objects[name]!;
      expect(remoteObject.calendarData, contains('STATUS:COMPLETED'));
      expect(remoteObject.calendarData, contains('COMPLETED:20260625T150000Z'));

      cached = _singleTask(await harness.taskRepository.loadTasks());
      await harness.taskRepository.updateTask(
        cached.copyWith(
          status: TaskStatus.needsAction,
          clearCompletedAt: true,
          updatedAt: now.add(const Duration(minutes: 3)),
          clearLastSyncedAt: true,
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      remoteObject = fixture.remoteCollection.objects[name]!;
      expect(remoteObject.calendarData, contains('STATUS:NEEDS-ACTION'));
      expect(remoteObject.calendarData, isNot(contains('COMPLETED:')));

      cached = _singleTask(await harness.taskRepository.loadTasks());
      await harness.taskRepository.deleteTask(cached.localId);
      await harness.syncService.syncAccount(fixture.account);
      expect(fixture.remoteCollection.objects, isEmpty);
      expect(
        (await harness.taskRepository.loadTasks() as Success<List<Task>>).value,
        isEmpty,
      );
    },
  );

  test(
    'pulls remote create update and delete without duplicate resurrection',
    () async {
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );

      fixture.remoteCollection.addTask(
        objectName: 'remote-1.ics',
        calendarData: _vtodo(
          uid: 'remote-1',
          summary: 'Remote task',
          description: 'Remote notes',
          dueAt: '20260625T140000Z',
          reminderAt: '20260625T090000Z',
          recurrenceRule: 'FREQ=WEEKLY',
          priority: 5,
        ),
      );

      final firstSync = await harness.syncService.syncAccount(fixture.account);
      expect((firstSync as Success<TaskSyncSummary>).value.refreshedTasks, 1);
      var cached = _singleTask(await harness.taskRepository.loadTasks());
      expect(cached.uid, 'remote-1');
      expect(cached.title, 'Remote task');
      expect(cached.description, 'Remote notes');
      expect(cached.dueAt, DateTime.utc(2026, 6, 25, 14));
      expect(cached.reminderAt, DateTime.utc(2026, 6, 25, 9));
      expect(cached.recurrenceRule, 'FREQ=WEEKLY');
      expect(cached.priority, 5);

      fixture.remoteCollection.putObject(
        objectName: 'remote-1.ics',
        calendarData: _vtodo(
          uid: 'remote-1',
          summary: 'Remote task updated',
          status: 'COMPLETED',
          completedAt: '20260625T160000Z',
          priority: 9,
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      cached = _singleTask(await harness.taskRepository.loadTasks());
      expect(cached.title, 'Remote task updated');
      expect(cached.status, TaskStatus.completed);
      expect(cached.completedAt, DateTime.utc(2026, 6, 25, 16));
      expect(cached.priority, 9);

      fixture.remoteCollection.removeObject('remote-1.ics');
      await harness.syncService.syncAccount(fixture.account);
      final afterDelete =
          (await harness.taskRepository.loadTasks() as Success<List<Task>>)
              .value;
      expect(afterDelete, isEmpty);

      await harness.syncService.syncAccount(fixture.account);
      final afterSecondRefresh =
          (await harness.taskRepository.loadTasks() as Success<List<Task>>)
              .value;
      expect(afterSecondRefresh, isEmpty);
    },
  );

  group('imported VTODO edits', () {
    late _AccountFixture fixture;

    Future<Task> importTask(List<String> fields) async {
      fixture = await demoAccount();
      fixture.remoteCollection.addTask(
        objectName: 'imported.ics',
        calendarData: [
          'BEGIN:VCALENDAR',
          'VERSION:2.0',
          'PRODID:-//Example//Tasks//EN',
          'CALSCALE:GREGORIAN',
          'X-EXAMPLE-CALENDAR:Archive',
          'BEGIN:VTODO',
          'UID:imported',
          'DTSTAMP:20260624T100000Z',
          'STATUS:IN-PROCESS',
          'PERCENT-COMPLETE:45',
          ...fields,
          'END:VTODO',
          'END:VCALENDAR',
          '',
        ].join('\r\n'),
      );
      await harness.syncService.syncAccount(fixture.account);
      return _singleTask(await harness.taskRepository.loadTasks());
    }

    Future<Task> pushEdit(Task edit) async {
      await harness.taskRepository.updateTask(
        edit.copyWith(
          updatedAt: edit.updatedAt.add(const Duration(minutes: 1)),
          syncStatus: TaskSyncStatus.pendingUpdate,
          clearLastSyncedAt: true,
        ),
      );
      final result = await harness.syncService.pushAccountChanges(
        fixture.account,
      );
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.hasWarnings, isFalse);
      expect(summary.pushedChanges, 1);

      // Check the strong-ETag acknowledgement before a REPORT can repair it.
      final remote = fixture.remoteCollection.objects['imported.ics']!;
      final saved = _singleTask(await harness.taskRepository.loadTasks());
      expect(saved.syncStatus, TaskSyncStatus.synced);
      expect(saved.etag, remote.etag);
      expect(saved.sourceCalendarData, remote.calendarData);
      expect(remote.calendarData.replaceAll('\r\n', ''), isNot(contains('\r')));
      return saved;
    }

    test(
      'renaming then editing notes preserves progress and metadata',
      () async {
        const originalNotes =
            'DESCRIPTION;LANGUAGE=fr;ALTREP="cid:notes@example.org":Notes';
        final original = await importTask([
          'SUMMARY;LANGUAGE=fr:Avant',
          originalNotes,
          'CLASS:PRIVATE',
          'PRIORITY:3',
          'X-EXAMPLE-TASK;X-ID=42:Keep',
        ]);
        expect(original.status, TaskStatus.inProcess);
        expect(original.description, 'Notes');

        void expectPreserved(Task saved, String notes) {
          final lines = const LineSplitter().convert(saved.sourceCalendarData!);
          final start = lines.indexOf('BEGIN:VTODO');
          expect(
            lines.take(start),
            containsAll([
              'PRODID:-//Example//Tasks//EN',
              'CALSCALE:GREGORIAN',
              'X-EXAMPLE-CALENDAR:Archive',
            ]),
          );
          final task = lines.sublist(start, lines.indexOf('END:VTODO'));
          expect(
            task,
            containsAll([
              'SUMMARY;LANGUAGE=fr:Nouveau',
              notes,
              'CLASS:PRIVATE',
              'PRIORITY:3',
              'X-EXAMPLE-TASK;X-ID=42:Keep',
              'STATUS:IN-PROCESS',
              'PERCENT-COMPLETE:45',
            ]),
          );
          for (final name in [
            'SUMMARY',
            'DESCRIPTION',
            'STATUS',
            'PERCENT-COMPLETE',
          ]) {
            expect(task.where((line) => line.startsWith(name)), hasLength(1));
          }
        }

        final renamed = await pushEdit(original.copyWith(title: 'Nouveau'));
        expectPreserved(renamed, originalNotes);
        final revised = await pushEdit(
          renamed.copyWith(description: 'Première\r\nDeuxième'),
        );
        const revisedNotes = r'DESCRIPTION;LANGUAGE=fr:Première\nDeuxième';
        expectPreserved(revised, revisedNotes);

        final refresh = await harness.syncService.syncAccount(fixture.account);
        expect((refresh as Success<TaskSyncSummary>).value.refreshedTasks, 1);
        final refreshed = _singleTask(await harness.taskRepository.loadTasks());
        expect(refreshed.title, 'Nouveau');
        expect(refreshed.description, 'Première\nDeuxième');
        expectPreserved(refreshed, revisedNotes);
      },
    );

    test('completing an untitled import keeps SUMMARY absent', () async {
      final original = await importTask(const []);
      expect(original.title, 'Untitled task');
      final saved = await pushEdit(
        original.copyWith(
          status: TaskStatus.completed,
          completedAt: DateTime.utc(2026, 6, 24, 10, 1),
        ),
      );
      final lines = const LineSplitter().convert(saved.sourceCalendarData!);
      expect(lines.where((line) => line.startsWith('STATUS:')), [
        'STATUS:COMPLETED',
      ]);
      expect(lines.where((line) => line.startsWith('PERCENT-COMPLETE:')), [
        'PERCENT-COMPLETE:100',
      ]);
      expect(lines, contains('COMPLETED:20260624T100100Z'));
      for (final name in ['SUMMARY', 'CREATED', 'PRIORITY', 'DUE']) {
        expect(lines.where((line) => line.startsWith(name)), isEmpty);
      }
    });
  });

  test(
    'preserves unknown VTODO properties when completing a remote task',
    () async {
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );
      fixture.remoteCollection.addTask(
        objectName: 'automation-task.ics',
        calendarData: _vtodo(
          uid: 'automation-task',
          summary: 'Organise School Holidays',
          customProperties: const [
            'X-CALENDAR-AUTOMATION-JOB:school-holidays',
            'X-CALENDAR-AUTOMATION-KIND:school-holiday',
            'X-TEST-PARAM;VALUE=TEXT:kept',
          ],
        ),
      );

      await harness.syncService.syncAccount(fixture.account);
      final cached = _singleTask(await harness.taskRepository.loadTasks());
      await harness.taskRepository.updateTask(
        cached.copyWith(
          status: TaskStatus.completed,
          completedAt: DateTime.utc(2026, 6, 25, 15),
          updatedAt: DateTime.utc(2026, 6, 25, 15),
          clearLastSyncedAt: true,
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );

      await harness.syncService.syncAccount(fixture.account);

      final calendarData =
          fixture.remoteCollection.objects['automation-task.ics']!.calendarData;
      expect(calendarData, contains('STATUS:COMPLETED'));
      expect(calendarData, contains('PERCENT-COMPLETE:100'));
      expect(
        calendarData,
        contains('X-CALENDAR-AUTOMATION-JOB:school-holidays'),
      );
      expect(
        calendarData,
        contains('X-CALENDAR-AUTOMATION-KIND:school-holiday'),
      );
      expect(calendarData, contains('X-TEST-PARAM;VALUE=TEXT:kept'));
    },
  );

  for (final (method, status) in [
    ('PUT', 507),
    ('DELETE', 507),
    ('DELETE', 405),
    ('DELETE', 404),
    ('DELETE', 403),
    ('DELETE', 202),
  ]) {
    test(
      'HTTP $status pauses only the affected $method until a manual retry',
      () async {
        final fixture = await demoAccount();
        final remote = fixture.remoteCollection;
        remote.addTask(
          objectName: 'one.ics',
          calendarData: _vtodo(uid: 'one', summary: 'Original'),
        );
        await harness.syncService.syncAccount(fixture.account);
        final tasks = harness.taskRepository;
        final original = _singleTask(await tasks.loadTasks());
        final path = original.remoteUri!.path;
        final deleting = method == 'DELETE';
        if (deleting) {
          await tasks.deleteTask(original.localId);
        } else {
          await tasks.updateTask(
            original.copyWith(
              title: 'Edited',
              syncStatus: TaskSyncStatus.pendingUpdate,
            ),
          );
        }
        harness.server.fail(method: method, path: path, statusCode: status);
        final failed = await harness.syncService.pushAccountChanges(
          fixture.account,
        );
        expect((failed as Success<TaskSyncSummary>).value.hasWarnings, isTrue);
        expect(failed.value.pushedChanges, 0);
        expect(failed.value.storageBlockedCount, status == 507 ? 1 : 0);
        if (status != 507) {
          expect(
            failed.value.rejected.single.action,
            TaskSyncStatus.pendingDelete,
          );
          final held = _singleTask(await tasks.loadPendingSyncTasks());
          expect(held.syncStatus, TaskSyncStatus.pendingDelete);
          expect(held.deletePaused, isTrue);
          if (status == 403 || status == 404) {
            expect(held.writeRejection, WriteRejection.permission);
          }
          expect(held.remoteUri, original.remoteUri);
          expect(held.etag, original.etag);
          expect(held.sourceCalendarData, original.sourceCalendarData);
          expect(
            (await tasks.loadTasks() as Success<List<Task>>).value,
            isEmpty,
          );
        }
        harness.server.clearFailures();
        final (repo, sync) = harness.restartFromDisk();
        final other = _localTask(
          localId: newTaskLocalId(),
          accountId: fixture.account.accountId,
          collectionId: fixture.collection.collectionId,
          uid: newTaskUid(),
          title: 'Another task',
          now: DateTime.utc(2026, 12, 23),
        );
        await repo.createTask(other);
        final background = await sync.pushAccountChanges(fixture.account);
        expect((background as Success<TaskSyncSummary>).value.pushedChanges, 1);
        expect(
          _objectByUid(remote, other.uid).calendarData,
          contains('Another task'),
        );
        for (var i = 0; i < 2; i++) {
          remote.bumpVersion();
          final refresh = await sync.syncAccount(
            fixture.account,
            userInitiated: false,
          );
          expect(
            (refresh as Success<TaskSyncSummary>).value.hasWarnings,
            isTrue,
          );
        }
        final writes = harness.server.requests.where(
          (r) => r.path == path && (r.method == 'PUT' || r.method == 'DELETE'),
        );
        expect(writes.map((r) => r.method), [method]);
        if (status == 202 || status == 404) {
          expect(
            harness.server.requests.where(
              (r) => r.path == path && r.method == 'GET',
            ),
            hasLength(1),
          );
        }
        expect(remote.objects['one.ics']!.etag, original.etag);
        final pending = _singleTask(await repo.loadPendingSyncTasks());
        expect(pending.localId, original.localId);
        expect(pending.etag, original.etag);
        expect(
          pending.syncStatus,
          deleting
              ? TaskSyncStatus.pendingDelete
              : TaskSyncStatus.pendingUpdate,
        );
        final visible = (await repo.loadTasks() as Success<List<Task>>).value;
        if (deleting) {
          expect(visible.single.uid, other.uid);
        } else {
          expect(
            visible.singleWhere((t) => t.uid == original.uid).title,
            'Edited',
          );
        }
        final retry = await sync.syncAccount(fixture.account);
        expect((retry as Success<TaskSyncSummary>).value.pushedChanges, 1);
        expect(retry.value.hasWarnings, isFalse);
        expect(writes.map((r) => r.method), [method, method]);
        for (final request in writes) {
          expect(request.headers['if-match'], original.etag);
        }
        expect(
          (await repo.loadPendingSyncTasks() as Success<List<Task>>).value,
          isEmpty,
        );
        if (deleting) {
          expect(remote.objects.containsKey('one.ics'), isFalse);
        } else {
          expect(
            remote.objects['one.ics']!.calendarData,
            contains('SUMMARY:Edited'),
          );
        }
      },
    );
  }

  for (final (status, condition, reason) in [
    (404, '', WriteRejection.permission),
    (403, '', WriteRejection.permission),
    (403, '<c:valid-calendar-data/>', WriteRejection.invalidData),
    (409, '<c:no-uid-conflict/>', WriteRejection.identifier),
    (403, '<c:max-resource-size/>', WriteRejection.size),
    (409, '', WriteRejection.other),
  ]) {
    test('HTTP $status $reason survives restart and guarded retry', () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      remote.addTask(
        objectName: 'one.ics',
        calendarData: _vtodo(uid: 'one', summary: 'Original'),
      );
      await harness.syncService.syncAccount(fixture.account);
      final tasks = harness.taskRepository;
      final original = _singleTask(await tasks.loadTasks());
      final path = original.remoteUri!.path;
      await tasks.updateTask(
        original.copyWith(
          title: 'Edited',
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      harness.server.fail(
        method: 'PUT',
        path: path,
        statusCode: status,
        body:
            '<d:error xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">$condition</d:error>',
      );
      final result = await harness.syncService.pushAccountChanges(
        fixture.account,
      );
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.rejected.single.message, reason.message);
      expect(summary.warnings, isEmpty);
      final (repo, sync) = harness.restartFromDisk();
      harness.server.clearFailures();
      // Another task can sync while the rejected one waits.
      await repo.createTask(
        _localTask(
          localId: newTaskLocalId(),
          accountId: fixture.account.accountId,
          collectionId: fixture.collection.collectionId,
          uid: 'other',
          title: 'Unrelated',
          now: DateTime.utc(2026, 12, 24),
        ),
      );
      final automatic = await sync.syncAccount(
        fixture.account,
        userInitiated: false,
      );
      expect((automatic as Success<TaskSyncSummary>).value.pushedChanges, 1);
      expect(automatic.value.rejected.single.message, reason.message);
      final cached = _taskByUid(await repo.loadTasks(), 'one');
      expect(cached.title, 'Edited');
      expect(cached.etag, original.etag);
      expect(cached.writeRejection, reason);
      expect(cached.syncStatus, TaskSyncStatus.pendingUpdate);
      expect(cached.conflictDraft, isNull);
      final writes = harness.server.requests.where(
        (r) => r.method == 'PUT' && r.path == path,
      );
      expect(writes, hasLength(1));
      final retried = await sync.syncAccount(fixture.account);
      expect((retried as Success<TaskSyncSummary>).value.hasWarnings, isFalse);
      expect(writes.map((r) => r.headers['if-match']), [
        original.etag,
        original.etag,
      ]);
      expect(
        remote.objects['one.ics']!.calendarData,
        contains('SUMMARY:Edited'),
      );
      expect(_taskByUid(await repo.loadTasks(), 'one').writeRejection, isNull);
    });
  }

  test('a delayed deletion clears only after the resource is gone', () async {
    final fixture = await demoAccount();
    final remote = fixture.remoteCollection;
    remote.addTask(
      objectName: 'delayed.ics',
      calendarData: _vtodo(uid: 'delayed', summary: 'Delayed'),
    );
    await harness.syncService.syncAccount(fixture.account);
    final tasks = harness.taskRepository;
    final task = _singleTask(await tasks.loadTasks());
    final path = task.remoteUri!.path;
    await tasks.deleteTask(task.localId);
    harness.server.fail(method: 'DELETE', path: path, statusCode: 202);
    await harness.syncService.pushAccountChanges(fixture.account);
    expect(
      _singleTask(await tasks.loadPendingSyncTasks()).deletePaused,
      isTrue,
    );

    // A failed explicit retry must not release the pause on disk.
    harness.server.fail(method: 'DELETE', path: path, statusCode: 503);
    final failed = await harness.syncService.syncAccount(fixture.account);
    expect(
      (failed as Failure<TaskSyncSummary>).error.code,
      AppErrorCode.serverUnavailable,
    );
    final (repo, sync) = harness.restartFromDisk();
    harness.server.clearFailures();
    remote.removeObject('delayed.ics');
    await sync.syncAccount(fixture.account, userInitiated: false);
    expect(_singleTask(await repo.loadPendingSyncTasks()).deletePaused, isTrue);
    final retry = await sync.syncAccount(fixture.account);
    expect((retry as Success<TaskSyncSummary>).value.hasWarnings, isFalse);
    expect(
      (await repo.loadPendingSyncTasks() as Success<List<Task>>).value,
      isEmpty,
    );
    final requests = harness.server.requests.where((r) => r.path == path);
    expect(requests.map((r) => r.method), [
      'DELETE',
      'GET',
      'DELETE',
      'DELETE',
      'GET',
    ]);
    for (final request in requests.where((r) => r.method == 'DELETE')) {
      expect(request.headers['if-match'], task.etag);
    }
  });

  for (final keepLocal in [false, true]) {
    test(
      'a refused delete needs review after a server edit (keep local: $keepLocal)',
      () async {
        final fixture = await demoAccount();
        final remote = fixture.remoteCollection;
        remote.addTask(
          objectName: 'changed.ics',
          calendarData: _vtodo(uid: 'changed', summary: 'Original'),
        );
        await harness.syncService.syncAccount(fixture.account);
        final tasks = harness.taskRepository;
        final task = _singleTask(await tasks.loadTasks());
        final path = task.remoteUri!.path;
        await tasks.deleteTask(task.localId);
        harness.server.fail(method: 'DELETE', path: path, statusCode: 405);
        await harness.syncService.pushAccountChanges(fixture.account);
        harness.server.clearFailures();
        final changed = remote.putObject(
          objectName: 'changed.ics',
          calendarData: _vtodo(uid: task.uid, summary: 'New version'),
        );
        final (repo, sync) = harness.restartFromDisk();
        final result = await sync.syncAccount(fixture.account);
        expect(
          (result as Success<TaskSyncSummary>).value.warnings.single.action,
          TaskSyncStatus.pendingDelete,
        );
        final conflict = _singleTask(await repo.loadTasks());
        expect(conflict.title, 'New version');
        expect(
          conflict.conflictDraft?.syncStatus,
          TaskSyncStatus.pendingDelete,
        );
        expect(conflict.conflictDraft?.etag, task.etag);
        final decision = await repo.resolveTaskConflict(
          conflict,
          keepLocal: keepLocal,
        );
        expect(decision, isA<Success<Task>>());
        await sync.pushAccountChanges(fixture.account);
        final writes = harness.server.requests.where(
          (r) => r.path == path && (r.method == 'DELETE' || r.method == 'PUT'),
        );
        expect(writes.every((r) => r.method == 'DELETE'), isTrue);
        expect(writes.map((r) => r.headers['if-match']), [
          task.etag,
          task.etag,
          if (keepLocal) changed.etag,
        ]);
        expect(remote.objects.containsKey('changed.ics'), !keepLocal);
        expect(
          (await repo.loadPendingSyncTasks() as Success<List<Task>>).value,
          isEmpty,
        );
      },
    );
  }

  test(
    'a UID collision cannot redirect a draft or turn its retry into an update',
    () async {
      final fixture = await demoAccount();
      final draft = _localTask(
        localId: newTaskLocalId(),
        accountId: fixture.account.accountId,
        collectionId: fixture.collection.collectionId,
        uid: newTaskUid(),
        title: 'Unsent draft',
        now: DateTime.utc(2026, 12, 24),
      );
      await harness.taskRepository.createTask(draft);
      final path =
          '${fixture.remoteCollection.path}${calDavCreateFileName(draft)}';
      harness.server.fail(
        method: 'PUT',
        path: path,
        statusCode: 403,
        body:
            '<d:error xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">'
            '<c:no-uid-conflict><d:href>/other.ics</d:href></c:no-uid-conflict></d:error>',
      );
      await harness.syncService.syncAccount(fixture.account);
      final (repo, sync) = harness.restartFromDisk();
      final held = _singleTask(await repo.loadTasks());
      expect(held.writeRejection, WriteRejection.identifier);
      expect(held.syncStatus, TaskSyncStatus.pendingCreate);
      expect(held.remoteUri, isNull);
      expect(held.uid, draft.uid);
      harness.server.clearFailures();
      await sync.pushAccountChanges(fixture.account);
      final writes = harness.server.requests.where((r) => r.method == 'PUT');
      expect(writes, hasLength(1));
      harness.server.fail(method: 'PUT', path: path, statusCode: 503);
      expect(
        await sync.syncAccount(fixture.account),
        isA<Failure<TaskSyncSummary>>(),
      );
      harness.server.clearFailures();
      await sync.pushAccountChanges(fixture.account);
      expect(writes, hasLength(2));
      expect(
        _singleTask(await repo.loadTasks()).writeRejection,
        WriteRejection.identifier,
      );
      await sync.syncAccount(fixture.account);
      expect(writes.map((r) => r.path), [path, path, path]);
      expect(writes.map((r) => r.headers['if-none-match']), ['*', '*', '*']);
      expect(
        harness.server.requests.any((r) => r.path == '/other.ics'),
        isFalse,
      );
      expect(_singleTask(await repo.loadTasks()).writeRejection, isNull);
    },
  );

  test('HTTP 507 preserves the create target across failed retries', () async {
    final fixture = await demoAccount();
    final draft = _localTask(
      localId: newTaskLocalId(),
      accountId: fixture.account.accountId,
      collectionId: fixture.collection.collectionId,
      uid: newTaskUid(),
      title: 'Queued create',
      now: DateTime.utc(2026, 12, 23),
    );
    await harness.taskRepository.createTask(draft);
    final remote = fixture.remoteCollection;
    final path = '${remote.path}${calDavCreateFileName(draft)}';
    harness.server.fail(method: 'PUT', path: path, statusCode: 507);
    final puts = harness.server.requests.where((r) => r.method == 'PUT');
    for (final attempt in [1, 2]) {
      final result = await harness.syncService.syncAccount(fixture.account);
      expect((result as Success<TaskSyncSummary>).value.hasWarnings, isTrue);
      await harness.syncService.pushAccountChanges(fixture.account);
      expect(puts, hasLength(attempt));
    }
    // A temporary outage during Retry must not release the saved pause.
    harness.server.clearFailures();
    harness.server.fail(method: 'PUT', path: path, statusCode: 503);
    final failed = await harness.syncService.syncAccount(fixture.account);
    expect(failed, isA<Failure<TaskSyncSummary>>());
    expect(puts, hasLength(3));
    harness.server.clearFailures();
    final (repo, sync) = harness.restartFromDisk();
    await sync.pushAccountChanges(fixture.account);
    await sync.syncAccount(fixture.account, userInitiated: false);
    expect(puts, hasLength(3));
    await sync.syncAccount(fixture.account);
    expect(puts.map((r) => r.path), [path, path, path, path]);
    for (final put in puts) {
      expect(put.headers['if-none-match'], '*');
      expect(put.body, contains('UID:${draft.uid}\r\n'));
    }
    expect(remote.objects, hasLength(1));
    expect(
      _singleTask(await repo.loadTasks()).syncStatus,
      TaskSyncStatus.synced,
    );
  });

  for (final storedBeforeTimeout in [false, true]) {
    test('a create retries the same UID and filename after a 408 and restart '
        '(server stored the write: $storedBeforeTimeout)', () async {
      final fixture = await demoAccount();
      final draft = _localTask(
        localId: newTaskLocalId(),
        accountId: fixture.account.accountId,
        collectionId: fixture.collection.collectionId,
        uid: newTaskUid(),
        title: 'Queued create',
        now: DateTime.utc(2026, 6, 24, 10),
      );
      await harness.taskRepository.createTask(draft);
      final remote = fixture.remoteCollection;
      final name = calDavCreateFileName(draft);
      final objectPath = '${remote.path}$name';
      harness.server.fail(method: 'PUT', path: objectPath, statusCode: 408);
      if (storedBeforeTimeout) {
        // The origin accepted the write before the gateway timed out.
        harness.server.beforeRequest = (request) {
          if (request.method == 'PUT' && request.path == objectPath) {
            remote.putObject(objectName: name, calendarData: request.body);
          }
        };
      }
      final failedSync = await harness.syncService.syncAccount(fixture.account);
      expect(
        (failedSync as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.serverUnavailable,
      );
      expect(remote.objects.containsKey(name), storedBeforeTimeout);
      final accepted = remote.objects[name];
      harness.server.beforeRequest = null;
      harness.server.clearFailures();

      // Reconstruct the queue and uploader from SQLite with no in-memory
      // draft or pending request available to the restarted service.
      final (repo, sync) = harness.restartFromDisk();
      final queued = _singleTask(await repo.loadPendingSyncTasks());
      expect(queued.localId, draft.localId);
      expect(queued.uid, draft.uid);
      expect(queued.remoteUri, isNull);
      expect(queued.syncStatus, TaskSyncStatus.pendingCreate);
      final retry = await sync.syncAccount(fixture.account);
      final summary = (retry as Success<TaskSyncSummary>).value;
      expect(summary.hasWarnings, isFalse);
      expect(summary.rejected, isEmpty);
      expect(summary.pushedChanges, 1);
      final puts = harness.server.requests.where((r) => r.method == 'PUT');
      expect(puts.map((r) => r.path), [objectPath, objectPath]);
      expect(name, endsWith('.ics'));
      expect(name, isNot(contains(draft.uid)));
      expect(name, isNot(contains(draft.accountId)));
      for (final put in puts) {
        expect(put.headers['if-none-match'], '*');
        expect(put.body, contains('UID:${draft.uid}\r\n'));
      }
      expect(remote.objects.keys, [name]);
      if (accepted != null) expect(remote.objects[name], same(accepted));
      final cached = _singleTask(await repo.loadTasks());
      expect(cached.uid, draft.uid);
      expect(cached.title, draft.title);
      expect(cached.remoteUri?.path, objectPath);
      expect(cached.syncStatus, TaskSyncStatus.synced);
      expect(cached.conflictDraft, isNull);
    });
  }

  test(
    'keeps pending update and delete recoverable when uploads fail',
    () async {
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );
      final now = DateTime.utc(2026, 6, 24, 10);
      fixture.remoteCollection
        ..addTask(
          objectName: 'queued-update.ics',
          calendarData: _vtodo(uid: 'queued-update', summary: 'Original'),
        )
        ..addTask(
          objectName: 'queued-delete.ics',
          calendarData: _vtodo(uid: 'queued-delete', summary: 'Delete me'),
        );
      await harness.syncService.syncAccount(fixture.account);

      final updateTask = _taskByUid(
        await harness.taskRepository.loadTasks(),
        'queued-update',
      );
      final deleteTask = _taskByUid(
        await harness.taskRepository.loadTasks(),
        'queued-delete',
      );
      final updatePath = '${fixture.remoteCollection.path}queued-update.ics';
      final deletePath = '${fixture.remoteCollection.path}queued-delete.ics';

      harness.server.fail(method: 'PUT', path: updatePath, statusCode: 408);
      await harness.taskRepository.updateTask(
        updateTask.copyWith(
          title: 'Edited while offline',
          updatedAt: now.add(const Duration(minutes: 1)),
          clearLastSyncedAt: true,
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      final failedUpdateSync = await harness.syncService.syncAccount(
        fixture.account,
      );
      expect(
        (failedUpdateSync as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.serverUnavailable,
      );
      var cachedUpdate = _taskByUid(
        await harness.taskRepository.loadTasks(),
        'queued-update',
      );
      expect(cachedUpdate.title, 'Edited while offline');
      expect(cachedUpdate.syncStatus, TaskSyncStatus.pendingUpdate);

      harness.server.clearFailure(method: 'PUT', path: updatePath);
      final updateRetry = await harness.syncService.syncAccount(
        fixture.account,
      );
      expect((updateRetry as Success<TaskSyncSummary>).value.pushedChanges, 1);
      expect(
        fixture.remoteCollection.objects['queued-update.ics']!.calendarData,
        contains('SUMMARY:Edited while offline'),
      );
      cachedUpdate = _taskByUid(
        await harness.taskRepository.loadTasks(),
        'queued-update',
      );
      expect(cachedUpdate.syncStatus, TaskSyncStatus.synced);

      harness.server.fail(method: 'DELETE', path: deletePath, statusCode: 408);
      await harness.taskRepository.deleteTask(deleteTask.localId);
      final failedDeleteSync = await harness.syncService.syncAccount(
        fixture.account,
      );
      expect(
        (failedDeleteSync as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.serverUnavailable,
      );
      expect(
        _rawSyncStatus(harness, deleteTask.localId),
        TaskSyncStatus.pendingDelete.name,
      );
      expect(
        (await harness.taskRepository.loadTasks() as Success<List<Task>>).value
            .map((task) => task.uid),
        isNot(contains('queued-delete')),
      );

      harness.server.clearFailure(method: 'DELETE', path: deletePath);
      final deleteRetry = await harness.syncService.syncAccount(
        fixture.account,
      );
      expect((deleteRetry as Success<TaskSyncSummary>).value.pushedChanges, 1);
      expect(
        fixture.remoteCollection.objects,
        isNot(contains('queued-delete.ics')),
      );
      expect(_rawSyncStatus(harness, deleteTask.localId), isNull);
    },
  );

  test(
    'resolves a pending create UID conflict from the refreshed remote task',
    () async {
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );
      final now = DateTime.utc(2026, 6, 24, 10);
      final draft = _localTask(
        localId: 'local-conflict',
        accountId: fixture.account.accountId,
        collectionId: fixture.collection.collectionId,
        uid: 'conflict',
        title: 'Local duplicate',
        now: now,
      );
      fixture.remoteCollection.addTask(
        objectName: calDavCreateFileName(draft),
        calendarData: _vtodo(uid: draft.uid, summary: 'Remote wins'),
      );
      await harness.taskRepository.createTask(draft);

      final result = await harness.syncService.syncAccount(fixture.account);
      final summary = (result as Success<TaskSyncSummary>).value;

      expect(summary.hasWarnings, true);
      expect(summary.warnings.single.action, TaskSyncStatus.pendingCreate);
      expect(summary.warnings.single.taskTitle, 'Local duplicate');
      final cached = _singleTask(await harness.taskRepository.loadTasks());
      expect(cached.uid, 'conflict');
      expect(cached.title, 'Remote wins');
      expect(cached.conflictDraft?.title, 'Local duplicate');
      expect(cached.syncStatus, TaskSyncStatus.syncConflict);
      expect(_rawSyncStatus(harness, 'local-conflict'), isNull);
    },
  );

  test(
    'surfaces task-specific warnings for update and delete ETag conflicts',
    () async {
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );
      final now = DateTime.utc(2026, 6, 24, 10);
      fixture.remoteCollection
        ..addTask(
          objectName: 'etag-update.ics',
          calendarData: _vtodo(uid: 'etag-update', summary: 'Remote original'),
        )
        ..addTask(
          objectName: 'etag-delete.ics',
          calendarData: _vtodo(uid: 'etag-delete', summary: 'Keep remote'),
        );
      await harness.syncService.syncAccount(fixture.account);

      final updateTask = _taskByUid(
        await harness.taskRepository.loadTasks(),
        'etag-update',
      );
      fixture.remoteCollection.putObject(
        objectName: 'etag-update.ics',
        calendarData: _vtodo(uid: 'etag-update', summary: 'Remote newer'),
      );
      await harness.taskRepository.updateTask(
        updateTask.copyWith(
          title: 'Local stale edit',
          updatedAt: now.add(const Duration(minutes: 1)),
          clearLastSyncedAt: true,
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );

      final updateConflict = await harness.syncService.syncAccount(
        fixture.account,
      );
      final updateSummary = (updateConflict as Success<TaskSyncSummary>).value;
      expect(
        updateSummary.warnings.single.action,
        TaskSyncStatus.pendingUpdate,
      );
      expect(updateSummary.warnings.single.taskTitle, 'Local stale edit');
      expect(
        _taskByUid(
          await harness.taskRepository.loadTasks(),
          'etag-update',
        ).title,
        'Remote newer',
      );
      expect(
        _taskByUid(
          await harness.taskRepository.loadTasks(),
          'etag-update',
        ).syncStatus,
        TaskSyncStatus.syncConflict,
      );

      final deleteTask = _taskByUid(
        await harness.taskRepository.loadTasks(),
        'etag-delete',
      );
      fixture.remoteCollection.putObject(
        objectName: 'etag-delete.ics',
        calendarData: _vtodo(uid: 'etag-delete', summary: 'Remote kept newer'),
      );
      await harness.taskRepository.deleteTask(deleteTask.localId);

      final deleteConflict = await harness.syncService.syncAccount(
        fixture.account,
      );
      final deleteSummary = (deleteConflict as Success<TaskSyncSummary>).value;
      expect(
        deleteSummary.warnings.single.action,
        TaskSyncStatus.pendingDelete,
      );
      expect(deleteSummary.warnings.single.taskTitle, 'Keep remote');
      expect(
        _taskByUid(
          await harness.taskRepository.loadTasks(),
          'etag-delete',
        ).title,
        'Remote kept newer',
      );
      expect(
        _taskByUid(
          await harness.taskRepository.loadTasks(),
          'etag-delete',
        ).syncStatus,
        TaskSyncStatus.syncConflict,
      );
    },
  );

  test(
    'authentication failure asks the user to reconnect the account',
    () async {
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );
      await harness.credentialStore.deleteAccountCredentials(
        fixture.account.accountId,
      );

      final result = await harness.syncService.syncAccount(fixture.account);
      final failure = result as Failure<TaskSyncSummary>;

      expect(failure.error.code, AppErrorCode.authenticationFailed);
      expect(failure.error.message, contains('Reconnect'));
    },
  );

  test(
    'a timed-out list check keeps cached tasks until absence is confirmed',
    () async {
      final fixture = await demoAccount();
      final account = harness.server.account('demo');
      final omitted = account.addTaskCollection(
        id: 'extra',
        displayName: 'Extra',
      );
      omitted.addTask(
        objectName: 'cached.ics',
        calendarData: _vtodo(uid: 'cached', summary: 'Keep this'),
      );
      expect(
        await harness.syncService.syncAccount(fixture.account),
        isA<Success<TaskSyncSummary>>(),
      );
      final cached = _singleTask(await harness.taskRepository.loadTasks());
      final originalToken = fixture.remoteCollection.syncToken;
      fixture.remoteCollection.addTask(
        objectName: 'new.ics',
        calendarData: _vtodo(uid: 'new', summary: 'Fetch later'),
      );
      account.collections.remove(omitted.id);
      harness.server.requests.clear();
      harness.server.fail(
        method: 'PROPFIND',
        path: omitted.path,
        statusCode: 408,
      );

      final result = await harness.syncService.syncAccount(fixture.account);
      expect(
        (result as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.serverUnavailable,
      );
      final probe = harness.server.requests.last;
      expect(probe.method, 'PROPFIND');
      expect(probe.path, omitted.path);
      expect(probe.headers['depth'], '0');
      expect(
        _singleTask(await harness.taskRepository.loadTasks()).uid,
        'cached',
      );
      final lists = await harness.taskRepository.loadTaskCollections(
        cached.accountId,
      );
      final saved = (lists as Success<List<TaskCollection>>).value;
      expect(saved, hasLength(2));
      final kept = saved.singleWhere(
        (list) => list.collectionId == fixture.collection.collectionId,
      );
      expect(kept.syncToken, originalToken);

      // A later direct 404 confirms the removal. The list still stays local
      // until the user decides what to do with the cached tasks.
      harness.server.clearFailures();
      final retry = await harness.syncService.syncAccount(fixture.account);
      final summary = (retry as Success<TaskSyncSummary>).value;
      final removed = summary.removedLists.single;
      expect(removed.collection.collectionId, cached.collectionId);
      expect(removed.taskCount, 1);
      final tasks = await harness.taskRepository.loadTasks();
      expect(_taskByUid(tasks, 'cached').title, 'Keep this');
      expect(_taskByUid(tasks, 'new').title, 'Fetch later');
    },
  );

  test(
    'logs HTTP 408 details without secrets when sync refresh fails',
    () async {
      hierarchicalLoggingEnabled = true;
      Logger.root.level = Level.ALL;
      final logStore = AppLogStore(printToConsole: false);
      final subscription = Logger.root.onRecord.listen(logStore.addRecord);
      addTearDown(() async {
        await subscription.cancel();
        logStore.dispose();
      });
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );
      harness.server.fail(
        method: 'REPORT',
        path: fixture.remoteCollection.path,
        statusCode: 408,
      );

      final result = await harness.syncService.syncAccount(fixture.account);

      expect(
        (result as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.serverUnavailable,
      );
      final logs = logStore.entries.map((entry) => entry.format()).join('\n');
      expect(logs, contains(RegExp(r'REPORT status=408 duration=\d+ms')));
      expect(logs, isNot(contains('127.0.0.1')));
      expect(logs, isNot(contains(fixture.remoteCollection.path)));
      expect(logs, isNot(contains('secret')));
    },
  );

  test('sync diagnostics omit task data even on a refused write', () async {
    final records = <LogRecord>[];
    final store = AppLogStore(printToConsole: false);
    final subscription = Logger.root.onRecord.listen((record) {
      records.add(record);
      store.addRecord(record);
    });
    addTearDown(() async {
      await subscription.cancel();
      store.dispose();
    });
    final fixture = await harness.addAccount(
      accountId: 'private-account',
      username: 'private-user',
      password: 'private-password',
      collectionId: 'private-list',
      collectionName: 'private-display',
    );
    final account = fixture.account;
    final repo = harness.taskRepository;
    final sync = harness.syncService;
    final draft = _localTask(
      localId: 'private-local',
      accountId: account.accountId,
      collectionId: fixture.collection.collectionId,
      uid: 'private-uid',
      title: 'private-title',
      description: 'private-notes',
      now: DateTime.utc(2026, 12, 24),
    );
    await repo.createTask(draft);
    await sync.syncAccount(account);
    final saved = _singleTask(await repo.loadTasks());
    expect(saved.syncStatus, TaskSyncStatus.synced);
    await repo.updateTask(
      saved.copyWith(
        title: 'private-edit',
        syncStatus: TaskSyncStatus.pendingUpdate,
      ),
    );
    harness.server.fail(
      method: 'PUT',
      path: saved.remoteUri!.path,
      statusCode: 405,
      body:
          '<d:error xmlns:d="DAV:"><d:responsedescription>'
          'private-xml\r\nBEGIN:VCALENDAR\r\nSUMMARY:private-payload\r\n'
          'END:VCALENDAR</d:responsedescription></d:error>',
    );
    final result = await sync.pushAccountChanges(account);
    expect((result as Success<TaskSyncSummary>).value.hasWarnings, isTrue);
    harness.server.clearFailures();
    await sync.syncAccount(account);
    await repo.deleteTask(saved.localId);
    await sync.pushAccountChanges(account);
    for (final logs in [
      records.map((record) => record.message).join('\n'),
      (await store.exportText() as Success<String>).value,
    ]) {
      expect(logs, contains(RegExp(r'PUT status=405 duration=\d+ms')));
      expect(logs, contains('DELETE status='));
      expect(logs, contains('action=pendingUpdate'));
      expect(logs, isNot(contains('private-')));
      expect(logs, isNot(contains(saved.localId)));
      expect(logs, isNot(contains(saved.etag!)));
      expect(logs, isNot(contains('BEGIN:VCALENDAR')));
      expect(logs, isNot(contains('d:responsedescription')));
    }
    expect(records.map((record) => record.error), everyElement(isNull));
  });

  test(
    'malformed CalDAV XML fails safely without corrupting cached tasks',
    () async {
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );
      fixture.remoteCollection.addTask(
        objectName: 'safe-cache.ics',
        calendarData: _vtodo(uid: 'safe-cache', summary: 'Cached task'),
      );
      await harness.syncService.syncAccount(fixture.account);
      expect(
        _singleTask(await harness.taskRepository.loadTasks()).title,
        'Cached task',
      );

      harness.server.fail(
        method: 'PROPFIND',
        path: '/principals/demo/',
        statusCode: 207,
        body: '<not-xml',
      );
      final result = await harness.syncService.syncAccount(fixture.account);

      expect(result, isA<Failure<TaskSyncSummary>>());
      final cached = _singleTask(await harness.taskRepository.loadTasks());
      expect(cached.uid, 'safe-cache');
      expect(cached.title, 'Cached task');
      expect(cached.syncStatus, TaskSyncStatus.synced);
    },
  );

  group('same-account moves', () {
    late _AccountFixture fixture;
    late FakeCalDavTaskCollection destination;
    late String destinationId;
    late Uri target;
    const filename = 'opaque-name.ics';

    setUp(() async {
      fixture = await demoAccount();
      destination = harness.server
          .account('demo')
          .addTaskCollection(id: 'archive', displayName: 'Archive');
      destination.bumpVersion();
      final url = destination.collectionUrl(harness.server.origin);
      destinationId = calDavResourceId(fixture.account.accountId, url);
      target = url.resolve(filename);
    });

    Future<Task> queueMove({
      String? title,
      List<String> extra = const [],
    }) async {
      fixture.remoteCollection.addTask(
        objectName: filename,
        calendarData: _vtodo(
          uid: 'move-me',
          summary: 'Original',
          customProperties: ['X-OTHER:Keep', ...extra],
        ),
      );
      await harness.syncService.syncAccount(fixture.account);
      final original = _singleTask(await harness.taskRepository.loadTasks());
      await harness.taskRepository.updateTask(
        original.copyWith(
          collectionId: destinationId,
          title: title,
          syncStatus: TaskSyncStatus.pendingUpdate,
          updatedAt: DateTime.utc(2026, 12, 15),
        ),
      );
      harness.server.requests.clear();
      return original;
    }

    Future<Result<TaskSyncSummary>> push() =>
        harness.syncService.pushAccountChanges(fixture.account);

    test(
      'an unresolved alarm stops only its own move and can be retried',
      () async {
        final original = await queueMove(
          title: 'Edited offline',
          extra: const [
            'BEGIN:VALARM',
            'ACTION:AUDIO',
            'TRIGGER;RELATED=END:-PT15M',
            'END:VALARM',
          ],
        );
        final repo = harness.taskRepository;
        await repo.createTask(
          _localTask(
            localId: 'second',
            accountId: fixture.account.accountId,
            collectionId: fixture.collection.collectionId,
            uid: 'second',
            title: 'Another task',
            now: DateTime.utc(2026, 12, 23),
          ),
        );
        final result = (await push() as Success<TaskSyncSummary>).value;
        expect(result.rejected.single.message, invalidTaskAlarm.message);
        expect(result.pushedChanges, 1);
        expect(harness.server.requests.map((r) => r.method), ['PUT']);
        expect(destination.objects, isEmpty);
        expect(fixture.remoteCollection.objects[filename]!.etag, original.etag);
        final blocked = _taskByUid(await repo.loadTasks(), 'move-me');
        expect(blocked.syncStatus, TaskSyncStatus.syncError);
        expect(blocked.remoteUri, original.remoteUri);
        expect(blocked.etag, original.etag);
        expect(blocked.title, 'Edited offline');
        await repo.updateTask(
          blocked.copyWith(
            dueAt: DateTime.utc(2026, 12, 24, 1),
            syncStatus: blocked.syncStatusAfterEdit,
          ),
        );
        final retry = (await push() as Success<TaskSyncSummary>).value;
        expect(retry.rejected, isEmpty);
        expect(retry.pushedChanges, 1);
        expect(fixture.remoteCollection.objects.containsKey(filename), isFalse);
        final moved = _taskByUid(await repo.loadTasks(), 'move-me');
        expect(moved.remoteUri, target);
        expect(moved.reminderAt, isNull);
        expect(moved.syncStatus, TaskSyncStatus.synced);
        expect(
          moved.sourceCalendarData,
          contains('TRIGGER;RELATED=END:-PT15M'),
        );
      },
    );

    Future<Task> loadLegacyAlias() async {
      final object = fixture.remoteCollection.addTask(
        objectName: filename,
        calendarData: _vtodo(uid: 'alias', summary: 'Original'),
      );
      expect(
        await harness.syncService.syncAccount(fixture.account),
        isA<Success<TaskSyncSummary>>(),
      );
      // Older clients cached out-of-list hrefs that new REPORTs reject.
      // Keep the confirmed list and ETag while restoring that cached address.
      final cached = _singleTask(await harness.taskRepository.loadTasks());
      final backing = fixture.remoteAccount.addTaskCollection(
        id: 'objects',
        displayName: 'Objects',
        supportsTasks: false,
      );
      fixture.remoteCollection.removeObject(filename);
      backing.objects[filename] = object;
      final alias = backing
          .collectionUrl(harness.server.origin)
          .resolve(filename);
      harness.database.raw.execute(
        'UPDATE tasks SET local_id = ?, remote_uri = ? WHERE local_id = ?',
        [
          calDavResourceId(cached.accountId, alias),
          alias.toString(),
          cached.localId,
        ],
      );
      harness.server.requests.clear();
      final task = _singleTask(await harness.taskRepository.loadTasks());
      expect(task.remoteCollectionId, fixture.collection.collectionId);
      expect(task.remoteUri!.path, '${backing.path}$filename');
      return task;
    }

    test('moves a task whose cached href is outside its list', () async {
      final original = await loadLegacyAlias();
      await harness.taskRepository.updateTask(
        original.copyWith(
          collectionId: destinationId,
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      expect(await push(), isA<Success<TaskSyncSummary>>());
      final requests = harness.server.requests;
      expect(requests.map((r) => r.method), ['MOVE', 'GET']);
      expect(requests.first.path, original.remoteUri!.path);
      expect(requests.first.headers['destination'], target.toString());
      final moved = _singleTask(await harness.taskRepository.loadTasks());
      expect(moved.remoteCollectionId, destinationId);
      expect(moved.remoteUri, target);
    });

    test('an alias under another known list does not cause a MOVE', () async {
      final original = await loadLegacyAlias();
      final parent = original.remoteUri!.resolve('.');
      await harness.taskRepository.saveTaskCollection(
        fixture.collection.copyWith(
          collectionId: calDavResourceId(original.accountId, parent),
          collectionUrl: parent,
        ),
      );
      await harness.taskRepository.updateTask(
        original.copyWith(
          title: 'Only the title',
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      expect(await push(), isA<Success<TaskSyncSummary>>());
      final request = harness.server.requests.single;
      expect(request.method, 'PUT');
      expect(request.path, original.remoteUri!.path);
      final edited = _singleTask(await harness.taskRepository.loadTasks());
      expect(edited.remoteCollectionId, fixture.collection.collectionId);
    });

    test('a queued legacy move still uses its known source href', () async {
      final original = await queueMove();
      harness.database.raw.execute(
        'UPDATE tasks SET remote_collection_id = NULL WHERE local_id = ?',
        [original.localId],
      );
      expect(await push(), isA<Success<TaskSyncSummary>>());
      expect(harness.server.requests.map((r) => r.method), ['MOVE', 'GET']);
      final moved = _singleTask(await harness.taskRepository.loadTasks());
      expect(moved.remoteCollectionId, destinationId);
    });

    test('DELETE refuses malformed or mismatched cached sources', () async {
      final original = await loadLegacyAlias();
      for (final source in [
        'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:alias\r\n',
        _vtodo(uid: 'different', summary: 'Another task'),
      ]) {
        final result = await HttpCalDavDiscoveryService(client: harness.client)
            .deleteTask(
              serverUrl: fixture.account.serverUrl,
              task: original.copyWith(sourceCalendarData: source),
              username: 'demo',
              password: 'secret',
            );
        expect(
          (result as Failure<void>).error.code,
          AppErrorCode.validationFailed,
        );
        expect(harness.server.requests, isEmpty);
      }
    });

    test('a list-only MOVE keeps the original calendar data', () async {
      final original = await queueMove();
      final data = fixture.remoteCollection.objects[filename]!.calendarData;
      expect(await push(), isA<Success<TaskSyncSummary>>());
      final requests = harness.server.requests;
      expect(requests.map((r) => r.method), ['MOVE', 'GET']);
      expect(requests.first.path, original.remoteUri!.path);
      expect(requests.first.headers['if-match'], original.etag);
      expect(requests.first.headers['destination'], target.toString());
      expect(requests.first.headers['overwrite'], 'F');
      expect(requests.last.path, target.path);
      expect(fixture.remoteCollection.objects, isEmpty);
      final moved = destination.objects[filename]!;
      expect(moved.calendarData, data);
      expect(moved.etag, isNot(original.etag));
      final saved = _singleTask(await harness.taskRepository.loadTasks());
      expect(
        saved.localId,
        calDavResourceId(fixture.account.accountId, target),
      );
      expect(saved.remoteUri, target);
      expect(saved.etag, moved.etag);
      expect(saved.syncStatus, TaskSyncStatus.synced);
      final client = harness.server.createClient();
      addTearDown(client.close);
      final lists = await harness.taskRepository.loadTaskCollections(
        fixture.account.accountId,
      );
      final readBack = await HttpCalDavDiscoveryService(client: client)
          .loadTasks(
            serverUrl: fixture.account.serverUrl,
            accountId: fixture.account.accountId,
            collections: (lists as Success<List<TaskCollection>>).value,
            username: 'demo',
            password: 'secret',
          );
      expect(_singleTask(readBack).collectionId, destinationId);
    });

    for (final native in [true, false]) {
      test('keeps the escaped account path (native MOVE: $native)', () async {
        const username = 'owner@example.test';
        harness.server.escapeTaskAccount = true;
        final owner = await harness.addAccount(
          accountId: 'owner',
          username: username,
          password: 'secret',
          collectionId: 'tasks',
          collectionName: 'Tasks',
        );
        final archive = harness.server
            .account(username)
            .addTaskCollection(id: 'archive', displayName: 'Archive');
        final archiveUri = archive.collectionUrl(harness.server.origin);
        final archiveId = calDavResourceId(owner.account.accountId, archiveUri);
        owner.remoteCollection.addTask(
          objectName: filename,
          calendarData: _vtodo(uid: 'series', summary: 'Before'),
        );
        final service = harness.syncService;
        await service.syncAccount(owner.account);
        final source = _singleTask(await harness.taskRepository.loadTasks());
        expect(source.remoteUri!.path, contains('owner%40example.test'));
        expect(archiveUri.path, contains(username));
        await harness.taskRepository.updateTask(
          source.copyWith(
            collectionId: archiveId,
            title: 'Edited offline',
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        );
        harness.server.requests.clear();
        if (!native) {
          harness.server.allowedMethods = 'GET, PUT, DELETE, REPORT';
          harness.server.fail(
            method: 'MOVE',
            path: source.remoteUri!.path,
            statusCode: 404,
          );
        }
        final result = await service.pushAccountChanges(owner.account);
        expect((result as Success<TaskSyncSummary>).value.pushedChanges, 1);
        final moved = source.remoteUri!.resolve('../archive/$filename');
        final requests = harness.server.requests;
        if (native) {
          expect(requests.map((r) => r.method), ['MOVE', 'GET', 'PUT']);
        } else {
          expect(
            requests.singleWhere((r) => r.method == 'DELETE').path,
            source.remoteUri!.path,
          );
          expect(requests.where((r) => r.method == 'PUT').map((r) => r.path), [
            moved.path,
            moved.path,
          ]);
        }
        expect(requests.first.headers['destination'], moved.toString());
        expect(requests.last.path, moved.path);
        expect(owner.remoteCollection.objects, isEmpty);
        expect(archive.objects, hasLength(1));
        expect(
          await service.syncAccount(owner.account),
          isA<Success<TaskSyncSummary>>(),
        );
        final saved = _singleTask(await harness.taskRepository.loadTasks());
        expect(saved.remoteUri, moved);
        expect(saved.collectionId, archiveId);
        expect(saved.remoteCollectionId, archiveId);
        expect(saved.title, 'Edited offline');
        expect(saved.syncStatus, TaskSyncStatus.synced);
      });
    }

    group('server without MOVE', () {
      Future<Task> queueCopy({String? title, int status = 404}) async {
        final original = await queueMove(title: title);
        harness.server.allowedMethods = 'OPTIONS, GET, HEAD, POST, PUT, DELETE, PROPFIND, PROPPATCH, REPORT';
        harness.server.fail(
          method: 'MOVE',
          path: original.remoteUri!.path,
          statusCode: status,
        );
        return original;
      }

      test(
        'copies, verifies and deletes before uploading an offline rename',
        () async {
          final original = await queueCopy(title: 'Offline edit');
          final data = fixture.remoteCollection.objects[filename]!.calendarData;
          // A provider may return the destination calendar name and server
          // timestamps on GET even though the task itself is unchanged.
          harness.server.beforeRequest = (request) {
            final copy = destination.objects[filename];
            if (request.method == 'GET' &&
                request.path == target.path &&
                copy != null) {
              destination.objects[filename] = FakeCalDavObject(
                objectName: filename,
                calendarData: copy.calendarData
                    .replaceFirst('VERSION:2.0', 'VERSION:2.0\nNAME:Archive')
                    .replaceFirst('20260624T100000Z', '20261217T122359Z'),
                etag: copy.etag,
              );
            }
          };
          final summary = (await push() as Success<TaskSyncSummary>).value;
          expect(summary.pushedChanges, 1);
          expect(summary.hasWarnings, isFalse);
          final requests = harness.server.requests;
          expect(requests.map((r) => r.method), [
            'MOVE',
            'GET',
            'OPTIONS',
            'REPORT',
            'GET',
            'PUT',
            'GET',
            'GET',
            'DELETE',
            'GET',
            'PUT',
          ]);
          expect(requests[3].path, destination.path);
          expect(requests[4].path, target.path);
          expect(requests[5].path, target.path);
          expect(requests[5].headers['if-none-match'], '*');
          expect(requests[5].body, data);
          expect(requests[6].path, target.path);
          expect(requests[7].path, original.remoteUri!.path);
          expect(requests[8].path, original.remoteUri!.path);
          expect(requests[8].headers['if-match'], original.etag);
          expect(requests[9].path, original.remoteUri!.path);
          expect(requests.last.path, target.path);
          expect(requests.last.headers['if-match'], isNot(original.etag));
          expect(requests.last.body, contains('X-OTHER:Keep'));
          expect(fixture.remoteCollection.objects, isEmpty);
          expect(
            destination.objects.values.single.calendarData,
            contains('SUMMARY:Offline edit'),
          );
          harness.server.beforeRequest = null;
          harness.server.requests.clear();
          for (var i = 0; i < 2; i++) {
            await harness.syncService.syncAccount(fixture.account);
            final saved = _singleTask(await harness.taskRepository.loadTasks());
            expect(saved.collectionId, destinationId);
            expect(saved.remoteUri, target);
            expect(saved.title, 'Offline edit');
            expect(saved.syncStatus, TaskSyncStatus.synced);
          }
          expect(
            harness.server.requests.map((r) => r.method),
            isNot(contains('PUT')),
          );
        },
      );

      test(
        'manual retry recovers a previously rejected move without rewriting it',
        () async {
          final original = await queueCopy(status: 405);
          harness.server.allowedMethods = 'GET, PUT';
          final result = (await push() as Success<TaskSyncSummary>).value;
          expect(result.rejected.single.localId, original.localId);
          expect(destination.objects, isEmpty);
          expect(fixture.remoteCollection.objects, hasLength(1));
          harness.server.allowedMethods = 'OPTIONS, GET, PUT, DELETE, REPORT';
          harness.server.requests.clear();
          final retry = await harness.syncService.syncAccount(fixture.account);
          expect((retry as Success<TaskSyncSummary>).value.pushedChanges, 1);
          expect(
            harness.server.requests.where((r) => r.method == 'PUT'),
            hasLength(1),
          );
          expect(fixture.remoteCollection.objects, isEmpty);
          final saved = _singleTask(await harness.taskRepository.loadTasks());
          expect(saved.remoteUri, target);
          expect(saved.syncStatus, TaskSyncStatus.synced);
        },
      );

      for (final name in [filename, 'another-name.ics']) {
        test(
          'an existing identical task at $name cannot authorise deletion',
          () async {
            final original = await queueCopy();
            final copy = destination.addTask(
              objectName: name,
              calendarData: original.sourceCalendarData!,
            );
            final summary = (await push() as Success<TaskSyncSummary>).value;
            expect(summary.rejected.single.localId, original.localId);
            expect(
              fixture.remoteCollection.objects[filename]!.etag,
              original.etag,
            );
            expect(destination.objects[name], same(copy));
            expect(harness.server.requests.last.method, 'REPORT');
          },
        );
      }

      test(
        'a race on the conditional create never overwrites either task',
        () async {
          final original = await queueCopy();
          harness.server.beforeRequest = (request) {
            if (request.method == 'PUT') {
              destination.addTask(
                objectName: filename,
                calendarData: _vtodo(uid: 'other', summary: 'Keep me'),
              );
            }
          };
          final result = (await push() as Success<TaskSyncSummary>).value;
          expect(result.rejected.single.localId, original.localId);
          expect(harness.server.requests.last.method, 'PUT');
          expect(
            destination.objects[filename]!.calendarData,
            contains('Keep me'),
          );
          expect(
            fixture.remoteCollection.objects[filename]!.etag,
            original.etag,
          );
        },
      );

      test(
        'a changed copy cannot authorise removal even with a matching tag',
        () async {
          final original = await queueCopy(title: 'Draft');
          harness.server.beforeRequest = (request) {
            final copy = destination.objects[filename];
            if (copy != null &&
                request.method == 'GET' &&
                request.path == target.path) {
              destination.objects[filename] = FakeCalDavObject(
                objectName: filename,
                etag: copy.etag,
                calendarData: copy.calendarData.replaceFirst(
                  'X-OTHER:Keep',
                  'X-OTHER:Lost',
                ),
              );
            }
          };
          final summary = (await push() as Success<TaskSyncSummary>).value;
          expect(summary.rejected.single.localId, original.localId);
          expect(
            fixture.remoteCollection.objects[filename]!.etag,
            original.etag,
          );
          expect(
            harness.server.requests.map((r) => r.method),
            isNot(contains('DELETE')),
          );
          expect(
            _singleTask(await harness.taskRepository.loadTasks()).title,
            'Draft',
          );
        },
      );

      for (final beforeDelete in [false, true]) {
        test(
          'a source edit during the copy stays reviewable (at DELETE: $beforeDelete)',
          () async {
            final original = await queueCopy(title: 'Offline edit');
            harness.server.beforeRequest = (request) {
              if (request.method == (beforeDelete ? 'DELETE' : 'PUT')) {
                fixture.remoteCollection.putObject(
                  objectName: filename,
                  calendarData: _vtodo(
                    uid: original.uid,
                    summary: 'Newer edit',
                  ),
                );
              }
            };
            final summary = (await push() as Success<TaskSyncSummary>).value;
            expect(summary.warnings.single.localId, original.localId);
            expect(
              harness.server.requests.any((r) => r.method == 'DELETE'),
              beforeDelete,
            );
            expect(
              fixture.remoteCollection.objects[filename]!.calendarData,
              contains('Newer edit'),
            );
            final rows =
                await harness.taskRepository.loadTasks() as Success<List<Task>>;
            final pair = rows.value.singleWhere(
              (t) => t.localId == original.localId,
            );
            expect(pair.title, 'Newer edit');
            expect(pair.conflictDraft?.title, 'Offline edit');
            expect(pair.conflictDraft?.collectionId, destinationId);
          },
        );
      }

      test(
        'a legacy queued DELETE cannot remove an unfinished move destination',
        () async {
          final original = await queueCopy();
          final path = original.remoteUri!.path;
          harness.server.fail(method: 'DELETE', path: path, statusCode: 507);
          final first = (await push() as Success<TaskSyncSummary>).value;
          expect(first.storageBlockedCount, 1);
          final copy = destination.objects[filename]!;
          harness.server.clearFailure(method: 'DELETE', path: path);
          destination.addTask(
            objectName: 'other.ics',
            calendarData: _vtodo(uid: 'other', summary: 'Other'),
          );
          await harness.syncService.syncAccount(
            fixture.account,
            userInitiated: false,
          );
          final tasks = harness.taskRepository;
          final other = _taskByUid(await tasks.loadTasks(), 'other');

          // Older queues could contain the copied resource as a separate
          // deletion. Its list, UID and strong ETag all pass HTTP validation.
          final id = calDavResourceId(original.accountId, target);
          await tasks.updateTask(
            original.copyWith(
              localId: id,
              collectionId: destinationId,
              remoteCollectionId: destinationId,
              remoteUri: target,
              etag: copy.etag,
              syncStatus: TaskSyncStatus.pendingDelete,
            ),
          );
          await tasks.deleteTask(other.localId);
          harness.server.requests.clear();
          final result = (await push() as Success<TaskSyncSummary>).value;
          final deletes = harness.server.requests.where(
            (r) => r.method == 'DELETE',
          );
          expect(deletes.map((r) => r.path), [other.remoteUri!.path]);
          expect(result.pushedChanges, 1);
          expect(result.rejected.single.localId, id);
          expect(result.rejected.single.action, TaskSyncStatus.pendingDelete);
          expect(result.rejected.single.message, contains('move'));

          final (repo, sync) = harness.restartFromDisk();
          final retry = await sync.syncAccount(fixture.account);
          final summary = (retry as Success<TaskSyncSummary>).value;
          expect(summary.rejected.map((r) => r.localId), contains(id));
          expect(deletes, hasLength(1));
          expect(
            fixture.remoteCollection.objects[filename]!.etag,
            original.etag,
          );
          expect(destination.objects[filename], same(copy));
          final held = _singleTask(await repo.loadPendingSyncTasks());
          expect(held.localId, id);
          expect(held.deletePaused, isTrue);
          expect(held.remoteUri, target);
          expect(held.etag, copy.etag);
          final receipts = repo.database.raw.select(
            'SELECT target_uri FROM task_move_copies',
          );
          expect(receipts.single['target_uri'], target.toString());
        },
      );

      test('HTTP 507 retries only the fallback DELETE', () async {
        final original = await queueCopy();
        final path = original.remoteUri!.path;
        harness.server.fail(method: 'DELETE', path: path, statusCode: 507);
        expect(
          (await push() as Success<TaskSyncSummary>).value.hasWarnings,
          isTrue,
        );
        final copy = destination.objects[filename]!;
        harness.server.clearFailure(method: 'DELETE', path: path);
        harness.server.requests.clear();
        final (repo, sync) = harness.restartFromDisk();
        await sync.syncAccount(fixture.account, userInitiated: false);
        final writes = harness.server.requests.where(
          (r) => const {'MOVE', 'PUT', 'DELETE'}.contains(r.method),
        );
        expect(writes, isEmpty);
        expect(fixture.remoteCollection.objects, hasLength(1));
        expect(_singleTask(await repo.loadTasks()).collectionId, destinationId);
        final retry = await sync.syncAccount(fixture.account);
        expect((retry as Success<TaskSyncSummary>).value.pushedChanges, 1);
        expect(writes.single.method, 'DELETE');
        expect(writes.single.path, path);
        expect(writes.single.headers['if-match'], original.etag);
        expect(fixture.remoteCollection.objects, isEmpty);
        expect(destination.objects[filename], same(copy));
        expect(_singleTask(await repo.loadTasks()).remoteUri, target);
      });

      test(
        'an interrupted delete resumes without creating another copy',
        () async {
          final original = await queueCopy();
          harness.server.fail(
            method: 'DELETE',
            path: original.remoteUri!.path,
            statusCode: 503,
          );
          expect(await push(), isA<Failure<TaskSyncSummary>>());
          expect(destination.objects, hasLength(1));
          expect(fixture.remoteCollection.objects, hasLength(1));
          harness.server.clearFailure(
            method: 'DELETE',
            path: original.remoteUri!.path,
          );
          harness.server.requests.clear();
          expect(
            (await push() as Success<TaskSyncSummary>).value.pushedChanges,
            1,
          );
          expect(harness.server.requests.map((r) => r.method), [
            'GET',
            'GET',
            'DELETE',
            'GET',
          ]);
          expect(fixture.remoteCollection.objects, isEmpty);
          expect(
            _singleTask(await harness.taskRepository.loadTasks()).remoteUri,
            target,
          );
        },
      );

      test(
        'a missing list or inconclusive REPORT never starts a copy',
        () async {
          final original = await queueCopy();
          harness.server.fail(
            method: 'REPORT',
            path: destination.path,
            statusCode: 404,
          );
          final result = (await push() as Success<TaskSyncSummary>).value;
          expect(result.rejected.single.localId, original.localId);
          expect(harness.server.requests.last.method, 'REPORT');
          expect(fixture.remoteCollection.objects, hasLength(1));
          expect(destination.objects, isEmpty);
        },
      );

      test('an unacknowledged copy cannot authorise a later delete', () async {
        final original = await queueCopy();
        harness.server.beforeRequest = (request) {
          if (request.method != 'PUT') return;
          destination.addTask(objectName: filename, calendarData: request.body);
          harness.server.fail(
            method: 'PUT',
            path: target.path,
            statusCode: 503,
          );
        };
        expect(await push(), isA<Failure<TaskSyncSummary>>());
        harness.server.beforeRequest = null;
        harness.server.requests.clear();
        final retry = (await push() as Success<TaskSyncSummary>).value;
        expect(retry.rejected.single.localId, original.localId);
        expect(harness.server.requests.last.method, 'REPORT');
        expect(fixture.remoteCollection.objects, hasLength(1));
        expect(destination.objects, hasLength(1));
      });

      test(
        'a successful DELETE response alone cannot mark a move complete',
        () async {
          final original = await queueCopy();
          harness.server.fail(
            method: 'DELETE',
            path: original.remoteUri!.path,
            statusCode: 204,
          );
          final result = (await push() as Success<TaskSyncSummary>).value;
          expect(result.rejected.single.localId, original.localId);
          expect(fixture.remoteCollection.objects, hasLength(1));
          expect(destination.objects, hasLength(1));
          final pending = _singleTask(await harness.taskRepository.loadTasks());
          expect(pending.syncStatus, TaskSyncStatus.syncError);
          expect(pending.remoteUri, original.remoteUri);
        },
      );

      test(
        'a changed destination after interruption protects the source',
        () async {
          final original = await queueCopy();
          harness.server.fail(
            method: 'DELETE',
            path: original.remoteUri!.path,
            statusCode: 503,
          );
          expect(await push(), isA<Failure<TaskSyncSummary>>());
          destination.putObject(
            objectName: filename,
            calendarData: original.sourceCalendarData!,
          );
          harness.server.clearFailure(
            method: 'DELETE',
            path: original.remoteUri!.path,
          );
          harness.server.requests.clear();
          final summary = (await push() as Success<TaskSyncSummary>).value;
          expect(summary.rejected.single.localId, original.localId);
          expect(harness.server.requests.map((r) => r.method), ['GET']);
          expect(fixture.remoteCollection.objects, hasLength(1));
        },
      );

      test(
        'a crash after delete recovers the copy before applying edits',
        () async {
          await queueCopy(title: 'Draft');
          // A cached PUT can omit defaults that this server includes on GET.
          final source = fixture.remoteCollection.objects[filename]!;
          fixture.remoteCollection.objects[filename] = FakeCalDavObject(
            objectName: filename,
            etag: source.etag,
            calendarData: source.calendarData
                .replaceFirst('VERSION:2.0', 'VERSION:2.0\nCALSCALE:GREGORIAN')
                .replaceFirst('SUMMARY:', 'SEQUENCE:0\nSUMMARY:'),
          );
          harness.database.raw.execute('''
CREATE TRIGGER interrupt_copy BEFORE INSERT ON tasks
BEGIN SELECT RAISE(ABORT, 'interrupted'); END
''');
          expect(await push(), isA<Failure<TaskSyncSummary>>());
          expect(fixture.remoteCollection.objects, isEmpty);
          expect(destination.objects, hasLength(1));
          harness.database.raw.execute('DROP TRIGGER interrupt_copy');
          harness.server.requests.clear();
          expect(
            (await push() as Success<TaskSyncSummary>).value.pushedChanges,
            1,
          );
          expect(harness.server.requests.map((r) => r.method), [
            'GET',
            'GET',
            'PUT',
          ]);
          final saved = _singleTask(await harness.taskRepository.loadTasks());
          expect(saved.remoteUri, target);
          expect(saved.title, 'Draft');
          expect(saved.syncStatus, TaskSyncStatus.synced);
        },
      );
    });

    test(
      'a refused MOVE keeps the edit and lets queued creates sync',
      () async {
        final original = await queueMove(title: 'Edited offline');
        harness.server.fail(
          method: 'MOVE',
          path: original.remoteUri!.path,
          statusCode: 404,
        );
        await harness.taskRepository.createTask(
          _localTask(
            localId: 'queued-create',
            accountId: original.accountId,
            collectionId: original.collectionId,
            uid: 'another',
            title: 'Other edit',
            now: DateTime.utc(2026, 12, 17),
          ),
        );
        final summary = (await push() as Success<TaskSyncSummary>).value;
        expect(summary.rejected.single.localId, original.localId);
        expect(summary.pushedChanges, 1);
        expect(harness.server.requests.map((r) => r.method), [
          'MOVE',
          'GET',
          'OPTIONS',
          'PUT',
        ]);
        expect(fixture.remoteCollection.objects[filename]!.etag, original.etag);
        final other = _objectByUid(fixture.remoteCollection, 'another');
        expect(destination.objects, isEmpty);
        final draft = _taskByUid(
          await harness.taskRepository.loadTasks(),
          original.uid,
        );
        expect(draft.title, 'Edited offline');
        expect(draft.remoteUri, original.remoteUri);
        expect(draft.remoteCollectionId, original.collectionId);
        expect(draft.collectionId, destinationId);
        expect(draft.syncStatus, TaskSyncStatus.syncError);
        harness.server.clearFailures();
        final retry = await harness.syncService.syncAccount(fixture.account);
        expect((retry as Success<TaskSyncSummary>).value.pushedChanges, 1);
        expect(fixture.remoteCollection.objects.values.single, same(other));
        expect(
          destination.objects.values.single.calendarData,
          contains('SUMMARY:Edited offline'),
        );
      },
    );

    test(
      'a source refresh cannot overwrite a move to an absent list',
      () async {
        final original = await queueMove(title: 'Offline edit');
        harness.server.account('demo').collections.remove(destination.id);
        fixture.remoteCollection.bumpVersion();
        final result = await harness.syncService.syncAccount(fixture.account);
        final summary = (result as Success<TaskSyncSummary>).value;
        expect(summary.rejected.single.localId, original.localId);
        expect(summary.refreshedTasks, 1);
        final draft = _singleTask(await harness.taskRepository.loadTasks());
        expect(draft.title, 'Offline edit');
        expect(draft.remoteUri, original.remoteUri);
        expect(draft.collectionId, destinationId);
        // The server returned 409 for a missing destination. Preserve the
        // exact MOVE and pause it without manufacturing a version conflict.
        expect(draft.syncStatus, TaskSyncStatus.pendingUpdate);
        expect(draft.writeRejection, WriteRejection.other);
        expect(draft.conflictDraft, isNull);
        expect(draft.etag, original.etag);
        expect(draft.remoteCollectionId, original.collectionId);
        harness.server.account('demo').collections[destination.id] = destination;
        final moves = harness.server.requests.where((r) => r.method == 'MOVE');
        await push();
        expect(moves, hasLength(1));
        await harness.syncService.syncAccount(fixture.account);
        expect(moves, hasLength(2));
        expect(fixture.remoteCollection.objects, isEmpty);
        expect(
          destination.objects.values.single.calendarData,
          contains('SUMMARY:Offline edit'),
        );
      },
    );

    for (final keepLocal in [true, false]) {
      test(
        'a changed MOVE source retains both versions (keep local: $keepLocal)',
        () async {
          final original = await queueMove(title: 'Offline edit');
          final updated = fixture.remoteCollection.putObject(
            objectName: filename,
            calendarData: _vtodo(uid: original.uid, summary: 'Server edit'),
          );
          // UIDs are scoped to a collection. A task with the same UID in
          // another list must never become the source of the conflict.
          if (!keepLocal) {
            destination.addTask(
              objectName: 'unrelated.ics',
              calendarData: _vtodo(uid: original.uid, summary: 'Unrelated'),
            );
          }
          final summary = (await push() as Success<TaskSyncSummary>).value;
          expect(summary.warnings.single.collectionId, original.collectionId);
          expect(summary.rejected, isEmpty);
          final rows = await harness.taskRepository.loadTasks();
          final tasks = (rows as Success<List<Task>>).value;
          final pair = tasks.singleWhere((t) => t.localId == original.localId);
          expect(pair.syncStatus, TaskSyncStatus.syncConflict);
          expect(pair.title, 'Server edit');
          expect(pair.etag, updated.etag);
          expect(pair.collectionId, original.collectionId);
          expect(pair.conflictDraft?.title, 'Offline edit');
          expect(pair.conflictDraft?.collectionId, destinationId);
          expect(pair.conflictDraft?.etag, original.etag);
          if (!keepLocal) {
            final other = tasks.singleWhere(
              (t) => t.collectionId == destinationId,
            );
            expect(other.title, 'Unrelated');
            expect(other.conflictDraft, isNull);
          }
          final resolution = await harness.taskRepository.resolveTaskConflict(
            pair,
            keepLocal: keepLocal,
          );
          expect(resolution, isA<Success<Task>>());
          harness.server.requests.clear();
          expect(await push(), isA<Success<TaskSyncSummary>>());
          if (keepLocal) {
            final requests = harness.server.requests;
            expect(requests.map((r) => r.method), ['MOVE', 'GET', 'PUT']);
            expect(requests.first.headers['if-match'], updated.etag);
            expect(fixture.remoteCollection.objects, isEmpty);
            expect(
              destination.objects.values.single.calendarData,
              contains('SUMMARY:Offline edit'),
            );
          } else {
            expect(harness.server.requests, isEmpty);
            expect(
              fixture.remoteCollection.objects[filename]!.etag,
              updated.etag,
            );
          }
        },
      );
    }

    test('a destination collision leaves both resources intact', () async {
      final original = await queueMove();
      final other = destination.addTask(
        objectName: filename,
        calendarData: _vtodo(uid: 'other', summary: 'Do not replace'),
      );
      final result = await push();
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.rejected.single.localId, original.localId);
      expect(summary.warnings, isEmpty);
      expect(harness.server.requests.map((r) => r.method), ['MOVE', 'GET']);
      expect(harness.server.requests.last.path, original.remoteUri!.path);
      expect(fixture.remoteCollection.objects[filename]!.etag, original.etag);
      expect(destination.objects[filename], same(other));
      final local = _singleTask(await harness.taskRepository.loadTasks());
      expect(local.localId, original.localId);
      expect(local.syncStatus, TaskSyncStatus.syncError);
    });

    test('recovers a MOVE interrupted during the SQLite rekey', () async {
      final original = await queueMove(title: 'Offline edit');
      harness.database.raw.execute('''
CREATE TRIGGER interrupt_move BEFORE INSERT ON tasks
BEGIN SELECT RAISE(ABORT, 'interrupted'); END
''');
      final interrupted = await push();
      expect(
        (interrupted as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.localCacheError,
      );
      expect(fixture.remoteCollection.objects, isEmpty);
      final moved = destination.objects[filename]!;
      final pending = _singleTask(await harness.taskRepository.loadTasks());
      expect(pending.remoteUri, original.remoteUri);
      expect(pending.syncStatus, TaskSyncStatus.pendingUpdate);

      harness.database.raw.execute('DROP TRIGGER interrupt_move');
      harness.server.requests.clear();
      expect(await push(), isA<Success<TaskSyncSummary>>());
      final requests = harness.server.requests;
      expect(requests.map((r) => r.method), ['MOVE', 'GET', 'GET', 'PUT']);
      expect(requests[1].path, original.remoteUri!.path);
      expect(requests[2].path, target.path);
      expect(requests.last.path, target.path);
      expect(requests.last.headers['if-match'], moved.etag);
      expect(destination.objects, hasLength(1));
      final saved = _singleTask(await harness.taskRepository.loadTasks());
      expect(saved.remoteUri, target);
      expect(saved.remoteCollectionId, destinationId);
      expect(saved.title, 'Offline edit');
      expect(saved.syncStatus, TaskSyncStatus.synced);
    });

    test('a missing source cannot authorise a different destination', () async {
      final original = await queueMove(title: 'Offline edit');
      fixture.remoteCollection.removeObject(filename);
      final other = destination.addTask(
        objectName: filename,
        calendarData: original.sourceCalendarData!.replaceFirst(
          'X-OTHER:Keep',
          'X-OTHER:Changed',
        ),
      );
      harness.server.fail(
        method: 'MOVE',
        path: original.remoteUri!.path,
        statusCode: 412,
      );
      expect(await push(), isA<Failure<TaskSyncSummary>>());
      final requests = harness.server.requests;
      expect(requests.map((r) => r.method), ['MOVE', 'GET', 'GET']);
      expect(requests[1].path, original.remoteUri!.path);
      expect(requests.last.path, target.path);
      expect(destination.objects[filename], same(other));
      final queued = _singleTask(await harness.taskRepository.loadTasks());
      expect(queued.remoteUri, original.remoteUri);
      expect(queued.syncStatus, TaskSyncStatus.pendingUpdate);
    });

    test('a failed MOVE leaves the source and queued edit for retry', () async {
      final original = await queueMove(title: 'Offline edit');
      harness.server.fail(
        method: 'MOVE',
        path: original.remoteUri!.path,
        statusCode: 503,
      );
      expect(await push(), isA<Failure<TaskSyncSummary>>());
      expect(destination.objects, isEmpty);
      expect(fixture.remoteCollection.objects[filename]!.etag, original.etag);
      final queued = _singleTask(
        await harness.taskRepository.loadPendingSyncTasks(),
      );
      expect(queued.remoteUri, original.remoteUri);
      expect(queued.collectionId, destinationId);
      harness.server.clearFailures();
      expect(await push(), isA<Success<TaskSyncSummary>>());
      expect(
        destination.objects[filename]!.calendarData,
        contains('SUMMARY:Offline edit'),
      );
      expect(fixture.remoteCollection.objects, isEmpty);
    });

    test('permission denied after MOVE retries only the new URL', () async {
      await queueMove(title: 'Also changed');
      harness.server.fail(method: 'PUT', path: target.path, statusCode: 403);
      final first = (await push() as Success<TaskSyncSummary>).value;
      expect(first.rejected.single.message, WriteRejection.permission.message);
      final moved = destination.objects[filename]!;
      harness.server.clearFailures();
      harness.server.requests.clear();
      final (repo, sync) = harness.restartFromDisk();
      final held = _singleTask(await repo.loadTasks());
      expect(held.remoteUri, target);
      expect(held.writeRejection, WriteRejection.permission);
      final retry = await sync.syncAccount(fixture.account);
      expect((retry as Success<TaskSyncSummary>).value.pushedChanges, 1);
      final write = harness.server.requests
          .where((r) => const {'MOVE', 'PUT', 'DELETE'}.contains(r.method))
          .single;
      expect(write.method, 'PUT');
      expect(write.path, target.path);
      expect(write.headers['if-match'], moved.etag);
    });

    test('HTTP 507 after MOVE pauses the PUT at the new URL', () async {
      await queueMove(title: 'Also changed');
      harness.server.fail(method: 'PUT', path: target.path, statusCode: 507);
      expect(
        (await push() as Success<TaskSyncSummary>).value.hasWarnings,
        isTrue,
      );
      final moved = destination.objects[filename]!;
      harness.server.clearFailures();
      harness.server.requests.clear();
      final (repo, sync) = harness.restartFromDisk();
      await sync.pushAccountChanges(fixture.account);
      await sync.syncAccount(fixture.account, userInitiated: false);
      final pending = _singleTask(await repo.loadPendingSyncTasks());
      expect(pending.remoteUri, target);
      expect(pending.etag, moved.etag);
      final writes = harness.server.requests.where(
        (r) => const {'MOVE', 'PUT', 'DELETE'}.contains(r.method),
      );
      expect(writes, isEmpty);
      final retry = await sync.syncAccount(fixture.account);
      expect((retry as Success<TaskSyncSummary>).value.pushedChanges, 1);
      expect(writes.single.method, 'PUT');
      expect(writes.single.path, target.path);
      expect(writes.single.headers['if-match'], moved.etag);
      expect(
        destination.objects[filename]!.calendarData,
        contains('SUMMARY:Also changed'),
      );
      expect(
        _singleTask(await repo.loadTasks()).syncStatus,
        TaskSyncStatus.synced,
      );
    });

    test('a failed PUT retries at the moved URL with the new tag', () async {
      await queueMove(title: 'Also changed');
      harness.server.fail(method: 'PUT', path: target.path, statusCode: 503);
      expect(await push(), isA<Failure<TaskSyncSummary>>());
      expect(fixture.remoteCollection.objects, isEmpty);
      final moved = destination.objects[filename]!;
      final queued = _singleTask(await harness.taskRepository.loadTasks());
      expect(queued.remoteUri, target);
      expect(queued.remoteCollectionId, destinationId);
      expect(queued.etag, moved.etag);
      expect(queued.title, 'Also changed');
      expect(queued.syncStatus, TaskSyncStatus.pendingUpdate);
      harness.server.clearFailures();
      harness.server.requests.clear();
      expect(await push(), isA<Success<TaskSyncSummary>>());
      final put = harness.server.requests.single;
      expect(put.method, 'PUT');
      expect(put.path, target.path);
      expect(put.headers['if-match'], moved.etag);
      expect(put.body, contains('SUMMARY:Also changed'));
      expect(put.body, contains('X-OTHER:Keep'));
      final saved = _singleTask(await harness.taskRepository.loadTasks());
      expect(saved.etag, destination.objects[filename]!.etag);
      expect(saved.syncStatus, TaskSyncStatus.synced);
    });

    test('a failed destination GET cannot trigger an unsafe PUT', () async {
      await queueMove(title: 'Keep local');
      harness.server.fail(method: 'GET', path: target.path, statusCode: 503);
      expect(await push(), isA<Failure<TaskSyncSummary>>());
      expect(harness.server.requests.map((r) => r.method), ['MOVE', 'GET']);
      final queued = _singleTask(await harness.taskRepository.loadTasks());
      expect(queued.remoteUri, target);
      expect(queued.remoteCollectionId, destinationId);
      expect(queued.etag, isNull);
      expect(queued.title, 'Keep local');
      expect(queued.syncStatus, TaskSyncStatus.pendingUpdate);
    });

    for (final bulk in [false, true]) {
      test(
        'moving a rejected local create retries as create (bulk: $bulk)',
        () async {
          await harness.syncService.syncAccount(fixture.account);
          final draft = _localTask(
            localId: 'draft',
            accountId: fixture.account.accountId,
            collectionId: fixture.collection.collectionId,
            uid: 'retry-create',
            title: 'Before',
            now: DateTime.utc(2026, 12, 17),
          );
          final repository = harness.taskRepository;
          await repository.createTask(draft);
          final name = calDavCreateFileName(draft);
          harness.server.fail(
            method: 'PUT',
            path: '${fixture.remoteCollection.path}$name',
            statusCode: 404,
          );
          expect(
            (await push() as Success<TaskSyncSummary>).value.rejected,
            hasLength(1),
          );
          final rejected = _singleTask(await repository.loadTasks());
          expect(rejected.syncStatus, TaskSyncStatus.syncError);
          expect(rejected.remoteUri, isNull);
          final edit = rejected.copyWith(
            collectionId: destinationId,
            title: 'Edited offline',
            syncStatus: TaskSyncStatus.pendingUpdate,
          );
          final saved = bulk
              ? _singleTask(await repository.updateTasks([edit]))
              : (await repository.updateTask(edit) as Success<Task>).value;
          expect(saved.syncStatus, TaskSyncStatus.pendingCreate);
          harness.server.clearFailures();
          harness.server.requests.clear();
          expect(
            (await push() as Success<TaskSyncSummary>).value.pushedChanges,
            1,
          );
          final create = harness.server.requests.single;
          expect(create.method, 'PUT');
          expect(create.path, '${destination.path}$name');
          expect(create.headers['if-none-match'], '*');
          expect(create.body, contains('SUMMARY:Edited offline'));
          expect(fixture.remoteCollection.objects, isEmpty);
          expect(destination.objects, hasLength(1));
        },
      );
    }

    test(
      'a local create moved offline is created only in its final list',
      () async {
        await harness.syncService.syncAccount(fixture.account);
        final initial = _localTask(
          localId: 'local-task',
          accountId: fixture.account.accountId,
          collectionId: fixture.collection.collectionId,
          uid: 'fresh',
          title: 'New',
          now: DateTime.utc(2026, 12, 15),
        );
        await harness.taskRepository.createTask(initial);
        await harness.taskRepository.updateTask(
          initial.copyWith(collectionId: destinationId),
        );
        harness.server.requests.clear();
        expect(await push(), isA<Success<TaskSyncSummary>>());
        expect(harness.server.requests.single.method, 'PUT');
        expect(fixture.remoteCollection.objects, isEmpty);
        expect(destination.objects.keys.single, calDavCreateFileName(initial));
        final created = _singleTask(await harness.taskRepository.loadTasks());
        expect(created.remoteCollectionId, destinationId);
        expect(
          destination.objects.values.single.calendarData,
          contains('UID:fresh'),
        );
      },
    );
  });

  test(
    'rechecks a missing upload after grace despite unchanged markers',
    () async {
      final fixture = await demoAccount();
      final remote = fixture.remoteCollection;
      remote.addTask(
        objectName: 'item.ics',
        calendarData: _vtodo(uid: 'item', summary: 'Original'),
      );
      final repo = harness.taskRepository;
      Future<int> refresh() async {
        final result = await harness.syncService.syncAccount(fixture.account);
        return (result as Success<TaskSyncSummary>).value.refreshedLists;
      }

      await refresh();
      final task = _singleTask(await repo.loadTasks());
      await repo.updateTask(
        task.copyWith(
          title: 'Edited',
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      final push = await harness.syncService.pushAccountChanges(
        fixture.account,
      );
      expect((push as Success<TaskSyncSummary>).value.pushedChanges, 1);
      remote.removeObject('item.ics');
      expect(await refresh(), 1);
      expect(_singleTask(await repo.loadTasks()).title, 'Edited');

      // Age the upload without sleeping or changing the server token.
      harness.database.raw.execute('UPDATE tasks SET last_pushed_at_ms = 0');
      expect(await refresh(), 1);
      expect((await repo.loadTasks() as Success<List<Task>>).value, isEmpty);
      expect(await refresh(), 0);
    },
  );
}

class _BeforePutResponse extends http.BaseClient {
  _BeforePutResponse(this.delegate, this.edit);
  final http.Client delegate;
  final Future<void> Function() edit;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await delegate.send(request);
    if (request.method == 'PUT') await edit();
    return response;
  }
}

class _SyncHarness {
  _SyncHarness({
    required this.server,
    required this.client,
    required this.database,
    required this.accountRepository,
    required this.taskRepository,
    required this.credentialStore,
    required this.syncService,
  });

  final FakeCalDavServer server;
  final http.Client client;
  final AppDatabase database;
  final SqliteAccountRepository accountRepository;
  final SqliteTaskRepository taskRepository;
  final _MemoryCredentialStore credentialStore;
  final TaskSyncService syncService;

  static Future<_SyncHarness> start() async {
    final server = await FakeCalDavServer.start();
    final client = server.createClient();
    final database = AppDatabase.inMemory();
    final taskRepository = SqliteTaskRepository(database: database);
    final credentialStore = _MemoryCredentialStore();
    final syncService = TaskSyncService(
      taskRepository: taskRepository,
      calDavService: HttpCalDavDiscoveryService(
        client: client,
        localTimeZoneId: 'Australia/Perth',
      ),
      credentialStore: credentialStore,
    );

    return _SyncHarness(
      server: server,
      client: client,
      database: database,
      accountRepository: SqliteAccountRepository(database: database),
      taskRepository: taskRepository,
      credentialStore: credentialStore,
      syncService: syncService,
    );
  }

  (SqliteTaskRepository, TaskSyncService) restartFromDisk() {
    final directory = Directory.systemTemp.createTempSync('orlin-restart-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/cache.sqlite';
    database.raw.execute('VACUUM INTO ?', [path]);
    final db = AppDatabase.open(path);
    addTearDown(db.close);
    final repo = SqliteTaskRepository(database: db);
    final sync = TaskSyncService(
      taskRepository: repo,
      credentialStore: credentialStore,
      calDavService: HttpCalDavDiscoveryService(client: client),
    );
    return (repo, sync);
  }

  Future<_AccountFixture> addAccount({
    required String accountId,
    required String username,
    required String password,
    required String collectionId,
    required String collectionName,
  }) async {
    final remoteAccount = server.addAccount(
      username: username,
      password: password,
    );
    final remoteCollection = remoteAccount.addTaskCollection(
      id: collectionId,
      displayName: collectionName,
    );
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: accountId,
      displayName: username,
      serverUrl: server.accountUrl(username),
      principalUrl: server.principalUrl(username),
      homeSetUrl: server.homeSetUrl(username),
      createdAt: now,
      updatedAt: now,
    );
    final collectionUrl = remoteCollection.collectionUrl(server.origin);
    final collection = TaskCollection(
      collectionId: calDavResourceId(accountId, collectionUrl),
      accountId: accountId,
      displayName: collectionName,
      collectionUrl: collectionUrl,
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: const [],
    );
    await credentialStore.write(
      accountId: accountId,
      kind: CredentialKind.username,
      value: username,
    );
    await credentialStore.write(
      accountId: accountId,
      kind: CredentialKind.password,
      value: password,
    );

    return _AccountFixture(
      account: account,
      remoteAccount: remoteAccount,
      collection: collection,
      remoteCollection: remoteCollection,
    );
  }

  Future<TaskCollection> cachedCollection(CalDavAccount account) async {
    final result = await taskRepository.loadTaskCollections(account.accountId);
    return (result as Success<List<TaskCollection>>).value.single;
  }

  Future<void> close() async {
    client.close();
    database.close();
    await server.close();
  }
}

class _AccountFixture {
  const _AccountFixture({
    required this.account,
    required this.remoteAccount,
    required this.collection,
    required this.remoteCollection,
  });

  final CalDavAccount account;
  final FakeCalDavAccount remoteAccount;
  final TaskCollection collection;
  final FakeCalDavTaskCollection remoteCollection;
}

class _MemoryCredentialStore implements SecureCredentialStore {
  final _values = <String, String>{};

  @override
  Future<Result<void>> write({
    required String accountId,
    required CredentialKind kind,
    required String value,
  }) async {
    _values['$accountId:${kind.name}'] = value;
    return const Success(null);
  }

  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) async {
    return Success(_values['$accountId:${kind.name}']);
  }

  @override
  Future<Result<void>> deleteAccountCredentials(String accountId) async {
    _values.removeWhere((key, _) => key.startsWith('$accountId:'));
    return const Success(null);
  }
}

Task _localTask({
  required String localId,
  required String accountId,
  required String collectionId,
  required String uid,
  required String title,
  required DateTime now,
  String? description,
  DateTime? dueAt,
  DateTime? reminderAt,
  String? recurrenceRule,
  int? priority,
}) {
  return Task(
    localId: localId,
    accountId: accountId,
    collectionId: collectionId,
    uid: uid,
    title: title,
    description: description,
    status: TaskStatus.needsAction,
    dueAt: dueAt,
    reminderAt: reminderAt,
    recurrenceRule: recurrenceRule,
    priority: priority,
    createdAt: now,
    updatedAt: now,
    syncStatus: TaskSyncStatus.pendingCreate,
  );
}

FakeCalDavObject _objectByUid(
  FakeCalDavTaskCollection collection,
  String uid,
) => collection.objects.values.singleWhere(
  (object) =>
      const LineSplitter().convert(object.calendarData).contains('UID:$uid'),
);

Task _singleTask(Result<List<Task>> result) {
  final tasks = (result as Success<List<Task>>).value;
  expect(tasks, hasLength(1));
  return tasks.single;
}

Task _taskByUid(Result<List<Task>> result, String uid) {
  final tasks = (result as Success<List<Task>>).value;
  return tasks.singleWhere((task) => task.uid == uid);
}

String? _rawSyncStatus(_SyncHarness harness, String localId) {
  final rows = harness.database.raw.select(
    'SELECT sync_status FROM tasks WHERE local_id = ? LIMIT 1',
    [localId],
  );
  if (rows.isEmpty) {
    return null;
  }
  return rows.single['sync_status'] as String;
}

String _vtodo({
  required String uid,
  required String summary,
  String status = 'NEEDS-ACTION',
  String? description,
  String? dueAt,
  String? reminderAt,
  String? recurrenceRule,
  String? completedAt,
  int? priority,
  List<String> customProperties = const [],
}) {
  return '''
BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:$uid
SUMMARY:$summary
${description == null ? '' : 'DESCRIPTION:$description\n'}STATUS:$status
${dueAt == null ? '' : 'DUE:$dueAt\n'}${completedAt == null ? '' : 'COMPLETED:$completedAt\n'}CREATED:20260620T100000Z
LAST-MODIFIED:20260624T100000Z
${customProperties.isEmpty ? '' : '${customProperties.join('\n')}\n'}
${recurrenceRule == null ? '' : 'RRULE:$recurrenceRule\n'}${priority == null ? '' : 'PRIORITY:$priority\n'}${reminderAt == null ? '' : 'BEGIN:VALARM\nTRIGGER;VALUE=DATE-TIME:$reminderAt\nACTION:DISPLAY\nDESCRIPTION:Reminder\nEND:VALARM\n'}END:VTODO
END:VCALENDAR
''';
}
