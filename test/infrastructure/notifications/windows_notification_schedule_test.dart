import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/settings/notification_preferences.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime.utc(2026, 12, 23);
  final january = DateTime.utc(2040, 1, 19, 22);
  final july = DateTime.utc(2040, 7, 19, 23);
  final task = Task(
    localId: 'series',
    accountId: 'test',
    collectionId: 'list',
    uid: 'series',
    title: 'E07',
    createdAt: now,
    updatedAt: now,
    status: TaskStatus.needsAction,
    syncStatus: TaskSyncStatus.synced,
    recurrenceRule: 'FREQ=DAILY',
    dueAt: january,
  );

  Future<TaskNotificationService> serviceOn(TargetPlatform platform) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWith((ref) async => db)],
    );
    addTearDown(container.dispose);
    await container.read(notificationPreferencesControllerProvider.future);
    await container
        .read(notificationPreferencesControllerProvider.notifier)
        .setRemindersEnabled(true);
    return container.read(taskNotificationServiceProvider);
  }

  test('Windows excludes E07 before the native scheduling call', () async {
    final service = await serviceOn(TargetPlatform.windows);
    for (final due in [january, july]) {
      final requests = service.rules.requestsForTask(
        task: task.copyWith(dueAt: due),
        now: now,
      );
      expect(requests.map((r) => r.scheduledAt), isEmpty);
    }
  });

  test('Windows keeps alerts through the last representable second', () async {
    final service = await serviceOn(TargetPlatform.windows);
    final firstInvalid = DateTime.utc(2038, 1, 19, 3, 14, 8);
    final lastValid = firstInvalid.subtract(const Duration(milliseconds: 1));
    for (final reminderFirst in [true, false]) {
      final requests = service.rules.requestsForTask(
        task: task.copyWith(
          reminderAt: reminderFirst ? lastValid : firstInvalid,
          dueAt: reminderFirst ? firstInvalid : lastValid,
        ),
        now: now,
      );
      expect(requests.single.scheduledAt, lastValid);
      expect(
        requests.single.body,
        reminderFirst ? 'Task reminder' : 'Task due',
      );
    }
  });

  test('a direct Windows request fails before plugin initialisation', () async {
    final service = await serviceOn(TargetPlatform.windows);
    final request = const TaskNotificationRules()
        .requestsForTask(task: task, now: now)
        .single;
    final result = await service.gateway.schedule(request);
    expect((result as Failure<void>).error.code, AppErrorCode.validationFailed);
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    test('${platform.name} keeps 2040 due notifications', () async {
      final service = await serviceOn(platform);
      final requests = service.rules.requestsForTask(task: task, now: now);
      expect(requests.single.scheduledAt, january);
    });
  }
}
