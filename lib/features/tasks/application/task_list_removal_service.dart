import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

final taskListRemovalServiceProvider = FutureProvider<TaskListRemovalService>((
  ref,
) async {
  return TaskListRemovalService(
    taskRepository: await ref.watch(taskRepositoryProvider.future),
  );
});

/// Carries out what the person chose for a list the server no longer has.
///
/// Neither choice touches the server: the list is already gone from it. Both
/// are only ever started by the person, after the app has said what is stored
/// for the list and what will happen.
class TaskListRemovalService {
  const TaskListRemovalService({required this.taskRepository});

  final TaskRepository taskRepository;

  /// Moves every task of [removed] into [target] and drops [removed] from this
  /// device. The tasks are created in [target] as new tasks waiting to upload
  /// (the server has no copy of them to move), so nothing is lost. Returns how
  /// many tasks moved.
  ///
  /// Creates every new task before removing any old one: if saving fails part
  /// way, the old list is still complete.
  Future<Result<int>> moveTasks({
    required TaskCollection removed,
    required TaskCollection target,
  }) async {
    if (removed.collectionId == target.collectionId) {
      return const Failure(
        AppError(
          code: AppErrorCode.validationFailed,
          message: 'Choose a different list to move the tasks to.',
        ),
      );
    }
    final tasksResult = await taskRepository.loadTasks();
    if (tasksResult case Failure(:final error)) {
      return Failure(error);
    }
    final tasks = (tasksResult as Success<List<Task>>).value
        .where((task) => task.collectionId == removed.collectionId)
        .toList(growable: false);

    // A move into the missing list may still have its original on the
    // server. Recreating it here would duplicate it and lose the validator.
    if (tasks.any(
      (task) =>
          task.conflictDraft != null ||
          (task.remoteCollectionId != null &&
              task.remoteCollectionId != removed.collectionId),
    )) {
      return const Failure(
        AppError(
          code: AppErrorCode.syncConflict,
          message:
              'Resolve pending moves and conflicts before moving this list.',
        ),
      );
    }

    final now = DateTime.now().toUtc();
    final created = <Task>[];
    for (final (index, task) in tasks.indexed) {
      // A new local id and no server address: it is a brand-new task as far as
      // the target list's server is concerned. Everything the person wrote
      // (and its uid, due time, reminder, repeat) comes along.
      final moved = Task(
        localId:
            'local-${task.accountId}-${now.microsecondsSinceEpoch + index}',
        accountId: task.accountId,
        collectionId: target.collectionId,
        uid: task.uid,
        title: task.title,
        description: task.description,
        status: task.status,
        dueAt: task.dueAt,
        dueIsDateOnly: task.dueIsDateOnly,
        reminderAt: task.reminderAt,
        recurrenceRule: task.recurrenceRule,
        repeatStartDate: task.repeatStartDate,
        priority: task.priority,
        completedAt: task.completedAt,
        createdAt: task.createdAt,
        updatedAt: now,
        manualOrder: task.manualOrder,
        syncStatus: TaskSyncStatus.pendingCreate,
      );
      final result = await taskRepository.createTask(moved);
      if (result case Failure(:final error)) {
        return Failure(error);
      }
      created.add(moved);
    }

    for (final task in tasks) {
      final result = await taskRepository.removeTask(task.localId);
      if (result case Failure(:final error)) {
        return Failure(error);
      }
    }
    final removal = await _removeList(removed);
    if (removal case Failure(:final error)) {
      return Failure(error);
    }
    return Success(created.length);
  }

  /// Deletes [removed] and every task stored under it from this device.
  /// Returns how many tasks went.
  Future<Result<int>> discard(TaskCollection removed) async {
    final tasksResult = await taskRepository.loadTasks();
    if (tasksResult case Failure(:final error)) {
      return Failure(error);
    }
    final count = (tasksResult as Success<List<Task>>).value
        .where((task) => task.collectionId == removed.collectionId)
        .length;
    final removal = await _removeList(removed);
    if (removal case Failure(:final error)) {
      return Failure(error);
    }
    return Success(count);
  }

  Future<Result<void>> _removeList(TaskCollection removed) async {
    final repository = taskRepository;
    if (repository is TaskCollectionRemover) {
      return (repository as TaskCollectionRemover).removeTaskCollection(
        removed.collectionId,
      );
    }
    return const Success(null);
  }
}
