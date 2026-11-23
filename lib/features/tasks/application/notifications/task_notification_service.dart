import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:orlin_tasks/app/settings/notification_preferences.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/time/clock.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/notifications/flutter_local_task_notification_gateway.dart';

final taskNotificationActivationPayloadProvider =
    NotifierProvider<TaskNotificationActivationPayloadController, String?>(
      TaskNotificationActivationPayloadController.new,
    );

class TaskNotificationActivationPayloadController extends Notifier<String?> {
  @override
  String? build() => null;

  void activate(String payload) {
    state = payload;
  }

  void clear() {
    state = null;
  }
}

final taskNotificationFeedbackProvider =
    NotifierProvider<TaskNotificationFeedbackController, String?>(
      TaskNotificationFeedbackController.new,
    );

class TaskNotificationFeedbackController extends Notifier<String?> {
  @override
  String? build() => null;

  void show(String message) {
    state = message;
  }

  void clear() {
    state = null;
  }
}

final taskNotificationServiceProvider = Provider<TaskNotificationService>((
  ref,
) {
  final preferences =
      ref.watch(notificationPreferencesControllerProvider).value ??
      const NotificationPreferences();
  return TaskNotificationService(
    gateway: FlutterLocalTaskNotificationGateway(
      onActivation: (payload) {
        ref
            .read(taskNotificationActivationPayloadProvider.notifier)
            .activate(payload);
      },
    ),
    rules: TaskNotificationRules(
      remindersEnabled: preferences.remindersEnabled,
      dueDateFallbackOffset: preferences.dueDateReminderTiming.offset,
    ),
    clock: const SystemClock(),
    onFailure: (message) {
      ref.read(taskNotificationFeedbackProvider.notifier).show(message);
    },
  );
});

abstract interface class TaskNotificationGateway {
  Future<Result<void>> prepareForReminders();

  Future<Result<void>> requestPermissionIfNeeded();

  Future<Result<void>> schedule(
    TaskNotificationRequest request, {
    bool verifyPending = true,
  });

  Future<Result<void>> showOverdueSummaryNotification(
    TaskOverdueSummaryNotification notification,
  );

  Future<Result<void>> showTestNotification();

  Future<Result<void>> cancel(int id);

  Future<Result<void>> cancelAllPending();
}

class NoopTaskNotificationGateway implements TaskNotificationGateway {
  const NoopTaskNotificationGateway();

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
    return const Success(null);
  }

  @override
  Future<Result<void>> cancelAllPending() async {
    return const Success(null);
  }
}

class TaskNotificationService {
  const TaskNotificationService({
    required this.gateway,
    required this.rules,
    required this.clock,
    this.onFailure,
  });

  final TaskNotificationGateway gateway;
  final TaskNotificationRules rules;
  final Clock clock;
  final ValueChanged<String>? onFailure;
  static final _log = appLogger('notifications');

  Future<Result<void>> reconcileTask(Task task) async {
    return reconcileTaskWithFeedback(task, showUserFeedback: true);
  }

  Future<Result<void>> requestPermission() async {
    final permission = await gateway.requestPermissionIfNeeded();
    if (permission case Failure(:final error)) {
      _log.warning(
        'Notification permission request failed message=${error.message}',
      );
      onFailure?.call(
        error.code == AppErrorCode.validationFailed
            ? error.message
            : 'Could not prepare notifications. Please try again.',
      );
      return Failure(error);
    }
    return const Success(null);
  }

  Future<Result<void>> prepareForReminders() async {
    final prepared = await gateway.prepareForReminders();
    if (prepared case Failure(:final error)) {
      _log.warning('Notification preparation failed message=${error.message}');
      return Failure(error);
    }
    _log.info('Notification gateway prepared for reminders');
    return const Success(null);
  }

  Future<Result<void>> showTestNotification() async {
    final permission = await gateway.requestPermissionIfNeeded();
    if (permission case Failure(:final error)) {
      _log.warning(
        'Notification permission request failed message=${error.message}',
      );
      onFailure?.call(
        error.code == AppErrorCode.validationFailed
            ? error.message
            : 'Could not prepare notifications. Please try again.',
      );
      return Failure(error);
    }

    final result = await gateway.showTestNotification();
    if (result case Failure(:final error)) {
      _log.warning('Test notification failed message=${error.message}');
      onFailure?.call('Could not send a test notification.');
      return Failure(error);
    }

    _log.info('Test notification sent');
    return const Success(null);
  }

  Future<Result<void>> showOverdueSummary({
    required int overdueCount,
    bool showUserFeedback = true,
  }) async {
    if (overdueCount <= 0) {
      return const Success(null);
    }

    final permission = await gateway.requestPermissionIfNeeded();
    if (permission case Failure(:final error)) {
      _log.warning(
        'Notification permission request failed '
        'summary=overdue message=${error.message}',
      );
      if (showUserFeedback) {
        onFailure?.call(
          error.code == AppErrorCode.validationFailed
              ? error.message
              : 'Could not prepare notifications. Please try again.',
        );
      }
      return Failure(error);
    }

    final notification = TaskOverdueSummaryNotification(
      id: stableNotificationId('today:overdue-summary'),
      title: 'Today',
      body: overdueCount == 1
          ? 'You have 1 overdue task.'
          : 'You have $overdueCount overdue tasks.',
      payload: todayOverdueNotificationPayload,
    );
    final result = await gateway.showOverdueSummaryNotification(notification);
    if (result case Failure(:final error)) {
      _log.warning(
        'Overdue summary notification failed message=${error.message}',
      );
      if (showUserFeedback) {
        onFailure?.call('Could not show overdue task summary.');
      }
      return Failure(error);
    }

    _log.info('Overdue summary notification shown count=$overdueCount');
    return const Success(null);
  }

  Future<Result<void>> cancelOverdueSummary() async {
    final result = await gateway.cancel(
      stableNotificationId('today:overdue-summary'),
    );
    if (result case Failure(:final error)) {
      _log.warning(
        'Overdue summary cancellation failed message=${error.message}',
      );
      return Failure(error);
    }
    return const Success(null);
  }

  Future<Result<void>> cancelAllPending({bool showUserFeedback = true}) async {
    final result = await gateway.cancelAllPending();
    if (result case Failure(:final error)) {
      _log.warning(
        'Pending notification cancellation failed message=${error.message}',
      );
      if (showUserFeedback) {
        onFailure?.call('Could not clear scheduled reminders.');
      }
      return Failure(error);
    }
    _log.info('Pending notifications cancelled');
    return const Success(null);
  }

  Future<Result<void>> reconcileTaskWithFeedback(
    Task task, {
    required bool showUserFeedback,
    bool verifyPendingSchedules = true,
  }) async {
    final requests = rules.requestsForTask(task: task, now: clock.now());
    if (requests.isEmpty) {
      if (task.reminderAt == null &&
          task.dueAt == null &&
          !task.isCompleted &&
          task.syncStatus != TaskSyncStatus.pendingDelete) {
        return const Success(null);
      }
      return cancelForTask(task, showUserFeedback: showUserFeedback);
    }

    final cancel = await cancelForTask(
      task,
      showUserFeedback: showUserFeedback,
    );
    if (cancel case Failure()) {
      return cancel;
    }

    final permission = await gateway.requestPermissionIfNeeded();
    if (permission case Failure(:final error)) {
      _log.warning(
        'Notification permission request failed localId=${task.localId} '
        'message=${error.message}',
      );
      if (showUserFeedback) {
        onFailure?.call(
          error.code == AppErrorCode.validationFailed
              ? error.message
              : 'Could not prepare notifications. Please try again.',
        );
      }
      return Failure(error);
    }

    for (final request in requests) {
      final schedule = await gateway.schedule(
        request,
        verifyPending: verifyPendingSchedules,
      );
      if (schedule case Failure(:final error)) {
        _log.warning(
          'Notification scheduling failed localId=${task.localId} '
          'notificationId=${request.id} message=${error.message}',
        );
        if (showUserFeedback) {
          onFailure?.call('Could not schedule this reminder.');
        }
        return Failure(error);
      }

      _log.info(
        'Notification scheduled localId=${task.localId} '
        'notificationId=${request.id} '
        'at=${request.scheduledAt.toIso8601String()}',
      );
    }
    return const Success(null);
  }

  Future<Result<void>> reconcileTasks(Iterable<Task> tasks) async {
    return reconcileTasksWithFeedback(tasks, showUserFeedback: true);
  }

  Future<Result<void>> reconcileTasksWithFeedback(
    Iterable<Task> tasks, {
    required bool showUserFeedback,
    bool verifyPendingSchedules = true,
  }) async {
    for (final task in tasks) {
      final result = await reconcileTaskWithFeedback(
        task,
        showUserFeedback: showUserFeedback,
        verifyPendingSchedules: verifyPendingSchedules,
      );
      if (result case Failure(:final error)) {
        return Failure(error);
      }
      await Future<void>.delayed(Duration.zero);
    }
    return const Success(null);
  }

  Future<Result<void>> cancelForTask(
    Task task, {
    bool showUserFeedback = true,
  }) async {
    final ids = {
      stableNotificationId(task.localId),
      for (final kind in TaskNotificationKind.values)
        stableNotificationId(notificationKey(task.localId, kind)),
    };
    for (final id in ids) {
      final result = await gateway.cancel(id);
      if (result case Failure(:final error)) {
        _log.warning(
          'Notification cancellation failed localId=${task.localId} '
          'notificationId=$id message=${error.message}',
        );
        if (showUserFeedback) {
          onFailure?.call('Could not update this reminder.');
        }
        return Failure(error);
      }
    }
    return const Success(null);
  }
}
