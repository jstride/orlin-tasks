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

  /// Queue new uploads in [target] and drop [removed] together. A failed
  /// attempt leaves the original list intact and no partial copies to retry.
  Future<Result<int>> moveTasks({
    required TaskCollection removed,
    required TaskCollection target,
  }) async {
    if (removed.collectionId == target.collectionId ||
        removed.accountId != target.accountId) {
      return const Failure(
        AppError(
          code: AppErrorCode.validationFailed,
          message: 'Choose a different list in the same account.',
        ),
      );
    }
    final Object repository = taskRepository;
    if (repository is! TaskCollectionRemover) {
      return const Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not recover this list safely on this device.',
        ),
      );
    }
    final result = await repository.recoverTaskCollection(
      removed: removed,
      target: target,
    );
    return switch (result) {
      Success(:final value) => Success(value.length),
      Failure(:final error) => Failure(error),
    };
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
