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
  group('reminder budget', () {
    final start = DateTime.utc(2026, 6, 25, 8);

    List<Task> hourlyTasks(int count) => [
      for (var index = 0; index < count; index++)
        _task(
          localId: 'budget-$index',
          reminderAt: start.add(Duration(hours: index + 1)),
        ),
    ];

    test('schedules only the soonest reminders up to the budget', () async {
      final gateway = _RecordingNotificationGateway();
      final repository = NotificationReconcilingTaskRepository(
        delegate: _MemoryTaskRepository(),
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: _FixedClock(start),
        ),
      );

      // Out of order, so the budget sorts by time rather than list order.
      await repository.saveRemoteSnapshot(
        collections: const [],
        tasks: hourlyTasks(70).reversed.toList(),
      );

      expect(
        gateway.scheduled.length,
        TaskNotificationService.defaultMaxScheduledReminders,
      );
      expect(gateway.scheduled.map((request) => request.taskLocalId).toSet(), {
        for (var index = 0; index < 60; index++) 'budget-$index',
      });
    });

    test('completing a task frees its slot for the next reminder', () async {
      final gateway = _RecordingNotificationGateway();
      final repository = NotificationReconcilingTaskRepository(
        delegate: _MemoryTaskRepository(),
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: _FixedClock(start),
          maxScheduledReminders: 3,
        ),
      );
      final tasks = hourlyTasks(5);
      await repository.saveRemoteSnapshot(collections: const [], tasks: tasks);
      expect(gateway.scheduled.map((request) => request.taskLocalId), [
        'budget-0',
        'budget-1',
        'budget-2',
      ]);
      gateway.scheduled.clear();
      gateway.cancelled.clear();

      await repository.updateTask(
        tasks.first.copyWith(status: TaskStatus.completed),
      );

      // The completed task is withdrawn and only the next one is added; the
      // others are left alone.
      expect(gateway.scheduled.map((request) => request.taskLocalId), [
        'budget-3',
      ]);
      expect(
        gateway.cancelled.toSet(),
        notificationIdsForTask('budget-0').toSet(),
      );
    });

    test('clearing the last alert withdraws it and refills its slot', () async {
      final gateway = _RecordingNotificationGateway();
      final repository = NotificationReconcilingTaskRepository(
        delegate: _MemoryTaskRepository(),
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: _FixedClock(start),
          maxScheduledReminders: 1,
        ),
      );
      final tasks = hourlyTasks(2);
      await repository.saveRemoteSnapshot(collections: const [], tasks: tasks);
      final original = gateway.scheduled.single;
      gateway.scheduled.clear();
      gateway.cancelled.clear();

      await repository.updateTask(tasks.first.copyWith(clearReminderAt: true));

      expect(gateway.cancelled, contains(original.id));
      expect(gateway.scheduled.single.taskLocalId, tasks.last.localId);
    });

    test('a first sync after restart can clear both alerts', () async {
      final gateway = _RecordingNotificationGateway();
      final delegate = _MemoryTaskRepository();
      final task = hourlyTasks(1).single
          .copyWith(dueAt: start.add(const Duration(hours: 2)));
      await delegate.createTask(task);
      final repository = NotificationReconcilingTaskRepository(
        delegate: delegate,
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: _FixedClock(start),
        ),
      );

      await repository.saveRemoteSnapshot(
        collections: const [],
        tasks: [
          task.copyWith(clearDueAt: true, clearReminderAt: true),
          _task(localId: 'new-unscheduled'),
        ],
      );

      expect(gateway.cancelled, notificationIdsForTask(task.localId));
      expect(gateway.scheduled, isEmpty);
    });

    for (final beforeReminder in [true, false]) {
      test(
        beforeReminder
            ? 'G06 rename before the reminder replaces both pending titles'
            : 'G06 rename after the reminder only reschedules the deadline',
        () async {
          final gateway = _RecordingNotificationGateway();
          final clock = _MutableClock(start);
          final repository = NotificationReconcilingTaskRepository(
            delegate: _MemoryTaskRepository(),
            notificationService: TaskNotificationService(
              gateway: gateway,
              rules: const TaskNotificationRules(),
              clock: clock,
            ),
          );
          final task = _task(
            dueAt: start.add(const Duration(hours: 1)),
            reminderAt: start.add(const Duration(minutes: 45)),
          ).copyWith(title: 'G06', recurrenceRule: 'FREQ=DAILY');
          await repository.saveRemoteSnapshot(
            collections: const [],
            tasks: [task],
          );
          expect(gateway.scheduled.map((request) => request.scheduledAt), [
            task.reminderAt,
            task.dueAt,
          ]);
          final originals = gateway.scheduled.toList();
          gateway.scheduled.clear();
          gateway.cancelled.clear();
          clock.value = start.add(Duration(minutes: beforeReminder ? 44 : 46));
          final renamed = task.copyWith(title: 'G06 renamed');
          await repository.saveRemoteSnapshot(
            collections: const [],
            tasks: [renamed],
          );
          final replaced = beforeReminder ? originals : [originals.last];
          expect(gateway.cancelled, containsAll(replaced.map((r) => r.id)));
          expect(
            gateway.scheduled.map((r) => (r.id, r.scheduledAt, r.title)),
            replaced.map((r) => (r.id, r.scheduledAt, renamed.title)),
          );
          gateway.scheduled.clear();
          gateway.cancelled.clear();
          await repository.saveRemoteSnapshot(
            collections: const [],
            tasks: [renamed],
          );
          expect(gateway.scheduled, isEmpty);
          expect(gateway.cancelled, isEmpty);
        },
      );
    }

    test('bulk delete cancels only after commit and refills once', () async {
      final gateway = _RecordingNotificationGateway();
      final delegate = _BatchTaskRepository();
      final repository = NotificationReconcilingTaskRepository(
        delegate: delegate,
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: _FixedClock(start),
          maxScheduledReminders: 3,
        ),
      );
      final tasks = hourlyTasks(5);
      await repository.saveRemoteSnapshot(collections: const [], tasks: tasks);
      gateway.scheduled.clear();
      gateway.cancelled.clear();
      delegate.loads = 0;

      final rejected = await repository.deleteTasks([tasks[0], _task()]);
      expect(rejected, isA<Failure<void>>());
      expect(gateway.cancelled, isEmpty);
      expect(gateway.scheduled, isEmpty);
      expect(delegate.loads, 0);

      final result = await repository.deleteTasks([tasks[0], tasks[1]]);
      expect(result, isA<Success<void>>());
      expect(delegate.loads, 1);
      expect(gateway.cancelled, [
        ...notificationIdsForTask('budget-0'),
        ...notificationIdsForTask('budget-1'),
      ]);
      expect(gateway.scheduled.map((request) => request.taskLocalId), [
        'budget-3',
        'budget-4',
      ]);
    });

    group('upload acknowledgements', () {
      final submitted = hourlyTasks(1).single.copyWith(
        remoteUri: Uri.parse('https://example.test/a.ics'),
        syncStatus: TaskSyncStatus.pendingUpdate,
      );
      final uploaded = submitted.copyWith(
        etag: '"v2"',
        syncStatus: TaskSyncStatus.synced,
      );
      late _RecordingNotificationGateway gateway;
      late _MemoryTaskRepository delegate;
      late NotificationReconcilingTaskRepository repository;

      setUp(() async {
        gateway = _RecordingNotificationGateway();
        delegate = _MemoryTaskRepository();
        repository = NotificationReconcilingTaskRepository(
          delegate: delegate,
          notificationService: TaskNotificationService(
            gateway: gateway,
            rules: const TaskNotificationRules(),
            clock: _FixedClock(start),
          ),
        );
        await repository.updateTask(submitted);
        expect(gateway.scheduled, hasLength(1));
        gateway.scheduled.clear();
        gateway.cancelled.clear();
        delegate.loads = 0;
      });

      test('a new ETag alone skips the second budget pass', () async {
        final result = await repository.applyUploadedTask(
          submitted: submitted,
          uploaded: uploaded,
        );
        expect(result, isA<Success<Task>>());
        expect(delegate._tasks[submitted.localId]?.etag, uploaded.etag);
        expect(delegate.loads, 0);
        expect(gateway.scheduled, isEmpty);
        expect(gateway.cancelled, isEmpty);
      });

      test('a server-adjusted reminder is rescheduled', () async {
        final later = start.add(const Duration(hours: 2));
        await repository.applyUploadedTask(
          submitted: submitted,
          uploaded: uploaded.copyWith(reminderAt: later),
        );
        expect(gateway.scheduled.single.scheduledAt, later);
      });

      test('a create retaining its draft ID still reconciles', () async {
        final draft = hourlyTasks(1).single
            .copyWith(syncStatus: TaskSyncStatus.pendingCreate);
        await delegate.createTask(draft);
        await repository.applyUploadedTask(
          submitted: draft,
          uploaded: uploaded,
        );
        expect(delegate.loads, 1);
        expect(gateway.scheduled.single.taskLocalId, submitted.localId);
      });

      test(
        'a rekey withdraws the old alerts and schedules the new ID',
        () async {
          await repository.applyUploadedTask(
            submitted: submitted,
            uploaded: uploaded.copyWith(localId: 'server-id'),
          );
          expect(
            gateway.cancelled,
            containsAll(notificationIdsForTask(submitted.localId)),
          );
          expect(gateway.scheduled.single.taskLocalId, 'server-id');
        },
      );

      test('a concurrent deletion still cancels the reminder', () async {
        delegate.savedOnUpload = submitted.copyWith(
          syncStatus: TaskSyncStatus.pendingDelete,
        );
        await repository.applyUploadedTask(
          submitted: submitted,
          uploaded: uploaded,
        );
        expect(
          gateway.cancelled,
          containsAll(notificationIdsForTask(submitted.localId)),
        );
        expect(gateway.scheduled, isEmpty);
      });

      test('a concurrent edit uses the committed reminder time', () async {
        final later = start.add(const Duration(hours: 3));
        delegate.savedOnUpload = submitted.copyWith(reminderAt: later);
        await repository.applyUploadedTask(
          submitted: submitted,
          uploaded: uploaded,
        );
        expect(gateway.scheduled.single.scheduledAt, later);
      });
    });

    test('a late delete cannot cancel a replacement reminder', () async {
      final gateway = _RecordingNotificationGateway();
      final repository = NotificationReconcilingTaskRepository(
        delegate: _MemoryTaskRepository(),
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: _FixedClock(start),
        ),
      );
      final replacement = hourlyTasks(1).single;
      await repository.createTask(replacement);
      expect(gateway.scheduled, isNotEmpty);
      gateway.cancelled.clear();
      final result = await repository.removeTask(
        replacement.localId,
        expected: replacement.copyWith(
          syncStatus: TaskSyncStatus.pendingDelete,
        ),
      );
      expect(result, isA<Failure<void>>());
      expect(gateway.cancelled, isEmpty);
    });

    test('an unrelated edit touches only the edited task', () async {
      final gateway = _RecordingNotificationGateway();
      final repository = NotificationReconcilingTaskRepository(
        delegate: _MemoryTaskRepository(),
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: _FixedClock(start),
        ),
      );
      final tasks = hourlyTasks(5);
      await repository.saveRemoteSnapshot(collections: const [], tasks: tasks);
      gateway.scheduled.clear();
      gateway.cancelled.clear();

      await repository.updateTask(tasks[2].copyWith(title: 'Renamed'));

      expect(gateway.scheduled.map((request) => request.taskLocalId), [
        'budget-2',
      ]);
      expect(
        gateway.cancelled.toSet(),
        notificationIdsForTask('budget-2').toSet(),
      );
    });

    test('a fired reminder is never withdrawn by a later pass', () async {
      final gateway = _RecordingNotificationGateway();
      final clock = _MutableClock(start);
      final repository = NotificationReconcilingTaskRepository(
        delegate: _MemoryTaskRepository(),
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: const TaskNotificationRules(),
          clock: clock,
          maxScheduledReminders: 2,
        ),
      );
      final tasks = hourlyTasks(3);
      await repository.saveRemoteSnapshot(collections: const [], tasks: tasks);
      gateway.scheduled.clear();
      gateway.cancelled.clear();

      // The first reminder fires; the next pass refills its slot without
      // cancelling it (which would clear it from the notification centre).
      clock.value = start.add(const Duration(hours: 1, minutes: 30));
      await repository.createTask(_task(localId: 'later'));

      expect(gateway.scheduled.map((request) => request.taskLocalId), [
        'budget-2',
      ]);
      expect(
        gateway.cancelled.toSet().intersection(
          notificationIdsForTask('budget-0').toSet(),
        ),
        isEmpty,
      );
    });
  });

  test(
    'schedules, reschedules and cancels notifications after task CRUD',
    () async {
      final delegate = _BatchTaskRepository();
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

      gateway.cancelled.clear();
      expect(await repository.deleteTask(task.localId), isA<Success<void>>());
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

  group('Windows notification date limit', () {
    late _RecordingNotificationGateway gateway;
    late NotificationReconcilingTaskRepository repository;
    final january = _task(
      localId: 'E07-Jan',
      dueAt: DateTime.utc(2040, 1, 19, 22),
    ).copyWith(recurrenceRule: 'FREQ=DAILY');

    setUp(() {
      gateway = _RecordingNotificationGateway();
      repository = NotificationReconcilingTaskRepository(
        delegate: _MemoryTaskRepository(),
        notificationService: TaskNotificationService(
          gateway: gateway,
          rules: TaskNotificationRules(
            scheduleBefore: DateTime.utc(2038, 1, 19, 3, 14, 8),
          ),
          clock: _FixedClock(DateTime.utc(2026, 12, 23, 12, 37)),
        ),
      );
    });

    test('sync keeps both E07 series and schedules nearby alerts', () async {
      final july = _task(
        localId: 'E07-Jul',
        dueAt: DateTime.utc(2040, 7, 19, 23),
      ).copyWith(recurrenceRule: 'FREQ=DAILY');
      final snapshot = await repository.saveRemoteSnapshot(
        collections: const [],
        tasks: [
          january,
          _task(
            localId: 'E05',
            dueAt: DateTime.utc(2026, 12, 24),
            reminderAt: DateTime.utc(2026, 12, 24),
          ).copyWith(dueIsDateOnly: true),
          july,
          _task(
            localId: 'E06',
            dueAt: DateTime.utc(2026, 12, 24, 3, 15),
            reminderAt: DateTime.utc(2026, 12, 24, 3),
          ),
        ],
      );

      expect(snapshot, isA<Success<TaskSnapshotResult>>());
      final saved = (await repository.loadTasks() as Success<List<Task>>).value;
      for (final series in [january, july]) {
        final task = saved.singleWhere((t) => t.localId == series.localId);
        expect(task.dueAt, series.dueAt);
        expect(task.recurrenceRule, 'FREQ=DAILY');
      }
      expect(
        gateway.scheduled.map((r) => (r.taskLocalId, r.scheduledAt)).toSet(),
        {
          ('E05', DateTime.utc(2026, 12, 24)),
          ('E05', DateTime(2026, 12, 24, 9).toUtc()),
          ('E06', DateTime.utc(2026, 12, 24, 3)),
          ('E06', DateTime.utc(2026, 12, 24, 3, 15)),
        },
      );
    });

    test('date edits across the limit cancel and restore the alert', () async {
      final near = january.copyWith(dueAt: DateTime.utc(2027, 1, 19, 22));
      await repository.createTask(near);
      expect(gateway.scheduled.single.scheduledAt, near.dueAt);
      gateway.scheduled.clear();
      gateway.cancelled.clear();

      await repository.updateTask(january);
      expect(gateway.scheduled, isEmpty);
      expect(
        gateway.cancelled,
        containsAll(notificationIdsForTask(near.localId)),
      );

      await repository.updateTask(near);
      expect(gateway.scheduled.single.scheduledAt, near.dueAt);
    });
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

class _MutableClock implements Clock {
  _MutableClock(this.value);

  DateTime value;

  @override
  DateTime now() => value;
}

class _FixedClock implements Clock {
  const _FixedClock(this.value);

  final DateTime value;

  @override
  DateTime now() => value;
}

class _BatchTaskRepository extends _MemoryTaskRepository
    implements TaskBatchDeleter {
  @override
  Future<Result<void>> deleteTasks(List<Task> tasks) async {
    if (tasks.any((task) => !_tasks.containsKey(task.localId))) {
      return const Failure(
        AppError(code: AppErrorCode.syncConflict, message: 'Missing task.'),
      );
    }
    for (final task in tasks) {
      _tasks.remove(task.localId);
    }
    return const Success(null);
  }
}

class _MemoryTaskRepository implements TaskRepository {
  final _tasks = <String, Task>{};
  int loads = 0;
  Task? savedOnUpload;

  @override
  Stream<List<Task>> watchTasks() {
    return const Stream.empty();
  }

  @override
  Future<Result<List<Task>>> loadTasks() async {
    loads++;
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
  Future<Result<TaskSnapshotResult>> saveRemoteSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  }) async {
    _tasks
      ..clear()
      ..addEntries(tasks.map((task) => MapEntry(task.localId, task)));
    return const Success(TaskSnapshotResult());
  }

  @override
  Future<Result<void>> applyCollectionSyncStatus(
    TaskCollection submitted,
    TaskCollectionMetadataSyncStatus status,
  ) async => const Success(null);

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
  Future<Result<Task>> applyUploadedTask({
    required Task submitted,
    required Task uploaded,
  }) {
    _tasks.remove(submitted.localId);
    return updateTask(savedOnUpload ?? uploaded);
  }

  @override
  Future<Result<Task>> resolveTaskConflict(
    Task task, {
    required bool keepLocal,
  }) => throw UnimplementedError();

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
  Future<Result<void>> removeTask(String localId, {Task? expected}) async {
    final current = _tasks[localId];
    if (expected != null &&
        current != null &&
        !sameTaskEdit(current, expected)) {
      return const Failure(
        AppError(code: AppErrorCode.localCacheError, message: 'Task changed.'),
      );
    }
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
