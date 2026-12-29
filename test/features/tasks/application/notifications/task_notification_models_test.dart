import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';

void main() {
  test('uses both explicit task reminder and due date time', () {
    final now = DateTime.utc(2026, 6, 25, 8);
    final task = _task(
      dueAt: DateTime.utc(2026, 6, 25, 14),
      reminderAt: DateTime.utc(2026, 6, 25, 9, 30),
    );

    final requests = const TaskNotificationRules().requestsForTask(
      task: task,
      now: now,
    );

    expect(requests.map((request) => request.scheduledAt), [
      DateTime.utc(2026, 6, 25, 9, 30),
      DateTime.utc(2026, 6, 25, 14),
    ]);
    expect(requests.map((request) => request.body), [
      'Task reminder',
      'Task due',
    ]);
    expect(requests.first.title, 'Pay invoice');
    expect(requests.first.payload, 'task:task-1');
    expect(
      requests.map((request) => request.id).toSet(),
      hasLength(requests.length),
    );
  });

  test('uses due date time when no explicit reminder exists', () {
    final task = _task(dueAt: DateTime.utc(2026, 6, 25, 14));

    final request = const TaskNotificationRules().requestForTask(
      task: task,
      now: DateTime.utc(2026, 6, 25, 8),
    );

    expect(request!.scheduledAt, DateTime.utc(2026, 6, 25, 14));
  });

  test('deduplicates reminder and due date at the same instant', () {
    final task = _task(
      dueAt: DateTime.utc(2026, 6, 25, 14),
      reminderAt: DateTime.utc(2026, 6, 25, 14),
    );

    final requests = const TaskNotificationRules().requestsForTask(
      task: task,
      now: DateTime.utc(2026, 6, 25, 8),
    );

    expect(requests, hasLength(1));
    expect(requests.single.body, 'Task reminder');
    expect(requests.single.scheduledAt, DateTime.utc(2026, 6, 25, 14));
  });

  test('uses 09:00 device-local time for date-only due tasks', () {
    final task = _task(dueAt: DateTime.utc(2026, 6, 25), dateOnly: true);

    final request = const TaskNotificationRules().requestForTask(
      task: task,
      now: DateTime.utc(2026, 6, 24, 8),
    );

    // A calendar day has no zone: 9am on the 25th where the device is, not 9am
    // UTC (which is 5pm in Perth).
    expect(request!.scheduledAt, DateTime(2026, 6, 25, 9).toUtc());
  });

  test('a timed due at 00:00 UTC is not treated as date-only', () {
    // 8am in Perth is exactly midnight UTC; only the flag says it is a date.
    final task = _task(dueAt: DateTime.utc(2026, 6, 25));

    final request = const TaskNotificationRules().requestForTask(
      task: task,
      now: DateTime.utc(2026, 6, 24, 8),
    );

    expect(request!.scheduledAt, DateTime.utc(2026, 6, 25));
  });

  test('skips overdue, completed, cancelled and pending-delete tasks', () {
    final rules = const TaskNotificationRules();
    final now = DateTime.utc(2026, 6, 25, 12);

    expect(
      rules.requestForTask(
        task: _task(reminderAt: DateTime.utc(2026, 6, 25, 11)),
        now: now,
      ),
      isNull,
    );
    expect(
      rules.requestForTask(
        task: _task(
          reminderAt: DateTime.utc(2026, 6, 25, 13),
          status: TaskStatus.completed,
        ),
        now: now,
      ),
      isNull,
    );
    expect(
      rules.requestForTask(
        task: _task(
          reminderAt: DateTime.utc(2026, 6, 25, 13),
          dueAt: DateTime.utc(2026, 6, 25, 14),
          status: TaskStatus.cancelled,
        ),
        now: now,
      ),
      isNull,
    );
    expect(
      rules.requestForTask(
        task: _task(
          reminderAt: DateTime.utc(2026, 6, 25, 13),
          syncStatus: TaskSyncStatus.pendingDelete,
        ),
        now: now,
      ),
      isNull,
    );
  });

  test('notification IDs are stable and positive', () {
    final first = stableNotificationId('account-1/tasks/task-1.ics');
    final second = stableNotificationId('account-1/tasks/task-1.ics');
    final other = stableNotificationId('account-1/tasks/task-2.ics');

    expect(first, second);
    expect(first, isPositive);
    expect(first, isNot(other));
  });
}

Task _task({
  DateTime? dueAt,
  bool dateOnly = false,
  DateTime? reminderAt,
  TaskStatus status = TaskStatus.needsAction,
  TaskSyncStatus syncStatus = TaskSyncStatus.synced,
}) {
  final now = DateTime.utc(2026, 6, 25, 8);
  return Task(
    localId: 'task-1',
    accountId: 'account-1',
    collectionId: 'collection-1',
    uid: 'uid-1',
    title: 'Pay invoice',
    status: status,
    dueAt: dueAt,
    dueIsDateOnly: dateOnly,
    reminderAt: reminderAt,
    createdAt: now,
    updatedAt: now,
    syncStatus: syncStatus,
  );
}
