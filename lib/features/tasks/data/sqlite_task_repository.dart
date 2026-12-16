import 'dart:async';
import 'dart:convert';

import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:material_color_utilities/hct/hct.dart';

class SqliteTaskRepository
    implements TaskRepository, TaskBatchWriter, TaskCollectionRemover {
  static const _missingRemoteGracePeriod = Duration(minutes: 2);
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
  completed_at, created_at, updated_at, last_synced_at, manual_order,
  source_calendar_data, source_todo_index, sync_status, remote_collection_id
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
  priority = excluded.priority,
  completed_at = excluded.completed_at,
  created_at = excluded.created_at,
  updated_at = excluded.updated_at,
  last_synced_at = excluded.last_synced_at,
  manual_order = COALESCE(excluded.manual_order, tasks.manual_order),
  source_calendar_data = COALESCE(
    excluded.source_calendar_data,
    tasks.source_calendar_data
  ),
  source_todo_index = CASE WHEN excluded.source_calendar_data IS NULL
    THEN tasks.source_todo_index
    ELSE excluded.source_todo_index
  END,
  sync_status = excluded.sync_status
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
       source_calendar_data, source_todo_index, sync_status, conflict_data, remote_collection_id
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
       source_calendar_data, source_todo_index, sync_status, conflict_data, remote_collection_id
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
WHERE metadata_sync_status = ?
ORDER BY display_name COLLATE NOCASE
''',
        [TaskCollectionMetadataSyncStatus.pendingUpdate.name],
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

  @override
  Future<Result<void>> saveRemoteSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  }) async {
    try {
      _log.info(
        'Saving remote snapshot to local SQLite cache '
        'lists=${collections.length} tasks=${tasks.length}',
      );
      database.raw.execute('BEGIN IMMEDIATE');
      try {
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

          if (_shouldPreserveMissingRemoteTask(existingTask)) {
            preservedMissingTasks += 1;
            continue;
          }

          database.raw.execute('DELETE FROM tasks WHERE local_id = ?', [
            existingTask.localId,
          ]);
          deletedTasks += 1;
        }

        var unchangedTasks = 0;
        var keptLocalTasks = 0;
        var cachedRemoteTasks = 0;
        final upsertTaskStatement = database.raw.prepare(_upsertTaskSql);
        try {
          for (final task in tasks) {
            if (task.conflictDraft case final draft?) {
              _saveConflict(task, draft);
              continue;
            }
            final existingTask = existingTasksByLocalId[task.localId];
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
      return const Success(null);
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
  Future<Result<Task>> createTask(Task task) async {
    return _saveTask(task);
  }

  @override
  Future<Result<Task>> updateTask(Task task) async {
    return _saveTask(task);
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
    if (uploaded.syncStatus == TaskSyncStatus.syncError) {
      // A rejected upload hasn't changed the server. Only mark the exact
      // version that was refused, never a newer edit or a deleted draft.
      if (current == null || !sameTaskEdit(current, submitted)) {
        throw StateError('The rejected task has changed.');
      }
      return current.copyWith(syncStatus: TaskSyncStatus.syncError);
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
    return _rebaseEdit(current, uploaded);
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
    return keepLocal
        ? _rebaseEdit(draft, current)
        : current.copyWith(
            syncStatus: TaskSyncStatus.synced,
            clearConflictDraft: true,
          );
  });

  Future<Result<Task>> _replaceTaskAtomically(
    String localId,
    Task Function(Task?) replacement,
  ) async {
    try {
      database.raw.execute('BEGIN IMMEDIATE');
      final Task saved;
      try {
        final row = _taskRow(localId);
        saved = replacement(row == null ? null : _taskFromRow(row));
        if (saved.localId != localId && _taskRow(saved.localId) != null) {
          throw StateError('The destination is already cached.');
        }
        if (saved.localId != localId) {
          database.raw.execute('DELETE FROM tasks WHERE local_id = ?', [
            localId,
          ]);
        } else if (row?['conflict_data'] != null) {
          database.raw.execute(
            'UPDATE tasks SET conflict_data = NULL WHERE local_id = ?',
            [localId],
          );
        }
        _upsertTask(saved);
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

  /// Called inside the snapshot transaction. Re-read the local row so an edit
  /// made during the REPORT is also retained. Never delete a draft unless both
  /// versions can be committed together.
  void _saveConflict(Task server, Task submitted) {
    final row = _taskRow(submitted.localId);
    if (row == null) return;
    final current = _taskFromRow(row);
    if (current.conflictDraft != null ||
        current.syncStatus == TaskSyncStatus.synced) {
      return;
    }
    if (current.uid != server.uid ||
        current.collectionId != server.collectionId ||
        current.accountId != server.accountId ||
        current.etag != submitted.etag) {
      throw StateError('The pending task no longer matches this conflict.');
    }
    if (submitted.localId != server.localId) {
      if (_taskRow(server.localId) != null) {
        throw StateError('The conflicting server task is already cached.');
      }
      database.raw.execute('DELETE FROM tasks WHERE local_id = ?', [
        submitted.localId,
      ]);
    }
    _upsertTask(server.copyWith(manualOrder: current.manualOrder));
    database.raw.execute(
      'UPDATE tasks SET conflict_data = ? WHERE local_id = ?',
      [jsonEncode(Map<String, Object?>.from(row)), server.localId],
    );
  }

  @override
  Future<Result<List<Task>>> updateTasks(List<Task> tasks) async {
    if (tasks.isEmpty) return const Success([]);
    try {
      database.raw.execute('BEGIN IMMEDIATE');
      try {
        for (final task in tasks) {
          _upsertTask(task);
        }
        database.raw.execute('COMMIT');
      } on Object {
        database.raw.execute('ROLLBACK');
        rethrow;
      }
      await _emitTasks();
      return Success(List.unmodifiable(tasks));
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
      final rows = database.raw.select(
        '''
SELECT sync_status, conflict_data
FROM tasks
WHERE local_id = ?
LIMIT 1
''',
        [localId],
      );
      if (rows.isEmpty) {
        await _emitTasks();
        return const Success(null);
      }

      if (rows.single['conflict_data'] != null) {
        return const Failure(_reviewFirst);
      }
      final syncStatus = _taskSyncStatus(rows.single['sync_status'] as String);
      if (syncStatus == TaskSyncStatus.pendingCreate) {
        database.raw.execute('DELETE FROM tasks WHERE local_id = ?', [localId]);
      } else {
        database.raw.execute(
          '''
UPDATE tasks
SET sync_status = ?, updated_at = ?, last_synced_at = NULL
WHERE local_id = ?
''',
          [
            TaskSyncStatus.pendingDelete.name,
            _dateToText(DateTime.now().toUtc()),
            localId,
          ],
        );
      }
      await _emitTasks();
      return const Success(null);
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
  Future<Result<void>> removeTask(String localId) async {
    try {
      database.raw.execute('DELETE FROM tasks WHERE local_id = ?', [localId]);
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

    final placeholders = List.filled(ids.length, '?').join(', ');
    final resultSet = database.raw.select('''
SELECT local_id, account_id, collection_id, remote_uri, uid, etag, title,
       description, status, due_at, due_is_date_only,
       reminder_at, recurrence_rule, priority,
       completed_at, created_at, updated_at, last_synced_at, manual_order,
       source_calendar_data, source_todo_index, sync_status, conflict_data, remote_collection_id
FROM tasks
WHERE collection_id IN ($placeholders)
''', ids);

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
    return existingEtag == remoteEtag;
  }

  String _remoteTaskIdentity(Task task) {
    return '${task.accountId}\u0000${task.collectionId}\u0000${task.uid}';
  }

  bool _shouldPreserveMissingRemoteTask(Task existingTask) {
    final lastSyncedAt = existingTask.lastSyncedAt;
    if (lastSyncedAt == null) {
      return false;
    }

    final wasFreshLocalPush = existingTask.updatedAt.isAtSameMomentAs(
      lastSyncedAt,
    );
    if (!wasFreshLocalPush) {
      return false;
    }

    return DateTime.now().toUtc().difference(lastSyncedAt) <=
        _missingRemoteGracePeriod;
  }

  Future<Result<Task>> _saveTask(Task task) async {
    if (task.conflictDraft != null) return const Failure(_reviewFirst);
    try {
      _upsertTask(task);
      await _emitTasks();
      return Success(task);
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

  void _upsertTask(Task task) {
    database.raw.execute(_upsertTaskSql, _taskSqlValues(task));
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

  List<Object?> _taskSqlValues(Task task) {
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
      task.manualOrder,
      task.sourceCalendarData,
      task.sourceTodoIndex,
      task.syncStatus.name,
      task.remoteCollectionId,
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
    if (cachedCollection.metadataSyncStatus !=
        TaskCollectionMetadataSyncStatus.pendingUpdate) {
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
    return Task(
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
          row['due_at'] != null && (row['due_is_date_only'] as int? ?? 0) != 0,
      reminderAt: _dateFromTextOrNull(row['reminder_at']),
      recurrenceRule: row['recurrence_rule'] as String?,
      priority: row['priority'] as int?,
      completedAt: _dateFromTextOrNull(row['completed_at']),
      createdAt: DateTime.parse(row['created_at'] as String).toUtc(),
      updatedAt: DateTime.parse(row['updated_at'] as String).toUtc(),
      lastSyncedAt: _dateFromTextOrNull(row['last_synced_at']),
      manualOrder: row['manual_order'] as int?,
      sourceCalendarData: row['source_calendar_data'] as String?,
      sourceTodoIndex: row['source_todo_index'] as int?,
      syncStatus: _taskSyncStatus(row['sync_status'] as String),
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
