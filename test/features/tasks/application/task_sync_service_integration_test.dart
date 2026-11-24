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
    final client = http.Client();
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
    final collection = TaskCollection(
      collectionId: remoteCollection.collectionUrl(server.origin).toString(),
      accountId: accountId,
      displayName: collectionName,
      collectionUrl: remoteCollection.collectionUrl(server.origin),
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
