import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_controller.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_credentials.dart';
import 'package:orlin_tasks/features/tasks/domain/completed_occurrence_uid.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';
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
  static const _conflictingLists = AppError(
    code: AppErrorCode.localCacheError,
    message:
        'Could not match the task lists for this account. '
        'Your saved lists have been kept.',
  );

  /// A full refresh can also run on startup or on a timer. Only an explicit
  /// Sync now or Retry authorises another attempt after insufficient storage
  /// or a refused or unconfirmed deletion.
  Future<Result<TaskSyncSummary>> syncAccount(
    CalDavAccount account, {
    bool userInitiated = true,
  }) async {
    return _syncAccount(
      account,
      refreshRemoteState: true,
      userInitiated: userInitiated,
    );
  }

  Future<Result<TaskSyncSummary>> pushAccountChanges(
    CalDavAccount account,
  ) async {
    return _syncAccount(
      account,
      refreshRemoteState: false,
      userInitiated: false,
    );
  }

  Future<Result<TaskSyncSummary>> _syncAccount(
    CalDavAccount account, {
    required bool refreshRemoteState,
    required bool userInitiated,
  }) async {
    final mode = !refreshRemoteState
        ? 'Push-only sync'
        : userInitiated
        ? 'Manual sync'
        : 'Automatic sync';
    final stopwatch = Stopwatch()..start();
    _log.info('$mode started');

    final credentialsResult = await _loadCredentials(account.accountId);
    if (credentialsResult case Failure(:final error)) {
      _log.warning(
        '$mode failed while loading credentials code=${error.code.name}',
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
        '$mode failed while loading cached lists code=${error.code.name}',
      );
      return Failure(error);
    }
    final cachedCollections =
        (collectionsResult as Success<List<TaskCollection>>).value;
    if (!_consistentLists(account.accountId, cachedCollections)) {
      return const Failure(_conflictingLists);
    }

    if (userInitiated) {
      await _retryRejectedTasks(account.accountId);
    }
    final pushResult = await _pushPendingChanges(
      userInitiated: userInitiated,
      serverUrl: account.serverUrl,
      accountId: account.accountId,
      collections: cachedCollections,
      username: credentials.username,
      password: credentials.password,
    );
    if (pushResult case Failure(:final error)) {
      _log.warning(
        '$mode failed while pushing changes code=${error.code.name}',
      );
      return Failure(error);
    }
    final pushSummary =
        (pushResult as Success<_PushPendingChangesResult>).value;

    if (!refreshRemoteState &&
        pushSummary.warnings.isEmpty &&
        pushSummary.revertedRepeatCollections.isEmpty) {
      stopwatch.stop();
      _log.info(
        'Push-only sync completed in ${stopwatch.elapsedMilliseconds}ms '
        'pushed=${pushSummary.pushedCount} '
        'storageBlocked=${pushSummary.storageBlockedCount} warnings=0',
      );
      return Success(
        TaskSyncSummary(
          pushedChanges: pushSummary.pushedCount,
          refreshedLists: 0,
          refreshedTasks: 0,
          rejected: pushSummary.rejected,
          storageBlockedCount: pushSummary.storageBlockedCount,
          rejectedListName: pushSummary.rejectedListName,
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
        '$mode failed while refreshing lists code=${error.code.name}',
      );
      return Failure(error);
    }
    final collections =
        (collectionRefresh as Success<CalDavTaskCollectionDiscoveryResult>)
            .value
            .collections;
    final removedResult = await _findRemovedLists(
      account: account,
      credentials: credentials,
      cachedCollections: cachedCollections,
      serverCollections: collections,
    );
    if (removedResult case Failure(:final error)) {
      _log.warning('Task list verification failed code=${error.code.name}');
      return Failure(error);
    }
    final removedLists =
        (removedResult as Success<List<RemovedTaskList>>).value;

    final selectiveRefresh = await _loadSelectiveRemoteTasks(
      serverUrl: account.serverUrl,
      accountId: account.accountId,
      cachedCollections: cachedCollections,
      refreshedCollections: collections,
      retryBlockedEdits: userInitiated && pushSummary.rejected.isNotEmpty,
      forceRefreshCollectionIds: {
        for (final warning in pushSummary.warnings) warning.collectionId,
        ...pushSummary.revertedRepeatCollections,
      },
      username: credentials.username,
      password: credentials.password,
    );
    if (selectiveRefresh case Failure(:final error)) {
      _log.warning(
        '$mode failed while refreshing tasks code=${error.code.name}',
      );
      return Failure(error);
    }
    final selectiveResult =
        (selectiveRefresh as Success<_SelectiveRefreshResult>).value;
    if (selectiveResult.refreshedCollectionCount == 0 &&
        pushSummary.warnings.isEmpty) {
      stopwatch.stop();
      _log.info(
        '$mode completed in '
        '${stopwatch.elapsedMilliseconds}ms '
        'pushed=${pushSummary.pushedCount} '
        'refreshedLists=0 refreshedTasks=0 '
        'cachedLists=${selectiveResult.reusedCollectionCount} '
        'cachedTasks=${selectiveResult.reusedTaskCount} '
        'storageBlocked=${pushSummary.storageBlockedCount} warnings=0',
      );
      return Success(
        TaskSyncSummary(
          pushedChanges: pushSummary.pushedCount,
          refreshedLists: 0,
          refreshedTasks: 0,
          rejected: pushSummary.rejected,
          storageBlockedCount: pushSummary.storageBlockedCount,
          rejectedListName: pushSummary.rejectedListName,
          removedLists: removedLists,
        ),
      );
    }
    // The repository saves both versions in the same snapshot transaction.
    final tasks = selectiveResult.snapshotTasks
        .map((remote) {
          final draft = pushSummary.conflicts
              .where(
                (pending) =>
                    pending.accountId == remote.accountId &&
                    (pending.remoteCollectionId ?? pending.collectionId) ==
                        remote.collectionId &&
                    pending.uid == remote.uid,
              )
              .firstOrNull;
          return draft == null
              ? remote
              : remote.copyWith(
                  syncStatus: TaskSyncStatus.syncConflict,
                  conflictDraft: draft,
                );
        })
        .toList(growable: false);

    final snapshotSave = await taskRepository.saveRemoteSnapshot(
      collections: collections,
      tasks: tasks,
    );
    if (snapshotSave case Failure(:final error)) {
      _log.warning(
        '$mode failed while saving snapshot code=${error.code.name}',
      );
      return Failure(error);
    }

    // Use the transaction's decision, since an edit may have arrived while
    // REPORT was in flight. A matching update requires no second upload.
    final snapshot = (snapshotSave as Success<TaskSnapshotResult>).value;
    final matched = snapshot.matchedUpdates;
    final reviews = snapshot.repeatReviews;
    final warnings = [
      for (final warning in pushSummary.warnings)
        if (!matched.contains(warning.localId)) warning,
      for (final draft in reviews)
        _taskWarning(
          draft,
          'The repeat dates changed on the server. Review your changes.',
          action: TaskSyncStatus.pendingUpdate,
        ),
    ];
    final resolvedRejections = {
      ...matched,
      for (final draft in reviews) draft.localId,
    };
    final blockedCount =
        pushSummary.storageBlockedCount -
        pushSummary.blockedTaskIds.where(matched.contains).length;
    stopwatch.stop();
    _log.info(
      '$mode completed in '
      '${stopwatch.elapsedMilliseconds}ms '
      'pushed=${pushSummary.pushedCount} '
      'refreshedLists=${selectiveResult.refreshedCollectionCount} '
      'refreshedTasks=${selectiveResult.refreshedTaskCount} '
      'cachedLists=${selectiveResult.reusedCollectionCount} '
      'cachedTasks=${selectiveResult.reusedTaskCount} '
      'matchedUpdates=${matched.length} '
      'storageBlocked=$blockedCount warnings=${warnings.length}',
    );
    for (final warning in warnings) {
      _log.warning('$mode warning action=${warning.action.name}');
    }
    return Success(
      TaskSyncSummary(
        pushedChanges: pushSummary.pushedCount,
        refreshedLists: selectiveResult.refreshedCollectionCount,
        refreshedTasks: selectiveResult.refreshedTaskCount,
        warnings: warnings,
        rejected: pushSummary.rejected
            .where((warning) => !resolvedRejections.contains(warning.localId))
            .toList(growable: false),
        storageBlockedCount: blockedCount,
        rejectedListName: pushSummary.rejectedListName,
        removedLists: removedLists,
      ),
    );
  }

  // Older versions keyed lists by URL alone. Two IDs for one URL can signal
  // a mixed cache, so do not infer a removal or save a second copy.
  bool _consistentLists(String accountId, Iterable<TaskCollection> lists) {
    final ids = <Uri, String>{};
    final urls = <String, Uri>{};
    for (final list in lists) {
      final uri = list.collectionUrl;
      final url = uri.path.endsWith('/')
          ? uri
          : uri.replace(path: '${uri.path}/');
      if (list.accountId != accountId ||
          ids.putIfAbsent(url, () => list.collectionId) != list.collectionId ||
          urls.putIfAbsent(list.collectionId, () => url) != url) {
        return false;
      }
    }
    return true;
  }

  /// Discovery can be incomplete during an outage. Only offer removal after a
  /// direct check, and abandon the entire refresh if any list is uncertain.
  Future<Result<List<RemovedTaskList>>> _findRemovedLists({
    required CalDavAccount account,
    required _CalDavCredentials credentials,
    required List<TaskCollection> cachedCollections,
    required List<TaskCollection> serverCollections,
  }) async {
    const uncertain = Failure<List<RemovedTaskList>>(
      AppError(
        code: AppErrorCode.serverUnavailable,
        message:
            'Could not confirm all task lists. Your saved lists have been '
            'kept. Try syncing again later.',
      ),
    );
    final accountId = account.accountId;
    final lists = cachedCollections.followedBy(serverCollections);
    if (!_consistentLists(accountId, lists)) {
      return const Failure(_conflictingLists);
    }
    final serverIds = {
      for (final collection in serverCollections) collection.collectionId,
    };
    final missing = [
      for (final collection in cachedCollections)
        if (!serverIds.contains(collection.collectionId)) collection,
    ];
    if (missing.isEmpty) {
      return const Success([]);
    }
    final service = calDavService;
    if (missing.length == cachedCollections.length ||
        service is! CalDavCollectionVerifier) {
      return uncertain;
    }
    final verifier = service as CalDavCollectionVerifier;
    for (final collection in missing) {
      final result = await verifier.collectionIsGone(
        serverUrl: account.serverUrl,
        collection: collection,
        username: credentials.username,
        password: credentials.password,
      );
      if (result case Failure(:final error)) return Failure(error);
      if (!(result as Success<bool>).value) return uncertain;
    }
    final tasksResult = await taskRepository.loadTasks();
    if (tasksResult case Failure(:final error)) return Failure(error);
    final tasks = (tasksResult as Success<List<Task>>).value;
    return Success([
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
    ]);
  }

  /// Only creates and updates use syncError. A refused delete stays in the
  /// hidden pendingDelete queue and must never be inferred from a URI.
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
    required Uri serverUrl,
    required String accountId,
    required List<TaskCollection> cachedCollections,
    required List<TaskCollection> refreshedCollections,
    required bool retryBlockedEdits,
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
    // Recheck already matching pairs from earlier builds once, even if the
    // list token has not changed. Never resolve from a stale cached pair.
    final conflictCollectionIds = {
      for (final task in cachedTasks)
        if (task.syncStatus == TaskSyncStatus.syncConflict &&
            (task.conflictDraft == null ||
                serverHasTaskUpdate(task, task.conflictDraft!)))
          task.collectionId,
    };
    final reminderReparseCollectionIds = {
      for (final task in cachedTasks)
        if (_hasUnparsedRelativeReminder(task)) task.collectionId,
    };
    final forcedCollectionIds = {
      ...forceRefreshCollectionIds,
      ...conflictCollectionIds,
      ...reminderReparseCollectionIds,
      // An earlier build may have saved the token without the correction.
      // Only an explicit retry should bypass normal collection caching.
      if (retryBlockedEdits)
        for (final task in cachedTasks)
          if (RepeatDetailEdit.blocked(task) != null) task.collectionId,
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
      serverUrl: serverUrl,
      accountId: accountId,
      collections: changedCollections,
      username: username,
      password: password,
    );
    if (refreshedTasksResult case Failure(:final error)) {
      return Failure(error);
    }
    final refreshedTasks = (refreshedTasksResult as Success<List<Task>>).value;
    // Another device may have stored the same completion while this device's
    // create was paused. Use only fresh REPORT data and have the snapshot
    // transaction recheck the draft before adopting the server's timestamp.
    final pausedHistory = {
      for (final task in cachedTasks)
        if (task.writePaused &&
            task.syncStatus == TaskSyncStatus.pendingCreate &&
            isHistoryDraft(task))
          (task.collectionId, task.uid): task,
    };
    Task checkHistory(Task remote) {
      final draft = pausedHistory[(remote.collectionId, remote.uid)];
      if (draft == null || !serverHasTaskUpdate(remote, draft)) return remote;
      return remote.copyWith(
        syncStatus: TaskSyncStatus.syncConflict,
        conflictDraft: draft,
      );
    }

    return Success(
      _SelectiveRefreshResult(
        snapshotTasks: [...reusedTasks, ...refreshedTasks.map(checkHistory)],
        refreshedCollectionCount: changedCollections.length,
        refreshedTaskCount: refreshedTasks.length,
        reusedCollectionCount: unchangedCollectionIds.length,
        reusedTaskCount: reusedTasks.length,
      ),
    );
  }

  bool _hasUnparsedRelativeReminder(Task task) {
    if (task.syncStatus != TaskSyncStatus.synced ||
        // An exhausted repeat deliberately drops its projected reminder.
        // The original alarm still belongs to the master.
        (task.isCompleted && task.recurrenceRule != null) ||
        task.reminderAt != null ||
        task.sourceCalendarData == null) {
      return false;
    }
    // Only bypass collection markers when the shared parser can recover a
    // reminder. Unsupported or malformed alarms otherwise force every sync.
    return hasResolvableCalDavRelativeReminder(
      task.sourceCalendarData!,
      todoIndex: task.sourceTodoIndex,
    );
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
                password.isEmpty ||
                calDavCredentialError(username, password) != null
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
    required bool userInitiated,
    required Uri serverUrl,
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
    var blockedLists = 0;
    final blockedTaskIds = <String>{};
    String? rejectedListName;
    final warnings = <TaskSyncWarning>[];
    final conflicts = <Task>[];
    final rejected = <TaskSyncWarning>[];
    final revertedRepeatCollections = <String>{};

    for (final collection in pendingCollections) {
      if (!userInitiated &&
          collection.metadataSyncStatus ==
              TaskCollectionMetadataSyncStatus.writeRejected) {
        rejectedListName ??= collection.displayName;
        continue;
      }
      if (!userInitiated &&
          collection.metadataSyncStatus ==
              TaskCollectionMetadataSyncStatus.storageBlocked) {
        blockedLists++;
        continue;
      }
      _log.info('Pushing pending task list metadata to remote CalDAV');
      final result = await calDavService.updateTaskCollection(
        serverUrl: serverUrl,
        collection: collection,
        username: username,
        password: password,
      );
      switch (result) {
        case Success():
          final saveResult = await taskRepository.applyCollectionSyncStatus(
            collection,
            TaskCollectionMetadataSyncStatus.synced,
          );
          if (saveResult case Failure(:final error)) {
            return Failure(error);
          }
          pushedCount += 1;
        case Failure(:final error):
          final full = error.code == AppErrorCode.insufficientStorage;
          if (full || error.code == AppErrorCode.writeRejected) {
            final marked = await taskRepository.applyCollectionSyncStatus(
              collection,
              full
                  ? TaskCollectionMetadataSyncStatus.storageBlocked
                  : TaskCollectionMetadataSyncStatus.writeRejected,
            );
            if (marked case Failure(error: final markError)) {
              return Failure(markError);
            }
            if (full) {
              blockedLists++;
            } else {
              rejectedListName ??= collection.displayName;
            }
            continue;
          }
          return Failure(error);
      }
    }

    for (final pending in pendingTasks) {
      if (pending.storageBlocked && !userInitiated) {
        blockedTaskIds.add(pending.localId);
        continue;
      }
      if (pending.writePaused && !userInitiated) {
        rejected.add(
          _taskWarning(
            pending,
            pending.writeRejection?.message ?? TaskSyncSummary.deleteWarning,
          ),
        );
        continue;
      }
      // Clear the pause only on the submitted copy. A timeout or a restart
      // during an explicit retry must not release the saved operation.
      final task = _withSourceList(
        pending.writePaused
            ? pending.copyWith(storageBlocked: false, deletePaused: false)
            : pending,
        collections,
      );
      _log.info('Pushing task to remote CalDAV action=${task.syncStatus.name}');
      final result = switch (task.syncStatus) {
        TaskSyncStatus.pendingCreate => await _pushCreate(
          serverUrl: serverUrl,
          task: task,
          collection: collectionsById[task.collectionId],
          username: username,
          password: password,
        ),
        TaskSyncStatus.pendingUpdate => await _pushUpdate(
          serverUrl: serverUrl,
          task: task,
          collections: collectionsById,
          username: username,
          password: password,
        ),
        TaskSyncStatus.pendingDelete => await _pushDelete(
          serverUrl: serverUrl,
          task: task,
          username: username,
          password: password,
        ),
        _ => const Success(null),
      };

      if (result case Failure(:final error)) {
        if (error.code == AppErrorCode.insufficientStorage) {
          blockedTaskIds.add(task.localId);
          continue;
        }
        if (error.code == AppErrorCode.writeRejected) {
          // _writeFailure saved the refusal against the exact submitted
          // revision, including a PUT after a successful move.
          rejected.add(_taskWarning(task, error.message));
          continue;
        }
        if (error.code == AppErrorCode.syncConflict) {
          conflicts.add(task);
          _log.info(
            'Checking the server copy after a version mismatch '
            'action=${task.syncStatus.name}',
          );
          warnings.add(
            TaskSyncWarning(
              action: task.syncStatus,
              uid: task.uid,
              localId: task.localId,
              // Refresh the location that rejected the conditional write.
              // A queued move still stores its chosen list in collectionId.
              collectionId: task.remoteCollectionId ?? task.collectionId,
              taskTitle: task.title,
              message:
                  'A task changed on the server before your local change '
                  'could be uploaded.',
            ),
          );
          continue;
        }
        if (error.code == AppErrorCode.taskCollectionNotFound ||
            error.code == AppErrorCode.deleteUnconfirmed ||
            error.code == AppErrorCode.taskMoveRejected ||
            error == missingRepeatStart ||
            error == invalidTaskSchedule ||
            error == invalidTaskAlarm ||
            error == invalidTaskText ||
            error == unsafeCalendarEdit) {
          // Set this change aside for review so a refused move or missing
          // list cannot block unrelated work. Transient failures still stop
          // the pass and stay queued for the next sync.
          _log.warning(
            'Pending change needs attention and was set aside '
            'action=${task.syncStatus.name} code=${error.code.name}',
          );
          final deleting = task.syncStatus == TaskSyncStatus.pendingDelete;
          final marked = await taskRepository.applyUploadedTask(
            submitted: task,
            uploaded: deleting
                ? task.copyWith(deletePaused: true)
                : task.copyWith(syncStatus: TaskSyncStatus.syncError),
          );
          if (marked case Failure(error: final markError)) {
            return Failure(markError);
          }
          // A reverted edit still fails local date validation. Verify it
          // once against a fresh REPORT, even on an automatic push with
          // an unchanged token. Only the snapshot can clear the rejection.
          if (error == invalidTaskSchedule &&
              task.syncStatus == TaskSyncStatus.pendingUpdate &&
              marked is Success<Task> &&
              RepeatDetailEdit.blocked(marked.value)?.isReverted == true) {
            revertedRepeatCollections.add(task.collectionId);
          }
          rejected.add(_taskWarning(task, error.message));
          continue;
        }
        return Failure(error);
      }
      pushedCount += 1;
    }

    return Success(
      _PushPendingChangesResult(
        pushedCount: pushedCount,
        blockedLists: blockedLists,
        blockedTaskIds: blockedTaskIds,
        rejectedListName: rejectedListName,
        conflicts: conflicts,
        warnings: warnings,
        rejected: rejected,
        revertedRepeatCollections: revertedRepeatCollections,
      ),
    );
  }

  TaskSyncWarning _taskWarning(
    Task task,
    String message, {
    TaskSyncStatus? action,
  }) => TaskSyncWarning(
    action: action ?? task.syncStatus,
    uid: task.uid,
    localId: task.localId,
    collectionId: task.collectionId,
    taskTitle: task.title,
    message: message,
  );

  // Record a refusal against the exact submitted row. A successful MOVE
  // can change its local ID and validator before the following PUT fails.
  Future<Result<void>> _writeFailure(Task task, AppError error) async {
    if (error.rejection case final rejection?) {
      final saved = await taskRepository.applyUploadedTask(
        submitted: task,
        uploaded: task.copyWith(
          deletePaused: task.syncStatus == TaskSyncStatus.pendingDelete,
          writeRejection: rejection,
        ),
      );
      if (saved case Failure(error: final saveError)) return Failure(saveError);
    } else if (error.code == AppErrorCode.insufficientStorage) {
      final saved = await taskRepository.applyUploadedTask(
        submitted: task,
        uploaded: task.copyWith(storageBlocked: true),
      );
      if (saved case Failure(error: final saveError)) return Failure(saveError);
    }
    return Failure(error);
  }

  Future<Result<void>> _pushCreate({
    required Uri serverUrl,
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
      serverUrl: serverUrl,
      task: task,
      collection: collection,
      username: username,
      password: password,
    );
    if (createResult case Failure(:final error)) {
      _log.warning('Remote CalDAV create failed code=${error.code.name}');
      return _writeFailure(task, error);
    }

    final syncedTask = (createResult as Success<Task>).value;
    _log.info('Remote CalDAV create succeeded');
    final saveResult = await taskRepository.applyUploadedTask(
      submitted: task,
      uploaded: syncedTask,
    );
    if (saveResult case Failure(:final error)) {
      return Failure(error);
    }
    return const Success(null);
  }

  // Legacy queued rows may predate remoteCollectionId. Infer the source
  // once for both MOVE and any subsequent conflict against that source.
  Task _withSourceList(Task task, List<TaskCollection> collections) {
    final uri = task.remoteUri;
    if (uri == null || task.remoteCollectionId != null) return task;
    for (final list in collections) {
      if (list.accountId != task.accountId) continue;
      if (isCalDavListMember(uri, list.collectionUrl)) {
        return list.collectionId == task.collectionId
            ? task
            : task.copyWith(remoteCollectionId: list.collectionId);
      }
    }
    return task;
  }

  Future<Result<void>> _pushUpdate({
    required Uri serverUrl,
    required Task task,
    required Map<String, TaskCollection> collections,
    required String username,
    required String password,
  }) async {
    const unverifiedMove = Failure<void>(
      AppError(
        code: AppErrorCode.validationFailed,
        message: 'The task moved, but its changes still need to sync.',
      ),
    );
    final destination = collections[task.collectionId];
    final sourceId = task.remoteCollectionId;
    final moving = sourceId != null && sourceId != task.collectionId;
    if (moving) {
      final mover = calDavService;
      if (destination == null ||
          destination.accountId != task.accountId ||
          mover is! CalDavTaskMover) {
        return const Failure(
          AppError(
            code: AppErrorCode.validationFailed,
            message: 'The selected list is unavailable for this move.',
          ),
        );
      }
      final Object repository = taskRepository;
      final result = await (mover as CalDavTaskMover).moveTask(
        serverUrl: serverUrl,
        task: task,
        destination: destination,
        sourceCollection: collections[sourceId],
        journal: repository is TaskMoveJournal ? repository : null,
        username: username,
        password: password,
      );
      if (result case Failure(:final error)) return _writeFailure(task, error);
      final moved = (result as Success<Task>).value;
      // Save the new identity before PUT. A retry must never target the old
      // URL, even if the destination cannot be read or the update fails.
      final saved = await taskRepository.applyUploadedTask(
        submitted: task,
        uploaded: moved,
      );
      if (saved case Failure(:final error)) return Failure(error);
      task = (saved as Success<Task>).value;
      if (task.etag == null) return unverifiedMove;
      if (task.syncStatus == TaskSyncStatus.synced ||
          !sameTaskEdit(moved, task)) {
        return const Success(null);
      }
    }
    final updateResult = await calDavService.updateTask(
      serverUrl: serverUrl,
      task: task,
      username: username,
      password: password,
    );
    if (updateResult case Failure(:final error)) {
      // The outer conflict and rejection handlers still reference the old
      // local ID. Retry these errors against the moved row on the next sync.
      if (moving &&
          (error.code == AppErrorCode.syncConflict ||
              error.code == AppErrorCode.taskCollectionNotFound)) {
        return unverifiedMove;
      }
      _log.warning('Remote CalDAV update failed code=${error.code.name}');
      return _writeFailure(task, error);
    }

    final saveResult = await taskRepository.applyUploadedTask(
      submitted: task,
      uploaded: (updateResult as Success<Task>).value,
    );
    if (saveResult case Failure(:final error)) {
      return Failure(error);
    }
    return const Success(null);
  }

  Future<Result<void>> _pushDelete({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) async {
    // A copied destination can have a valid list, UID and ETag while the
    // source still depends on it. Recheck the journal even on manual retry.
    if (taskRepository case final TaskMoveJournal journal) {
      final check = await journal.checkDeleteAgainstMoves(task);
      if (check is Failure<void>) return check;
    }
    final deleteResult = await calDavService.deleteTask(
      serverUrl: serverUrl,
      task: task,
      username: username,
      password: password,
    );
    if (deleteResult case Failure(:final error)) {
      _log.warning('Remote CalDAV delete failed code=${error.code.name}');
      return _writeFailure(task, error);
    }
    _log.info('Remote CalDAV delete succeeded');
    return taskRepository.removeTask(task.localId, expected: task);
  }
}

class TaskSyncSummary {
  const TaskSyncSummary({
    required this.pushedChanges,
    required this.refreshedLists,
    required this.refreshedTasks,
    this.warnings = const [],
    this.rejected = const [],
    this.storageBlockedCount = 0,
    this.rejectedListName,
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

  /// Includes hidden deletes and list changes, even on later automatic syncs.
  final int storageBlockedCount;
  final String? rejectedListName;
  static String listWarning(String name) =>
      'The server refused changes to “$name”. Check list settings and permissions before retrying.';
  static String get storageWarning => insufficientStorage.message;
  static const deleteWarning =
      'A task deletion is still pending. Retry sync to confirm it.';

  bool get hasWarnings =>
      storageBlockedCount > 0 ||
      rejectedListName != null ||
      warnings.isNotEmpty ||
      rejected.isNotEmpty;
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
    required this.blockedLists,
    required this.blockedTaskIds,
    required this.rejectedListName,
    required this.conflicts,
    required this.warnings,
    required this.revertedRepeatCollections,
    this.rejected = const [],
  });

  final int pushedCount;
  final int blockedLists;
  final Set<String> blockedTaskIds;
  int get storageBlockedCount => blockedLists + blockedTaskIds.length;
  final String? rejectedListName;
  final List<Task> conflicts;
  final Set<String> revertedRepeatCollections;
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
