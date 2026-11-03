import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';

abstract interface class TaskRepository {
  Stream<List<Task>> watchTasks();

  Future<Result<List<Task>>> loadTasks();

  Future<Result<List<Task>>> loadPendingSyncTasks();

  Future<Result<List<TaskCollection>>> loadPendingSyncCollections();

  Future<Result<List<TaskCollection>>> loadTaskCollections(String accountId);

  Future<Result<void>> saveRemoteSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  });

  Future<Result<TaskCollection>> saveTaskCollection(TaskCollection collection);

  Future<Result<Task>> createTask(Task task);

  Future<Result<Task>> updateTask(Task task);

  Future<Result<void>> deleteTask(String localId);

  Future<Result<void>> removeTask(String localId);
}

/// Optional atomic write capability for UI operations that update a selection.
///
/// Implementations publish the resulting task collection once, after every
/// task has committed, so observers never render a partially-applied batch.
abstract interface class TaskBatchWriter {
  Future<Result<List<Task>>> updateTasks(List<Task> tasks);
}

/// Optional capability to drop a task list from the local cache once the user
/// has decided what happens to its tasks. Removing a list never touches the
/// server: it is only used for lists the server no longer has.
abstract interface class TaskCollectionRemover {
  /// Removes the list and any tasks still stored under it.
  Future<Result<void>> removeTaskCollection(String collectionId);
}
