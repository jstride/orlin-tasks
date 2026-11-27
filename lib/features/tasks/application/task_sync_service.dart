import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_controller.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

final taskSyncServiceProvider = FutureProvider<TaskSyncService>((ref) async {
  return TaskSyncService(
    taskRepository: await ref.watch(taskRepositoryProvider.future),
    calDavService: ref.watch(calDavDiscoveryServiceProvider),
    credentialStore: ref.watch(secureCredentialStoreProvider),
  );
});

class TaskSyncService {
  const TaskSyncService({
    required this.taskRepository,
    required this.calDavService,
    required this.credentialStore,
  });

  final TaskRepository taskRepository;
  final CalDavDiscoveryService calDavService;
  final SecureCredentialStore credentialStore;
  static final _log = appLogger('sync');

  Future<Result<TaskSyncSummary>> syncAccount(CalDavAccount account) async {
    return _syncAccount(account, refreshRemoteState: true);
  }

  Future<Result<TaskSyncSummary>> pushAccountChanges(
    CalDavAccount account,
  ) async {
    return _syncAccount(account, refreshRemoteState: false);
  }

  Future<Result<TaskSyncSummary>> _syncAccount(
    CalDavAccount account, {
    required bool refreshRemoteState,
  }) async {
    final stopwatch = Stopwatch()..start();
    _log.info(
      '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} started '
      'account=${account.accountId} '
      'server=${safeUriForLog(account.serverUrl)}',
    );

    final credentialsResult = await _loadCredentials(account.accountId);
    if (credentialsResult case Failure(:final error)) {
      _log.warning(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} failed '
        'while loading credentials: ${error.message}',
      );
      return Failure(error);
    }
    final credentials =
        (credentialsResult as Success<_CalDavCredentials>).value;

    final collectionsResult = await taskRepository.loadTaskCollections(
      account.accountId,
    );
    if (collectionsResult case Failure(:final error)) {
      _log.warning(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} failed '
        'while loading cached lists: ${error.message}',
      );
      return Failure(error);
    }
    final cachedCollections =
        (collectionsResult as Success<List<TaskCollection>>).value;

    if (refreshRemoteState) {
      await _retryRejectedTasks(account.accountId);
    }
    final pushResult = await _pushPendingChanges(
      accountId: account.accountId,
      collections: cachedCollections,
      username: credentials.username,
      password: credentials.password,
    );
    if (pushResult case Failure(:final error)) {
      _log.warning(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} failed '
        'while pushing changes: ${error.message}',
      );
      return Failure(error);
    }
    final pushSummary =
        (pushResult as Success<_PushPendingChangesResult>).value;

    if (!refreshRemoteState && pushSummary.warnings.isEmpty) {
      // (Rejected changes are reported on the summary below; they need no
      // refresh of the server's state.)
      stopwatch.stop();
      _log.info(
        'Push-only sync completed in ${stopwatch.elapsedMilliseconds}ms '
        'pushed=${pushSummary.pushedCount} warnings=0',
      );
      return Success(
        TaskSyncSummary(
          pushedChanges: pushSummary.pushedCount,
          refreshedLists: 0,
          refreshedTasks: 0,
          rejected: pushSummary.rejected,
        ),
      );
    }

    if (!refreshRemoteState) {
      _log.info(
        'Push-only sync detected ${pushSummary.warnings.length} warning(s); '
        'refreshing remote state for conflict recovery',
      );
    }

    final collectionRefresh = await calDavService.discoverTaskCollections(
      accountId: account.accountId,
      serverUrl: account.serverUrl,
      principalUrl: account.principalUrl,
      username: credentials.username,
      password: credentials.password,
    );
    if (collectionRefresh case Failure(:final error)) {
      _log.warning(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} failed '
        'while refreshing lists: ${error.message}',
      );
      return Failure(error);
    }
    final collections =
        (collectionRefresh as Success<CalDavTaskCollectionDiscoveryResult>)
            .value
            .collections;
    final removedLists = await _findRemovedLists(
      accountId: account.accountId,
      cachedCollections: cachedCollections,
      serverCollections: collections,
    );

    final selectiveRefresh = await _loadSelectiveRemoteTasks(
      accountId: account.accountId,
      cachedCollections: cachedCollections,
      refreshedCollections: collections,
      forceRefreshCollectionIds: {
        for (final warning in pushSummary.warnings) warning.collectionId,
      },
      username: credentials.username,
      password: credentials.password,
    );
    if (selectiveRefresh case Failure(:final error)) {
      _log.warning(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} failed '
        'while refreshing tasks: ${error.message}',
      );
      return Failure(error);
    }
    final selectiveResult =
        (selectiveRefresh as Success<_SelectiveRefreshResult>).value;
    if (selectiveResult.refreshedCollectionCount == 0 &&
        pushSummary.warnings.isEmpty) {
      stopwatch.stop();
      _log.info(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} completed in '
        '${stopwatch.elapsedMilliseconds}ms '
        'pushed=${pushSummary.pushedCount} '
        'refreshedLists=0 refreshedTasks=0 '
        'cachedLists=${selectiveResult.reusedCollectionCount} '
        'cachedTasks=${selectiveResult.reusedTaskCount} '
        'warnings=0',
      );
      return Success(
        TaskSyncSummary(
          pushedChanges: pushSummary.pushedCount,
          refreshedLists: 0,
          refreshedTasks: 0,
          rejected: pushSummary.rejected,
          removedLists: removedLists,
        ),
      );
    }
    final tasks = selectiveResult.snapshotTasks;

    final conflictResolution = await _resolveConflictsBeforeSnapshot(
      warnings: pushSummary.warnings,
      remoteTasks: tasks,
    );
    if (conflictResolution case Failure(:final error)) {
      _log.warning(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} failed '
        'while resolving sync conflicts: ${error.message}',
      );
      return Failure(error);
    }

    final snapshotSave = await taskRepository.saveRemoteSnapshot(
      collections: collections,
      tasks: tasks,
    );
    if (snapshotSave case Failure(:final error)) {
      _log.warning(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} failed '
        'while saving snapshot: ${error.message}',
      );
      return Failure(error);
    }

    final conflictMark = await _markConflictTasksForReview(
      warnings: pushSummary.warnings,
      remoteTasks: tasks,
    );
    if (conflictMark case Failure(:final error)) {
      _log.warning(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} failed '
        'while marking conflict tasks: ${error.message}',
      );
      return Failure(error);
    }

    stopwatch.stop();
    _log.info(
      '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} completed in '
      '${stopwatch.elapsedMilliseconds}ms '
      'pushed=${pushSummary.pushedCount} '
      'refreshedLists=${selectiveResult.refreshedCollectionCount} '
      'refreshedTasks=${selectiveResult.refreshedTaskCount} '
      'cachedLists=${selectiveResult.reusedCollectionCount} '
      'cachedTasks=${selectiveResult.reusedTaskCount} '
      'warnings=${pushSummary.warnings.length}',
    );
    for (final warning in pushSummary.warnings) {
      _log.warning(
        '${refreshRemoteState ? 'Manual sync' : 'Push-only sync'} warning: '
        '${warning.message}',
      );
    }
    return Success(
      TaskSyncSummary(
        pushedChanges: pushSummary.pushedCount,
        refreshedLists: selectiveResult.refreshedCollectionCount,
        refreshedTasks: selectiveResult.refreshedTaskCount,
        warnings: pushSummary.warnings,
        rejected: pushSummary.rejected,
        removedLists: removedLists,
      ),
    );
  }

  /// Lists cached for the account that the server no longer returns.
  ///
  /// Never deletes anything: a list can vanish because it was deleted, or
  /// because the server answered oddly, and only the person can tell which. An
  /// empty server answer is ignored for the same reason.
  Future<List<RemovedTaskList>> _findRemovedLists({
    required String accountId,
    required List<TaskCollection> cachedCollections,
    required List<TaskCollection> serverCollections,
  }) async {
    if (serverCollections.isEmpty) {
      return const [];
    }
    final serverIds = {
      for (final collection in serverCollections) collection.collectionId,
    };
    final missing = [
      for (final collection in cachedCollections)
        if (!serverIds.contains(collection.collectionId)) collection,
    ];
    if (missing.isEmpty) {
      return const [];
    }
    final tasksResult = await taskRepository.loadTasks();
    final tasks = tasksResult is Success<List<Task>>
        ? tasksResult.value
        : const <Task>[];
    return [
      for (final collection in missing)
        RemovedTaskList(
          collection: collection,
          taskCount: tasks
              .where(
                (task) =>
                    task.accountId == accountId &&
                    task.collectionId == collection.collectionId,
              )
              .length,
          unsyncedCount: tasks
              .where(
                (task) =>
                    task.accountId == accountId &&
                    task.collectionId == collection.collectionId &&
                    task.syncStatus != TaskSyncStatus.synced,
              )
              .length,
        ),
    ];
  }

  /// A manual sync tries again the changes the server refused earlier (the
  /// automatic ones do not, or a task whose list is gone would fail every time).
  Future<void> _retryRejectedTasks(String accountId) async {
    final tasksResult = await taskRepository.loadTasks();
    if (tasksResult is! Success<List<Task>>) {
      return;
    }
    for (final task in tasksResult.value) {
      if (task.accountId != accountId ||
          task.syncStatus != TaskSyncStatus.syncError) {
        continue;
      }
      await taskRepository.updateTask(
        task.copyWith(
          syncStatus: task.remoteUri == null
              ? TaskSyncStatus.pendingCreate
              : TaskSyncStatus.pendingUpdate,
        ),
      );
    }
  }

  Future<Result<_SelectiveRefreshResult>> _loadSelectiveRemoteTasks({
    required String accountId,
    required List<TaskCollection> cachedCollections,
    required List<TaskCollection> refreshedCollections,
    required Set<String> forceRefreshCollectionIds,
    required String username,
    required String password,
  }) async {
    final cachedTasksResult = await taskRepository.loadTasks();
    if (cachedTasksResult case Failure(:final error)) {
      return Failure(error);
    }
    final cachedTasks = (cachedTasksResult as Success<List<Task>>).value
        .where((task) => task.accountId == accountId)
        .toList(growable: false);

    final cachedCollectionsById = {
      for (final collection in cachedCollections)
        collection.collectionId: collection,
    };
    final changedCollections = <TaskCollection>[];
    final unchangedCollectionIds = <String>{};
    // A task flagged "Needs review" is resolved by fetching the server copy
    // again, which an unchanged collection token would otherwise skip.
    final conflictCollectionIds = {
      for (final task in cachedTasks)
        if (task.syncStatus == TaskSyncStatus.syncConflict) task.collectionId,
    };
    final reminderReparseCollectionIds = {
      for (final task in cachedTasks)
        if (_hasUnparsedRelativeReminder(task)) task.collectionId,
    };
    final forcedCollectionIds = {
      ...forceRefreshCollectionIds,
      ...conflictCollectionIds,
      ...reminderReparseCollectionIds,
    };

    for (final collection in refreshedCollections) {
      final cachedCollection = cachedCollectionsById[collection.collectionId];
      final needsRefresh = _collectionNeedsRefresh(
        cachedCollection: cachedCollection,
        refreshedCollection: collection,
      );
      final isForcedRefresh = forcedCollectionIds.contains(
        collection.collectionId,
      );
      if (needsRefresh || isForcedRefresh) {
        changedCollections.add(collection);
      } else {
        unchangedCollectionIds.add(collection.collectionId);
      }
    }

    final reusedTasks = cachedTasks
        .where(
          (task) =>
              unchangedCollectionIds.contains(task.collectionId) &&
              task.syncStatus == TaskSyncStatus.synced,
        )
        .toList(growable: false);

    if (changedCollections.isEmpty) {
      _log.info(
        'Remote CalDAV refresh reused local SQLite cache for all collections '
        'lists=${refreshedCollections.length} tasks=${reusedTasks.length}',
      );
      return Success(
        _SelectiveRefreshResult(
          snapshotTasks: reusedTasks,
          refreshedCollectionCount: 0,
          refreshedTaskCount: 0,
          reusedCollectionCount: unchangedCollectionIds.length,
          reusedTaskCount: reusedTasks.length,
        ),
      );
    }

    _log.info(
      'Remote CalDAV refresh fetching changed collections '
      'changed=${changedCollections.length} '
      'forced=${forcedCollectionIds.length} '
      'unchanged=${unchangedCollectionIds.length}',
    );
    final refreshedTasksResult = await calDavService.loadTasks(
      accountId: accountId,
      collections: changedCollections,
      username: username,
      password: password,
    );
    if (refreshedTasksResult case Failure(:final error)) {
      return Failure(error);
    }
    final refreshedTasks = (refreshedTasksResult as Success<List<Task>>).value;
    return Success(
      _SelectiveRefreshResult(
        snapshotTasks: [...reusedTasks, ...refreshedTasks],
        refreshedCollectionCount: changedCollections.length,
        refreshedTaskCount: refreshedTasks.length,
        reusedCollectionCount: unchangedCollectionIds.length,
        reusedTaskCount: reusedTasks.length,
      ),
    );
  }

  bool _hasUnparsedRelativeReminder(Task task) {
    if (task.reminderAt != null || task.sourceCalendarData == null) {
      return false;
    }
    // Only bypass collection markers when the shared parser can recover a
    // reminder. Unsupported or malformed alarms otherwise force every sync.
    return hasResolvableCalDavRelativeReminder(task.sourceCalendarData!);
  }

  bool _collectionNeedsRefresh({
    required TaskCollection? cachedCollection,
    required TaskCollection refreshedCollection,
  }) {
    if (cachedCollection == null) {
      return true;
    }
    final refreshedSyncToken = refreshedCollection.syncToken;
    final cachedSyncToken = cachedCollection.syncToken;
    if (refreshedSyncToken != null &&
        refreshedSyncToken.isNotEmpty &&
        cachedSyncToken != null &&
        cachedSyncToken.isNotEmpty) {
      return refreshedSyncToken != cachedSyncToken;
    }

    final refreshedCtag = refreshedCollection.ctag;
    final cachedCtag = cachedCollection.ctag;
    if (refreshedCtag != null &&
        refreshedCtag.isNotEmpty &&
        cachedCtag != null &&
        cachedCtag.isNotEmpty) {
      return refreshedCtag != cachedCtag;
    }

    return true;
  }

  Future<Result<_CalDavCredentials>> _loadCredentials(String accountId) async {
    final usernameResult = await credentialStore.read(
      accountId: accountId,
      kind: CredentialKind.username,
    );
    final passwordResult = await credentialStore.read(
      accountId: accountId,
      kind: CredentialKind.password,
    );

    return switch ((usernameResult, passwordResult)) {
      (Failure(:final error), _) => Failure(error),
      (_, Failure(:final error)) => Failure(error),
      (Success(value: final username), Success(value: final password)) =>
        username == null ||
                username.trim().isEmpty ||
                password == null ||
                password.isEmpty
            ? const Failure(
                AppError(
                  code: AppErrorCode.authenticationFailed,
                  message: 'Reconnect your account to restore sync.',
                ),
              )
            : Success(
                _CalDavCredentials(
                  username: username.trim(),
                  password: password,
                ),
              ),
    };
  }

  Future<Result<_PushPendingChangesResult>> _pushPendingChanges({
    required String accountId,
    required List<TaskCollection> collections,
    required String username,
    required String password,
  }) async {
    final pendingCollectionsResult = await taskRepository
        .loadPendingSyncCollections();
    if (pendingCollectionsResult case Failure(:final error)) {
      return Failure(error);
    }
    final pendingCollections =
        (pendingCollectionsResult as Success<List<TaskCollection>>).value
            .where((collection) => collection.accountId == accountId)
            .toList(growable: false);
    final pendingResult = await taskRepository.loadPendingSyncTasks();
    if (pendingResult case Failure(:final error)) {
      return Failure(error);
    }
    final pendingTasks = (pendingResult as Success<List<Task>>).value
        .where((task) => task.accountId == accountId)
        .toList(growable: false);
    final creates = pendingTasks
        .where((task) => task.syncStatus == TaskSyncStatus.pendingCreate)
        .length;
    final updates = pendingTasks
        .where((task) => task.syncStatus == TaskSyncStatus.pendingUpdate)
        .length;
    final deletes = pendingTasks
        .where((task) => task.syncStatus == TaskSyncStatus.pendingDelete)
        .length;
    _log.info(
      'Pending local SQLite changes for remote CalDAV push '
      'lists=${pendingCollections.length} '
      'create=$creates update=$updates delete=$deletes',
    );
    final collectionsById = {
      for (final collection in collections) collection.collectionId: collection,
    };
    var pushedCount = 0;
    final warnings = <TaskSyncWarning>[];
    final rejected = <TaskSyncWarning>[];

    for (final collection in pendingCollections) {
      _log.info(
        'Pushing local SQLite pending task list metadata to remote CalDAV '
        'collection=${collection.collectionId}',
      );
      final result = await calDavService.updateTaskCollection(
        collection: collection,
        username: username,
        password: password,
      );
      switch (result) {
        case Success(value: final syncedCollection):
          final saveResult = await taskRepository.saveTaskCollection(
            syncedCollection.copyWith(
              metadataSyncStatus: TaskCollectionMetadataSyncStatus.synced,
            ),
          );
          if (saveResult case Failure(:final error)) {
            return Failure(error);
          }
          pushedCount += 1;
        case Failure(:final error):
          return Failure(error);
      }
    }

    for (final task in pendingTasks) {
      _log.info(
        'Pushing local SQLite pending task to remote CalDAV '
        'action=${task.syncStatus.name} '
        'uid=${task.uid} localId=${task.localId} '
        'remote=${task.remoteUri == null ? '<none>' : safeUriForLog(task.remoteUri!)} '
        'collection=${task.collectionId} etag=${task.etag ?? '<none>'}',
      );
      final result = switch (task.syncStatus) {
        TaskSyncStatus.pendingCreate => await _pushCreate(
          task: task,
          collection: collectionsById[task.collectionId],
          username: username,
          password: password,
        ),
        TaskSyncStatus.pendingUpdate => await _pushUpdate(
          task: task,
          username: username,
          password: password,
        ),
        TaskSyncStatus.pendingDelete => await _pushDelete(
          task: task,
          username: username,
          password: password,
        ),
        _ => const Success(null),
      };

      if (result case Failure(:final error)) {
        if (error.code == AppErrorCode.syncConflict) {
          _log.warning(
            'Pending change skipped after server conflict '
            'action=${task.syncStatus.name} uid=${task.uid} '
            'localId=${task.localId} '
            'remote=${task.remoteUri == null ? '<none>' : safeUriForLog(task.remoteUri!)} '
            'message=${error.message}',
          );
          warnings.add(
            TaskSyncWarning(
              action: task.syncStatus,
              uid: task.uid,
              localId: task.localId,
              collectionId: task.collectionId,
              taskTitle: task.title,
              message:
                  'A task changed on the server before your local change '
                  'could be uploaded.',
            ),
          );
          continue;
        }
        if (error.code == AppErrorCode.taskCollectionNotFound) {
          // The server refuses this one change for good (its list is gone). A
          // timeout or a 5xx is different — it may pass, so those still stop the
          // sync and are retried. Setting it aside — kept on the device, shown
          // as needing attention — stops one task from blocking every other
          // list's sync, which "return Failure" did on every attempt.
          _log.warning(
            'Pending change rejected by the server and set aside '
            'action=${task.syncStatus.name} uid=${task.uid} '
            'localId=${task.localId} collection=${task.collectionId} '
            'code=${error.code.name}',
          );
          final marked = await taskRepository.updateTask(
            task.copyWith(syncStatus: TaskSyncStatus.syncError),
          );
          if (marked case Failure(error: final markError)) {
            return Failure(markError);
          }
          rejected.add(
            TaskSyncWarning(
              action: task.syncStatus,
              uid: task.uid,
              localId: task.localId,
              collectionId: task.collectionId,
              taskTitle: task.title,
              message: error.message,
            ),
          );
          continue;
        }
        return Failure(error);
      }
      pushedCount += 1;
    }

    return Success(
      _PushPendingChangesResult(
        pushedCount: pushedCount,
        warnings: warnings,
        rejected: rejected,
      ),
    );
  }

  Future<Result<void>> _resolveConflictsBeforeSnapshot({
    required List<TaskSyncWarning> warnings,
    required List<Task> remoteTasks,
  }) async {
    for (final warning in warnings) {
      final remoteTask = _matchingRemoteConflictTask(
        warning: warning,
        remoteTasks: remoteTasks,
      );
      if (remoteTask == null) {
        _log.warning(
          'Sync conflict remains unresolved uid=${warning.uid} '
          'localId=${warning.localId}; no matching remote task was refreshed',
        );
        continue;
      }

      _log.info(
        'Sync conflict resolved from refreshed remote task '
        'action=${warning.action.name} '
        'uid=${warning.uid} localId=${warning.localId} '
        'remote=${remoteTask.remoteUri == null ? '<none>' : safeUriForLog(remoteTask.remoteUri!)} '
        'etag=${remoteTask.etag ?? '<none>'}',
      );
      final removeResult = await taskRepository.removeTask(warning.localId);
      if (removeResult case Failure(:final error)) {
        return Failure(error);
      }
    }

    return const Success(null);
  }

  Future<Result<void>> _markConflictTasksForReview({
    required List<TaskSyncWarning> warnings,
    required List<Task> remoteTasks,
  }) async {
    if (warnings.isEmpty) {
      return const Success(null);
    }

    for (final warning in warnings) {
      final remoteTask = _matchingRemoteConflictTask(
        warning: warning,
        remoteTasks: remoteTasks,
      );
      if (remoteTask == null) {
        continue;
      }

      _log.info(
        'Marking refreshed task for conflict review uid=${warning.uid} '
        'localId=${remoteTask.localId}',
      );
      final update = await taskRepository.updateTask(
        remoteTask.copyWith(syncStatus: TaskSyncStatus.syncConflict),
      );
      if (update case Failure(:final error)) {
        return Failure(error);
      }
    }

    return const Success(null);
  }

  Task? _matchingRemoteConflictTask({
    required TaskSyncWarning warning,
    required List<Task> remoteTasks,
  }) {
    for (final task in remoteTasks) {
      if (task.collectionId == warning.collectionId &&
          task.localId == warning.localId) {
        return task;
      }
    }

    for (final task in remoteTasks) {
      if (task.collectionId == warning.collectionId &&
          task.uid == warning.uid) {
        return task;
      }
    }

    return null;
  }

  Future<Result<void>> _pushCreate({
    required Task task,
    required TaskCollection? collection,
    required String username,
    required String password,
  }) async {
    if (collection == null) {
      return const Failure(
        AppError(
          code: AppErrorCode.taskCollectionNotFound,
          message: 'The list for a task waiting to sync no longer exists.',
        ),
      );
    }

    final createResult = await calDavService.createTask(
      task: task,
      collection: collection,
      username: username,
      password: password,
    );
    if (createResult case Failure(:final error)) {
      _log.warning(
        'Remote CalDAV create push failed uid=${task.uid} '
        'localId=${task.localId} '
        'collection=${task.collectionId} code=${error.code.name} '
        'message=${error.message}',
      );
      return Failure(error);
    }

    final syncedTask = (createResult as Success<Task>).value;
    _log.info(
      'Remote CalDAV create push succeeded uid=${syncedTask.uid} '
      'oldLocalId=${task.localId} newLocalId=${syncedTask.localId} '
      'remote=${syncedTask.remoteUri == null ? '<none>' : safeUriForLog(syncedTask.remoteUri!)} '
      'etag=${syncedTask.etag ?? '<none>'}',
    );
    final removeResult = await taskRepository.removeTask(task.localId);
    if (removeResult case Failure(:final error)) {
      return Failure(error);
    }
    final saveResult = await taskRepository.updateTask(syncedTask);
    if (saveResult case Failure(:final error)) {
      return Failure(error);
    }
    return const Success(null);
  }

  Future<Result<void>> _pushUpdate({
    required Task task,
    required String username,
    required String password,
  }) async {
    final updateResult = await calDavService.updateTask(
      task: task,
      username: username,
      password: password,
    );
    if (updateResult case Failure(:final error)) {
      _log.warning(
        'Remote CalDAV update push failed uid=${task.uid} '
        'localId=${task.localId} '
        'remote=${task.remoteUri == null ? '<none>' : safeUriForLog(task.remoteUri!)} '
        'etag=${task.etag ?? '<none>'} code=${error.code.name} '
        'message=${error.message}',
      );
      return Failure(error);
    }

    final saveResult = await taskRepository.updateTask(
      (updateResult as Success<Task>).value,
    );
    if (saveResult case Failure(:final error)) {
      return Failure(error);
    }
    return const Success(null);
  }

  Future<Result<void>> _pushDelete({
    required Task task,
    required String username,
    required String password,
  }) async {
    final deleteResult = await calDavService.deleteTask(
      task: task,
      username: username,
      password: password,
    );
    if (deleteResult case Failure(:final error)) {
      _log.warning(
        'Remote CalDAV delete push failed uid=${task.uid} '
        'localId=${task.localId} '
        'remote=${task.remoteUri == null ? '<none>' : safeUriForLog(task.remoteUri!)} '
        'etag=${task.etag ?? '<none>'} code=${error.code.name} '
        'message=${error.message}',
      );
      return Failure(error);
    }
    _log.info(
      'Remote CalDAV delete push succeeded uid=${task.uid} '
      'localId=${task.localId} '
      'remote=${task.remoteUri == null ? '<none>' : safeUriForLog(task.remoteUri!)}',
    );
    return taskRepository.removeTask(task.localId);
  }
}

class TaskSyncSummary {
  const TaskSyncSummary({
    required this.pushedChanges,
    required this.refreshedLists,
    required this.refreshedTasks,
    this.warnings = const [],
    this.rejected = const [],
    this.removedLists = const [],
  });

  final int pushedChanges;
  final int refreshedLists;
  final int refreshedTasks;

  /// Changes the server had already overtaken (a conflict): the server's copy
  /// was loaded.
  final List<TaskSyncWarning> warnings;

  /// Changes the server refuses outright (for example into a list that no
  /// longer exists). They are kept on the device, marked as needing attention.
  final List<TaskSyncWarning> rejected;

  /// Lists this device still has that the server no longer lists. Nothing is
  /// deleted for them; the app asks the person what to do.
  final List<RemovedTaskList> removedLists;

  bool get hasWarnings => warnings.isNotEmpty || rejected.isNotEmpty;
}

/// A list the server no longer has, with what is still stored for it here.
class RemovedTaskList {
  const RemovedTaskList({
    required this.collection,
    required this.taskCount,
    required this.unsyncedCount,
  });

  final TaskCollection collection;

  /// Tasks still stored under the list.
  final int taskCount;

  /// Of those, tasks with changes the server never received.
  final int unsyncedCount;
}

class TaskSyncWarning {
  const TaskSyncWarning({
    required this.action,
    required this.uid,
    required this.localId,
    required this.collectionId,
    required this.taskTitle,
    required this.message,
  });

  final TaskSyncStatus action;
  final String uid;
  final String localId;
  final String collectionId;
  final String taskTitle;
  final String message;
}

class _PushPendingChangesResult {
  const _PushPendingChangesResult({
    required this.pushedCount,
    required this.warnings,
    this.rejected = const [],
  });

  final int pushedCount;
  final List<TaskSyncWarning> warnings;
  final List<TaskSyncWarning> rejected;
}

class _SelectiveRefreshResult {
  const _SelectiveRefreshResult({
    required this.snapshotTasks,
    required this.refreshedCollectionCount,
    required this.refreshedTaskCount,
    required this.reusedCollectionCount,
    required this.reusedTaskCount,
  });

  final List<Task> snapshotTasks;
  final int refreshedCollectionCount;
  final int refreshedTaskCount;
  final int reusedCollectionCount;
  final int reusedTaskCount;
}

class _CalDavCredentials {
  const _CalDavCredentials({required this.username, required this.password});

  final String username;
  final String password;
}
