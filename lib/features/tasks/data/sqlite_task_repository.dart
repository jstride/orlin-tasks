import 'dart:async';
import 'dart:convert';

import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/completed_occurrence_uid.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_identity.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart'
    show RepeatDetailEdit;
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:material_color_utilities/hct/hct.dart';

class SqliteTaskRepository
    implements
        TaskRepository,
        TaskBatchWriter,
        TaskBatchDeleter,
        RecurringTaskWriter,
        TaskCollectionRemover,
        TaskMoveJournal {
  static const _missingRemoteGracePeriod = Duration(minutes: 2);
  static final _writeRejections = WriteRejection.values.asNameMap();
  static const _upsertCollectionSql = '''
INSERT INTO task_collections (
  collection_id, account_id, display_name, collection_url, calendar_color_hex,
  color_palette_key, color_custom_hue, sync_token, ctag, last_synced_at,
  metadata_sync_status
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(collection_id) DO UPDATE SET
  account_id = excluded.account_id,
  display_name = excluded.display_name,
  collection_url = excluded.collection_url,
  calendar_color_hex = excluded.calendar_color_hex,
  color_palette_key = excluded.color_palette_key,
  color_custom_hue = excluded.color_custom_hue,
  sync_token = excluded.sync_token,
  ctag = excluded.ctag,
  last_synced_at = excluded.last_synced_at,
  metadata_sync_status = excluded.metadata_sync_status
''';
  static const _upsertTaskSql = '''
INSERT INTO tasks (
  local_id, account_id, collection_id, remote_uri, uid, etag, title,
  description, status, due_at, due_is_date_only,
  reminder_at, recurrence_rule, priority,
  completed_at, created_at, updated_at, last_synced_at, last_pushed_at_ms, manual_order,
  source_calendar_data, source_todo_index, sync_status, remote_collection_id, repeat_start_date, pending_repeat_start,
  storage_blocked, delete_paused, write_rejection
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(local_id) DO UPDATE SET
  account_id = excluded.account_id,
  collection_id = excluded.collection_id,
  remote_uri = excluded.remote_uri,
  remote_collection_id = excluded.remote_collection_id,
  uid = excluded.uid,
  etag = excluded.etag,
  title = excluded.title,
  description = excluded.description,
  status = excluded.status,
  due_at = excluded.due_at,
  due_is_date_only = excluded.due_is_date_only,
  reminder_at = excluded.reminder_at,
  recurrence_rule = excluded.recurrence_rule,
  repeat_start_date = excluded.repeat_start_date,
  pending_repeat_start = excluded.pending_repeat_start,
  priority = excluded.priority,
  completed_at = excluded.completed_at,
  created_at = excluded.created_at,
  updated_at = excluded.updated_at,
  last_synced_at = excluded.last_synced_at,
  last_pushed_at_ms = excluded.last_pushed_at_ms,
  manual_order = COALESCE(excluded.manual_order, tasks.manual_order),
  source_calendar_data = COALESCE(
    excluded.source_calendar_data,
    tasks.source_calendar_data
  ),
  source_todo_index = CASE WHEN excluded.source_calendar_data IS NULL
    THEN tasks.source_todo_index
    ELSE excluded.source_todo_index
  END,
  sync_status = excluded.sync_status,
  storage_blocked = excluded.storage_blocked,
  delete_paused = excluded.delete_paused,
  write_rejection = excluded.write_rejection
WHERE tasks.conflict_data IS NULL OR excluded.sync_status = 'syncConflict'
''';

  SqliteTaskRepository({required this.database});

  final AppDatabase database;
  static final _log = appLogger('database');
  final StreamController<List<Task>> _taskStreamController =
      StreamController<List<Task>>.broadcast();

  @override
  Stream<List<Task>> watchTasks() {
    Future<void>(() async {
      final result = await loadTasks();
      if (result case Success(:final value)) {
        _taskStreamController.add(value);
      }
    });

    return _taskStreamController.stream;
  }

  @override
  Future<Result<List<Task>>> loadTasks() async {
    try {
      final resultSet = database.raw.select(
        '''
SELECT local_id, account_id, collection_id, remote_uri, uid, etag, title,
       description, status, due_at, due_is_date_only,
       reminder_at, recurrence_rule, priority,
       completed_at, created_at, updated_at, last_synced_at, manual_order,
       source_calendar_data, source_todo_index, sync_status, conflict_data, remote_collection_id, repeat_start_date, pending_repeat_start,
       storage_blocked, delete_paused, write_rejection
FROM tasks
WHERE sync_status != ?
ORDER BY completed_at IS NOT NULL, due_at IS NULL, due_at, updated_at DESC
''',
        [TaskSyncStatus.pendingDelete.name],
      );

      return Success(resultSet.map(_taskFromRow).toList(growable: false));
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not load your tasks.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<List<Task>>> loadPendingSyncTasks() async {
    try {
      final resultSet = database.raw.select(
        '''
SELECT local_id, account_id, collection_id, remote_uri, uid, etag, title,
       description, status, due_at, due_is_date_only,
       reminder_at, recurrence_rule, priority,
       completed_at, created_at, updated_at, last_synced_at, manual_order,
       source_calendar_data, source_todo_index, sync_status, conflict_data, remote_collection_id, repeat_start_date, pending_repeat_start,
       storage_blocked, delete_paused, write_rejection
FROM tasks
WHERE sync_status IN (?, ?, ?)
ORDER BY updated_at
''',
        [
          TaskSyncStatus.pendingCreate.name,
          TaskSyncStatus.pendingUpdate.name,
          TaskSyncStatus.pendingDelete.name,
        ],
      );

      return Success(resultSet.map(_taskFromRow).toList(growable: false));
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not load task changes waiting to sync.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<List<TaskCollection>>> loadPendingSyncCollections() async {
    try {
      final resultSet = database.raw.select(
        '''
SELECT collection_id, account_id, display_name, collection_url,
       calendar_color_hex, color_palette_key, color_custom_hue,
       sync_token, ctag, last_synced_at, metadata_sync_status
FROM task_collections
WHERE metadata_sync_status IN (?, ?, ?)
ORDER BY display_name COLLATE NOCASE
''',
        [
          TaskCollectionMetadataSyncStatus.pendingUpdate.name,
          TaskCollectionMetadataSyncStatus.storageBlocked.name,
          TaskCollectionMetadataSyncStatus.writeRejected.name,
        ],
      );

      return Success(resultSet.map(_collectionFromRow).toList(growable: false));
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not load list changes waiting to sync.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<List<TaskCollection>>> loadTaskCollections(
    String accountId,
  ) async {
    try {
      final resultSet = database.raw.select(
        '''
SELECT collection_id, account_id, display_name, collection_url,
       calendar_color_hex, color_palette_key, color_custom_hue,
       sync_token, ctag, last_synced_at, metadata_sync_status
FROM task_collections
WHERE account_id = ?
ORDER BY display_name COLLATE NOCASE
''',
        [accountId],
      );

      return Success(resultSet.map(_collectionFromRow).toList(growable: false));
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not load your task lists.',
          cause: error,
        ),
      );
    }
  }

  // A REPORT can see both resources between a successful copy and the
  // conditional delete. Hide just that intermediate version, never an edit.
  List<Task> _withoutUnfinishedCopies(List<Task> tasks) {
    final copies = database.raw.select('''
SELECT m.account_id, m.collection_id, m.uid, m.target_uri, m.target_etag
FROM task_move_copies m JOIN tasks t ON t.local_id = m.local_id
WHERE t.account_id = m.account_id AND t.collection_id = m.collection_id
  AND t.uid = m.uid AND t.remote_uri = m.source_uri AND t.etag = m.source_etag
  AND t.sync_status IN ('pendingUpdate', 'syncError') AND t.conflict_data IS NULL
  AND NOT EXISTS (
    SELECT 1 FROM tasks other
    WHERE other.account_id = m.account_id AND other.remote_uri = m.target_uri
  )
''');
    if (copies.isEmpty) return tasks;
    final hidden = {
      for (final row in copies)
        (
          row['account_id'],
          row['collection_id'],
          row['uid'],
          row['target_uri'],
          row['target_etag'],
        ),
    };
    return tasks.where((task) {
      if (task.syncStatus != TaskSyncStatus.synced ||
          task.conflictDraft != null) {
        return true;
      }
      return !hidden.contains((
        task.accountId,
        task.collectionId,
        task.uid,
        task.remoteUri?.toString(),
        task.etag,
      ));
    }).toList(growable: false);
  }

  @override
  Future<Result<TaskSnapshotResult>> saveRemoteSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  }) async {
    final matchedUpdates = <String>{};
    final repeatReviews = <Task>[];
    try {
      _log.info(
        'Saving remote snapshot to local SQLite cache '
        'lists=${collections.length} tasks=${tasks.length}',
      );
      database.raw.execute('BEGIN IMMEDIATE');
      try {
        tasks = _withoutUnfinishedCopies(tasks);
        final upsertCollectionStatement = database.raw.prepare(
          _upsertCollectionSql,
        );
        try {
          for (final collection in collections) {
            upsertCollectionStatement.execute(
              _collectionSqlValues(_mergeRemoteCollection(collection)),
            );
          }
        } finally {
          upsertCollectionStatement.close();
        }

        final existingTasks = _loadTasksForCollections(
          collections.map((collection) => collection.collectionId),
        );
        final existingTasksByLocalId = {
          for (final task in existingTasks) task.localId: task,
        };
        final existingSyncedTasksByRemoteIdentity = <String, List<Task>>{};
        for (final task in existingTasks.where(
          (task) => task.syncStatus == TaskSyncStatus.synced,
        )) {
          existingSyncedTasksByRemoteIdentity
              .putIfAbsent(_remoteTaskIdentity(task), () => <Task>[])
              .add(task);
        }
        final remoteTasksByLocalId = {
          for (final task in tasks) task.localId: task,
        };

        // CalDAV servers may return an href with different percent encoding
        // from the URI used for a successful PUT (for example, `@` versus
        // `%40`). The vTODO UID within its account and collection is the
        // stable identity. Adopt the server-returned URI and remove any older
        // synced aliases before applying the snapshot.
        final rekeyedTaskLocalIds = <String>{};
        for (final remoteTask in tasks) {
          final matchingTasks =
              existingSyncedTasksByRemoteIdentity[_remoteTaskIdentity(
                remoteTask,
              )];
          if (matchingTasks == null) {
            continue;
          }
          for (final existingTask in matchingTasks) {
            if (existingTask.localId == remoteTask.localId) {
              continue;
            }
            database.raw.execute('DELETE FROM tasks WHERE local_id = ?', [
              existingTask.localId,
            ]);
            rekeyedTaskLocalIds.add(existingTask.localId);
          }
        }

        var deletedTasks = 0;
        var preservedMissingTasks = 0;
        final listsToRecheck = <String>{};
        // A REPORT can briefly omit a successful upload. Track the push
        // independently of the edit time, which may be days earlier.
        final now = DateTime.now().millisecondsSinceEpoch;
        final cutoff = now - _missingRemoteGracePeriod.inMilliseconds;
        for (final existingTask in existingTasks) {
          if (rekeyedTaskLocalIds.contains(existingTask.localId)) {
            continue;
          }
          if (existingTask.syncStatus != TaskSyncStatus.synced) {
            continue;
          }

          final remoteTask = remoteTasksByLocalId[existingTask.localId];
          if (remoteTask != null) {
            continue;
          }

          database.raw.execute(
            '''
DELETE FROM tasks WHERE local_id = ?
AND (last_pushed_at_ms IS NULL OR last_pushed_at_ms NOT BETWEEN ? AND ?)
''',
            [existingTask.localId, cutoff, now],
          );
          if (database.raw.updatedRows == 0) {
            preservedMissingTasks += 1;
            listsToRecheck.add(existingTask.collectionId);
          } else {
            deletedTasks += 1;
          }
        }

        // An unchanged token could otherwise keep a missing task forever.
        // Recheck only these lists until the upload appears or grace expires.
        for (final collectionId in listsToRecheck) {
          database.raw.execute(
            'UPDATE task_collections SET sync_token = NULL, ctag = NULL '
            'WHERE collection_id = ?',
            [collectionId],
          );
        }

        var unchangedTasks = 0;
        var keptLocalTasks = 0;
        var cachedRemoteTasks = 0;
        final upsertTaskStatement = database.raw.prepare(_upsertTaskSql);
        try {
          for (final task in tasks) {
            if (task.conflictDraft case final draft?) {
              if (_saveConflict(task, draft)) matchedUpdates.add(draft.localId);
              continue;
            }
            final existingTask = existingTasksByLocalId[task.localId];
            // A blocked edit never reached PUT. Recheck the current row in
            // case the user undid or added edits while REPORT was in flight.
            final savedDraft = existingTask?.conflictDraft;
            final draft = savedDraft ?? existingTask;
            final edit = draft == null ? null : RepeatDetailEdit.blocked(draft);
            final verified =
                edit != null &&
                (savedDraft == null || !edit.isReverted) &&
                edit.canReconcileWith(task);
            final matches = verified && edit.matches(task);
            if (draft != null && savedDraft == null && verified && !matches) {
              _saveConflict(
                task.copyWith(syncStatus: TaskSyncStatus.syncConflict),
                draft,
              );
              repeatReviews.add(draft);
              continue;
            }
            // A previously saved review may now agree, even when the ETag
            // is unchanged. Clear its guard and adopt the fresh copy together.
            if (draft != null &&
                task.syncStatus == TaskSyncStatus.synced &&
                (matches ||
                    (savedDraft != null &&
                        _serverHasUpdate(task, savedDraft)))) {
              database.raw.execute(
                'UPDATE tasks SET conflict_data = NULL WHERE local_id = ?',
                [task.localId],
              );
              upsertTaskStatement.execute(_taskSqlValues(task));
              matchedUpdates.add(draft.localId);
              cachedRemoteTasks += 1;
              continue;
            }
            // Keep the local draft intact, but advance the server side with
            // the token. Decisions made against an older ETag are rejected.
            if (existingTask != null &&
                existingTask.conflictDraft != null &&
                existingTask.uid == task.uid &&
                existingTask.accountId == task.accountId &&
                existingTask.etag != task.etag) {
              upsertTaskStatement.execute(
                _taskSqlValues(
                  task.copyWith(syncStatus: TaskSyncStatus.syncConflict),
                ),
              );
              cachedRemoteTasks += 1;
              continue;
            }
            if (_isUnchangedSyncedTask(
              existingTask: existingTask,
              remoteTask: task,
            )) {
              unchangedTasks += 1;
              continue;
            }
            if (_shouldKeepExistingTask(existingTask)) {
              keptLocalTasks += 1;
              continue;
            }
            upsertTaskStatement.execute(_taskSqlValues(task));
            cachedRemoteTasks += 1;
          }
        } finally {
          upsertTaskStatement.close();
        }

        database.raw.execute('COMMIT');
        _log.info(
          'Saved remote snapshot to local SQLite cache '
          'lists=${collections.length} tasks=${tasks.length} '
          'cached=$cachedRemoteTasks unchanged=$unchangedTasks '
          'keptLocal=$keptLocalTasks deleted=$deletedTasks '
          'preservedMissing=$preservedMissingTasks '
          'rekeyed=${rekeyedTaskLocalIds.length}',
        );
      } on Object {
        database.raw.execute('ROLLBACK');
        rethrow;
      }

      await _emitTasks();
      return Success(
        TaskSnapshotResult(
          matchedUpdates: Set.unmodifiable(matchedUpdates),
          repeatReviews: List.unmodifiable(repeatReviews),
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not save tasks locally.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<TaskCollection>> saveTaskCollection(
    TaskCollection collection,
  ) async {
    try {
      database.raw.execute(
        _upsertCollectionSql,
        _collectionSqlValues(collection),
      );
      return Success(collection);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not save the task list locally.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> applyCollectionSyncStatus(
    TaskCollection submitted,
    TaskCollectionMetadataSyncStatus status,
  ) async {
    try {
      // A stale acknowledgement or refusal cannot recreate a removed list
      // or replace a name or colour saved during the request.
      database.raw.execute(
        '''
UPDATE task_collections SET metadata_sync_status = ?
WHERE collection_id = ? AND account_id = ? AND collection_url = ?
  AND display_name = ? AND calendar_color_hex IS ? AND metadata_sync_status = ?
''',
        [
          status.name,
          submitted.collectionId,
          submitted.accountId,
          submitted.collectionUrl.toString(),
          submitted.displayName,
          submitted.calendarColorHex,
          submitted.metadataSyncStatus.name,
        ],
      );
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not save the list sync status.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<Task>> createTask(Task task) async {
    return _saveTask(task);
  }

  @override
  Future<Result<Task>> updateTask(Task task) async {
    return _saveTask(task);
  }

  static final _strongTag = RegExp(r'^"[\x21\x23-\x7e\x80-\xff]*"$');
  static const _copyMismatch = AppError(
    code: AppErrorCode.localCacheError,
    message: 'Could not verify this move. Check both lists and retry.',
  );

  /// Recheck the live row on both recording and resuming. A newer title or
  /// note can safely follow the move. A new source or destination cannot.
  String? _moveCopy(Task task, Uri target, {bool recording = false}) {
    final source = task.remoteUri;
    if (source == null ||
        source == target ||
        source.scheme != 'https' ||
        target.scheme != 'https' ||
        source.origin != target.origin ||
        task.remoteCollectionId == task.collectionId ||
        task.conflictDraft != null ||
        (task.syncStatus != TaskSyncStatus.pendingUpdate &&
            task.syncStatus != TaskSyncStatus.syncError)) {
      throw StateError('Invalid pending move.');
    }
    final row = database.raw.select(
      '''
SELECT m.target_etag
FROM tasks t JOIN task_collections c ON c.collection_id = t.collection_id
LEFT JOIN task_move_copies m ON m.local_id = t.local_id
  AND m.account_id = t.account_id AND m.uid = t.uid
  AND m.source_uri = t.remote_uri AND m.source_etag = t.etag
  AND m.collection_id = t.collection_id AND m.target_uri = ?
WHERE t.local_id = ? AND t.account_id = ? AND t.uid = ?
  AND t.remote_uri = ? AND t.etag IS ? AND t.collection_id = ?
  AND c.account_id = t.account_id AND t.conflict_data IS NULL
  AND (t.remote_collection_id IS NULL OR t.remote_collection_id = ?)
  AND t.sync_status IN ('pendingUpdate', 'syncError')
''',
      [
        target.toString(),
        task.localId,
        task.accountId,
        task.uid,
        source.toString(),
        task.etag,
        task.collectionId,
        task.remoteCollectionId,
      ],
    ).singleOrNull;
    if (row == null) throw StateError('The pending move has changed.');
    final saved = row['target_etag'] as String?;
    if (saved != null && !_strongTag.hasMatch(saved)) {
      throw StateError('Invalid saved validator.');
    }
    final collision = database.raw.select(
      '''
SELECT 1 FROM tasks
WHERE account_id = ? AND local_id != ? AND (
  ((remote_uri = ? OR local_id = ?) AND
    (? OR sync_status != 'synced' OR conflict_data IS NOT NULL))
  OR (uid = ? AND (collection_id = ? OR remote_collection_id = ?)
    AND (sync_status != 'synced' OR conflict_data IS NOT NULL))
) LIMIT 1
''',
      [
        task.accountId,
        task.localId,
        target.toString(),
        calDavResourceId(task.accountId, target),
        recording || saved != null ? 1 : 0,
        task.uid,
        task.collectionId,
        task.collectionId,
      ],
    );
    if (collision.isNotEmpty) {
      throw const AppError(
        code: AppErrorCode.taskMoveRejected,
        message: 'The destination task has changed. Check both lists before retrying.',
      );
    }
    return saved;
  }

  @override
  Future<Result<String?>> copiedTaskEtag(Task task, Uri target) async {
    try {
      return Success(_moveCopy(task, target));
    } on AppError catch (error) {
      return Failure(error);
    } on Object {
      return const Failure(_copyMismatch);
    }
  }

  @override
  Future<Result<void>> recordTaskCopy(
    Task task,
    Uri target,
    String targetEtag,
  ) async {
    if (!_strongTag.hasMatch(targetEtag) ||
        !_strongTag.hasMatch(task.etag ?? '')) {
      return const Failure(_copyMismatch);
    }
    try {
      database.raw.execute('BEGIN IMMEDIATE');
      try {
        final saved = _moveCopy(task, target, recording: true);
        if (saved != null && saved != targetEtag) {
          throw StateError('The copied task has changed.');
        }
        if (saved == null) {
          // A later 201 can use a different target href. Only replace this
          // move's stale receipt, after validating the row under the lock.
          database.raw.execute(
            'DELETE FROM task_move_copies WHERE local_id = ?',
            [task.localId],
          );
          if (task.sourceCalendarData case final source?) {
            // Same strong source ETag, refreshed from GET. Preserve all
            // editable fields, including any edits made during the upload.
            database.raw.execute(
              'UPDATE tasks SET source_calendar_data = ? WHERE local_id = ?',
              [source, task.localId],
            );
          }
          database.raw.execute(
            '''
INSERT INTO task_move_copies (
  local_id, account_id, uid, source_uri, source_etag, collection_id,
  target_uri, target_etag
) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
''',
            [
              task.localId,
              task.accountId,
              task.uid,
              task.remoteUri.toString(),
              task.etag,
              task.collectionId,
              target.toString(),
              targetEtag,
            ],
          );
        }
        database.raw.execute('COMMIT');
      } on Object {
        database.raw.execute('ROLLBACK');
        rethrow;
      }
      return const Success(null);
    } on AppError catch (error) {
      return Failure(error);
    } on Object {
      return const Failure(_copyMismatch);
    }
  }

  @override
  Future<Result<Task>> applyUploadedTask({
    required Task submitted,
    required Task uploaded,
  }) => _replaceTaskAtomically(submitted.localId, (current) {
    if (uploaded.accountId != submitted.accountId ||
        uploaded.uid != submitted.uid ||
        (current != null &&
            (current.accountId != submitted.accountId ||
                current.uid != submitted.uid ||
                current.conflictDraft != null ||
                current.remoteUri != submitted.remoteUri ||
                current.etag != submitted.etag))) {
      throw StateError('The upload no longer matches the local task.');
    }
    if (uploaded.writePaused ||
        uploaded.syncStatus == TaskSyncStatus.syncError) {
      // A rejected upload hasn't changed the server. Only mark the exact
      // version that was refused, never a newer edit or a deleted draft.
      if (current == null || !sameTaskEdit(current, submitted)) {
        throw StateError('The rejected task has changed.');
      }
      return current.copyWith(
        syncStatus: uploaded.syncStatus,
        storageBlocked: uploaded.storageBlocked,
        deletePaused: uploaded.deletePaused,
        writeRejection: uploaded.writeRejection,
        remoteCollectionId: submitted.remoteCollectionId,
      );
    }
    if (current == null) {
      // Deleting a draft while its create is in flight removes it locally.
      // Delete the newly created server object on the next guarded push.
      if (submitted.syncStatus != TaskSyncStatus.pendingCreate) {
        throw StateError('The uploaded task was removed.');
      }
      return uploaded.copyWith(syncStatus: TaskSyncStatus.pendingDelete);
    }
    if (sameTaskEdit(current, submitted)) {
      return uploaded.copyWith(
        manualOrder: current.manualOrder,
        clearManualOrder: current.manualOrder == null,
      );
    }
    // A verified GET can repair legacy data while another edit is queued.
    // Carry each correction forward unless the user changed that field.
    if (submitted.sourceCalendarData?.isNotEmpty != true &&
        submitted.remoteUri != null &&
        current.pendingRepeatStart == null) {
      final restoreStatus =
          submitted.status == TaskStatus.needsAction &&
          current.status == submitted.status &&
          (uploaded.status == TaskStatus.pending ||
              uploaded.status == TaskStatus.failed);
      final restoreDue =
          submitted.dueAt != null &&
          !submitted.dueIsDateOnly &&
          current.dueAt == submitted.dueAt &&
          !current.dueIsDateOnly &&
          uploaded.dueAt != null &&
          !uploaded.dueIsDateOnly &&
          uploaded.dueAt != submitted.dueAt;
      final restoreReminder =
          submitted.reminderAt != null &&
          current.reminderAt == submitted.reminderAt &&
          uploaded.reminderAt != submitted.reminderAt;
      current = current.copyWith(
        status: restoreStatus ? uploaded.status : null,
        dueAt: restoreDue ? uploaded.dueAt : null,
        reminderAt: restoreReminder ? uploaded.reminderAt : null,
        clearReminderAt: restoreReminder && uploaded.reminderAt == null,
      );
    }
    return _rebaseEdit(current, uploaded);
  }, pushedAt: uploaded.lastSyncedAt);

  @override
  Future<Result<Task>> saveOccurrence({
    required Task expected,
    required Task series,
    required Task? history,
  }) => _replaceTaskAtomically(expected.localId, (current) {
    if (current == null ||
        current.conflictDraft != null ||
        current.etag != expected.etag ||
        current.remoteUri != expected.remoteUri ||
        current.sourceCalendarData != expected.sourceCalendarData ||
        current.sourceTodoIndex != expected.sourceTodoIndex ||
        !sameTaskEdit(current, expected) ||
        series.localId != current.localId ||
        series.uid != current.uid ||
        series.accountId != current.accountId ||
        series.collectionId != current.collectionId) {
      throw StateError('The series changed before completion.');
    }
    if (history != null) {
      if (history.accountId != current.accountId ||
          history.collectionId != current.collectionId ||
          history.syncStatus != TaskSyncStatus.pendingCreate) {
        throw StateError('Cannot safely create an occurrence.');
      }
      // An older build may have saved the history before the master PUT
      // failed. Do not issue a second create under the new opaque name.
      final occurrence = expected.dueAt ?? expected.repeatStartDate;
      final legacyUid = occurrence == null
          ? null
          : legacyCompletedOccurrenceUid(expected.uid, occurrence);
      final matches = database.raw.select(
        'SELECT * FROM tasks WHERE account_id = ? AND collection_id = ? AND uid IN (?, ?) LIMIT 2',
        [history.accountId, history.collectionId, history.uid, legacyUid],
      );
      if (matches.isNotEmpty) {
        // A previous attempt may have uploaded the completed copy before
        // a conflict on the master. Reuse that history without overwriting it.
        final previous = _taskFromRow(matches.single);
        final expectedName = previous.uid == legacyUid
            ? '$legacyUid.ics'
            : calDavCreateFileName(history);
        if (previous.syncStatus == TaskSyncStatus.synced &&
            previous.conflictDraft == null &&
            previous.isCompleted &&
            previous.completedAt != null &&
            previous.recurrenceRule == null &&
            previous.dueAt == history.dueAt &&
            previous.dueIsDateOnly == history.dueIsDateOnly &&
            previous.remoteUri?.pathSegments.lastOrNull == expectedName) {
          return series;
        }
        throw StateError('The previous occurrence needs review.');
      }
      if (_taskRow(history.localId) != null) {
        throw StateError('The occurrence identifier is already in use.');
      }
      _upsertTask(history);
    }
    return series;
  });

  /// Keep the user's changed fields, but use the latest server identity,
  /// source object and validator for the next conditional write.
  Task _rebaseEdit(Task edit, Task server) => edit.copyWith(
    localId: server.localId,
    remoteUri: server.remoteUri,
    remoteCollectionId: server.remoteCollectionId,
    etag: server.etag,
    clearEtag: server.etag == null,
    sourceCalendarData: server.sourceCalendarData,
    sourceTodoIndex: server.sourceTodoIndex,
    clearSourceCalendarData: server.sourceCalendarData == null,
    clearConflictDraft: true,
    clearLastSyncedAt: true,
    syncStatus: edit.syncStatus == TaskSyncStatus.pendingDelete
        ? TaskSyncStatus.pendingDelete
        : TaskSyncStatus.pendingUpdate,
  );

  @override
  Future<Result<Task>> resolveTaskConflict(
    Task task, {
    required bool keepLocal,
  }) => _replaceTaskAtomically(task.localId, (current) {
    final draft = current?.conflictDraft;
    if (current == null ||
        draft == null ||
        current.accountId != task.accountId ||
        current.etag != task.etag ||
        current.uid != task.uid ||
        task.conflictDraft == null ||
        !sameTaskEdit(draft, task.conflictDraft!)) {
      throw StateError('The conflict has changed.');
    }
    if (!keepLocal) {
      return current.copyWith(
        syncStatus: TaskSyncStatus.synced,
        clearConflictDraft: true,
      );
    }
    final review = RepeatDetailEdit.review(current);
    if (review != null) {
      final proposed = review.proposed;
      if (proposed == null) {
        throw StateError('Cannot safely apply these repeat edits.');
      }
      return proposed.copyWith(
        updatedAt: DateTime.now().toUtc(),
        syncStatus: TaskSyncStatus.pendingUpdate,
        clearLastSyncedAt: true,
      );
    }
    // Keeping a deletion authorises a retry against the reviewed version.
    final edit = _rebaseEdit(
      draft.syncStatus == TaskSyncStatus.pendingDelete
          ? draft.copyWith(deletePaused: false, storageBlocked: false)
          : draft,
      current,
    );
    // A recovered create brings its own calendar. The server may have
    // stripped alarms or extensions even when the visible fields agree.
    if (restoresDraftCalendar(current, draft)) {
      return edit.copyWith(
        sourceCalendarData: draft.sourceCalendarData,
        sourceTodoIndex: draft.sourceTodoIndex,
      );
    }
    return edit;
  });

  Future<Result<Task>> _replaceTaskAtomically(
    String localId,
    Task Function(Task?) replacement, {
    DateTime? pushedAt,
  }) async {
    try {
      database.raw.execute('BEGIN IMMEDIATE');
      final Task saved;
      try {
        final row = _taskRow(localId);
        final current = row == null ? null : _taskFromRow(row);
        saved = replacement(current);
        if (saved.localId != localId) {
          if (!_canRekey(current, saved, savingConflict: false)) {
            throw StateError('The destination is already cached.');
          }
          database.raw.execute('DELETE FROM tasks WHERE local_id = ?', [
            localId,
          ]);
        } else if (row?['conflict_data'] != null) {
          database.raw.execute(
            'UPDATE tasks SET conflict_data = NULL WHERE local_id = ?',
            [localId],
          );
        }
        _upsertTask(saved, pushedAt: pushedAt);
        database.raw.execute('COMMIT');
      } on Object {
        database.raw.execute('ROLLBACK');
        rethrow;
      }
      await _emitTasks();
      return Success(saved);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not save the task. Check the latest version and try again.',
          cause: error,
        ),
      );
    }
  }

  Map<String, Object?>? _taskRow(String localId) => database.raw.select(
    'SELECT * FROM tasks WHERE local_id = ?',
    [localId],
  ).singleOrNull;

  // A paused history create and its destination can coexist in older caches.
  // A fresh REPORT can replace a synced row even when its ETag has changed.
  // Only the conflict path can preserve a draft that differs from the server.
  bool _canRekey(Task? current, Task server, {required bool savingConflict}) {
    final row = _taskRow(server.localId);
    if (row == null) return true;
    if (current == null ||
        !isHistoryDestination(server, current) ||
        (!savingConflict &&
            !serverHasTaskUpdate(
              server,
              current,
              localTimeZoneId: database.localTimeZoneId,
            ))) {
      return false;
    }
    final cached = _taskFromRow(row);
    return cached.syncStatus == TaskSyncStatus.synced &&
        cached.conflictDraft == null &&
        cached.accountId == server.accountId &&
        cached.collectionId == server.collectionId &&
        cached.uid == server.uid &&
        cached.remoteUri == server.remoteUri &&
        server.etag != null;
  }

  bool _serverHasUpdate(Task server, Task draft) =>
      serverHasTaskUpdate(
        server,
        draft,
        localTimeZoneId: database.localTimeZoneId,
      ) ||
      RepeatDetailEdit.matchesRetry(server, draft);

  /// Called inside the snapshot transaction. Re-read the local row so an edit
  /// made during the REPORT is also retained. Never delete a draft unless both
  /// versions can be committed together.
  /// Returns true only if the latest local update is already on the server.
  bool _saveConflict(Task server, Task submitted) {
    final row = _taskRow(submitted.localId);
    if (row == null) return false;
    final current = _taskFromRow(row);
    if (current.conflictDraft != null ||
        current.syncStatus == TaskSyncStatus.synced) {
      return false;
    }
    // The queued row belongs to the desired list, while the server copy is
    // still in the source. Keep the chosen destination in the draft.
    final sourceId =
        current.remoteCollectionId ??
        submitted.remoteCollectionId ??
        current.collectionId;
    if (current.uid != server.uid ||
        sourceId != server.collectionId ||
        current.remoteUri != submitted.remoteUri ||
        current.accountId != server.accountId ||
        current.etag != submitted.etag) {
      throw StateError('The pending task no longer matches this conflict.');
    }
    if (submitted.localId != server.localId) {
      if (!_canRekey(current, server, savingConflict: true)) {
        throw StateError('The conflicting server task is already cached.');
      }
      database.raw.execute('DELETE FROM tasks WHERE local_id = ?', [
        submitted.localId,
      ]);
    }
    if (_serverHasUpdate(server, current)) {
      _upsertTask(
        server.copyWith(
          syncStatus: TaskSyncStatus.synced,
          clearConflictDraft: true,
          manualOrder: current.manualOrder,
        ),
      );
      return true;
    }
    _upsertTask(server.copyWith(manualOrder: current.manualOrder));
    database.raw.execute(
      'UPDATE tasks SET conflict_data = ? WHERE local_id = ?',
      [jsonEncode(Map<String, Object?>.from(row)), server.localId],
    );
    return false;
  }

  @override
  Future<Result<List<Task>>> updateTasks(List<Task> tasks) async {
    if (tasks.isEmpty) return const Success([]);
    try {
      final saved = <Task>[];
      database.raw.execute('BEGIN IMMEDIATE');
      try {
        for (final task in tasks) {
          final edit = _restoreRejectedCreate(task);
          _upsertTask(edit);
          saved.add(edit);
        }
        database.raw.execute('COMMIT');
      } on Object {
        database.raw.execute('ROLLBACK');
        rethrow;
      }
      await _emitTasks();
      return Success(List.unmodifiable(saved));
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not update the selected tasks.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> deleteTask(String localId) async {
    try {
      final row = _taskRow(localId);
      if (row == null) return const Success(null);
      return await deleteTasks([_taskFromRow(row)]);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not delete the task.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> deleteTasks(List<Task> tasks) async {
    if (tasks.isEmpty) return const Success(null);
    final db = database.raw;
    try {
      db.execute('BEGIN IMMEDIATE');
      try {
        for (final expected in tasks) {
          // Sync may have replaced the displayed revision during confirmation.
          final row = _taskRow(expected.localId);
          final current = row == null ? null : _taskFromRow(row);
          if (current == null ||
              current.syncStatus == TaskSyncStatus.pendingDelete ||
              current.syncStatus == TaskSyncStatus.syncConflict ||
              current.conflictDraft != null ||
              expected.conflictDraft != null ||
              current.etag != expected.etag ||
              current.remoteUri != expected.remoteUri ||
              current.remoteCollectionId != expected.remoteCollectionId ||
              current.sourceCalendarData != expected.sourceCalendarData ||
              current.sourceTodoIndex != expected.sourceTodoIndex ||
              !sameTaskEdit(current, expected)) {
            throw AppError(
              code: AppErrorCode.syncConflict,
              message: tasks.length == 1
                  ? 'Review this task before deleting it. Nothing was deleted.'
                  : 'Review the selected tasks before deleting them. Nothing was deleted.',
            );
          }
          if (_hasUnfinishedMove(current)) {
            throw AppError(
              code: AppErrorCode.syncConflict,
              message: tasks.length == 1
                  ? 'Sync the move before deleting this task.'
                  : 'Sync the moved tasks before deleting this selection.',
            );
          }
          final data = current.sourceCalendarData;
          if (current.syncStatus != TaskSyncStatus.pendingCreate &&
              data != null &&
              !canDeleteTaskResource(
                data,
                uid: current.uid,
                todoIndex: current.sourceTodoIndex,
                repeating: current.recurrenceRule != null,
              )) {
            throw AppError(
              code: AppErrorCode.syncConflict,
              message: tasks.length == 1
                  ? 'This task cannot be deleted safely. Nothing was deleted.'
                  : 'One of these tasks cannot be deleted safely. Nothing was deleted.',
            );
          }
          _deleteTaskRow(current.localId, current.syncStatus);
        }
        db.execute('COMMIT');
      } on Object {
        db.execute('ROLLBACK');
        rethrow;
      }
      await _emitTasks();
      return const Success(null);
    } on AppError catch (error) {
      return Failure(error);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not delete the selected tasks.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> checkDeleteAgainstMoves(Task task) async {
    try {
      if (_hasUnfinishedMove(task)) {
        return const Failure(
          AppError(
            code: AppErrorCode.taskMoveRejected,
            message:
                'Deletion paused. Check both lists and finish the move before retrying.',
          ),
        );
      }
      return const Success(null);
    } on Object {
      return const Failure(_copyMismatch);
    }
  }

  bool _hasUnfinishedMove(Task task) {
    final uri = task.remoteUri;
    if (uri == null) return false;
    // A fallback move can leave a verified copy in the destination until the
    // source is removed. REPORT can spell @ as %40 on either side. Do not
    // decode path separators or infer a match from the UID alone.
    final copies = database.raw.select(
      '''
SELECT 1 FROM task_move_copies
WHERE account_id = ? AND (local_id = ? OR ? IN (
  replace(source_uri, '%40', '@'), replace(target_uri, '%40', '@')
)) LIMIT 1
''',
      [task.accountId, task.localId, uri.toString().replaceAll('%40', '@')],
    );
    if (copies.isNotEmpty) return true;
    if (task.remoteCollectionId != null) {
      return task.remoteCollectionId != task.collectionId;
    }
    if (task.syncStatus == TaskSyncStatus.synced) return false;
    // Older queued changes have no confirmed list ID.
    final list = database.raw.select(
      'SELECT collection_url FROM task_collections WHERE collection_id = ?',
      [task.collectionId],
    ).single;
    return !isCalDavListMember(
      uri,
      Uri.parse(list['collection_url'] as String),
    );
  }

  void _deleteTaskRow(String localId, TaskSyncStatus syncStatus) {
    if (syncStatus == TaskSyncStatus.pendingCreate) {
      database.raw.execute('DELETE FROM tasks WHERE local_id = ?', [localId]);
    } else {
      database.raw.execute(
        '''
UPDATE tasks
SET sync_status = ?, updated_at = ?, last_synced_at = NULL,
    write_rejection = CASE WHEN sync_status = 'pendingDelete' THEN write_rejection END,
    storage_blocked = CASE WHEN sync_status = 'pendingDelete' THEN storage_blocked ELSE 0 END
WHERE local_id = ?
''',
        [
          TaskSyncStatus.pendingDelete.name,
          _dateToText(DateTime.now().toUtc()),
          localId,
        ],
      );
    }
  }

  @override
  Future<Result<void>> removeTask(String localId, {Task? expected}) async {
    final db = database.raw;
    try {
      db.execute('BEGIN IMMEDIATE');
      try {
        // A delayed response must not erase an edit or replacement that
        // arrived while the conditional DELETE was in flight.
        final row = expected == null ? null : _taskRow(localId);
        if (expected != null && row != null) {
          final current = _taskFromRow(row);
          if (expected.localId != localId ||
              current.syncStatus != TaskSyncStatus.pendingDelete ||
              current.conflictDraft != null ||
              current.remoteUri != expected.remoteUri ||
              current.etag != expected.etag ||
              !sameTaskEdit(current, expected)) {
            throw StateError('The queued deletion has changed.');
          }
        }
        db.execute('DELETE FROM tasks WHERE local_id = ?', [localId]);
        db.execute('COMMIT');
      } on Object {
        db.execute('ROLLBACK');
        rethrow;
      }
      await _emitTasks();
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not remove the task.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<List<RecoveredTask>>> recoverTaskCollection({
    required TaskCollection removed,
    required TaskCollection target,
  }) async {
    final db = database.raw;
    final recovered = <RecoveredTask>[];
    try {
      db.execute('BEGIN IMMEDIATE');
      try {
        // The selection can go stale while the dialog is open. Verify both
        // stored lists under the lock before changing any task's ownership.
        final lists = db.select(
          '''
SELECT collection_id FROM task_collections WHERE account_id = ? AND (
  (collection_id = ? AND collection_url = ?) OR
  (collection_id = ? AND collection_url = ?)
)
''',
          [
            removed.accountId,
            removed.collectionId,
            removed.collectionUrl.toString(),
            target.collectionId,
            target.collectionUrl.toString(),
          ],
        );
        if (removed.accountId != target.accountId || lists.length != 2) {
          throw const AppError(
            code: AppErrorCode.taskCollectionNotFound,
            message: 'Check that both lists still belong to this account.',
          );
        }

        final tasks = _loadTasksForCollections([removed.collectionId]);
        final uids = db
            .select(
              '''
SELECT uid FROM tasks WHERE account_id = ?
AND (collection_id = ? OR remote_collection_id = ?)
''',
              [target.accountId, target.collectionId, target.collectionId],
            )
            .map((row) => row['uid'] as String)
            .toSet();
        final now = _dateToText(DateTime.now());
        for (final task in tasks) {
          // An unfinished move may still have a live copy in another list.
          final uri = task.remoteUri;
          final unverifiedSource =
              task.remoteCollectionId == null &&
              uri != null &&
              task.syncStatus != TaskSyncStatus.synced &&
              !isCalDavListMember(uri, removed.collectionUrl);
          if (task.accountId != removed.accountId ||
              task.collectionId != removed.collectionId ||
              unverifiedSource ||
              (task.remoteCollectionId != null &&
                  task.remoteCollectionId != removed.collectionId) ||
              task.conflictDraft != null ||
              task.syncStatus == TaskSyncStatus.syncConflict) {
            throw const AppError(
              code: AppErrorCode.syncConflict,
              message: 'Resolve pending moves and conflicts before moving this list.',
            );
          }
          if (task.syncStatus == TaskSyncStatus.pendingDelete) continue;
          if (!uids.add(task.uid)) {
            throw const AppError(
              code: AppErrorCode.syncConflict,
              message:
                  'Choose a list without matching tasks to avoid duplicates.',
            );
          }

          // Rekey in place. The original calendar, VTODO index, edits and
          // pending repeat start must travel together, even across a restart.
          final draftId = newTaskLocalId();
          db.execute(
            '''
UPDATE tasks SET local_id = ?, collection_id = ?, updated_at = ?,
  remote_uri = NULL, remote_collection_id = NULL, etag = NULL,
  last_synced_at = NULL, last_pushed_at_ms = NULL, sync_status = 'pendingCreate',
  storage_blocked = 0, write_rejection = NULL
WHERE local_id = ?
''',
            [draftId, target.collectionId, now, task.localId],
          );
          if (db.updatedRows != 1) throw StateError('Task was not recovered.');
          recovered.add((original: task, draftId: draftId));
        }
        // Only pending deletes are left to cascade with the removed list.
        db.execute('DELETE FROM task_collections WHERE collection_id = ?', [
          removed.collectionId,
        ]);
        if (db.updatedRows != 1) throw StateError('List was not removed.');
        db.execute('COMMIT');
      } on Object {
        db.execute('ROLLBACK');
        rethrow;
      }
      await _emitTasks();
      return Success(recovered);
    } on AppError catch (error) {
      return Failure(error);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not recover this list safely on this device.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> removeTaskCollection(String collectionId) async {
    try {
      // The tasks go with it (ON DELETE CASCADE); stated here so it does not
      // depend on foreign keys being enabled.
      database.raw.execute('DELETE FROM tasks WHERE collection_id = ?', [
        collectionId,
      ]);
      database.raw.execute(
        'DELETE FROM task_collections WHERE collection_id = ?',
        [collectionId],
      );
      await _emitTasks();
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not remove the list from this device.',
          cause: error,
        ),
      );
    }
  }

  List<Task> _loadTasksForCollections(Iterable<String> collectionIds) {
    final ids = collectionIds.toSet().toList(growable: false);
    if (ids.isEmpty) {
      return const [];
    }

    // A rejected move can point to a destination omitted from discovery.
    // Include it when refreshing its source so the REPORT cannot erase it.
    final placeholders = List.filled(ids.length, '?').join(', ');
    final resultSet = database.raw.select(
      '''
SELECT local_id, account_id, collection_id, remote_uri, uid, etag, title,
       description, status, due_at, due_is_date_only,
       reminder_at, recurrence_rule, priority,
       completed_at, created_at, updated_at, last_synced_at, manual_order,
       source_calendar_data, source_todo_index, sync_status, conflict_data, remote_collection_id, repeat_start_date, pending_repeat_start,
       storage_blocked, delete_paused, write_rejection
FROM tasks
WHERE collection_id IN ($placeholders)
   OR (sync_status != 'synced' AND remote_collection_id IN ($placeholders))
''',
      [...ids, ...ids],
    );

    return resultSet.map(_taskFromRow).toList(growable: false);
  }

  bool _shouldKeepExistingTask(Task? task) {
    if (task == null || task.syncStatus == TaskSyncStatus.synced) return false;
    // Only legacy review markers have no local version to protect.
    return task.syncStatus != TaskSyncStatus.syncConflict ||
        task.conflictDraft != null;
  }

  bool _isUnchangedSyncedTask({
    required Task? existingTask,
    required Task remoteTask,
  }) {
    if (existingTask == null) {
      return false;
    }
    if (existingTask.syncStatus != TaskSyncStatus.synced) {
      return false;
    }
    final existingEtag = existingTask.etag;
    final remoteEtag = remoteTask.etag;
    if (existingEtag == null ||
        existingEtag.isEmpty ||
        remoteEtag == null ||
        remoteEtag.isEmpty) {
      return false;
    }
    if (existingEtag != remoteEtag) return false;
    if (remoteTask.sourceCalendarData == null) return true;
    // An older parser may have selected an override or a nested UID even
    // when the ETag and the bytes returned by this REPORT are unchanged.
    return existingTask.sourceCalendarData == remoteTask.sourceCalendarData &&
        existingTask.sourceTodoIndex == remoteTask.sourceTodoIndex &&
        existingTask.uid == remoteTask.uid &&
        existingTask.collectionId == remoteTask.collectionId &&
        existingTask.remoteCollectionId == remoteTask.remoteCollectionId;
  }

  String _remoteTaskIdentity(Task task) {
    return '${task.accountId}\u0000${task.collectionId}\u0000${task.uid}';
  }

  // Editing a rejected draft can change the chosen list before Retry.
  // Only restore a create when the stored row confirms it has no server copy.
  Task _restoreRejectedCreate(Task edit) {
    if (edit.syncStatus != TaskSyncStatus.pendingUpdate ||
        edit.remoteUri != null ||
        edit.remoteCollectionId != null ||
        edit.etag != null) {
      return edit;
    }
    final row = _taskRow(edit.localId);
    if (row != null &&
        row['sync_status'] == TaskSyncStatus.syncError.name &&
        row['account_id'] == edit.accountId &&
        row['uid'] == edit.uid &&
        row['remote_uri'] == null &&
        row['remote_collection_id'] == null &&
        row['etag'] == null) {
      return edit.copyWith(syncStatus: TaskSyncStatus.pendingCreate);
    }
    return edit;
  }

  Future<Result<Task>> _saveTask(Task task) async {
    if (task.conflictDraft != null) return const Failure(_reviewFirst);
    try {
      final edit = _restoreRejectedCreate(task);
      _upsertTask(edit);
      await _emitTasks();
      return Success(edit);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not save the task locally.',
          cause: error,
        ),
      );
    }
  }

  static const _reviewFirst = AppError(
    code: AppErrorCode.syncConflict,
    message: 'Review both versions of this task before editing it.',
  );

  void _upsertTask(Task task, {DateTime? pushedAt}) {
    database.raw.execute(
      _upsertTaskSql,
      _taskSqlValues(task, pushedAt: pushedAt),
    );
    if (database.raw.updatedRows == 0) throw StateError(_reviewFirst.message);
  }

  List<Object?> _collectionSqlValues(TaskCollection collection) {
    final colorSelection = collection.colorSelection;
    return [
      collection.collectionId,
      collection.accountId,
      collection.displayName,
      collection.collectionUrl.toString(),
      collection.calendarColorHex,
      colorSelection is TaskCollectionPaletteColor
          ? colorSelection.paletteKey
          : null,
      colorSelection is TaskCollectionCustomColor ? colorSelection.hue : null,
      collection.syncToken,
      collection.ctag,
      _dateToTextOrNull(collection.lastSyncedAt),
      collection.metadataSyncStatus.name,
    ];
  }

  List<Object?> _taskSqlValues(Task task, {DateTime? pushedAt}) {
    return [
      task.localId,
      task.accountId,
      task.collectionId,
      task.remoteUri?.toString(),
      task.uid,
      task.etag,
      task.title,
      task.description,
      task.status.name,
      _dateToTextOrNull(task.dueAt),
      task.dueAt != null && task.dueIsDateOnly ? 1 : 0,
      _dateToTextOrNull(task.reminderAt),
      task.recurrenceRule,
      task.priority,
      _dateToTextOrNull(task.completedAt),
      _dateToText(task.createdAt),
      _dateToText(task.updatedAt),
      _dateToTextOrNull(task.lastSyncedAt),
      task.syncStatus == TaskSyncStatus.synced
          ? pushedAt?.millisecondsSinceEpoch
          : null,
      task.manualOrder,
      task.sourceCalendarData,
      task.sourceTodoIndex,
      task.syncStatus.name,
      task.remoteCollectionId,
      _dateToTextOrNull(task.repeatStartDate),
      _dateToTextOrNull(task.pendingRepeatStart),
      task.storageBlocked ? 1 : 0,
      task.deletePaused ? 1 : 0,
      task.writeRejection?.name,
    ];
  }

  TaskCollection _collectionFromRow(Map<String, Object?> row) {
    return TaskCollection(
      collectionId: row['collection_id'] as String,
      accountId: row['account_id'] as String,
      displayName: row['display_name'] as String,
      collectionUrl: Uri.parse(row['collection_url'] as String),
      calendarColorHex: row['calendar_color_hex'] as String?,
      colorSelection: _collectionColorSelectionFromRow(row),
      syncToken: row['sync_token'] as String?,
      ctag: row['ctag'] as String?,
      lastSyncedAt: _dateFromTextOrNull(row['last_synced_at']),
      metadataSyncStatus: _collectionMetadataSyncStatus(
        row['metadata_sync_status'] as String?,
      ),
    );
  }

  TaskCollection _mergeRemoteCollection(TaskCollection remoteCollection) {
    final existing = database.raw.select(
      '''
SELECT collection_id, account_id, display_name, collection_url,
       calendar_color_hex, color_palette_key, color_custom_hue,
       sync_token, ctag, last_synced_at, metadata_sync_status
FROM task_collections
WHERE collection_id = ?
LIMIT 1
''',
      [remoteCollection.collectionId],
    );
    if (existing.isEmpty) {
      return remoteCollection;
    }
    final cachedCollection = _collectionFromRow(existing.single);
    if (cachedCollection.metadataSyncStatus ==
        TaskCollectionMetadataSyncStatus.synced) {
      return remoteCollection.copyWith(
        colorSelection:
            remoteCollection.colorSelection ??
            _colorSelectionFromCalendarColor(remoteCollection.calendarColorHex),
      );
    }

    return cachedCollection.copyWith(
      accountId: remoteCollection.accountId,
      collectionUrl: remoteCollection.collectionUrl,
      syncToken: remoteCollection.syncToken,
      clearSyncToken: remoteCollection.syncToken == null,
      ctag: remoteCollection.ctag,
      clearCtag: remoteCollection.ctag == null,
      lastSyncedAt: remoteCollection.lastSyncedAt,
      clearLastSyncedAt: remoteCollection.lastSyncedAt == null,
    );
  }

  TaskCollectionColorSelection? _collectionColorSelectionFromRow(
    Map<String, Object?> row,
  ) {
    final paletteKey = row['color_palette_key'] as String?;
    if (paletteKey != null && paletteKey.isNotEmpty) {
      return TaskCollectionPaletteColor(paletteKey);
    }
    final hue = row['color_custom_hue'];
    if (hue is num) {
      return TaskCollectionCustomColor(hue.toDouble());
    }
    return _colorSelectionFromCalendarColor(
      row['calendar_color_hex'] as String?,
    );
  }

  TaskCollectionColorSelection? _colorSelectionFromCalendarColor(String? hex) {
    final value = hex?.trim();
    if (value == null || value.isEmpty) {
      return null;
    }
    final match = RegExp(r'^#?([0-9a-fA-F]{6})(?:[0-9a-fA-F]{2})?$')
        .firstMatch(value);
    if (match == null) {
      return null;
    }
    final rgb = int.parse(match.group(1)!, radix: 16);
    return TaskCollectionCustomColor(Hct.fromInt(0xff000000 | rgb).hue);
  }

  TaskCollectionMetadataSyncStatus _collectionMetadataSyncStatus(
    String? value,
  ) {
    return TaskCollectionMetadataSyncStatus.values.firstWhere(
      (status) => status.name == value,
      orElse: () => TaskCollectionMetadataSyncStatus.synced,
    );
  }

  Task _taskFromRow(Map<String, Object?> row) {
    final conflict = row['conflict_data'] as String?;
    return projectCalendarOccurrence(
      Task(
        conflictDraft: conflict == null
            ? null
            : _taskFromRow(jsonDecode(conflict) as Map<String, Object?>),
        localId: row['local_id'] as String,
        accountId: row['account_id'] as String,
        collectionId: row['collection_id'] as String,
        remoteUri: _uriOrNull(row['remote_uri']),
        remoteCollectionId: row['remote_collection_id'] as String?,
        uid: row['uid'] as String,
        etag: row['etag'] as String?,
        title: row['title'] as String,
        description: row['description'] as String?,
        status: _taskStatus(row['status'] as String),
        dueAt: _dateFromTextOrNull(row['due_at']),
        dueIsDateOnly:
            row['due_at'] != null &&
            (row['due_is_date_only'] as int? ?? 0) != 0,
        reminderAt: _dateFromTextOrNull(row['reminder_at']),
        recurrenceRule: row['recurrence_rule'] as String?,
        repeatStartDate: _dateFromTextOrNull(row['repeat_start_date']),
        pendingRepeatStart: _dateFromTextOrNull(row['pending_repeat_start']),
        priority: row['priority'] as int?,
        completedAt: _dateFromTextOrNull(row['completed_at']),
        createdAt: DateTime.parse(row['created_at'] as String).toUtc(),
        updatedAt: DateTime.parse(row['updated_at'] as String).toUtc(),
        lastSyncedAt: _dateFromTextOrNull(row['last_synced_at']),
        manualOrder: row['manual_order'] as int?,
        sourceCalendarData: row['source_calendar_data'] as String?,
        sourceTodoIndex: row['source_todo_index'] as int?,
        syncStatus: _taskSyncStatus(row['sync_status'] as String),
        storageBlocked: row['storage_blocked'] == 1,
        deletePaused: row['delete_paused'] == 1,
        writeRejection: _writeRejections[row['write_rejection']],
      ),
      localTimeZoneId: database.localTimeZoneId,
    );
  }

  Future<void> _emitTasks() async {
    final result = await loadTasks();
    if (result case Success(:final value)) {
      _taskStreamController.add(value);
    }
  }

  Uri? _uriOrNull(Object? value) {
    if (value == null) {
      return null;
    }
    return Uri.parse(value as String);
  }

  String _dateToText(DateTime value) {
    return value.toUtc().toIso8601String();
  }

  String? _dateToTextOrNull(DateTime? value) {
    return value == null ? null : _dateToText(value);
  }

  DateTime? _dateFromTextOrNull(Object? value) {
    if (value == null) {
      return null;
    }
    return DateTime.parse(value as String).toUtc();
  }

  TaskStatus _taskStatus(String value) {
    return TaskStatus.values.byName(value);
  }

  TaskSyncStatus _taskSyncStatus(String value) {
    return TaskSyncStatus.values.byName(value);
  }
}
