import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/attachment_transfer.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/attachments/http_attachment_downloader.dart';
import 'package:orlin_tasks/infrastructure/attachments/system_attachment_saver.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart'
    show RepeatDetailEdit;
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_attachments.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_task_schedule.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

final attachmentTransferProvider = Provider<AttachmentTransfer>(
  (ref) => const AttachmentTransfer(
    downloader: HttpAttachmentDownloader(),
    saver: SystemAttachmentSaver(),
  ),
);

// Only parse the open task or a copy under review. Release inline data when
// the user closes the pane.
final taskAttachmentsProvider = Provider.autoDispose
    .family<List<TaskAttachment>, Task>(
      (ref, task) => readTaskAttachments(task),
    );

final importedTaskScheduleProvider = Provider.autoDispose
    .family<ImportedTaskSchedule?, Task>(
      (ref, task) => readImportedTaskSchedule(task),
    );

final conflictRepeatStartProvider = Provider.autoDispose
    .family<DateTime?, Task>((ref, server) => conflictRepeatStart(server));

final repeatEditReviewProvider = Provider.autoDispose
    .family<({Task? proposed, bool titleOnly})?, Task>(
      (ref, server) => RepeatDetailEdit.review(server),
    );

final restoresDraftCalendarProvider = Provider.autoDispose.family<bool, Task>((
  ref,
  server,
) {
  final draft = server.conflictDraft;
  return draft != null && restoresDraftCalendar(server, draft);
});

final configuredAccountProvider = FutureProvider<Result<CalDavAccount?>>((
  ref,
) async {
  final repository = await ref.watch(accountRepositoryProvider.future);
  return repository.loadConfiguredAccount();
});

final configuredAccountsProvider = FutureProvider<Result<List<CalDavAccount>>>((
  ref,
) async {
  final repository = await ref.watch(accountRepositoryProvider.future);
  return repository.loadAccounts();
}, retry: retryCacheOpen);

final cachedTaskChangesProvider = StreamProvider<List<Task>>((ref) async* {
  final repository = await ref.watch(taskRepositoryProvider.future);
  yield* repository.watchTasks();
});

final deviceTimeZoneReaderProvider = Provider((ref) => detectDeviceTimeZoneId);

/// Update the cache before a sync can write an old projection back to CalDAV.
/// Only pending notification work needs to wait for the new task snapshot.
final refreshDeviceTimeZoneProvider = Provider((ref) {
  final readZone = ref.watch(deviceTimeZoneReaderProvider);
  final log = appLogger('time-zone');

  Future<void> refreshAlerts(
    Set<String> changed,
    List<CalDavAccount> accounts,
  ) async {
    try {
      final tasks = await ref.read(cachedTaskChangesProvider.future);
      if (!ref.mounted) return;
      final service = ref.read(taskNotificationServiceProvider);
      if (!service.rules.remindersEnabled) return;
      final enabled = {
        for (final a in accounts)
          if (a.isEnabled) a.accountId,
      };
      final result = await service.prepareForReminders(
        cachedTasks: [
          for (final task in tasks)
            if (enabled.contains(task.accountId) &&
                changed.contains(task.localId))
              task,
        ],
        changedTaskIds: changed,
      );
      if (result is Success<void>) return;
    } on Object catch (error) {
      log.warning('Could not refresh alerts type=${error.runtimeType}');
    }
    if (ref.mounted) {
      ref
          .read(taskNotificationFeedbackProvider.notifier)
          .show(
            'Could not refresh reminders for this time zone. Try syncing again.',
          );
    }
  }

  return (List<CalDavAccount> accounts, {bool resume = false}) {
    // Never open a cache just to check the clock. Opening already checks it.
    if (!ref.read(appDatabaseProvider.exists)) return true;
    final database = ref.read(appDatabaseProvider).value;
    if (database == null) return true;
    try {
      final zone = cacheTimeZoneId(
        readZone(refresh: resume),
        DateTime.now().timeZoneOffset,
      );
      if (database.refreshTimeZone(zone)) {
        ref.invalidate(importedTaskScheduleProvider);
        ref.invalidate(cachedTaskChangesProvider);
        final changed = database.repairedReminderIds;
        if (changed.isNotEmpty) unawaited(refreshAlerts(changed, accounts));
      }
      return true;
    } on Object catch (error) {
      log.warning(
        'Could not refresh device time zone type=${error.runtimeType}',
      );
      ref
          .read(taskNotificationFeedbackProvider.notifier)
          .show('Could not update task times. Sync paused. Try again.');
      return false;
    }
  };
});

final syncStatusProvider = NotifierProvider<SyncStatusController, SyncState>(
  SyncStatusController.new,
);

class SyncStatusController extends Notifier<SyncState> {
  @override
  SyncState build() => const NeverSyncedSyncState();

  void setState(SyncState nextState) {
    state = nextState;
  }
}

sealed class SyncState {
  const SyncState({this.lastSyncedAt});

  final DateTime? lastSyncedAt;
}

class NeverSyncedSyncState extends SyncState {
  const NeverSyncedSyncState();
}

class SyncedSyncState extends SyncState {
  const SyncedSyncState({required DateTime lastSyncedAt})
    : super(lastSyncedAt: lastSyncedAt);
}

class SyncingSyncState extends SyncState {
  const SyncingSyncState({super.lastSyncedAt});
}

class OfflineSyncState extends SyncState {
  const OfflineSyncState({required this.queuedCount, super.lastSyncedAt});

  final int queuedCount;
}

class FailedSyncState extends SyncState {
  const FailedSyncState({
    required this.reason,
    required this.isPersistent,
    this.conflictsOnly = false,
    super.lastSyncedAt,
  });

  final String reason;
  final bool isPersistent;
  final bool conflictsOnly;
}

final cachedHomeDataProvider = FutureProvider.family<CachedHomeData, String>((
  ref,
  accountId,
) async {
  final repository = await ref.watch(taskRepositoryProvider.future);
  final taskChanges = ref.watch(cachedTaskChangesProvider);
  final collectionsResult = await repository.loadTaskCollections(accountId);
  final Result<List<Task>> tasksResult = switch (taskChanges) {
    AsyncData(:final value) => Success<List<Task>>(value),
    AsyncError(:final error) => throw error,
    _ => await repository.loadTasks(),
  };

  return switch ((collectionsResult, tasksResult)) {
    (Success(value: final collections), Success(value: final tasks)) =>
      CachedHomeData(collections: collections, tasks: tasks),
    (Failure(:final error), _) => throw error,
    (_, Failure(:final error)) => throw error,
  };
});

final cachedAccountsHomeDataProvider =
    FutureProvider.family<CachedHomeData, List<CalDavAccount>>((
      ref,
      accounts,
    ) async {
      final repository = await ref.watch(taskRepositoryProvider.future);
      final taskChanges = ref.watch(cachedTaskChangesProvider);
      final enabledAccounts = accounts
          .where((account) => account.isEnabled)
          .toList(growable: false);
      final collections = <TaskCollection>[];

      for (final account in enabledAccounts) {
        final collectionsResult = await repository.loadTaskCollections(
          account.accountId,
        );
        switch (collectionsResult) {
          case Success(value: final accountCollections):
            collections.addAll(accountCollections);
          case Failure(:final error):
            throw error;
        }
      }

      final Result<List<Task>> tasksResult = switch (taskChanges) {
        AsyncData(:final value) => Success<List<Task>>(value),
        AsyncError(:final error) => throw error,
        _ => await repository.loadTasks(),
      };
      return switch (tasksResult) {
        Success(value: final tasks) => CachedHomeData(
          collections: collections,
          tasks: tasks
              .where(
                (task) => enabledAccounts.any(
                  (account) => account.accountId == task.accountId,
                ),
              )
              .toList(growable: false),
        ),
        Failure(:final error) => throw error,
      };
    });

class CachedHomeData {
  const CachedHomeData({required this.collections, required this.tasks});

  final List<TaskCollection> collections;
  final List<Task> tasks;

  // Review survives successful syncs and restarts. Include completed tasks
  // and lists outside the current view, but only for the active accounts.
  List<Task> tasksToReview(List<CalDavAccount> accounts) => [
    for (final task in tasks)
      if (task.conflictDraft != null &&
          accounts.any((a) => a.isEnabled && a.accountId == task.accountId))
        task,
  ];
}
