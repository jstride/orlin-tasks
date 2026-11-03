import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/time/clock.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/notification_reconciling_task_repository.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';

void main() {
  test(
    'schedules, reschedules and cancels notifications after task CRUD',
    () async {
      final delegate = _MemoryTaskRepository();
      final gateway = _RecordingNotificationGateway();
      final repository = NotificationReconcilingTaskRepository(
        delegate: delegate,
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: _FixedClock(DateTime.utc(2026, 6, 25, 8)),
        ),
      );

      final task = _task(reminderAt: DateTime.utc(2026, 6, 25, 9));
      final create = await repository.createTask(task);
      expect(create, isA<Success<Task>>());
      expect(
        gateway.scheduled.single.scheduledAt,
        DateTime.utc(2026, 6, 25, 9),
      );

      final updatedTask = task.copyWith(
        reminderAt: DateTime.utc(2026, 6, 25, 10),
      );
      await repository.updateTask(updatedTask);
      expect(gateway.scheduled.last.scheduledAt, DateTime.utc(2026, 6, 25, 10));
      expect(gateway.scheduled.last.id, gateway.scheduled.first.id);
      expect(
        gateway.cancelled,
        containsAll(notificationIdsForTask(task.localId)),
      );

      await repository.deleteTask(task.localId);
      expect(
        gateway.cancelled,
        containsAll(notificationIdsForTask(task.localId)),
      );
    },
  );

  test('schedules distinct due and reminder notifications', () async {
    final delegate = _MemoryTaskRepository();
    final gateway = _RecordingNotificationGateway();
    final repository = NotificationReconcilingTaskRepository(
      delegate: delegate,
      notificationService: TaskNotificationService(
        gateway: gateway,
        rules: const TaskNotificationRules(),
        clock: _FixedClock(DateTime.utc(2026, 6, 25, 8)),
      ),
    );

    final task = _task(
      dueAt: DateTime.utc(2026, 6, 25, 14),
      reminderAt: DateTime.utc(2026, 6, 25, 9),
    );

    await repository.createTask(task);

    expect(gateway.scheduled.map((request) => request.scheduledAt), [
      DateTime.utc(2026, 6, 25, 9),
      DateTime.utc(2026, 6, 25, 14),
    ]);
    expect(gateway.scheduled.map((request) => request.body), [
      'Task reminder',
      'Task due',
    ]);
  });

  test('rebuilds scheduled notifications after a sync snapshot', () async {
    final delegate = _MemoryTaskRepository();
    final gateway = _RecordingNotificationGateway();
    final repository = NotificationReconcilingTaskRepository(
      delegate: delegate,
      notificationService: TaskNotificationService(
        gateway: gateway,
        rules: const TaskNotificationRules(),
        clock: _FixedClock(DateTime.utc(2026, 6, 25, 8)),
      ),
    );

    final snapshot = await repository.saveRemoteSnapshot(
      collections: const [],
      tasks: [
        _task(localId: 'remote-1', reminderAt: DateTime.utc(2026, 6, 25, 9)),
        _task(localId: 'remote-2', status: TaskStatus.completed),
      ],
    );

    expect(snapshot, isA<Success<void>>());
    expect(gateway.scheduled.map((request) => request.taskLocalId), [
      'remote-1',
    ]);
    expect(gateway.cancelled, containsAll(notificationIdsForTask('remote-2')));
  });

  test('cancels notifications for tasks removed by a sync snapshot', () async {
    final delegate = _MemoryTaskRepository();
    final gateway = _RecordingNotificationGateway();
    final repository = NotificationReconcilingTaskRepository(
      delegate: delegate,
      notificationService: TaskNotificationService(
        gateway: gateway,
        rules: const TaskNotificationRules(),
        clock: _FixedClock(DateTime.utc(2026, 6, 25, 8)),
      ),
    );
    await delegate.createTask(
      _task(localId: 'stale-1', reminderAt: DateTime.utc(2026, 6, 25, 9)),
    );

    final snapshot = await repository.saveRemoteSnapshot(
      collections: const [],
      tasks: const [],
    );

    expect(snapshot, isA<Success<void>>());
    expect(gateway.cancelled, notificationIdsForTask('stale-1'));
  });

  test(
    'does not surface user feedback when background notification sync fails',
    () async {
      final delegate = _MemoryTaskRepository();
      final gateway = _FailingNotificationGateway();
      final feedback = <String>[];
      final repository = NotificationReconcilingTaskRepository(
        delegate: delegate,
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: _FixedClock(DateTime.utc(2026, 6, 25, 8)),
          onFailure: feedback.add,
        ),
      );

      final result = await repository.updateTask(
        _task(reminderAt: DateTime.utc(2026, 6, 25, 9)),
      );

      expect(result, isA<Success<Task>>());
      expect(feedback, isEmpty);
    },
  );
}

class _RecordingNotificationGateway implements TaskNotificationGateway {
  final scheduled = <TaskNotificationRequest>[];
  final cancelled = <int>[];

  @override
  Future<Result<void>> prepareForReminders() async {
    return const Success(null);
  }

  @override
  Future<Result<void>> requestPermissionIfNeeded() async {
    return const Success(null);
  }

  @override
  Future<Result<void>> schedule(
    TaskNotificationRequest request, {
    bool verifyPending = true,
  }) async {
    scheduled.add(request);
    return const Success(null);
  }

  @override
  Future<Result<void>> showOverdueSummaryNotification(
    TaskOverdueSummaryNotification notification,
  ) async {
    return const Success(null);
  }

  @override
  Future<Result<void>> showTestNotification() async {
    return const Success(null);
  }

  @override
  Future<Result<void>> cancel(int id) async {
    cancelled.add(id);
    return const Success(null);
  }

  @override
  Future<Result<void>> cancelAllPending() async {
    return const Success(null);
  }
}

class _FailingNotificationGateway implements TaskNotificationGateway {
  @override
  Future<Result<void>> prepareForReminders() async {
    return const Failure(
      AppError(
        code: AppErrorCode.unknown,
        message: 'Could not initialise notifications.',
      ),
    );
  }

  @override
  Future<Result<void>> requestPermissionIfNeeded() async {
    return const Failure(
      AppError(
        code: AppErrorCode.unknown,
        message: 'Could not initialise notifications.',
      ),
    );
  }

  @override
  Future<Result<void>> schedule(
    TaskNotificationRequest request, {
    bool verifyPending = true,
  }) async {
    return const Failure(
      AppError(
        code: AppErrorCode.unknown,
        message: 'Could not schedule the reminder.',
      ),
    );
  }

  @override
  Future<Result<void>> showOverdueSummaryNotification(
    TaskOverdueSummaryNotification notification,
  ) async {
    return const Failure(
      AppError(
        code: AppErrorCode.unknown,
        message: 'Could not show overdue task summary.',
      ),
    );
  }

  @override
  Future<Result<void>> showTestNotification() async {
    return const Failure(
      AppError(
        code: AppErrorCode.unknown,
        message: 'Could not send the test notification.',
      ),
    );
  }

  @override
  Future<Result<void>> cancel(int id) async {
    return const Failure(
      AppError(
        code: AppErrorCode.unknown,
        message: 'Could not cancel the reminder.',
      ),
    );
  }

  @override
  Future<Result<void>> cancelAllPending() async {
    return const Failure(
      AppError(
        code: AppErrorCode.unknown,
        message: 'Could not cancel scheduled reminders.',
      ),
    );
  }
}

class _FixedClock implements Clock {
  const _FixedClock(this.value);

  final DateTime value;

  @override
  DateTime now() => value;
}

class _MemoryTaskRepository implements TaskRepository {
  final _tasks = <String, Task>{};

  @override
  Stream<List<Task>> watchTasks() {
    return const Stream.empty();
  }

  @override
  Future<Result<List<Task>>> loadTasks() async {
    return Success(_tasks.values.toList(growable: false));
  }

  @override
  Future<Result<List<Task>>> loadPendingSyncTasks() async {
    return const Success([]);
  }

  @override
  Future<Result<List<TaskCollection>>> loadPendingSyncCollections() async {
    return const Success([]);
  }

  @override
  Future<Result<List<TaskCollection>>> loadTaskCollections(
    String accountId,
  ) async {
    return const Success([]);
  }

  @override
  Future<Result<void>> saveRemoteSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  }) async {
    _tasks
      ..clear()
      ..addEntries(tasks.map((task) => MapEntry(task.localId, task)));
    return const Success(null);
  }

  @override
  Future<Result<TaskCollection>> saveTaskCollection(
    TaskCollection collection,
  ) async {
    return Success(collection);
  }

  @override
  Future<Result<Task>> createTask(Task task) async {
    _tasks[task.localId] = task;
    return Success(task);
  }

  @override
  Future<Result<Task>> updateTask(Task task) async {
    _tasks[task.localId] = task;
    return Success(task);
  }

  @override
  Future<Result<void>> deleteTask(String localId) async {
    _tasks.remove(localId);
    return const Success(null);
  }

  @override
  Future<Result<void>> removeTask(String localId) async {
    _tasks.remove(localId);
    return const Success(null);
  }
}

Task _task({
  String localId = 'task-1',
  DateTime? dueAt,
  DateTime? reminderAt,
  TaskStatus status = TaskStatus.needsAction,
}) {
  final now = DateTime.utc(2026, 6, 25, 8);
  return Task(
    localId: localId,
    accountId: 'account-1',
    collectionId: 'collection-1',
    uid: 'uid-$localId',
    title: 'Pay invoice',
    status: status,
    dueAt: dueAt,
    reminderAt: reminderAt,
    createdAt: now,
    updatedAt: now,
    syncStatus: TaskSyncStatus.synced,
  );
}

List<int> notificationIdsForTask(String localId) {
  return [
    stableNotificationId(localId),
    for (final kind in TaskNotificationKind.values)
      stableNotificationId(notificationKey(localId, kind)),
  ];
}
