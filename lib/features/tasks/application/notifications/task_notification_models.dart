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
    this.scheduleBefore,
  });

  final bool remindersEnabled;
  final Duration dueDateFallbackOffset;
  final Duration dateOnlyDueTime;

  /// Exclusive limit of the device scheduler. Apply it to each alert's
  /// resolved instant, since a reminder can fit even when its deadline cannot.
  final DateTime? scheduleBefore;

  List<TaskNotificationRequest> requestsForTask({
    required Task task,
    required DateTime now,
  }) {
    if (!remindersEnabled) {
      return const [];
    }
    if (task.isCompleted ||
        task.status == TaskStatus.cancelled ||
        task.syncStatus == TaskSyncStatus.pendingDelete) {
      return const [];
    }

    final nowUtc = now.toUtc();
    bool eligible(DateTime time) =>
        time.isAfter(nowUtc) &&
        (scheduleBefore == null || time.isBefore(scheduleBefore!));

    final requests = <TaskNotificationRequest>[];
    final reminderAt = task.reminderAt?.toUtc();
    final dueAt = _dueScheduledTimeForTask(task);

    if (reminderAt != null && eligible(reminderAt)) {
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
        eligible(dueAt) &&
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
    if (task.dueIsDateOnly) {
      // A calendar day has no zone: notify at [dateOnlyDueTime] on that day in
      // the device's own zone (9am in Perth, not 9am UTC).
      return DateTime(
        dueUtc.year,
        dueUtc.month,
        dueUtc.day,
        dateOnlyDueTime.inHours,
        dateOnlyDueTime.inMinutes % 60,
      ).toUtc();
    }

    return dueUtc.subtract(dueDateFallbackOffset);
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
