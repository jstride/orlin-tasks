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
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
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

  for (final remove in [false, true]) {
    test(
      'rejected in-flight draft preserves a newer ${remove ? "deletion" : "edit"}',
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
          path: '${fixture.remoteCollection.path}rejected.ics',
          statusCode: 404,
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
        }
      },
    );
  }

  for (final create in [true, false]) {
    test(
      'a newer edit stays queued while a ${create ? "create" : "PUT"} finishes',
      () async {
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
            calendarData: _vtodo(uid: 'during', summary: 'Initial'),
          );
          await harness.syncService.syncAccount(fixture.account);
          final old = _singleTask(await repository.loadTasks());
          await repository.updateTask(
            old.copyWith(
              title: 'Submitted',
              syncStatus: TaskSyncStatus.pendingUpdate,
            ),
          );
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
        expect(
          _singleTask(await repository.loadTasks()).syncStatus,
          TaskSyncStatus.synced,
        );
      },
    );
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
        final directory = Directory.systemTemp.createTempSync(
          'orlin-conflict-',
        );
        addTearDown(() => directory.deleteSync(recursive: true));
        final path = '${directory.path}/cache.sqlite';
        harness.database.raw.execute('VACUUM INTO ?', [path]);
        final db = AppDatabase.open(path);
        addTearDown(db.close);
        final reopened = SqliteTaskRepository(database: db);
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
        final sync = TaskSyncService(
          taskRepository: reopened,
          credentialStore: harness.credentialStore,
          calDavService: HttpCalDavDiscoveryService(client: harness.client),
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

  for (final (problem, failedResult) in [
    ('failed resource', '<d:status>HTTP/1.1 403 Forbidden</d:status>'),
    (
      'failed calendar data',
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
    <d:href>${remote.path}cached.ics</d:href>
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
      expect(refreshed.displayName, 'Renamed');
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
      expect(failed, isA<Failure<TaskSyncSummary>>());
      expect(harness.server.requests.single.method, 'PROPPATCH');
      final cached = await harness.cachedCollection(fixture.account);
      expect(cached.displayName, 'Updated');
      expect(cached.calendarColorHex, '#8DD7A5');
      expect(
        cached.metadataSyncStatus,
        TaskCollectionMetadataSyncStatus.pendingUpdate,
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
    expect(personal.remoteCollection.objects, contains('personal-task-1.ics'));
    expect(work.remoteCollection.objects, contains('work-task-1.ics'));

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
      expect(fixture.remoteCollection.objects, contains('task-1.ics'));
      var remoteObject = fixture.remoteCollection.objects['task-1.ics']!;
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
      remoteObject = fixture.remoteCollection.objects['task-1.ics']!;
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
      remoteObject = fixture.remoteCollection.objects['task-1.ics']!;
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
      remoteObject = fixture.remoteCollection.objects['task-1.ics']!;
      expect(remoteObject.calendarData, contains('STATUS:NEEDS-ACTION'));
      expect(remoteObject.calendarData, isNot(contains('COMPLETED:')));

      cached = _singleTask(await harness.taskRepository.loadTasks());
      await harness.taskRepository.deleteTask(cached.localId);
      await harness.syncService.syncAccount(fixture.account);
      expect(fixture.remoteCollection.objects, isNot(contains('task-1.ics')));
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

  test(
    'keeps a pending create queued when upload fails and retries it later',
    () async {
      final fixture = await harness.addAccount(
        accountId: 'account-1',
        username: 'demo',
        password: 'secret',
        collectionId: 'tasks',
        collectionName: 'Tasks',
      );
      final now = DateTime.utc(2026, 6, 24, 10);
      final objectPath = '${fixture.remoteCollection.path}queued-create.ics';

      harness.server.fail(method: 'PUT', path: objectPath, statusCode: 408);
      await harness.taskRepository.createTask(
        _localTask(
          localId: 'local-create',
          accountId: fixture.account.accountId,
          collectionId: fixture.collection.collectionId,
          uid: 'queued-create',
          title: 'Queued create',
          now: now,
        ),
      );

      final failedSync = await harness.syncService.syncAccount(fixture.account);
      expect(failedSync, isA<Failure<TaskSyncSummary>>());
      expect(
        fixture.remoteCollection.objects,
        isNot(contains('queued-create.ics')),
      );
      var cached = _singleTask(await harness.taskRepository.loadTasks());
      expect(cached.title, 'Queued create');
      expect(cached.syncStatus, TaskSyncStatus.pendingCreate);

      harness.server.clearFailure(method: 'PUT', path: objectPath);
      final retrySync = await harness.syncService.syncAccount(fixture.account);

      expect((retrySync as Success<TaskSyncSummary>).value.pushedChanges, 1);
      expect(fixture.remoteCollection.objects, contains('queued-create.ics'));
      cached = _singleTask(await harness.taskRepository.loadTasks());
      expect(cached.syncStatus, TaskSyncStatus.synced);
      expect(cached.remoteUri, isNotNull);
    },
  );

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
      expect(failedUpdateSync, isA<Failure<TaskSyncSummary>>());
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
      expect(failedDeleteSync, isA<Failure<TaskSyncSummary>>());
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
      fixture.remoteCollection.addTask(
        objectName: 'conflict.ics',
        calendarData: _vtodo(uid: 'conflict', summary: 'Remote wins'),
      );
      await harness.taskRepository.createTask(
        _localTask(
          localId: 'local-conflict',
          accountId: fixture.account.accountId,
          collectionId: fixture.collection.collectionId,
          uid: 'conflict',
          title: 'Local duplicate',
          now: now,
        ),
      );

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

      expect(result, isA<Failure<TaskSyncSummary>>());
      final logs = logStore.entries.map((entry) => entry.format()).join('\n');
      expect(logs, contains('REPORT 127.0.0.1'));
      expect(logs, contains(fixture.remoteCollection.path));
      expect(logs, contains('status=408'));
      expect(logs, contains('duration='));
      expect(logs, isNot(contains('secret')));
    },
  );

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

    Future<Task> queueMove({String? title}) async {
      fixture.remoteCollection.addTask(
        objectName: filename,
        calendarData: _vtodo(
          uid: 'move-me',
          summary: 'Original',
          customProperties: ['X-OTHER:Keep'],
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

    Future<Task> loadAlias() async {
      // The task REPORT advertises an object through a different URL tree.
      // Its backing path is not one of the discovered task lists.
      final backing = harness.server
          .account('demo')
          .addTaskCollection(
            id: 'objects',
            displayName: 'Objects',
            supportsTasks: false,
          );
      final object = backing.addTask(
        objectName: filename,
        calendarData: _vtodo(uid: 'alias', summary: 'Original'),
      );
      harness.server.fail(
        method: 'REPORT',
        path: fixture.remoteCollection.path,
        statusCode: 207,
        body:
            '''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>${backing.path}$filename</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>${object.etag}</d:getetag>
        <c:calendar-data><![CDATA[${object.calendarData}]]></c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''',
      );
      expect(
        await harness.syncService.syncAccount(fixture.account),
        isA<Success<TaskSyncSummary>>(),
      );
      harness.server.clearFailures();
      harness.server.requests.clear();
      final task = _singleTask(await harness.taskRepository.loadTasks());
      expect(task.remoteCollectionId, fixture.collection.collectionId);
      expect(task.remoteUri!.path, '${backing.path}$filename');
      return task;
    }

    test('moves a task whose reported href is outside its list', () async {
      final original = await loadAlias();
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
      final original = await loadAlias();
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
      final original = await loadAlias();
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

    test('a destination collision leaves both resources intact', () async {
      final original = await queueMove();
      final other = destination.addTask(
        objectName: filename,
        calendarData: _vtodo(uid: 'other', summary: 'Do not replace'),
      );
      final result = await push();
      expect(
        (result as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.validationFailed,
      );
      expect(harness.server.requests.map((r) => r.method), ['MOVE', 'GET']);
      expect(harness.server.requests.last.path, original.remoteUri!.path);
      expect(fixture.remoteCollection.objects[filename]!.etag, original.etag);
      expect(destination.objects[filename], same(other));
      final local = _singleTask(await harness.taskRepository.loadTasks());
      expect(local.localId, original.localId);
      expect(local.syncStatus, TaskSyncStatus.pendingUpdate);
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
        final created = _singleTask(await harness.taskRepository.loadTasks());
        expect(created.remoteCollectionId, destinationId);
        expect(
          destination.objects.values.single.calendarData,
          contains('UID:fresh'),
        );
      },
    );
  });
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
    required this.collection,
    required this.remoteCollection,
  });

  final CalDavAccount account;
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
