import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';

class NotificationReconcilingTaskRepository
    implements
        TaskRepository,
        TaskBatchDeleter,
        TaskCollectionRemover,
        TaskMoveJournal,
        RecurringTaskWriter {
  const NotificationReconcilingTaskRepository({
    required this.delegate,
    required this.notificationService,
  });

  final TaskRepository delegate;
  final TaskNotificationService notificationService;

  // A copy receipt changes no reminder or visible task until the move commits.
  static const _noJournal = AppError(
    code: AppErrorCode.localCacheError,
    message: 'Could not track the move safely on this device.',
  );

  @override
  Future<Result<void>> checkDeleteAgainstMoves(Task task) async {
    final Object source = delegate;
    if (source is! TaskMoveJournal) return const Failure(_noJournal);
    return source.checkDeleteAgainstMoves(task);
  }

  @override
  Future<Result<String?>> copiedTaskEtag(Task task, Uri target) async {
    final Object source = delegate;
    if (source is! TaskMoveJournal) return const Failure(_noJournal);
    return source.copiedTaskEtag(task, target);
  }

  @override
  Future<Result<void>> recordTaskCopy(
    Task task,
    Uri target,
    String targetEtag,
  ) async {
    final Object source = delegate;
    if (source is! TaskMoveJournal) return const Failure(_noJournal);
    return source.recordTaskCopy(task, target, targetEtag);
  }

  @override
  Stream<List<Task>> watchTasks() {
    return delegate.watchTasks();
  }

  @override
  Future<Result<List<Task>>> loadTasks() {
    return delegate.loadTasks();
  }

  @override
  Future<Result<List<Task>>> loadPendingSyncTasks() {
    return delegate.loadPendingSyncTasks();
  }

  @override
  Future<Result<List<TaskCollection>>> loadPendingSyncCollections() {
    return delegate.loadPendingSyncCollections();
  }

  @override
  Future<Result<List<TaskCollection>>> loadTaskCollections(String accountId) {
    return delegate.loadTaskCollections(accountId);
  }

  @override
  Future<Result<TaskSnapshotResult>> saveRemoteSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  }) async {
    final beforeResult = await delegate.loadTasks();
    final beforeTasks = beforeResult is Success<List<Task>>
        ? beforeResult.value
        : const <Task>[];
    final result = await delegate.saveRemoteSnapshot(
      collections: collections,
      tasks: tasks,
    );
    if (result case Failure()) {
      return result;
    }
    final afterResult = await delegate.loadTasks();
    if (afterResult case Failure(:final error)) {
      return Failure(error);
    }
    final afterTasks = (afterResult as Success<List<Task>>).value;
    final beforeTasksById = {
      for (final task in beforeTasks) task.localId: task,
    };
    final afterTasksById = {for (final task in afterTasks) task.localId: task};
    for (final beforeTask in beforeTasks) {
      if (!afterTasksById.containsKey(beforeTask.localId)) {
        await notificationService.cancelForTask(
          beforeTask,
          showUserFeedback: false,
        );
      }
    }
    final changedTaskIds = {
      for (final task in afterTasks)
        if (_notificationStateChanged(beforeTasksById[task.localId], task))
          task.localId,
    };
    // Every sync is also a chance to refill the reminder budget as earlier
    // reminders fire.
    await notificationService.reconcileWithinBudget(
      allTasks: afterTasks,
      changedTaskIds: changedTaskIds,
    );
    return result;
  }

  @override
  Future<Result<TaskCollection>> saveTaskCollection(TaskCollection collection) {
    return delegate.saveTaskCollection(collection);
  }

  @override
  Future<Result<void>> applyCollectionSyncStatus(
    TaskCollection submitted,
    TaskCollectionMetadataSyncStatus status,
  ) => delegate.applyCollectionSyncStatus(submitted, status);

  @override
  Future<Result<Task>> createTask(Task task) async {
    final result = await delegate.createTask(task);
    if (result case Success(value: final savedTask)) {
      await _reconcileBudget(
        changedTaskIds: {
          if (hasNotificationState(savedTask)) savedTask.localId,
        },
      );
    }
    return result;
  }

  @override
  Future<Result<Task>> updateTask(Task task) async {
    final result = await delegate.updateTask(task);
    if (result case Success(value: final savedTask)) {
      await _reconcileBudget(changedTaskIds: {savedTask.localId});
    }
    return result;
  }

  @override
  Future<Result<Task>> saveOccurrence({
    required Task expected,
    required Task series,
    required Task? history,
  }) async {
    final Object source = delegate;
    if (source is! RecurringTaskWriter) {
      return const Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not save this repeat safely on this device.',
        ),
      );
    }
    final result = await source.saveOccurrence(
      expected: expected,
      series: series,
      history: history,
    );
    if (result is Success<Task>) {
      await _reconcileBudget(
        changedTaskIds: {series.localId, ?history?.localId},
      );
    }
    return result;
  }

  @override
  Future<Result<Task>> applyUploadedTask({
    required Task submitted,
    required Task uploaded,
  }) async {
    final result = await delegate.applyUploadedTask(
      submitted: submitted,
      uploaded: uploaded,
    );
    if (result case Success(value: final saved)) {
      // The local update already set the alerts. Check the committed row
      // before skipping a second budget pass, as an edit or deletion may
      // have arrived while the upload was in flight.
      if (submitted.syncStatus == TaskSyncStatus.pendingUpdate &&
          submitted.remoteUri != null &&
          uploaded.syncStatus == TaskSyncStatus.synced &&
          saved.syncStatus == TaskSyncStatus.synced &&
          saved.localId == submitted.localId &&
          saved.remoteUri == submitted.remoteUri &&
          !_notificationStateChanged(submitted, saved)) {
        return result;
      }
      if (saved.localId != submitted.localId ||
          saved.syncStatus == TaskSyncStatus.pendingDelete) {
        await notificationService.cancelForTask(
          submitted,
          showUserFeedback: false,
        );
      }
      await _reconcileBudget(changedTaskIds: {saved.localId});
    }
    return result;
  }

  @override
  Future<Result<Task>> resolveTaskConflict(
    Task task, {
    required bool keepLocal,
  }) async {
    final result = await delegate.resolveTaskConflict(
      task,
      keepLocal: keepLocal,
    );
    if (result case Success(value: final saved)) {
      if (saved.syncStatus == TaskSyncStatus.pendingDelete) {
        await notificationService.cancelForTask(saved, showUserFeedback: false);
      }
      await _reconcileBudget(changedTaskIds: {saved.localId});
    }
    return result;
  }

  @override
  Future<Result<void>> deleteTask(String localId) async {
    final result = await delegate.loadTasks();
    if (result case Failure(:final error)) return Failure(error);
    final tasks = (result as Success<List<Task>>).value;
    final existing = tasks.where((task) => task.localId == localId).firstOrNull;
    if (existing == null) return const Success(null);
    return deleteTasks([existing]);
  }

  @override
  Future<Result<void>> deleteTasks(List<Task> tasks) async {
    if (tasks.isEmpty) return const Success(null);
    final Object source = delegate;
    if (source is! TaskBatchDeleter) {
      return const Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not delete the selected tasks safely on this device.',
        ),
      );
    }
    final result = await source.deleteTasks(tasks);
    if (result is Success<void>) {
      for (final task in tasks) {
        await notificationService.cancelForTask(task, showUserFeedback: false);
      }
      await _reconcileBudget(changedTaskIds: const {});
    }
    return result;
  }

  @override
  Future<Result<void>> removeTask(String localId, {Task? expected}) async {
    // Queuing the delete has already withdrawn its alerts. A replacement
    // under the same ID may now have its own reminders.
    if (expected != null) {
      return delegate.removeTask(localId, expected: expected);
    }
    final existingTask = await _loadTask(localId);
    final result = await delegate.removeTask(localId);
    if (result case Failure()) {
      return result;
    }
    if (existingTask != null) {
      await notificationService.cancelForTask(
        existingTask,
        showUserFeedback: false,
      );
      // The freed slot goes to the next soonest reminder.
      await _reconcileBudget(changedTaskIds: const {});
    }
    return result;
  }

  @override
  Future<Result<List<RecoveredTask>>> recoverTaskCollection({
    required TaskCollection removed,
    required TaskCollection target,
  }) async {
    final Object source = delegate;
    if (source is! TaskCollectionRemover) {
      return const Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not recover this list safely on this device.',
        ),
      );
    }
    final result = await source.recoverTaskCollection(
      removed: removed,
      target: target,
    );
    if (result case Success(:final value) when value.isNotEmpty) {
      for (final task in value) {
        await notificationService.cancelForTask(
          task.original,
          showUserFeedback: false,
        );
      }
      await _reconcileBudget(
        changedTaskIds: {for (final task in value) task.draftId},
      );
    }
    return result;
  }

  @override
  Future<Result<void>> removeTaskCollection(String collectionId) async {
    final Object source = delegate;
    if (source is! TaskCollectionRemover) {
      return const Success(null);
    }
    final tasksResult = await delegate.loadTasks();
    final removedTasks = tasksResult is Success<List<Task>>
        ? tasksResult.value.where((task) => task.collectionId == collectionId)
        : const <Task>[];
    final result = await source.removeTaskCollection(collectionId);
    if (result case Failure()) {
      return result;
    }
    final removed = removedTasks.toList(growable: false);
    for (final task in removed) {
      await notificationService.cancelForTask(task, showUserFeedback: false);
    }
    if (removed.isNotEmpty) {
      await _reconcileBudget(changedTaskIds: const {});
    }
    return result;
  }

  /// Runs a reminder-budget pass over every task, rescheduling
  /// [changedTaskIds] in full.
  Future<void> _reconcileBudget({required Set<String> changedTaskIds}) async {
    final tasksResult = await delegate.loadTasks();
    if (tasksResult case Success(value: final tasks)) {
      await notificationService.reconcileWithinBudget(
        allTasks: tasks,
        changedTaskIds: changedTaskIds,
      );
    }
  }

  Future<Task?> _loadTask(String localId) async {
    final tasksResult = await delegate.loadTasks();
    if (tasksResult case Success(value: final tasks)) {
      for (final task in tasks) {
        if (task.localId == localId) {
          return task;
        }
      }
    }
    return null;
  }

  bool _notificationStateChanged(Task? beforeTask, Task afterTask) {
    if (beforeTask == null) {
      // A newly discovered open task with no dates has nothing to withdraw.
      return hasNotificationState(afterTask);
    }
    return beforeTask.title != afterTask.title ||
        beforeTask.status != afterTask.status ||
        beforeTask.dueAt != afterTask.dueAt ||
        beforeTask.dueIsDateOnly != afterTask.dueIsDateOnly ||
        beforeTask.reminderAt != afterTask.reminderAt ||
        beforeTask.completedAt != afterTask.completedAt;
  }
}
