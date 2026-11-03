import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/account_repository.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/notification_reconciling_task_repository.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

final appDatabaseProvider = FutureProvider<AppDatabase>((ref) async {
  final database = await AppDatabase.openDefault();
  ref.onDispose(database.close);
  return database;
});

final accountRepositoryProvider = FutureProvider<AccountRepository>((
  ref,
) async {
  final database = await ref.watch(appDatabaseProvider.future);
  return SqliteAccountRepository(database: database);
});

final taskRepositoryProvider = FutureProvider<TaskRepository>((ref) async {
  final database = await ref.watch(appDatabaseProvider.future);
  return NotificationReconcilingTaskRepository(
    delegate: SqliteTaskRepository(database: database),
    notificationService: ref.watch(taskNotificationServiceProvider),
  );
});
