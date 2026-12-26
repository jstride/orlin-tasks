import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/startup/startup_providers.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/time/clock.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

void main() {
  test('a clock check does not open an unused database', () {
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) => fail('Opened a database')),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(refreshDeviceTimeZoneProvider)([]), isTrue);
    expect(container.read(appDatabaseProvider.exists), isFalse);
  });

  test(
    'resume updates the offline list and pending alerts without a sync',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      database.refreshTimeZone('Australia/Perth');
      final now = DateTime.utc(2026, 12, 25);
      final accounts = [
        for (final id in ['enabled', 'disabled'])
          CalDavAccount(
            accountId: id,
            displayName: id,
            serverUrl: Uri.parse('https://example.test/$id/'),
            createdAt: now,
            updatedAt: now,
            isEnabled: id == 'enabled',
          ),
      ];
      for (final account in accounts) {
        final id = account.accountId;
        await SqliteAccountRepository(database: database).saveAccount(account);
        database.raw
          ..execute(
            '''
INSERT INTO task_collections(collection_id, account_id, display_name, collection_url)
VALUES (?, ?, 'Tasks', ?)
''',
            [id, id, account.serverUrl.toString()],
          )
          ..execute(
            '''
INSERT INTO tasks(local_id, account_id, collection_id, uid, title, status,
  created_at, updated_at, sync_status, due_at, source_calendar_data)
VALUES (?, ?, ?, 'item', 'Rename', 'needsAction', ?, ?, 'pendingUpdate',
  '2026-12-26T01:00:00Z', ?)
''',
            [
              id,
              id,
              id,
              now.toIso8601String(),
              now.toIso8601String(),
              'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\nUID:item\r\n'
                  'DUE:20261226T090000\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
            ],
          );
      }
      final alerts = _Alerts();
      var resumed = false;
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskNotificationServiceProvider.overrideWithValue(alerts),
          deviceTimeZoneReaderProvider.overrideWithValue(({
            bool refresh = false,
          }) {
            resumed = refresh;
            return 'Australia/Sydney';
          }),
        ],
      );
      addTearDown(container.dispose);
      final home = cachedAccountsHomeDataProvider(accounts);
      container.listen(home, (_, _) {});
      final first = await container.read(home.future);
      expect(first.tasks.single.dueAt, DateTime.utc(2026, 12, 26, 1));
      final refresh = container.read(refreshDeviceTimeZoneProvider);
      expect(refresh(accounts, resume: true), isTrue);
      expect(resumed, isTrue);
      expect(database.localTimeZoneId, 'Australia/Sydney');
      final pending = await alerts.prepared.future.timeout(
        const Duration(seconds: 3),
      );
      expect(pending.single.accountId, 'enabled');
      expect(pending.single.dueAt, DateTime.utc(2026, 12, 25, 22));
      final updated = await container.read(home.future);
      expect(updated.tasks.single.dueAt, pending.single.dueAt);
      expect(updated.tasks.single.syncStatus, TaskSyncStatus.pendingUpdate);
      expect(refresh(accounts), isTrue);
      await container.pump();
      expect(alerts.calls, 1);
    },
  );
}

class _Alerts extends TaskNotificationService {
  _Alerts()
    : super(
        gateway: const NoopTaskNotificationGateway(),
        rules: const TaskNotificationRules(),
        clock: const SystemClock(),
      );

  int calls = 0;
  final prepared = Completer<List<Task>>();

  @override
  Future<Result<void>> prepareForReminders({
    List<Task> cachedTasks = const [],
    Set<String>? changedTaskIds,
  }) async {
    calls++;
    prepared.complete(cachedTasks);
    return const Success(null);
  }
}
