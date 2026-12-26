import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';

void main() {
  test(
    'pushAccountChanges skips remote refresh after a successful update push',
    () async {
      final now = DateTime.utc(2026, 6, 24, 10);
      final account = CalDavAccount(
        accountId: 'account-1',
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        principalUrl: Uri.parse('https://caldav.example.com/principal/'),
        createdAt: now,
        updatedAt: now,
      );
      final collection = TaskCollection(
        collectionId: 'collection-1',
        accountId: account.accountId,
        displayName: 'Tasks',
        collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
      );
      final pendingTask = Task(
        localId: 'https://caldav.example.com/tasks/task-1.ics',
        accountId: account.accountId,
        collectionId: collection.collectionId,
        remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
        uid: 'task-1',
        etag: '"etag-1"',
        title: 'Local complete',
        status: TaskStatus.completed,
        completedAt: now,
        createdAt: now,
        updatedAt: now,
        syncStatus: TaskSyncStatus.pendingUpdate,
      );
      final repository = _FakeTaskRepository(
        collections: [collection],
        pendingTasks: [pendingTask],
      );
      final calDavService = _FakeCalDavService(
        collections: [collection],
        remoteTasks: [pendingTask],
      );
      final syncService = TaskSyncService(
        taskRepository: repository,
        calDavService: calDavService,
        credentialStore: const _FakeCredentialStore(),
      );

      final result = await syncService.pushAccountChanges(account);

      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.pushedChanges, 1);
      expect(summary.refreshedLists, 0);
      expect(summary.refreshedTasks, 0);
      expect(calDavService.discoveredCollections, isFalse);
      expect(calDavService.loadedTasks, isFalse);
    },
  );

  test('pushAccountChanges pushes pending task list metadata', () async {
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: account.accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
      calendarColorHex: '#8DD7A5',
      colorSelection: const TaskCollectionPaletteColor('green'),
      metadataSyncStatus: TaskCollectionMetadataSyncStatus.pendingUpdate,
    );
    final repository = _FakeTaskRepository(
      collections: [collection],
      pendingCollections: [collection],
      pendingTasks: const [],
    );
    final calDavService = _FakeCalDavService(
      collections: [collection],
      remoteTasks: const [],
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    final result = await syncService.pushAccountChanges(account);

    final summary = (result as Success<TaskSyncSummary>).value;
    expect(summary.pushedChanges, 1);
    expect(calDavService.updatedCollections, [collection]);
    expect(
      repository.savedCollections.single.metadataSyncStatus,
      TaskCollectionMetadataSyncStatus.synced,
    );
    expect(calDavService.discoveredCollections, isFalse);
    expect(calDavService.loadedTasks, isFalse);
  });

  test('pushAccountChanges refreshes remote state when update push hits a conflict', () async {
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: account.accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
    );
    final pendingTask = Task(
      localId: 'https://caldav.example.com/tasks/task-1.ics',
      accountId: account.accountId,
      collectionId: collection.collectionId,
      remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
      uid: 'task-1',
      etag: '"etag-1"',
      title: 'Local complete',
      status: TaskStatus.completed,
      completedAt: now,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.pendingUpdate,
    );
    final remoteTask = pendingTask.copyWith(
      title: 'Remote edit',
      status: TaskStatus.needsAction,
      clearCompletedAt: true,
      etag: '"etag-2"',
      lastSyncedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );
    final repository = _FakeTaskRepository(
      collections: [collection],
      pendingTasks: [pendingTask],
    );
    final calDavService = _FakeCalDavService(
      collections: [collection],
      remoteTasks: [remoteTask],
      updateResult: const Failure(
        AppError(
          code: AppErrorCode.syncConflict,
          message: 'The task changed on the server.',
        ),
      ),
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    final result = await syncService.pushAccountChanges(account);

    final summary = (result as Success<TaskSyncSummary>).value;
    expect(summary.pushedChanges, 0);
    expect(summary.hasWarnings, isTrue);
    expect(summary.refreshedTasks, 1);
    expect(calDavService.discoveredCollections, isTrue);
    expect(calDavService.loadedTasks, isTrue);
    expect(repository.savedRemoteTasks.single.title, 'Remote edit');
  });

  test(
    'server conflicts continue sync as warnings and refresh remote state',
    () async {
      final now = DateTime.utc(2026, 6, 24, 10);
      final account = CalDavAccount(
        accountId: 'account-1',
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        principalUrl: Uri.parse('https://caldav.example.com/principal/'),
        createdAt: now,
        updatedAt: now,
      );
      final collection = TaskCollection(
        collectionId: 'collection-1',
        accountId: account.accountId,
        displayName: 'Tasks',
        collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
      );
      final pendingTask = Task(
        localId: 'https://caldav.example.com/tasks/task-1.ics',
        accountId: account.accountId,
        collectionId: collection.collectionId,
        remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
        uid: 'task-1',
        etag: '"etag-1"',
        title: 'Local edit',
        status: TaskStatus.needsAction,
        createdAt: now,
        updatedAt: now,
        syncStatus: TaskSyncStatus.pendingUpdate,
      );
      final remoteTask = pendingTask.copyWith(
        title: 'Remote edit',
        etag: '"etag-2"',
        syncStatus: TaskSyncStatus.synced,
        lastSyncedAt: now,
      );
      final repository = _FakeTaskRepository(
        collections: [collection],
        pendingTasks: [pendingTask],
      );
      final calDavService = _FakeCalDavService(
        collections: [collection],
        remoteTasks: [remoteTask],
        updateResult: const Failure(
          AppError(
            code: AppErrorCode.syncConflict,
            message: 'The task changed on the server.',
          ),
        ),
      );
      final syncService = TaskSyncService(
        taskRepository: repository,
        calDavService: calDavService,
        credentialStore: const _FakeCredentialStore(),
      );

      final result = await syncService.syncAccount(account);

      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.pushedChanges, 0);
      expect(summary.refreshedTasks, 1);
      expect(summary.hasWarnings, isTrue);
      expect(repository.savedRemoteTasks.single.title, 'Remote edit');
      expect(calDavService.loadedTasks, isTrue);
    },
  );

  test('pending create conflicts save both versions in the snapshot', () async {
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: account.accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
    );
    final pendingTask = Task(
      localId: 'local-1',
      accountId: account.accountId,
      collectionId: collection.collectionId,
      uid: 'task-1',
      title: 'Plan launch',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.pendingCreate,
    );
    final remoteTask = pendingTask.copyWith(
      localId: 'https://caldav.example.com/tasks/task-1.ics',
      remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
      etag: '"etag-2"',
      syncStatus: TaskSyncStatus.synced,
      lastSyncedAt: now,
    );
    final repository = _FakeTaskRepository(
      collections: [collection],
      pendingTasks: [pendingTask],
    );
    final calDavService = _FakeCalDavService(
      collections: [collection],
      remoteTasks: [remoteTask],
      createResult: const Failure(
        AppError(
          code: AppErrorCode.syncConflict,
          message: 'The task already exists on the server.',
        ),
      ),
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    final result = await syncService.syncAccount(account);

    final summary = (result as Success<TaskSyncSummary>).value;
    expect(summary.pushedChanges, 0);
    expect(summary.hasWarnings, isTrue);
    expect(summary.warnings.single.taskTitle, 'Plan launch');
    expect(summary.warnings.single.action, TaskSyncStatus.pendingCreate);
    expect(repository.removedLocalIds, isEmpty);
    expect(
      repository.savedRemoteTasks.single.conflictDraft?.localId,
      'local-1',
    );
    expect(repository.savedRemoteTasks.single.localId, remoteTask.localId);
  });

  test('a conflicting update retains the local edit', () async {
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: account.accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
    );
    final pendingTask = Task(
      localId: 'https://caldav.example.com/tasks/task-1.ics',
      accountId: account.accountId,
      collectionId: collection.collectionId,
      remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
      uid: 'task-1',
      etag: '"etag-1"',
      title: 'Local complete',
      status: TaskStatus.completed,
      completedAt: now,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.pendingUpdate,
    );
    final remoteTask = pendingTask.copyWith(
      title: 'Remote edit',
      status: TaskStatus.needsAction,
      clearCompletedAt: true,
      etag: '"etag-2"',
      lastSyncedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );
    final repository = _FakeTaskRepository(
      collections: [collection],
      pendingTasks: [pendingTask],
    );
    final calDavService = _FakeCalDavService(
      collections: [collection],
      remoteTasks: [remoteTask],
      updateResult: const Failure(
        AppError(
          code: AppErrorCode.syncConflict,
          message: 'The task changed on the server.',
        ),
      ),
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    final result = await syncService.syncAccount(account);

    final summary = (result as Success<TaskSyncSummary>).value;
    expect(summary.pushedChanges, 0);
    expect(summary.hasWarnings, isTrue);
    expect(summary.warnings.single.action, TaskSyncStatus.pendingUpdate);
    expect(repository.removedLocalIds, isEmpty);
    expect(repository.savedRemoteTasks.single.conflictDraft, pendingTask);
    expect(repository.savedRemoteTasks.single.title, 'Remote edit');
    expect(repository.savedRemoteTasks.single.status, TaskStatus.needsAction);
  });

  test('conflict recovery matches duplicate UIDs by collection before marking review', () async {
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final conflictedCollection = TaskCollection(
      collectionId: 'https://caldav.example.com/account-1/tasks/',
      accountId: account.accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/account-1/tasks/'),
    );
    final otherCollection = TaskCollection(
      collectionId: 'https://caldav.example.com/account-2/tasks/',
      accountId: 'account-2',
      displayName: 'Other Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/account-2/tasks/'),
    );
    final pendingTask = Task(
      localId: 'https://caldav.example.com/account-1/tasks/task-1.ics',
      accountId: account.accountId,
      collectionId: conflictedCollection.collectionId,
      remoteUri: Uri.parse(
        'https://caldav.example.com/account-1/tasks/task-1.ics',
      ),
      uid: 'shared-uid',
      etag: '"etag-1"',
      title: 'Local stale edit',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.pendingUpdate,
    );
    final otherRemoteTask = Task(
      localId: 'https://caldav.example.com/account-2/tasks/task-1.ics',
      accountId: 'account-2',
      collectionId: otherCollection.collectionId,
      remoteUri: Uri.parse(
        'https://caldav.example.com/account-2/tasks/task-1.ics',
      ),
      uid: 'shared-uid',
      etag: '"other-etag"',
      title: 'Other account copy',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      lastSyncedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );
    final conflictedRemoteTask = pendingTask.copyWith(
      title: 'Correct remote copy',
      etag: '"etag-2"',
      lastSyncedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );
    final repository = _FakeTaskRepository(
      collections: [conflictedCollection],
      pendingTasks: [pendingTask],
    );
    final calDavService = _FakeCalDavService(
      collections: [conflictedCollection],
      remoteTasks: [otherRemoteTask, conflictedRemoteTask],
      updateResult: const Failure(
        AppError(
          code: AppErrorCode.syncConflict,
          message: 'The task changed on the server.',
        ),
      ),
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    final result = await syncService.syncAccount(account);

    final summary = (result as Success<TaskSyncSummary>).value;
    expect(summary.hasWarnings, isTrue);
    expect(repository.removedLocalIds, isEmpty);
    expect(repository.updatedTasks, isEmpty);
    final conflict = repository.savedRemoteTasks.singleWhere(
      (task) => task.conflictDraft != null,
    );
    expect(conflict.localId, pendingTask.localId);
    expect(conflict.title, 'Correct remote copy');
    expect(conflict.syncStatus, TaskSyncStatus.syncConflict);
    expect(conflict.conflictDraft, pendingTask);
  });

  test('manual sync only refreshes changed collections and reuses cached synced tasks for unchanged collections', () async {
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final unchangedCollection = TaskCollection(
      collectionId: 'collection-unchanged',
      accountId: account.accountId,
      displayName: 'Home',
      collectionUrl: Uri.parse('https://caldav.example.com/home/'),
      ctag: 'ctag-home',
    );
    final changedCollection = TaskCollection(
      collectionId: 'collection-changed',
      accountId: account.accountId,
      displayName: 'Work',
      collectionUrl: Uri.parse('https://caldav.example.com/work/'),
      ctag: 'ctag-work-old',
    );
    final cachedTask = Task(
      localId: 'https://caldav.example.com/home/task-1.ics',
      accountId: account.accountId,
      collectionId: unchangedCollection.collectionId,
      remoteUri: Uri.parse('https://caldav.example.com/home/task-1.ics'),
      uid: 'home-task-1',
      etag: '"etag-home-1"',
      title: 'Cached home task',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      lastSyncedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );
    final refreshedTask = Task(
      localId: 'https://caldav.example.com/work/task-2.ics',
      accountId: account.accountId,
      collectionId: changedCollection.collectionId,
      remoteUri: Uri.parse('https://caldav.example.com/work/task-2.ics'),
      uid: 'work-task-2',
      etag: '"etag-work-2"',
      title: 'Refreshed work task',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      lastSyncedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );
    final repository = _FakeTaskRepository(
      collections: [unchangedCollection, changedCollection],
      pendingTasks: const [],
      cachedTasks: [cachedTask],
    );
    final calDavService = _FakeCalDavService(
      collections: [
        unchangedCollection,
        TaskCollection(
          collectionId: changedCollection.collectionId,
          accountId: changedCollection.accountId,
          displayName: changedCollection.displayName,
          collectionUrl: changedCollection.collectionUrl,
          ctag: 'ctag-work-new',
        ),
      ],
      remoteTasks: [refreshedTask],
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    final result = await syncService.syncAccount(account);

    final summary = (result as Success<TaskSyncSummary>).value;
    expect(summary.refreshedLists, 1);
    expect(summary.refreshedTasks, 1);
    expect(calDavService.loadedTasks, isTrue);
    expect(calDavService.requestedCollectionIds, [
      changedCollection.collectionId,
    ]);
    expect(repository.savedRemoteTasks.map((task) => task.uid).toSet(), {
      'home-task-1',
      'work-task-2',
    });
  });

  test('manual sync re-fetches an unchanged collection for a cached relative alarm', () async {
    final now = DateTime.utc(2026, 11, 18, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: account.accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
      ctag: 'ctag-same',
    );
    final cachedTask = Task(
      localId: 'https://caldav.example.com/tasks/task-1.ics',
      accountId: account.accountId,
      collectionId: collection.collectionId,
      remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
      uid: 'task-1',
      title: 'Cached task',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      lastSyncedAt: now,
      sourceCalendarData: '''BEGIN:VCALENDAR
BEGIN:VTODO
DUE:20261117T010000Z
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=END:PT80172S
END:VALARM
END:VTODO
END:VCALENDAR''',
      syncStatus: TaskSyncStatus.synced,
    );
    final refreshedTask = cachedTask.copyWith(
      reminderAt: DateTime.utc(2026, 11, 17, 23, 16, 12),
      lastSyncedAt: now,
    );
    final repository = _FakeTaskRepository(
      collections: [collection],
      pendingTasks: const [],
      cachedTasks: [cachedTask],
    );
    final calDavService = _FakeCalDavService(
      collections: [collection],
      remoteTasks: [refreshedTask],
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    final result = await syncService.syncAccount(account);

    final summary = (result as Success<TaskSyncSummary>).value;
    expect(summary.refreshedLists, 1);
    expect(calDavService.requestedCollectionIds, [collection.collectionId]);
    expect(
      repository.savedRemoteTasks.single.reminderAt,
      refreshedTask.reminderAt,
    );
  });

  test(
    'repeated sync reuses unchanged collection for missing anchor',
    () async {
      final now = DateTime.utc(2026, 11, 18, 10);
      final account = CalDavAccount(
        accountId: 'account-1',
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        principalUrl: Uri.parse('https://caldav.example.com/principal/'),
        createdAt: now,
        updatedAt: now,
      );
      final collection = TaskCollection(
        collectionId: 'collection-1',
        accountId: account.accountId,
        displayName: 'Tasks',
        collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
        ctag: 'ctag-same',
      );
      final cachedTask = Task(
        localId: 'https://caldav.example.com/tasks/task-1.ics',
        accountId: account.accountId,
        collectionId: collection.collectionId,
        remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
        uid: 'task-1',
        title: 'Cached task',
        status: TaskStatus.needsAction,
        createdAt: now,
        updatedAt: now,
        lastSyncedAt: now,
        sourceCalendarData: '''BEGIN:VCALENDAR
BEGIN:VTODO
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=END:-PT5M
END:VALARM
END:VTODO
END:VCALENDAR''',
        syncStatus: TaskSyncStatus.synced,
      );
      final repository = _FakeTaskRepository(
        collections: [collection],
        pendingTasks: const [],
        cachedTasks: [cachedTask],
      );
      final calDavService = _FakeCalDavService(
        collections: [collection],
        remoteTasks: [cachedTask],
      );
      final syncService = TaskSyncService(
        taskRepository: repository,
        calDavService: calDavService,
        credentialStore: const _FakeCredentialStore(),
      );

      for (var attempt = 0; attempt < 2; attempt++) {
        final result = await syncService.syncAccount(account);
        final summary = (result as Success<TaskSyncSummary>).value;
        expect(summary.refreshedLists, 0);
        expect(calDavService.loadedTasks, isFalse);
      }
    },
  );

  test(
    'repeated sync reuses unchanged collection for invalid duration',
    () async {
      final now = DateTime.utc(2026, 11, 18, 10);
      final account = CalDavAccount(
        accountId: 'account-1',
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        principalUrl: Uri.parse('https://caldav.example.com/principal/'),
        createdAt: now,
        updatedAt: now,
      );
      final collection = TaskCollection(
        collectionId: 'collection-1',
        accountId: account.accountId,
        displayName: 'Tasks',
        collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
        ctag: 'ctag-same',
      );
      final cachedTask = Task(
        localId: 'https://caldav.example.com/tasks/task-1.ics',
        accountId: account.accountId,
        collectionId: collection.collectionId,
        remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
        uid: 'task-1',
        title: 'Cached task',
        status: TaskStatus.needsAction,
        createdAt: now,
        updatedAt: now,
        lastSyncedAt: now,
        sourceCalendarData: '''BEGIN:VCALENDAR
BEGIN:VTODO
DUE:20261117T010000Z
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=END:PINVALID
END:VALARM
END:VTODO
END:VCALENDAR''',
        syncStatus: TaskSyncStatus.synced,
      );
      final repository = _FakeTaskRepository(
        collections: [collection],
        pendingTasks: const [],
        cachedTasks: [cachedTask],
      );
      final calDavService = _FakeCalDavService(
        collections: [collection],
        remoteTasks: [cachedTask],
      );
      final syncService = TaskSyncService(
        taskRepository: repository,
        calDavService: calDavService,
        credentialStore: const _FakeCredentialStore(),
      );

      for (var attempt = 0; attempt < 2; attempt++) {
        final result = await syncService.syncAccount(account);
        final summary = (result as Success<TaskSyncSummary>).value;
        expect(summary.refreshedLists, 0);
        expect(calDavService.loadedTasks, isFalse);
      }
    },
  );

  test('repeated sync reuses unchanged collection for out of range', () async {
    final now = DateTime.utc(2026, 11, 18, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: account.accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
      ctag: 'ctag-same',
    );
    final cachedTask = Task(
      localId: 'https://caldav.example.com/tasks/task-1.ics',
      accountId: account.accountId,
      collectionId: collection.collectionId,
      remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
      uid: 'task-1',
      title: 'Cached task',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      lastSyncedAt: now,
      sourceCalendarData: '''BEGIN:VCALENDAR
BEGIN:VTODO
DUE:20261117T010000Z
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER;RELATED=END:P100000001D
END:VALARM
END:VTODO
END:VCALENDAR''',
      syncStatus: TaskSyncStatus.synced,
    );
    final repository = _FakeTaskRepository(
      collections: [collection],
      pendingTasks: const [],
      cachedTasks: [cachedTask],
    );
    final calDavService = _FakeCalDavService(
      collections: [collection],
      remoteTasks: [cachedTask],
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    for (var attempt = 0; attempt < 2; attempt++) {
      final result = await syncService.syncAccount(account);
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(summary.refreshedLists, 0);
      expect(calDavService.loadedTasks, isFalse);
    }
  });

  test('conflicted pending tasks force refresh even when collection markers are unchanged', () async {
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: account.accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
      ctag: 'ctag-same',
    );
    final pendingTask = Task(
      localId: 'https://caldav.example.com/tasks/task-1.ics',
      accountId: account.accountId,
      collectionId: collection.collectionId,
      remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
      uid: 'task-1',
      etag: '"etag-1"',
      title: 'Local complete',
      status: TaskStatus.completed,
      completedAt: now,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.pendingUpdate,
    );
    final remoteTask = pendingTask.copyWith(
      title: 'Remote changed copy',
      status: TaskStatus.needsAction,
      clearCompletedAt: true,
      etag: '"etag-2"',
      lastSyncedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );
    final repository = _FakeTaskRepository(
      collections: [collection],
      pendingTasks: [pendingTask],
    );
    final calDavService = _FakeCalDavService(
      collections: [collection],
      remoteTasks: [remoteTask],
      updateResult: const Failure(
        AppError(
          code: AppErrorCode.syncConflict,
          message: 'The task changed on the server.',
        ),
      ),
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    final result = await syncService.pushAccountChanges(account);

    final summary = (result as Success<TaskSyncSummary>).value;
    expect(summary.hasWarnings, isTrue);
    expect(summary.refreshedLists, 1);
    expect(calDavService.loadedTasks, isTrue);
    expect(calDavService.requestedCollectionIds, [collection.collectionId]);
    expect(repository.removedLocalIds, isEmpty);
    expect(repository.savedRemoteTasks.single.conflictDraft, pendingTask);
    expect(repository.savedRemoteTasks.single.title, 'Remote changed copy');
  });

  test(
    'manual sync re-fetches a collection holding a task that needs review',
    () async {
      final now = DateTime.utc(2026, 6, 24, 10);
      final account = CalDavAccount(
        accountId: 'account-1',
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        principalUrl: Uri.parse('https://caldav.example.com/principal/'),
        createdAt: now,
        updatedAt: now,
      );
      final collection = TaskCollection(
        collectionId: 'collection-1',
        accountId: account.accountId,
        displayName: 'Tasks',
        collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
        ctag: 'ctag-same',
      );
      final flagged = Task(
        localId: 'https://caldav.example.com/tasks/task-1.ics',
        accountId: account.accountId,
        collectionId: collection.collectionId,
        remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
        uid: 'task-1',
        etag: '"etag-1"',
        title: 'Server copy',
        status: TaskStatus.needsAction,
        createdAt: now,
        updatedAt: now,
        lastSyncedAt: now,
        syncStatus: TaskSyncStatus.syncConflict,
      );
      final repository = _FakeTaskRepository(
        collections: [collection],
        pendingTasks: const [],
        cachedTasks: [flagged],
      );
      final calDavService = _FakeCalDavService(
        collections: [collection],
        remoteTasks: [flagged.copyWith(syncStatus: TaskSyncStatus.synced)],
      );
      final syncService = TaskSyncService(
        taskRepository: repository,
        calDavService: calDavService,
        credentialStore: const _FakeCredentialStore(),
      );

      final result = await syncService.syncAccount(account);

      // The collection marker is unchanged, but the flagged task is fetched
      // again so the refresh can clear "Needs review".
      expect((result as Success<TaskSyncSummary>).value.refreshedLists, 1);
      expect(calDavService.requestedCollectionIds, [collection.collectionId]);
      expect(
        repository.savedRemoteTasks.single.syncStatus,
        TaskSyncStatus.synced,
      );
    },
  );

  group('lists and changes the server no longer accepts', () {
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    TaskCollection list(String id) => TaskCollection(
      collectionId: id,
      accountId: account.accountId,
      displayName: id,
      collectionUrl: Uri.parse('https://caldav.example.com/$id/'),
      ctag: 'ctag-$id',
    );
    Task task(
      String id,
      String collectionId, {
      TaskSyncStatus status = TaskSyncStatus.synced,
      Uri? remoteUri,
    }) => Task(
      localId: id,
      accountId: account.accountId,
      collectionId: collectionId,
      remoteUri: remoteUri,
      uid: 'uid-$id',
      title: 'Task $id',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      syncStatus: status,
    );

    test('a rejected create is set aside and does not stop the sync', () async {
      final gone = list('gone');
      final pending = task('new', 'gone', status: TaskSyncStatus.pendingCreate);
      final repository = _FakeTaskRepository(
        collections: [gone],
        pendingTasks: [pending],
        cachedTasks: [pending],
      );
      final calDavService = _FakeCalDavService(
        collections: [gone],
        remoteTasks: const [],
        createResult: const Failure(
          AppError(
            code: AppErrorCode.taskCollectionNotFound,
            message: 'The server no longer accepts changes to this list.',
          ),
        ),
      );
      final syncService = TaskSyncService(
        taskRepository: repository,
        calDavService: calDavService,
        credentialStore: const _FakeCredentialStore(),
      );

      final result = await syncService.syncAccount(account);

      // The sync went on to refresh the server's state...
      final summary = (result as Success<TaskSyncSummary>).value;
      expect(calDavService.discoveredCollections, isTrue);
      // ...and the refused task is kept, marked as needing attention, not lost.
      expect(summary.rejected.single.localId, 'new');
      expect(summary.hasWarnings, isTrue);
      expect(
        repository.updatedTasks.single.syncStatus,
        TaskSyncStatus.syncError,
      );
      expect(repository.removedLocalIds, isEmpty);
    });

    test('a timeout still stops the sync, to be retried', () async {
      final kept = list('kept');
      final pending = task('new', 'kept', status: TaskSyncStatus.pendingCreate);
      final repository = _FakeTaskRepository(
        collections: [kept],
        pendingTasks: [pending],
      );
      final syncService = TaskSyncService(
        taskRepository: repository,
        calDavService: _FakeCalDavService(
          collections: [kept],
          remoteTasks: const [],
          createResult: const Failure(
            AppError(
              code: AppErrorCode.serverUnavailable,
              message: 'The task could not be created. HTTP 408 was returned.',
            ),
          ),
        ),
        credentialStore: const _FakeCredentialStore(),
      );

      expect(await syncService.syncAccount(account), isA<Failure>());
      expect(repository.updatedTasks, isEmpty);
    });

    test(
      'a list the server no longer has is reported, never deleted',
      () async {
        final kept = list('kept');
        final gone = list('gone').copyWith(displayName: kept.displayName);
        final repository = _FakeTaskRepository(
          collections: [kept, gone],
          pendingTasks: const [],
          cachedTasks: [
            task('a', 'gone'),
            task('b', 'gone', status: TaskSyncStatus.pendingUpdate),
            task('c', 'kept'),
          ],
        );
        final calDavService = _VerifyingCalDavService(
          collections: [kept],
          gone: const Success(true),
        );
        final syncService = TaskSyncService(
          taskRepository: repository,
          calDavService: calDavService,
          credentialStore: const _FakeCredentialStore(),
        );

        final summary = (await syncService.syncAccount(
          account,
        ) as Success<TaskSyncSummary>).value;

        expect(calDavService.probed, ['gone']);
        final removed = summary.removedLists.single;
        expect(removed.collection.collectionId, 'gone');
        expect(removed.taskCount, 2);
        expect(removed.unsyncedCount, 1);
        expect(repository.removedLocalIds, isEmpty);
      },
    );

    Future<void> expectNoRefresh(
      List<TaskCollection> cached,
      _FakeCalDavService service, {
      AppErrorCode error = AppErrorCode.serverUnavailable,
    }) async {
      final repository = _FakeTaskRepository(
        collections: cached,
        pendingTasks: const [],
        cachedTasks: [task('a', cached.first.collectionId)],
      );
      final sync = TaskSyncService(
        taskRepository: repository,
        calDavService: service,
        credentialStore: const _FakeCredentialStore(),
      );

      final result = await sync.syncAccount(account);
      expect((result as Failure<TaskSyncSummary>).error.code, error);
      expect(service.loadedTasks, isFalse);
      expect(repository.snapshotSaved, isFalse);
      expect(repository.removedLocalIds, isEmpty);
    }

    for (final newlyDiscovered in [false, true]) {
      final response = newlyDiscovered ? 'unfamiliar' : 'empty';
      test('rejects an entirely $response set of lists', () async {
        final service = _VerifyingCalDavService(
          collections: [if (newlyDiscovered) list('unexpected')],
          gone: const Success(true),
        );

        await expectNoRefresh([list('kept')], service);
        expect(service.probed, isEmpty);
      });
    }

    for (final mixedCache in [false, true]) {
      final origin = mixedCache ? 'in cache' : 'after discovery';
      test('rejects conflicting IDs for one URL $origin', () async {
        final kept = list('kept');
        final source = list('tasks');
        final url = source.collectionUrl;
        final legacy = source.copyWith(collectionId: url.toString());
        final scoped = source.copyWith(
          collectionId: calDavResourceId(account.accountId, url),
        );
        final service = _VerifyingCalDavService(
          collections: [kept, scoped.copyWith(ctag: 'changed')],
          gone: const Success(true),
        );

        await expectNoRefresh(
          [legacy, kept, if (mixedCache) scoped],
          service,
          error: AppErrorCode.localCacheError,
        );
        expect(service.discoveredCollections, !mixedCache);
        expect(service.probed, isEmpty);
      });
    }

    for (final probe in [null, const Success(false)]) {
      final reason = probe == null ? 'cannot be checked' : 'still exists';
      test('an omitted list $reason', () async {
        final kept = list('kept');
        final changed = kept.copyWith(ctag: 'changed');
        final service = probe == null
            ? _FakeCalDavService(collections: [changed], remoteTasks: const [])
            : _VerifyingCalDavService(collections: [changed], gone: probe);

        await expectNoRefresh([list('omitted'), kept], service);
        if (service is _VerifyingCalDavService) {
          expect(service.probed, ['omitted']);
        }
      });
    }

    test('a manual sync tries a set-aside change again', () async {
      final kept = list('kept');
      final repository = _FakeTaskRepository(
        collections: [kept],
        pendingTasks: const [],
        cachedTasks: [
          task('new', 'kept', status: TaskSyncStatus.syncError),
          task(
            'edited',
            'kept',
            status: TaskSyncStatus.syncError,
            remoteUri: Uri.parse('https://caldav.example.com/kept/edited.ics'),
          ),
        ],
      );
      final syncService = TaskSyncService(
        taskRepository: repository,
        calDavService: _FakeCalDavService(
          collections: [kept],
          remoteTasks: const [],
        ),
        credentialStore: const _FakeCredentialStore(),
      );

      await syncService.syncAccount(account);

      expect(
        {
          for (final updated in repository.updatedTasks)
            updated.localId: updated.syncStatus,
        },
        {
          'new': TaskSyncStatus.pendingCreate,
          'edited': TaskSyncStatus.pendingUpdate,
        },
      );
    });
  });

  test('manual sync skips task refresh and snapshot save when markers are unchanged', () async {
    final now = DateTime.utc(2026, 6, 24, 10);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://caldav.example.com/principal/'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: account.accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
      syncToken: 'sync-1',
    );
    final cachedTask = Task(
      localId: 'https://caldav.example.com/tasks/task-1.ics',
      accountId: account.accountId,
      collectionId: collection.collectionId,
      remoteUri: Uri.parse('https://caldav.example.com/tasks/task-1.ics'),
      uid: 'task-1',
      etag: '"etag-1"',
      title: 'Cached task',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      lastSyncedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );
    final repository = _FakeTaskRepository(
      collections: [collection],
      pendingTasks: const [],
      cachedTasks: [cachedTask],
    );
    final calDavService = _FakeCalDavService(
      collections: [collection],
      remoteTasks: const [],
    );
    final syncService = TaskSyncService(
      taskRepository: repository,
      calDavService: calDavService,
      credentialStore: const _FakeCredentialStore(),
    );

    final result = await syncService.syncAccount(account);

    final summary = (result as Success<TaskSyncSummary>).value;
    expect(summary.refreshedLists, 0);
    expect(summary.refreshedTasks, 0);
    expect(calDavService.loadedTasks, isFalse);
    expect(repository.savedRemoteTasks, isEmpty);
  });
}

class _FakeTaskRepository implements TaskRepository {
  _FakeTaskRepository({
    required this.collections,
    required this.pendingTasks,
    this.cachedTasks = const [],
    this.pendingCollections = const [],
  });

  final List<TaskCollection> collections;
  final List<Task> pendingTasks;
  final List<Task> cachedTasks;
  final List<TaskCollection> pendingCollections;
  List<Task> savedRemoteTasks = [];
  bool snapshotSaved = false;
  final savedCollections = <TaskCollection>[];
  final removedLocalIds = <String>[];
  final updatedTasks = <Task>[];

  @override
  Stream<List<Task>> watchTasks() => const Stream.empty();

  @override
  Future<Result<List<Task>>> loadTasks() async => Success(cachedTasks);

  @override
  Future<Result<List<Task>>> loadPendingSyncTasks() async {
    return Success(pendingTasks);
  }

  @override
  Future<Result<List<TaskCollection>>> loadPendingSyncCollections() async {
    return Success(pendingCollections);
  }

  @override
  Future<Result<List<TaskCollection>>> loadTaskCollections(
    String accountId,
  ) async {
    return Success(collections);
  }

  @override
  Future<Result<TaskSnapshotResult>> saveRemoteSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  }) async {
    snapshotSaved = true;
    savedRemoteTasks = tasks;
    return const Success(TaskSnapshotResult());
  }

  @override
  Future<Result<void>> applyCollectionSyncStatus(
    TaskCollection submitted,
    TaskCollectionMetadataSyncStatus status,
  ) async {
    savedCollections.add(submitted.copyWith(metadataSyncStatus: status));
    return const Success(null);
  }

  @override
  Future<Result<TaskCollection>> saveTaskCollection(
    TaskCollection collection,
  ) async {
    savedCollections.add(collection);
    return Success(collection);
  }

  @override
  Future<Result<Task>> createTask(Task task) async => Success(task);

  @override
  Future<Result<Task>> applyUploadedTask({
    required Task submitted,
    required Task uploaded,
  }) => updateTask(uploaded);

  @override
  Future<Result<Task>> resolveTaskConflict(
    Task task, {
    required bool keepLocal,
  }) => throw UnimplementedError();

  @override
  Future<Result<Task>> updateTask(Task task) async {
    updatedTasks.add(task);
    return Success(task);
  }

  @override
  Future<Result<void>> deleteTask(String localId) async => const Success(null);

  @override
  Future<Result<void>> removeTask(String localId, {Task? expected}) async {
    removedLocalIds.add(localId);
    return const Success(null);
  }
}

class _FakeCalDavService implements CalDavDiscoveryService {
  _FakeCalDavService({
    required this.collections,
    required this.remoteTasks,
    this.createResult,
    this.updateResult,
  });

  final List<TaskCollection> collections;
  final List<Task> remoteTasks;
  final Result<Task>? createResult;
  final Result<Task>? updateResult;
  bool discoveredCollections = false;
  bool loadedTasks = false;
  final updatedCollections = <TaskCollection>[];
  List<String> requestedCollectionIds = [];

  @override
  Future<Result<CalDavDiscoveryResult>> validateAccount({
    required Uri serverUrl,
    required String username,
    required String password,
  }) async {
    return Success(CalDavDiscoveryResult(serverUrl: serverUrl));
  }

  @override
  Future<Result<CalDavTaskCollectionDiscoveryResult>> discoverTaskCollections({
    required String accountId,
    required Uri serverUrl,
    required Uri? principalUrl,
    required String username,
    required String password,
  }) async {
    discoveredCollections = true;
    return Success(
      CalDavTaskCollectionDiscoveryResult(
        homeSetUrl: serverUrl,
        collections: collections,
      ),
    );
  }

  @override
  Future<Result<List<Task>>> loadTasks({
    required Uri serverUrl,
    required String accountId,
    required List<TaskCollection> collections,
    required String username,
    required String password,
  }) async {
    loadedTasks = true;
    requestedCollectionIds = collections
        .map((collection) => collection.collectionId)
        .toList(growable: false);
    return Success(remoteTasks);
  }

  @override
  Future<Result<Task>> createTask({
    required Uri serverUrl,
    required Task task,
    required TaskCollection collection,
    required String username,
    required String password,
  }) async {
    return createResult ?? Success(task);
  }

  @override
  Future<Result<Task>> updateTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) async {
    return updateResult ?? Success(task);
  }

  @override
  Future<Result<void>> deleteTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) async {
    return const Success(null);
  }

  @override
  Future<Result<TaskCollection>> updateTaskCollection({
    required Uri serverUrl,
    required TaskCollection collection,
    required String username,
    required String password,
  }) async {
    updatedCollections.add(collection);
    return Success(
      collection.copyWith(
        metadataSyncStatus: TaskCollectionMetadataSyncStatus.synced,
      ),
    );
  }
}

class _VerifyingCalDavService extends _FakeCalDavService
    implements CalDavCollectionVerifier {
  _VerifyingCalDavService({required super.collections, required this.gone})
    : super(remoteTasks: const []);

  final Result<bool> gone;
  final probed = <String>[];

  @override
  Future<Result<bool>> collectionIsGone({
    required Uri serverUrl,
    required TaskCollection collection,
    required String username,
    required String password,
  }) async {
    probed.add(collection.collectionId);
    return gone;
  }
}

class _FakeCredentialStore implements SecureCredentialStore {
  const _FakeCredentialStore();

  @override
  Future<Result<void>> write({
    required String accountId,
    required CredentialKind kind,
    required String value,
  }) async {
    return const Success(null);
  }

  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) async {
    return Success(kind == CredentialKind.username ? 'user' : 'password');
  }

  @override
  Future<Result<void>> deleteAccountCredentials(String accountId) async {
    return const Success(null);
  }
}
