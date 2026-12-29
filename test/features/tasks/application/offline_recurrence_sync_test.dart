import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/task_completion.dart';
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

import '../../../support/fake_caldav_server.dart';

void main() {
  const perth = 'Australia/Perth';
  const reads = {'PROPFIND', 'REPORT', 'GET', 'OPTIONS'};
  DateTime at(int day, int hour) => DateTime.utc(2027, 10, day, hour - 8);

  for (final (id, firstReminder, nextDay, nextDue, nextReminder) in const [
    ('6ap-h40', 17, 3, 17, 18),
    ('6ap-h41', 17, 3, 16, 16),
    ('6aq-h42', 18, 4, 17, 17),
    ('6as-h43', 16, 3, 16, 16),
  ]) {
    test('$id offline completion survives restart and two syncs', () async {
      final server = await FakeCalDavServer.start();
      addTearDown(server.close);
      final client = server.createClient();
      addTearDown(client.close);
      final remote = server
          .addAccount(username: 'demo', password: 'secret')
          .addTaskCollection(id: 'tasks', displayName: 'Tasks');
      final uid = 'orlin-$id@example.invalid';
      final rule = 'FREQ=DAILY;COUNT=${id == '6aq-h42' ? 3 : 2}';
      final fixture = id == '6as-h43' ? 'caldav_6as' : 'caldav_6ap_6aq';
      final data = File('test/fixtures/$fixture.ics').readAsStringSync();
      // Keep the fixture's VTIMEZONEs but serve just one UID per resource.
      final original = remote.addTask(
        objectName: '$id.ics',
        calendarData: data.replaceAllMapped(
          RegExp(r'BEGIN:VTODO.*?END:VTODO\r?\n', dotAll: true),
          (match) => match[0]!.contains('UID:$uid') ? match[0]! : '',
        ),
      );
      final directory = Directory.systemTemp.createTempSync('orlin-offline-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/cache.sqlite';
      final database = AppDatabase.open(path, localTimeZoneId: perth);
      final account = CalDavAccount(
        accountId: 'demo',
        displayName: 'Demo',
        serverUrl: server.accountUrl('demo'),
        principalUrl: server.principalUrl('demo'),
        homeSetUrl: server.homeSetUrl('demo'),
        createdAt: at(1, 9),
        updatedAt: at(1, 9),
      );
      final firstDue = at(nextDay - 1, 17);
      final completedAt = firstDue.add(const Duration(minutes: 5));

      TaskSyncService service(SqliteTaskRepository repo, http.Client client) =>
          TaskSyncService(
            taskRepository: repo,
            calDavService: HttpCalDavDiscoveryService(
              client: client,
              localTimeZoneId: perth,
            ),
            credentialStore: _Credentials(),
          );

      String checkPair(List<Task> tasks, {required bool queued}) {
        expect(tasks, hasLength(2));
        final series = tasks.singleWhere((t) => t.uid == uid);
        expect(series.status, TaskStatus.needsAction);
        expect(series.dueAt, at(nextDay, nextDue));
        expect(series.reminderAt, at(nextDay - 1, nextReminder));
        expect(series.recurrenceRule, rule);
        expect(
          series.pendingRepeatStart,
          queued ? at(nextDay, nextDue - 1) : null,
        );
        expect(
          series.syncStatus,
          queued ? TaskSyncStatus.pendingUpdate : TaskSyncStatus.synced,
        );
        final history = tasks.singleWhere((t) => t.uid != uid);
        expect(history.title, series.title);
        expect(history.status, TaskStatus.completed);
        expect(history.completedAt, completedAt);
        expect(history.dueAt, firstDue);
        expect(history.reminderAt, isNull);
        expect(history.recurrenceRule, isNull);
        expect(
          history.syncStatus,
          queued ? TaskSyncStatus.pendingCreate : TaskSyncStatus.synced,
        );
        return history.uid;
      }

      final String historyUid;
      try {
        final accounts = SqliteAccountRepository(database: database);
        _success(await accounts.saveAccount(account));
        final repo = SqliteTaskRepository(database: database);
        _success(await service(repo, client).syncAccount(account));
        final task = _success(await repo.loadTasks()).single;
        expect(task.uid, uid);
        expect(task.dueAt, firstDue);
        expect(task.reminderAt, at(nextDay - 2, firstReminder));
        server.requests.clear();
        _success(
          await setTaskCompletion(
            repo,
            task,
            completed: true,
            now: completedAt,
          ),
        );

        final offline = MockClient(
          (_) async => throw http.ClientException('Offline'),
        );
        addTearDown(offline.close);
        final failed = await service(repo, offline).pushAccountChanges(account);
        expect(
          (failed as Failure<TaskSyncSummary>).error.code,
          AppErrorCode.serverUnavailable,
        );
        expect(server.requests, isEmpty);
        historyUid = checkPair(
          _success(await repo.loadPendingSyncTasks()),
          queued: true,
        );
      } finally {
        database.close();
      }

      final reopened = AppDatabase.open(path, localTimeZoneId: perth);
      addTearDown(reopened.close);
      final accounts = SqliteAccountRepository(database: reopened);
      final restored = _success(await accounts.loadConfiguredAccount())!;
      final repo = SqliteTaskRepository(database: reopened);
      expect(
        checkPair(_success(await repo.loadPendingSyncTasks()), queued: true),
        historyUid,
      );
      final sync = service(repo, client);
      for (final pushes in [2, 0]) {
        server.requests.clear();
        final summary = _success(await sync.syncAccount(restored));
        expect(summary.hasWarnings, isFalse);
        expect(summary.pushedChanges, pushes);
        expect(_success(await repo.loadPendingSyncTasks()), isEmpty);
        expect(
          checkPair(_success(await repo.loadTasks()), queued: false),
          historyUid,
        );
        expect(server.requests.map((r) => r.method), contains('PROPFIND'));
        final writes = server.requests.where((r) => !reads.contains(r.method));
        expect(writes.map((r) => r.method), List.filled(pushes, 'PUT'));
        if (pushes > 0) {
          expect(summary.refreshedTasks, 2);
          final update = writes.singleWhere(
            (r) => r.path == '${remote.path}$id.ics',
          );
          expect(update.headers['if-match'], original.etag);
          final create = writes.singleWhere((r) => r != update);
          expect(create.headers['if-none-match'], '*');
        }
        expect(remote.objects, hasLength(2));
        final series = remote.objects['$id.ics']!.calendarData;
        expect(series, contains('UID:$uid\r\n'));
        expect(series, contains('RRULE:$rule\r\n'));
        expect(
          series,
          contains(
            id == '6as-h43' ? 'TRIGGER:-P1D' : 'TRIGGER;RELATED=END:-P1D',
          ),
        );
        switch (id) {
          case '6ap-h40':
            expect(series, contains('DTSTART:20271003T080000Z'));
            expect(
              series,
              contains('DUE;TZID=Australia/Sydney:20271003T200000'),
            );
          case '6aq-h42':
            expect(series, contains('DTSTART;TZID=$perth:20271002T160000'));
            expect(
              series,
              contains('DUE;TZID=Australia/Sydney:20271002T190000'),
            );
            expect(series, contains('EXDATE;TZID=$perth:20271002T160000'));
            expect(series, contains('EXDATE;TZID=$perth:20271003T160000'));
          default:
            expect(
              series,
              contains('DTSTART;TZID=Australia/Sydney:20271003T180000'),
            );
            expect(series, contains('DUE:20271003T080000Z'));
        }
        final copy = remote.objects.values
            .singleWhere((o) => o.objectName != '$id.ics')
            .calendarData;
        expect(copy, contains('UID:$historyUid\r\n'));
        expect(copy, contains('STATUS:COMPLETED'));
        expect(copy, isNot(contains('RRULE:')));
        expect(copy, isNot(contains('BEGIN:VALARM')));
      }
    });
  }
}

T _success<T>(Result<T> result) => switch (result) {
  Success(:final value) => value,
  Failure(:final error) => fail(error.code.name),
};

class _Credentials extends Fake implements SecureCredentialStore {
  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) async => Success(kind == CredentialKind.username ? accountId : 'secret');
}
