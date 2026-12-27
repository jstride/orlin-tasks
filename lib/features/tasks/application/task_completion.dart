import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/completed_occurrence_uid.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_advance.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';

/// Complete the displayed occurrence once. Sync uploads the two saved
/// changes as ordinary edits and never calculates a further occurrence.
Future<Result<Task>> setTaskCompletion(
  TaskRepository repository,
  Task task, {
  required bool completed,
  required DateTime now,
}) async {
  if (task.isCompleted == completed) return Success(task);
  final edit = task.copyWith(
    status: completed ? TaskStatus.completed : TaskStatus.needsAction,
    completedAt: completed ? now : null,
    clearCompletedAt: !completed,
    updatedAt: now,
    clearLastSyncedAt: true,
    syncStatus: task.syncStatusAfterEdit,
  );
  if (task.recurrenceRule == null) {
    if (!canCompleteAsSingleTask(task)) return const Failure(_unsupported);
    return repository.updateTask(edit);
  }
  if (task.conflictDraft != null ||
      task.syncStatus == TaskSyncStatus.syncConflict) {
    return const Failure(
      AppError(
        code: AppErrorCode.syncConflict,
        message: 'Review both versions of this task before completing it.',
      ),
    );
  }
  final Object writer = repository;
  if (writer is! RecurringTaskWriter) return const Failure(_unsupported);
  try {
    if (!completed) {
      // A series exhausted entirely by exclusions has no open master to
      // restore. Check this before saving an edit that cannot be uploaded.
      calendarMasterForWrite(
        edit,
        extraProperties: [],
        localTimeZoneId: detectDeviceTimeZoneId(),
      );
      return await writer.saveOccurrence(
        expected: task,
        series: edit,
        history: null,
      );
    }
    final next = advanceCalendarTask(
      task.copyWith(
        updatedAt: now,
        clearLastSyncedAt: true,
        syncStatus: task.syncStatusAfterEdit,
      ),
    );
    return await writer.saveOccurrence(
      expected: task,
      series: next ?? edit,
      history: next == null ? null : _history(task, now),
    );
  } on FormatException {
    return const Failure(_unsupported);
  } on RangeError {
    return const Failure(_unsupported);
  }
}

const _unsupported = AppError(
  code: AppErrorCode.validationFailed,
  message: 'Orlin cannot safely change this repeat. The task is unchanged.',
);

/// The history resource has its own identity and no live alarms or repeat.
/// It must not inherit the series URI, validator or source calendar. Derive
/// both keys from the series and occurrence, never the time of a tap.
Task _history(Task task, DateTime now) {
  final day = task.dueAt ?? task.repeatStartDate;
  if (day == null) throw const FormatException('Missing occurrence date.');
  final identity = completedOccurrenceIdentity(task, day);
  return Task(
    localId: identity.localId,
    accountId: task.accountId,
    collectionId: task.collectionId,
    uid: identity.uid,
    title: task.title,
    description: task.description,
    priority: task.priority,
    dueAt: task.dueAt,
    dueIsDateOnly: task.dueIsDateOnly,
    status: TaskStatus.completed,
    completedAt: now,
    createdAt: now,
    updatedAt: now,
    syncStatus: TaskSyncStatus.pendingCreate,
  );
}
