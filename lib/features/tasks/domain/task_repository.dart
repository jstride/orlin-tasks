import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';

/// Decisions made against the edits still present when the snapshot commits.
class TaskSnapshotResult {
  const TaskSnapshotResult({
    this.matchedUpdates = const {},
    this.repeatReviews = const [],
  });

  final Set<String> matchedUpdates;
  final List<Task> repeatReviews;
}

abstract interface class TaskRepository {
  Stream<List<Task>> watchTasks();

  Future<Result<List<Task>>> loadTasks();

  Future<Result<List<Task>>> loadPendingSyncTasks();

  Future<Result<List<TaskCollection>>> loadPendingSyncCollections();

  Future<Result<List<TaskCollection>>> loadTaskCollections(String accountId);

  Future<Result<TaskSnapshotResult>> saveRemoteSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  });

  Future<Result<TaskCollection>> saveTaskCollection(TaskCollection collection);

  /// Apply a PROPPATCH outcome only while the submitted edit is still current.
  Future<Result<void>> applyCollectionSyncStatus(
    TaskCollection submitted,
    TaskCollectionMetadataSyncStatus status,
  );

  Future<Result<Task>> createTask(Task task);

  Future<Result<Task>> updateTask(Task task);

  /// Save the server identity and revision without losing a concurrent edit.
  Future<Result<Task>> applyUploadedTask({
    required Task submitted,
    required Task uploaded,
  });

  Future<Result<Task>> resolveTaskConflict(
    Task task, {
    required bool keepLocal,
  });

  /// Delete the current task by ID. After a confirmation, use
  /// [TaskBatchDeleter.deleteTasks] with the original snapshot instead.
  Future<Result<void>> deleteTask(String localId);

  /// A server acknowledgement may only remove the submitted deletion.
  /// An already absent row is safe to acknowledge again.
  Future<Result<void>> removeTask(String localId, {Task? expected});
}

/// Compares the pending operation and its contents independently of sync metadata.
bool sameTaskEdit(Task a, Task b) =>
    a.accountId == b.accountId &&
    a.collectionId == b.collectionId &&
    a.uid == b.uid &&
    a.syncStatus == b.syncStatus &&
    a.title == b.title &&
    a.description == b.description &&
    a.status == b.status &&
    a.dueAt == b.dueAt &&
    a.dueIsDateOnly == b.dueIsDateOnly &&
    a.reminderAt == b.reminderAt &&
    a.recurrenceRule == b.recurrenceRule &&
    a.repeatStartDate == b.repeatStartDate &&
    a.pendingRepeatStart == b.pendingRepeatStart &&
    a.priority == b.priority &&
    a.completedAt == b.completedAt &&
    a.updatedAt == b.updatedAt;

/// Compare and save the active series and its completed occurrence together.
/// A stale checkbox event must never advance a newer occurrence.
abstract interface class RecurringTaskWriter {
  Future<Result<Task>> saveOccurrence({
    required Task expected,
    required Task series,
    required Task? history,
  });
}

/// Optional atomic write capability for UI operations that update a selection.
///
/// Implementations publish the resulting task collection once, after every
/// task has committed, so observers never render a partially-applied batch.
abstract interface class TaskBatchWriter {
  Future<Result<List<Task>>> updateTasks(List<Task> tasks);
}

/// Delete the confirmed revisions in one local transaction. A changed,
/// missing or conflicted task leaves the entire selection untouched.
abstract interface class TaskBatchDeleter {
  Future<Result<void>> deleteTasks(List<Task> tasks);
}

/// Proof that this client created the destination of an unfinished move.
/// A matching UID or calendar body alone cannot establish that ownership.
abstract interface class TaskMoveJournal {
  /// A queued deletion may predate the check for either side of a move.
  Future<Result<void>> checkDeleteAgainstMoves(Task task);

  /// Returns the destination's original strong ETag for this exact move.
  Future<Result<String?>> copiedTaskEtag(Task task, Uri target);

  /// Called only after a conditional creation returned 201 and a strong ETag.
  Future<Result<void>> recordTaskCopy(Task task, Uri target, String targetEtag);
}

/// The old notification identity and its replacement after local recovery.
typedef RecoveredTask = ({Task original, String draftId});

/// Optional capability to drop a task list from the local cache once the user
/// has decided what happens to its tasks. Removing a list never touches the
/// server: it is only used for lists the server no longer has.
abstract interface class TaskCollectionRemover {
  /// Requeue every surviving task and remove the old list in one transaction.
  /// Only a different list in the same account can receive the drafts.
  Future<Result<List<RecoveredTask>>> recoverTaskCollection({
    required TaskCollection removed,
    required TaskCollection target,
  });

  /// Removes the list and any tasks still stored under it.
  Future<Result<void>> removeTaskCollection(String collectionId);
}
