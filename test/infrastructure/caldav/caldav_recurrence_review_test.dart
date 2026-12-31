import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
import 'package:orlin_tasks/infrastructure/caldav/icalendar_advance.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

import '../../support/fake_caldav_server.dart';

void main() {
  const perth = 'Australia/Perth';
  final edit = DateTime.utc(2026, 12, 29, 4);
  late FakeCalDavServer server;
  late FakeCalDavTaskCollection remote;
  late HttpCalDavDiscoveryService calDav;
  late CalDavAccount account;
  late String path;
  late AppDatabase database;
  late SqliteTaskRepository repo;

  void openCache() {
    database = AppDatabase.open(path, localTimeZoneId: perth);
    repo = SqliteTaskRepository(database: database);
  }

  setUp(() async {
    server = await FakeCalDavServer.start();
    addTearDown(server.close);
    final client = server.createClient();
    addTearDown(client.close);
    calDav = HttpCalDavDiscoveryService(client: client, localTimeZoneId: perth);
    remote = server
        .addAccount(username: 'demo', password: 'test')
        .addTaskCollection(id: 'tasks', displayName: 'Tasks');
    account = CalDavAccount(
      accountId: 'demo',
      displayName: 'Demo',
      serverUrl: server.accountUrl('demo'),
      principalUrl: server.principalUrl('demo'),
      homeSetUrl: server.homeSetUrl('demo'),
      createdAt: edit,
      updatedAt: edit,
    );
    final directory = Directory.systemTemp.createTempSync('orlin-recurrence-');
    addTearDown(() => directory.deleteSync(recursive: true));
    path = '${directory.path}/cache.sqlite';
    openCache();
    addTearDown(() => database.close());
    _success(
      await SqliteAccountRepository(database: database).saveAccount(account),
    );
  });

  Future<void> restart() async {
    database.close();
    openCache();
    account = _success(
      await SqliteAccountRepository(database: database).loadConfiguredAccount(),
    )!;
  }

  Future<TaskSyncSummary> sync() async {
    final service = TaskSyncService(
      taskRepository: repo,
      calDavService: calDav,
      credentialStore: _Credentials(),
    );
    return _success(await service.syncAccount(account));
  }

  Future<List<Task>> rows() async => _success(await repo.loadTasks());

  Future<void> rename(Task original, String title) async {
    _success(
      await repo.updateTask(
        original.copyWith(
          title: title,
          updatedAt: edit,
          clearLastSyncedAt: true,
          syncStatus: original.syncStatusAfterEdit,
        ),
      ),
    );
  }

  test('H07 and H09 distinguish a sort update from changed starts', () async {
    const excluded = 'EXDATE;VALUE=DATE:20270119';
    const order = 'X-APPLE-SORT-ORDER:42';
    final original = _resource(
      'phase6c-recurrence',
      'phase6c-h07@orlin.invalid',
    );
    final control = _resource(
      'phase6c-recurrence',
      'phase6c-h09@orlin.invalid',
    );
    String sorted(String data) =>
        data.replaceFirst('END:VTODO', '$order\r\nEND:VTODO');
    String equalDates(String data, int day) => sorted(data).replaceFirst(
      'DTSTART;VALUE=DATE:202701${day - 1}',
      'DTSTART;VALUE=DATE:202701$day',
    );

    Future<void> readPair(
      String h07,
      String h09, {
      bool ambiguous = false,
    }) async {
      final first = remote.putObject(objectName: 'h07.ics', calendarData: h07);
      final second = remote.putObject(objectName: 'h09.ics', calendarData: h09);
      final summary = await sync();
      expect(summary.hasWarnings, isFalse);
      expect(summary.pushedChanges, 0);
      final tasks = await rows();
      expect(tasks, hasLength(2));
      final series = tasks.singleWhere(
        (task) => task.uid == 'phase6c-h07@orlin.invalid',
      );
      final other = tasks.singleWhere(
        (task) => task.uid == 'phase6c-h09@orlin.invalid',
      );
      expect(series.etag, first.etag);
      expect(other.etag, second.etag);
      expect(series.sourceCalendarData, contains(excluded));
      expect(other.sourceCalendarData, isNot(contains('EXDATE')));
      expect(series.recurrenceRule, 'FREQ=DAILY;COUNT=3');
      expect(other.recurrenceRule, 'FREQ=DAILY;COUNT=2');
      expect(series.dueAt, DateTime.utc(2027, 1, ambiguous ? 20 : 21));
      expect(other.dueAt, DateTime.utc(2027, 1, 21));
      if (!ambiguous) {
        expect(advanceCalendarTask(series)?.dueAt, DateTime.utc(2027, 1, 22));
      }
    }

    await readPair(original, control);
    await readPair(sorted(original), sorted(control));
    await readPair(
      equalDates(original, 20),
      equalDates(control, 21),
      ambiguous: true,
    );
    await restart();
    final ambiguous = (await rows()).singleWhere(
      (task) => task.uid == 'phase6c-h07@orlin.invalid',
    );
    expect(ambiguous.dueAt, DateTime.utc(2027, 1, 20));
    expect(ambiguous.sourceCalendarData, contains(order));
    final attempt = await setTaskCompletion(
      repo,
      ambiguous,
      completed: true,
      now: edit,
    );
    expect(
      (attempt as Failure<Task>).error.code,
      AppErrorCode.validationFailed,
    );
    expect(_success(await repo.loadPendingSyncTasks()), isEmpty);
    expect((await rows()).where((task) => task.isCompleted), isEmpty);
    await readPair(sorted(original), sorted(control));
    expect(
      server.requests.map((r) => r.method),
      everyElement(isIn(['PROPFIND', 'REPORT', 'GET'])),
    );
  });

  // Start with the two remaining occurrences after the 6X and 6Z checks.
  // The alternative values simulate a stored change matching the UI label.
  // No live client export has established such a change.
  for (final (id, file, uid, oldStart, start, oldDue, due, rule, following) in [
    (
      'H23',
      'phase6vwx-repeats',
      'phase6x-h23@orlin.invalid',
      '20270111',
      '20280110',
      '20270112',
      '20280111',
      'FREQ=YEARLY;BYWEEKNO=2,-2;BYDAY=MO;COUNT=2',
      DateTime.utc(2028, 12, 19),
    ),
    (
      'H25',
      'phase6yzaa-repeats',
      'phase6z-h25@orlin.invalid',
      '20270118T070000Z',
      '20270125T070000Z',
      '20270118T073000Z',
      '20270125T073000Z',
      'FREQ=WEEKLY;BYDAY=MO,FR;BYHOUR=1,7;BYSETPOS=2,-2;COUNT=2',
      DateTime.utc(2027, 1, 29, 1, 30),
    ),
  ]) {
    for (final changed in [false, true]) {
      final outcome = changed
          ? 'flags a changed schedule'
          : 'keeps both starts';
      test('$id rename $outcome after restart and two syncs', () async {
        final master = remote.addTask(
          objectName: '$id.ics',
          calendarData: _resource(file, uid)
              .replaceFirst(oldStart, start)
              .replaceFirst(oldDue, due)
              .replaceFirst('COUNT=4', 'COUNT=2'),
        );
        final allDay = id == 'H23';
        final deadline = DateTime.parse(allDay ? '${due}T000000Z' : due);
        void checkSchedule(Task task) {
          expect(task.uid, uid);
          expect(task.dueIsDateOnly, allDay);
          expect(task.dueAt, deadline);
          expect(task.recurrenceRule, rule);
          final next = advanceCalendarTask(task)!;
          expect(next.dueAt, following);
          expect(advanceCalendarTask(next), isNull);
        }

        expect((await sync()).hasWarnings, isFalse);
        final before = (await rows()).single;
        checkSchedule(before);
        await rename(before, '$id Renamed');
        await restart();
        checkSchedule(_success(await repo.loadPendingSyncTasks()).single);
        server.requests.clear();
        server.normalizeUpload = (body) {
          // Refold a harmless line to force verification by GET.
          if (!changed) return body.replaceFirst('Renamed', 'Re\r\n named');
          if (allDay) {
            return body
                .replaceFirst(start, '20280117')
                .replaceFirst(due, '20280118');
          }
          return body.replaceFirst(rule, 'FREQ=DAILY;COUNT=1');
        };
        expect((await sync()).hasWarnings, changed);
        await restart();
        expect((await sync()).pushedChanges, 0);
        final put = server.requests.singleWhere((r) => r.method == 'PUT');
        expect(put.headers['if-match'], master.etag);
        expect(server.requests.map((r) => r.method), contains('GET'));
        final lines = unfoldContentLines(put.body);
        final type = allDay ? ';VALUE=DATE' : '';
        expect(lines, contains('DTSTART$type:$start'));
        expect(lines, contains('DUE$type:$due'));
        expect(lines, contains('RRULE:$rule'));
        final saved = (await rows()).single;
        expect(saved.title, '$id Renamed');
        expect(saved.etag, remote.objects.values.single.etag);
        if (changed) {
          expect(saved.syncStatus, TaskSyncStatus.syncConflict);
          checkSchedule(saved.conflictDraft!);
          if (allDay) {
            expect(saved.dueAt, DateTime.utc(2028, 1, 18));
          } else {
            expect(saved.dueAt, deadline);
            expect(saved.recurrenceRule, 'FREQ=DAILY;COUNT=1');
          }
        } else {
          expect(saved.syncStatus, TaskSyncStatus.synced);
          expect(saved.conflictDraft, isNull);
          checkSchedule(saved);
        }
      });
    }
  }

  test('H30–H35 keep the queued edits across an offline restart', () async {
    final uids = <String, String>{};
    for (final (fixture, ids) in const [
      ('phase6ag-repeats', ['H30', 'H31', 'H32']),
      ('phase6aj-verification', ['H33', 'H34', 'H35']),
    ]) {
      for (final id in ids) {
        final uid =
            '${fixture.split('-').first}-${id.toLowerCase()}@orlin.invalid';
        uids[id] = uid;
        remote.addTask(
          objectName: '$id.ics',
          calendarData: _resource(fixture, uid),
        );
      }
    }
    expect((await sync()).hasWarnings, isFalse);
    server.requests.clear();
    final initial = await rows();
    Task task(List<Task> tasks, String id) =>
        tasks.singleWhere((t) => t.uid == uids[id]);
    expect(task(initial, 'H32').reminderAt, DateTime.utc(2027, 4, 3, 1, 15));
    expect(task(initial, 'H33').reminderAt, DateTime.utc(2027, 1, 20, 0, 45));
    expect(task(initial, 'H34').dueAt, DateTime.utc(2027, 1, 20, 3));
    expect(task(initial, 'H35').dueAt, DateTime.utc(2027, 1, 20, 5, 30));
    final blocked = await setTaskCompletion(
      repo,
      task(initial, 'H30'),
      completed: true,
      now: edit,
    );
    expect(
      (blocked as Failure<Task>).error.code,
      AppErrorCode.validationFailed,
    );
    _success(
      await setTaskCompletion(
        repo,
        task(initial, 'H31'),
        completed: true,
        now: edit,
      ),
    );
    const renames = ['H32', 'H33', 'H34', 'H35'];
    for (final id in renames) {
      await rename(task(initial, id), '$id Renamed');
    }
    await restart();
    expect(server.requests, isEmpty);

    // Compare alarm details, categories, links and floating times as well.
    final edited = RegExp(r'^(SUMMARY|DTSTAMP|LAST-MODIFIED):');
    Iterable<String> details(Task task) =>
        unfoldContentLines(task.sourceCalendarData!)
            .where((line) => !edited.hasMatch(line));

    void check(List<Task> tasks, {required bool pending}) {
      expect(tasks, hasLength(7));
      final h30 = task(tasks, 'H30');
      expect(h30.syncStatus, TaskSyncStatus.synced);
      expect(h30.dueAt, DateTime.utc(2027, 4, 2, 16, 30));
      expect(h30.sourceCalendarData, task(initial, 'H30').sourceCalendarData);
      final done = tasks.singleWhere((t) => t.isCompleted);
      expect(done.uid, isNot(isIn(uids.values)));
      expect(done.title, task(initial, 'H31').title);
      expect(done.dueAt, DateTime.utc(2027, 4, 2, 15, 30));
      expect(
        done.syncStatus,
        pending ? TaskSyncStatus.pendingCreate : TaskSyncStatus.synced,
      );
      final h31 = task(tasks, 'H31');
      expect(h31.dueAt, DateTime.utc(2027, 4, 3, 15, 30));
      expect(h31.recurrenceRule, 'FREQ=DAILY;COUNT=2');
      final status = pending
          ? TaskSyncStatus.pendingUpdate
          : TaskSyncStatus.synced;
      expect(h31.syncStatus, status);
      for (final id in renames) {
        final saved = task(tasks, id);
        expect(saved.syncStatus, status);
        final before = task(initial, id);
        expect(saved.title, '$id Renamed');
        expect(saved.dueAt, before.dueAt);
        expect(saved.reminderAt, before.reminderAt);
        expect(saved.recurrenceRule, before.recurrenceRule);
        expect(details(saved), details(before), reason: id);
      }
    }

    check(await rows(), pending: true);
    expect(_success(await repo.loadPendingSyncTasks()), hasLength(6));
    for (final count in [6, 0]) {
      server.requests.clear();
      final result = await sync();
      expect(result.hasWarnings, isFalse);
      expect(result.pushedChanges, count);
      expect(server.requests.where((r) => r.method == 'PUT'), hasLength(count));
      expect(_success(await repo.loadPendingSyncTasks()), isEmpty);
      check(await rows(), pending: false);
      expect(remote.objects, hasLength(7));
      expect(
        remote.objects['H31.ics']!.calendarData,
        contains('DUE;TZID=Australia/Sydney:20270404T023000'),
      );
    }
  });
}

// Keep the calendar's timezone definitions. CalDAV serves one UID per resource.
String _resource(String file, String uid) => File('test/fixtures/$file.ics')
    .readAsStringSync()
    .replaceAllMapped(
      RegExp(r'BEGIN:VTODO.*?END:VTODO\r?\n', dotAll: true),
      (match) => match[0]!.contains('UID:$uid') ? match[0]! : '',
    );

T _success<T>(Result<T> result) => switch (result) {
  Success(:final value) => value,
  Failure(:final error) => fail(error.code.name),
};

class _Credentials extends Fake implements SecureCredentialStore {
  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) async => Success(kind == CredentialKind.username ? accountId : 'test');
}
