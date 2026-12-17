import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/account_repository.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/notification_reconciling_task_repository.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/caldav_identity_repair.dart';

// A second attempt cannot pick between conflicting offline edits.
Duration? retryCacheOpen(int retryCount, Object error) =>
    error is CalDavCacheConflict
    ? null
    : ProviderContainer.defaultRetry(retryCount, error);

final appDatabaseProvider = FutureProvider<AppDatabase>((ref) async {
  final database = await AppDatabase.openDefault();
  ref.onDispose(database.close);
  return database;
}, retry: retryCacheOpen);

final accountRepositoryProvider = FutureProvider<AccountRepository>((
  ref,
) async {
  final database = await ref.watch(appDatabaseProvider.future);
  return SqliteAccountRepository(database: database);
}, retry: retryCacheOpen);

// Keep cache change notifications shared by in-flight work and the UI when
// notification preferences rebuild the repository wrapper.
final _sqliteTaskRepositoryProvider = FutureProvider<SqliteTaskRepository>((
  ref,
) async {
  final database = await ref.watch(appDatabaseProvider.future);
  return SqliteTaskRepository(database: database);
});

final taskRepositoryProvider = FutureProvider<TaskRepository>((ref) async {
  final repository = await ref.watch(_sqliteTaskRepositoryProvider.future);
  return NotificationReconcilingTaskRepository(
    delegate: repository,
    notificationService: ref.watch(taskNotificationServiceProvider),
  );
});
