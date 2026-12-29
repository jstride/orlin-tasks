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
  const zones = '6an_6ao';
  const mixed = '6ap_6aq';
  const reads = {'PROPFIND', 'REPORT', 'GET', 'OPTIONS'};
  DateTime at(int day, int hour) => DateTime.utc(2027, 10, day, hour - 8);
  DateTime date(int day) => DateTime.utc(2027, 10, day);

  late FakeCalDavServer server;
  late FakeCalDavTaskCollection remote;
  late http.Client client;
  late String path;
  late AppDatabase database;
  late SqliteTaskRepository repo;
  late CalDavAccount account;

  TaskSyncService service(http.Client transport) => TaskSyncService(
    taskRepository: repo,
    calDavService: HttpCalDavDiscoveryService(
      client: transport,
      localTimeZoneId: perth,
    ),
    credentialStore: _Credentials(),
  );

  void openCache() {
    database = AppDatabase.open(path, localTimeZoneId: perth);
    repo = SqliteTaskRepository(database: database);
  }

  setUp(() async {
    server = await FakeCalDavServer.start();
    addTearDown(server.close);
    client = server.createClient();
    addTearDown(client.close);
    remote = server
        .addAccount(username: 'demo', password: 'secret')
        .addTaskCollection(id: 'tasks', displayName: 'Tasks');
    final directory = Directory.systemTemp.createTempSync('orlin-offline-');
    addTearDown(() => directory.deleteSync(recursive: true));
    path = '${directory.path}/cache.sqlite';
    openCache();
    addTearDown(() => database.close());
    account = CalDavAccount(
      accountId: 'demo',
      displayName: 'Demo',
      serverUrl: server.accountUrl('demo'),
      principalUrl: server.principalUrl('demo'),
      homeSetUrl: server.homeSetUrl('demo'),
      createdAt: at(1, 9),
      updatedAt: at(1, 9),
    );
    final accounts = SqliteAccountRepository(database: database);
    _success(await accounts.saveAccount(account));
  });

  FakeCalDavObject seed(String fixture, String id) {
    final data = File('test/fixtures/caldav_$fixture.ics').readAsStringSync();
    // Keep the fixture's VTIMEZONEs but serve just one UID per resource.
    return remote.addTask(
      objectName: '$id.ics',
      calendarData: data.replaceAllMapped(
        RegExp(r'BEGIN:VTODO.*?END:VTODO\r?\n', dotAll: true),
        (match) => match[0]!.contains('UID:orlin-$id@example.invalid')
            ? match[0]!
            : '',
      ),
    );
  }

  Future<List<Task>> download() async {
    _success(await service(client).syncAccount(account));
    server.requests.clear();
    return _success(await repo.loadTasks());
  }

  Future<void> failUpload() async {
    final offline = MockClient(
      (_) async => throw http.ClientException('Offline'),
    );
    addTearDown(offline.close);
    final failed = await service(offline).pushAccountChanges(account);
    expect(
      (failed as Failure<TaskSyncSummary>).error.code,
      AppErrorCode.serverUnavailable,
    );
    expect(server.requests, isEmpty);
  }

  Future<void> restart() async {
    database.close();
    openCache();
    final accounts = SqliteAccountRepository(database: database);
    account = _success(await accounts.loadConfiguredAccount())!;
  }

  Future<void> sync({
    List<FakeCalDavObject> updates = const [],
    bool createHistory = false,
  }) async {
    final pushes = updates.length + (createHistory ? 1 : 0);
    server.requests.clear();
    final summary = _success(await service(client).syncAccount(account));
    expect(summary.hasWarnings, isFalse);
    expect(summary.pushedChanges, pushes);
    if (pushes > 0) expect(summary.refreshedTasks, remote.objects.length);
    expect(_success(await repo.loadPendingSyncTasks()), isEmpty);
    expect(server.requests.map((r) => r.method), contains('PROPFIND'));
    final writes = server.requests
        .where((r) => !reads.contains(r.method))
        .toList();
    expect(writes.map((r) => r.method), List.filled(pushes, 'PUT'));
    for (final original in updates) {
      final update = writes.singleWhere(
        (r) => r.path == '${remote.path}${original.objectName}',
      );
      expect(update.headers['if-match'], original.etag);
      writes.remove(update);
    }
    if (createHistory) expect(writes.single.headers['if-none-match'], '*');
  }

  test(
    'H36 progress and H37 final completion survive restart and two syncs',
    () async {
      final progress = seed('6al_6am', '6al-h36');
      final finalDay = seed('6al_6am', '6am-h37');
      const progressUid = 'orlin-6al-h36@example.invalid';
      const finalUid = 'orlin-6am-h37@example.invalid';
      const rule = 'FREQ=MONTHLY;BYMONTHDAY=1,-1;BYSETPOS=-1;UNTIL=20270215';
      final completedAt = DateTime.utc(2027, 2, 1, 1);
      final tasks = await download();
      final partial = tasks.singleWhere((t) => t.uid == progressUid);
      final last = tasks.singleWhere((t) => t.uid == finalUid);
      expect(partial.status, TaskStatus.inProcess);
      expect(last.status, TaskStatus.needsAction);

      void checkTasks(List<Task> saved, TaskSyncStatus status) {
        expect(saved, hasLength(2));
        for (final task in saved) {
          expect(task.syncStatus, status);
          expect(task.dueIsDateOnly, isTrue);
          expect(task.pendingRepeatStart, isNull);
        }
        final renamed = saved.singleWhere((t) => t.uid == progressUid);
        expect(renamed.title, 'H36 Renamed');
        expect(renamed.dueAt, DateTime.utc(2027, 1, 20));
        expect(renamed.status, TaskStatus.inProcess);
        expect(renamed.sourceCalendarData, contains('PERCENT-COMPLETE:40'));
        final completed = saved.singleWhere((t) => t.uid == finalUid);
        expect(completed.dueAt, DateTime.utc(2027, 2, 1));
        expect(completed.status, TaskStatus.completed);
        expect(completed.completedAt, completedAt);
        expect(completed.recurrenceRule, rule);
      }

      _success(
        await repo.updateTask(
          partial.copyWith(
            title: 'H36 Renamed',
            updatedAt: completedAt,
            clearLastSyncedAt: true,
            syncStatus: partial.syncStatusAfterEdit,
          ),
        ),
      );
      _success(
        await setTaskCompletion(repo, last, completed: true, now: completedAt),
      );
      await failUpload();
      checkTasks(
        _success(await repo.loadPendingSyncTasks()),
        TaskSyncStatus.pendingUpdate,
      );
      await restart();
      checkTasks(
        _success(await repo.loadPendingSyncTasks()),
        TaskSyncStatus.pendingUpdate,
      );
      for (final firstSync in [true, false]) {
        await sync(updates: firstSync ? [progress, finalDay] : []);
        checkTasks(_success(await repo.loadTasks()), TaskSyncStatus.synced);
        expect(remote.objects, hasLength(2));
        final body = remote.objects[progress.objectName]!.calendarData;
        expect(body, contains('UID:$progressUid\r\n'));
        expect(body, contains('SUMMARY:H36 Renamed\r\n'));
        expect(body, contains('STATUS:IN-PROCESS\r\n'));
        expect(body, contains('PERCENT-COMPLETE:40\r\n'));
        final completed = remote.objects[finalDay.objectName]!.calendarData;
        expect(completed, contains('UID:$finalUid\r\n'));
        expect(completed, contains('STATUS:COMPLETED\r\n'));
        expect(completed, contains('COMPLETED:20270201T010000Z\r\n'));
        expect(completed, contains('PERCENT-COMPLETE:100\r\n'));
        expect(completed, contains('RRULE:$rule\r\n'));
      }
    },
  );

  test(
    'H39 ambiguous next deadline stays unchanged across restart and two syncs',
    () async {
      final original = seed(zones, '6ao-h39');
      final task = (await download()).single;
      expect(task.uid, 'orlin-6ao-h39@example.invalid');
      final due = DateTime.utc(2027, 4, 2, 16, 30);
      // The next deadline would be the second 02:30 in Sydney.
      final result = await setTaskCompletion(
        repo,
        task,
        completed: true,
        now: due,
      );
      expect(
        (result as Failure<Task>).error.code,
        AppErrorCode.validationFailed,
      );
      Future<void> checkUnchanged() async {
        expect(_success(await repo.loadPendingSyncTasks()), isEmpty);
        final saved = _success(await repo.loadTasks()).single;
        expect(saved.uid, task.uid);
        expect(saved.status, TaskStatus.needsAction);
        expect(saved.syncStatus, TaskSyncStatus.synced);
        expect(saved.dueAt, due);
        expect(saved.reminderAt, due.subtract(const Duration(minutes: 15)));
        expect(saved.recurrenceRule, 'FREQ=DAILY;COUNT=2');
        expect(saved.pendingRepeatStart, isNull);
        expect(saved.sourceCalendarData, task.sourceCalendarData);
        expect(remote.objects.values.single, same(original));
      }

      await checkUnchanged();
      await restart();
      await checkUnchanged();
      expect(server.requests, isEmpty);
      for (var pass = 0; pass < 2; pass++) {
        await sync();
        await checkUnchanged();
      }
    },
  );

  // Perth times in October 2027. Dates without a clock stay all-day.
  for (final (id, fixture, firstDue, firstAlarm, nextStart, due, alarm) in [
    ('6an-h38', zones, at(2, 17), at(1, 17), at(3, 16), at(3, 17), at(2, 18)),
    ('6ap-h40', mixed, at(2, 17), at(1, 17), at(3, 16), at(3, 17), at(2, 18)),
    ('6ap-h41', mixed, at(2, 17), at(1, 17), at(3, 15), at(3, 16), at(2, 16)),
    ('6aq-h42', mixed, at(3, 17), at(2, 18), at(4, 16), at(4, 17), at(3, 17)),
    ('6as-h43', '6as', at(2, 17), at(1, 16), at(3, 15), at(3, 16), at(2, 16)),
    ('6au-h44', '6au', date(5), at(2, 18), date(4), date(6), at(3, 18)),
  ]) {
    test('$id offline completion survives restart and two syncs', () async {
      final original = seed(fixture, id);
      final uid = 'orlin-$id@example.invalid';
      final rule = 'FREQ=DAILY;COUNT=${id == '6aq-h42' ? 3 : 2}';
      final dateOnly = id == '6au-h44';
      final completedAt = firstDue.add(const Duration(minutes: 5));

      String checkPair(List<Task> tasks, {required bool queued}) {
        expect(tasks, hasLength(2));
        final series = tasks.singleWhere((t) => t.uid == uid);
        expect(series.status, TaskStatus.needsAction);
        expect(series.dueAt, due);
        expect(series.dueIsDateOnly, dateOnly);
        expect(series.reminderAt, alarm);
        expect(series.recurrenceRule, rule);
        expect(series.pendingRepeatStart, queued ? nextStart : null);
        expect(
          series.syncStatus,
          queued ? TaskSyncStatus.pendingUpdate : TaskSyncStatus.synced,
        );
        final history = tasks.singleWhere((t) => t.uid != uid);
        expect(history.title, series.title);
        expect(history.status, TaskStatus.completed);
        expect(history.completedAt, completedAt);
        expect(history.dueAt, firstDue);
        expect(history.dueIsDateOnly, dateOnly);
        expect(history.reminderAt, isNull);
        expect(history.recurrenceRule, isNull);
        expect(
          history.syncStatus,
          queued ? TaskSyncStatus.pendingCreate : TaskSyncStatus.synced,
        );
        return history.uid;
      }

      final task = (await download()).single;
      expect(task.uid, uid);
      expect(task.dueAt, firstDue);
      expect(task.dueIsDateOnly, dateOnly);
      expect(task.reminderAt, firstAlarm);
      _success(
        await setTaskCompletion(repo, task, completed: true, now: completedAt),
      );

      await failUpload();
      final historyUid = checkPair(
        _success(await repo.loadPendingSyncTasks()),
        queued: true,
      );
      await restart();
      expect(
        checkPair(_success(await repo.loadPendingSyncTasks()), queued: true),
        historyUid,
      );
      for (final firstSync in [true, false]) {
        await sync(
          updates: firstSync ? [original] : [],
          createHistory: firstSync,
        );
        expect(
          checkPair(_success(await repo.loadTasks()), queued: false),
          historyUid,
        );
        expect(remote.objects, hasLength(2));
        final series = remote.objects['$id.ics']!.calendarData;
        expect(series, contains('UID:$uid\r\n'));
        expect(series, contains('RRULE:$rule\r\n'));
        expect(
          series,
          contains(switch (id) {
            '6as-h43' => 'TRIGGER:-P1D',
            '6au-h44' => 'TRIGGER:-PT6H',
            _ => 'TRIGGER;RELATED=END:-P1D',
          }),
        );
        switch (id) {
          case '6an-h38':
            expect(series, contains('DTSTART;TZID=$perth:20271003T160000'));
            expect(
              series,
              contains('DUE;TZID=Australia/Sydney:20271003T200000'),
            );
            expect(
              series,
              contains('REPEAT:2\r\nDURATION:PT5M\r\nX-ORLIN-TEST:H38'),
            );
          case '6au-h44':
            expect(series, contains('DTSTART;VALUE=DATE:20271004'));
            expect(series, contains('DUE;VALUE=DATE:20271006'));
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
