import 'package:orlin_tasks/features/tasks/domain/task.dart';

class TaskNotificationRequest {
  const TaskNotificationRequest({
    required this.id,
    required this.taskLocalId,
    required this.title,
    required this.body,
    required this.scheduledAt,
    required this.payload,
  });

  final int id;
  final String taskLocalId;
  final String title;
  final String body;
  final DateTime scheduledAt;
  final String payload;
}

const todayOverdueNotificationPayload = 'today:overdue';

class TaskOverdueSummaryNotification {
  const TaskOverdueSummaryNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.payload,
  });

  final int id;
  final String title;
  final String body;
  final String payload;
}

enum TaskNotificationKind { due, reminder }

class TaskNotificationRules {
  const TaskNotificationRules({
    this.remindersEnabled = true,
    this.dueDateFallbackOffset = Duration.zero,
    this.dateOnlyDueTime = const Duration(hours: 9),
  });

  final bool remindersEnabled;
  final Duration dueDateFallbackOffset;
  final Duration dateOnlyDueTime;

  List<TaskNotificationRequest> requestsForTask({
    required Task task,
    required DateTime now,
  }) {
    if (!remindersEnabled) {
      return const [];
    }
    if (task.isCompleted || task.syncStatus == TaskSyncStatus.pendingDelete) {
      return const [];
    }

    final nowUtc = now.toUtc();
    final requests = <TaskNotificationRequest>[];
    final reminderAt = task.reminderAt?.toUtc();
    final dueAt = _dueScheduledTimeForTask(task);

    if (reminderAt != null && reminderAt.isAfter(nowUtc)) {
      requests.add(
        _request(
          task: task,
          kind: TaskNotificationKind.reminder,
          body: 'Task reminder',
          scheduledAt: reminderAt,
        ),
      );
    }

    if (dueAt != null &&
        dueAt.isAfter(nowUtc) &&
        !requests.any(
          (request) => request.scheduledAt.isAtSameMomentAs(dueAt),
        )) {
      requests.add(
        _request(
          task: task,
          kind: TaskNotificationKind.due,
          body: 'Task due',
          scheduledAt: dueAt,
        ),
      );
    }

    requests.sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
    return requests;
  }

  TaskNotificationRequest? requestForTask({
    required Task task,
    required DateTime now,
  }) {
    final requests = requestsForTask(task: task, now: now);
    if (requests.isEmpty) {
      return null;
    }
    return requests.first;
  }

  TaskNotificationRequest _request({
    required Task task,
    required TaskNotificationKind kind,
    required String body,
    required DateTime scheduledAt,
  }) {
    return TaskNotificationRequest(
      id: stableNotificationId(notificationKey(task.localId, kind)),
      taskLocalId: task.localId,
      title: task.title,
      body: body,
      scheduledAt: scheduledAt.toUtc(),
      payload: 'task:${task.localId}',
    );
  }

  DateTime? _dueScheduledTimeForTask(Task task) {
    final dueAt = task.dueAt;
    if (dueAt == null) {
      return null;
    }

    final dueUtc = dueAt.toUtc();
    if (_looksLikeDateOnlyDueTime(dueUtc)) {
      return DateTime.utc(
        dueUtc.year,
        dueUtc.month,
        dueUtc.day,
      ).add(dateOnlyDueTime);
    }

    return dueUtc.subtract(dueDateFallbackOffset);
  }

  bool _looksLikeDateOnlyDueTime(DateTime value) {
    return value.hour == 0 &&
        value.minute == 0 &&
        value.second == 0 &&
        value.millisecond == 0 &&
        value.microsecond == 0;
  }
}

String notificationKey(String localId, TaskNotificationKind kind) {
  return '$localId:${kind.name}';
}

int stableNotificationId(String localId) {
  const fnvPrime = 16777619;
  const offsetBasis = 2166136261;
  var hash = offsetBasis;
  for (final codeUnit in localId.codeUnits) {
    hash ^= codeUnit;
    hash = (hash * fnvPrime) & 0x7fffffff;
  }
  return hash == 0 ? 1 : hash;
}
