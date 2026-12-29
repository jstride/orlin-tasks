import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:orlin_tasks/app/settings/notification_preferences.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/time/clock.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';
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
  final database = ref.watch(appDatabaseProvider).value;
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
      scheduleBefore: FlutterLocalTaskNotificationGateway.scheduleBefore,
    ),
    clock: const SystemClock(),
    legacyReminderIds: database?.legacyReminderIds ?? const {},
    repairedReminderIds: database?.repairedReminderIds ?? const {},
    onFailure: (message) {
      ref.read(taskNotificationFeedbackProvider.notifier).show(message);
    },
  );
});

abstract interface class PendingNotificationReader {
  Future<Map<int, String>> pendingPayloads();
}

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
  TaskNotificationService({
    required this.gateway,
    required this.rules,
    required this.clock,
    this.legacyReminderIds = const {},
    this.repairedReminderIds = const {},
    this.onFailure,
    this.maxScheduledReminders = defaultMaxScheduledReminders,
  });

  /// iOS keeps only the soonest 64 pending local notifications per app and
  /// silently discards the rest, so reminders are scheduled soonest-first up to
  /// this budget and topped up as tasks change and sync. Four slots stay free
  /// for the test and overdue-summary notifications. The same budget applies on
  /// every platform, so behaviour does not branch by OS.
  static const defaultMaxScheduledReminders = 60;

  final TaskNotificationGateway gateway;
  final TaskNotificationRules rules;
  final Clock clock;
  final Map<String, String> legacyReminderIds;
  final Set<String> repairedReminderIds;
  final ValueChanged<String>? onFailure;
  final int maxScheduledReminders;
  static final _log = appLogger('notifications');

  /// What this service believes is pending: notification id → fire time.
  /// Null until a budget pass has run (or after a failure), which makes the
  /// next pass reschedule every task with a future reminder.
  Map<int, DateTime>? _scheduled;

  /// Serialize budget passes and pending repairs so a zone change cannot
  /// interleave with a sync or an edit.
  Future<void> _budgetQueue = Future<void>.value();

  Future<Result<void>> _enqueue(Future<Result<void>> Function() operation) {
    final run = _budgetQueue.then((_) => operation());
    _budgetQueue = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  Future<Result<void>> reconcileTask(Task task) async {
    return reconcileTaskWithFeedback(task, showUserFeedback: true);
  }

  Future<Result<void>> requestPermission() async {
    final permission = await gateway.requestPermissionIfNeeded();
    if (permission case Failure(:final error)) {
      _log.warning(
        'Notification permission request failed code=${error.code.name}',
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

  /// At startup, repair alerts identified during cache migration. On a device
  /// zone change, pass only the freshly affected [changedTaskIds]. Neither
  /// path requests permission or creates a new notification budget slot.
  Future<Result<void>> prepareForReminders({
    List<Task> cachedTasks = const [],
    Set<String>? changedTaskIds,
  }) => _enqueue(() => _prepareForReminders(cachedTasks, changedTaskIds));

  Future<Result<void>> _prepareForReminders(
    List<Task> cachedTasks,
    Set<String>? changedTaskIds,
  ) async {
    final prepared = await gateway.prepareForReminders();
    if (prepared case Failure(:final error)) {
      _log.warning('Notification preparation failed code=${error.code.name}');
      return Failure(error);
    }
    final repairs = changedTaskIds ?? repairedReminderIds;
    final migrations = changedTaskIds == null
        ? legacyReminderIds
        : const <String, String>{};
    if (gateway case final PendingNotificationReader reader
        when cachedTasks.isNotEmpty &&
            (migrations.isNotEmpty || repairs.isNotEmpty)) {
      var repaired = false;
      try {
        repaired = await _migratePendingReminders(
          cachedTasks,
          await reader.pendingPayloads(),
          repairs,
          migrations,
        );
      } on Object {
        _log.warning('Could not refresh pending reminders.');
      }
      // Startup migrations are best effort. During travel the caller can
      // prompt a sync, which must recheck the budget after a partial repair.
      if (!repaired && changedTaskIds != null) {
        _scheduled = null;
        return const Failure(
          AppError(
            code: AppErrorCode.unknown,
            message: 'Could not refresh pending reminders.',
          ),
        );
      }
    }
    _log.info('Notification gateway prepared for reminders');
    return const Success(null);
  }

  // Replace only reminders that are still pending. The system may already
  // have delivered others, or skipped them under the scheduling budget.
  Future<bool> _migratePendingReminders(
    List<Task> tasks,
    Map<int, String> pending,
    Set<String> repairs,
    Map<String, String> migrations,
  ) async {
    final now = clock.now();
    var repaired = true;
    for (final task in tasks) {
      final oldId = migrations[task.localId];
      if (repairs.contains(task.localId)) {
        if (!await _repairPendingAlerts(task, oldId, now, pending)) {
          repaired = false;
        }
        continue;
      }
      if (oldId == null) continue;
      final old = rules.requestsForTask(
        task: task.copyWith(localId: oldId),
        now: now,
      );
      final current = rules.requestsForTask(task: task, now: now);
      for (final (index, before) in old.indexed) {
        if (pending[before.id] != before.payload) continue;
        final after = current[index];
        if (pending.containsKey(after.id)) {
          if (pending[after.id] != after.payload) continue;
        } else if (await gateway.schedule(after) is Failure<void>) {
          _log.warning(
            'Could not replace a pending reminder after account upgrade.',
          );
          continue;
        }
        if (await gateway.cancel(before.id) is Failure<void>) {
          _log.warning(
            'Could not retire a pending reminder after account upgrade.',
          );
        }
      }
    }
    return repaired;
  }

  // The old alarm may have been the only pending alert, or shared a slot
  // with the due notification. Refill at most those slots and leave delivered
  // notifications alone. Normal budget reconciliation handles new slots.
  Future<bool> _repairPendingAlerts(
    Task task,
    String? oldId,
    DateTime now,
    Map<int, String> pending,
  ) async {
    final owned = {
      for (final key in {task.localId, ?oldId})
        for (final id in taskNotificationIds(task.copyWith(localId: key)))
          if (pending[id] == 'task:$key') id,
    };
    if (owned.isEmpty) return true;
    var repaired = true;
    // A pending due alert may now fire at a different instant. Keep its slot
    // even if travelling west put a delivered reminder back in the future.
    final requests = rules.requestsForTask(task: task, now: now);
    final wanted = [
      for (final request in requests)
        if (owned.contains(request.id)) request,
      for (final request in requests)
        if (!owned.contains(request.id)) request,
    ].take(owned.length);
    for (final request in wanted) {
      if (pending.containsKey(request.id) && !owned.contains(request.id)) {
        continue;
      }
      owned.remove(request.id);
      if (await gateway.schedule(request) is Failure<void>) {
        _log.warning('Could not replace a pending alert after alarm repair.');
        repaired = false;
        continue;
      }
      _scheduled?[request.id] = request.scheduledAt;
    }
    for (final id in owned) {
      if (await gateway.cancel(id) is Failure<void>) {
        _log.warning('Could not retire an obsolete alert after alarm repair.');
        repaired = false;
        continue;
      }
      _scheduled?.remove(id);
    }
    return repaired;
  }

  Future<Result<void>> showTestNotification() async {
    final permission = await gateway.requestPermissionIfNeeded();
    if (permission case Failure(:final error)) {
      _log.warning(
        'Notification permission request failed code=${error.code.name}',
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
      _log.warning('Test notification failed code=${error.code.name}');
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
        'Overdue notification permission failed code=${error.code.name}',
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
        'Overdue summary notification failed code=${error.code.name}',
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
        'Overdue summary cancellation failed code=${error.code.name}',
      );
      return Failure(error);
    }
    return const Success(null);
  }

  Future<Result<void>> cancelAllPending({bool showUserFeedback = true}) async {
    final result = await gateway.cancelAllPending();
    if (result case Failure(:final error)) {
      _log.warning(
        'Pending notification cancellation failed code=${error.code.name}',
      );
      if (showUserFeedback) {
        onFailure?.call('Could not clear scheduled reminders.');
      }
      return Failure(error);
    }
    _log.info('Pending notifications cancelled');
    return const Success(null);
  }

  /// Reschedules one task in full. [requests] limits what is scheduled (the
  /// budget's share for this task); by default every future reminder.
  /// Outside a budget pass, prefer [reconcileWithinBudget].
  Future<Result<void>> reconcileTaskWithFeedback(
    Task task, {
    required bool showUserFeedback,
    bool verifyPendingSchedules = true,
    List<TaskNotificationRequest>? requests,
  }) async {
    requests ??= rules.requestsForTask(task: task, now: clock.now());
    if (requests.isEmpty) {
      // An edit can remove the last date. The OS may still hold its alert,
      // even before the first budget pass after restarting the app.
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
        'Notification permission request failed code=${error.code.name}',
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
        _log.warning('Notification scheduling failed code=${error.code.name}');
        if (showUserFeedback) {
          onFailure?.call('Could not schedule this reminder.');
        }
        return Failure(error);
      }

      _log.info('Notification scheduled');
    }
    return const Success(null);
  }

  /// Reschedules every task in [tasks], which must be all of the user's
  /// tasks, within the reminder budget.
  Future<Result<void>> reconcileTasks(Iterable<Task> tasks) async {
    return reconcileWithinBudget(allTasks: tasks, showUserFeedback: true);
  }

  /// Schedules the soonest [maxScheduledReminders] reminders across
  /// [allTasks] (every task the user has) and nothing beyond them.
  ///
  /// Tasks in [changedTaskIds] are rescheduled in full, as an edit requires.
  /// Any other task is touched only when the budget moves its reminders in or
  /// out (a slot freed by a completed, deleted or fired reminder is refilled
  /// by the next soonest one). Null [changedTaskIds] treats every task as
  /// changed. A reminder that has already fired is never cancelled, so it
  /// stays in the notification centre.
  Future<Result<void>> reconcileWithinBudget({
    required Iterable<Task> allTasks,
    Set<String>? changedTaskIds,
    bool showUserFeedback = false,
    bool verifyPendingSchedules = true,
  }) {
    final tasks = allTasks.toList(growable: false);
    return _enqueue(
      () => _reconcileWithinBudget(
        tasks: tasks,
        changedTaskIds: changedTaskIds,
        showUserFeedback: showUserFeedback,
        verifyPendingSchedules: verifyPendingSchedules,
      ),
    );
  }

  Future<Result<void>> _reconcileWithinBudget({
    required List<Task> tasks,
    required Set<String>? changedTaskIds,
    required bool showUserFeedback,
    required bool verifyPendingSchedules,
  }) async {
    final now = clock.now();
    final requestsByTask = {
      for (final task in tasks)
        task.localId: rules.requestsForTask(task: task, now: now),
    };
    final ordered = [for (final requests in requestsByTask.values) ...requests]
      ..sort(_compareRequests);
    final allowed = {
      for (final request in ordered.take(maxScheduledReminders)) request.id,
    };
    final previous = _scheduled;
    final next = <int, DateTime>{};
    var permissionChecked = false;

    for (final task in tasks) {
      final requests = requestsByTask[task.localId]!;
      final wanted = [
        for (final request in requests)
          if (allowed.contains(request.id)) request,
      ];
      for (final request in wanted) {
        next[request.id] = request.scheduledAt;
      }
      // A settings refresh cannot remove dates. Avoid a platform call for
      // every undated open task, while always handling explicit changes.
      final isChanged =
          changedTaskIds?.contains(task.localId) ?? hasNotificationState(task);

      if (isChanged) {
        final result = await reconcileTaskWithFeedback(
          task,
          showUserFeedback: showUserFeedback,
          verifyPendingSchedules: verifyPendingSchedules,
          requests: wanted,
        );
        if (result case Failure(:final error)) {
          _scheduled = null;
          return Failure(error);
        }
        continue;
      }

      // Unchanged task: compare what is pending (still in the future) with
      // what the budget now wants for it.
      final wantedTimes = {
        for (final request in wanted) request.id: request.scheduledAt,
      };
      if (previous != null) {
        final pendingTimes = {
          for (final id in taskNotificationIds(task))
            if (previous[id] case final at? when at.isAfter(now)) id: at,
        };
        if (mapEquals(pendingTimes, wantedTimes)) continue;
      } else if (requests.isEmpty) {
        // Nothing in the future to schedule or withdraw. Past reminders were
        // delivered (or cancelled when the task changed) and stay as they are.
        continue;
      }

      if (wanted.isNotEmpty && !permissionChecked) {
        final permission = await gateway.requestPermissionIfNeeded();
        if (permission case Failure(:final error)) {
          _log.warning(
            'Notification permission request failed code=${error.code.name}',
          );
          _scheduled = null;
          return Failure(error);
        }
        permissionChecked = true;
      }
      // Withdraw only future reminders the budget no longer holds.
      for (final request in requests) {
        if (wantedTimes.containsKey(request.id)) continue;
        final cancelled = await gateway.cancel(request.id);
        if (cancelled case Failure(:final error)) {
          _log.warning(
            'Notification cancellation failed code=${error.code.name}',
          );
          _scheduled = null;
          return Failure(error);
        }
      }
      for (final request in wanted) {
        if (previous?[request.id] == request.scheduledAt) continue;
        final scheduled = await gateway.schedule(
          request,
          verifyPending: verifyPendingSchedules,
        );
        if (scheduled case Failure(:final error)) {
          _log.warning(
            'Notification scheduling failed code=${error.code.name}',
          );
          _scheduled = null;
          return Failure(error);
        }
      }
      await Future<void>.delayed(Duration.zero);
    }

    _scheduled = next;
    if (ordered.length > maxScheduledReminders) {
      _log.info(
        'Reminder budget full scheduled=${allowed.length} '
        'deferred=${ordered.length - allowed.length}',
      );
    }
    return const Success(null);
  }

  static int _compareRequests(
    TaskNotificationRequest a,
    TaskNotificationRequest b,
  ) {
    final byTime = a.scheduledAt.compareTo(b.scheduledAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  Future<Result<void>> cancelForTask(
    Task task, {
    bool showUserFeedback = true,
  }) async {
    final ids = taskNotificationIds(task);
    _scheduled?.removeWhere((id, _) => ids.contains(id));
    for (final id in ids) {
      final result = await gateway.cancel(id);
      if (result case Failure(:final error)) {
        _log.warning(
          'Notification cancellation failed code=${error.code.name}',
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

/// For new tasks and settings refreshes. An edit must also consider the
/// previous task, which may have had a reminder or deadline that was cleared.
bool hasNotificationState(Task task) =>
    task.reminderAt != null ||
    task.dueAt != null ||
    task.isCompleted ||
    task.status == TaskStatus.cancelled ||
    task.syncStatus == TaskSyncStatus.pendingDelete;

/// Every notification id a task can own (the legacy single id and one per
/// kind).
Set<int> taskNotificationIds(Task task) => {
  stableNotificationId(task.localId),
  for (final kind in TaskNotificationKind.values)
    stableNotificationId(notificationKey(task.localId, kind)),
};
