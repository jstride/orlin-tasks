import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

const _overrideFirst = '''BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Orlin//Tests//EN
BEGIN:VTODO
UID:series
DTSTAMP:20260623T090000Z
RECURRENCE-ID:20260630T090000Z
SUMMARY:Override
END:VTODO
BEGIN:VTODO
UID:series
DTSTAMP:20260623T090000Z
DTSTART:20260623T090000Z
RRULE:FREQ=WEEKLY
SUMMARY:Master
END:VTODO
END:VCALENDAR''';

void main() {
  late AppDatabase database;
  late SqliteAccountRepository accountRepository;
  late SqliteTaskRepository taskRepository;

  setUp(() {
    database = AppDatabase.inMemory();
    accountRepository = SqliteAccountRepository(database: database);
    taskRepository = SqliteTaskRepository(database: database);
  });

  tearDown(() {
    database.close();
  });

  Future<void> saveAccount() async {
    final now = DateTime.utc(2026, 6, 23);
    final result = await accountRepository.saveAccount(
      CalDavAccount(
        accountId: 'account-1',
        displayName: 'demo',
        serverUrl: Uri.parse('https://example.com/caldav/'),
        principalUrl: Uri.parse('https://example.com/principals/demo/'),
        homeSetUrl: Uri.parse('https://example.com/calendars/demo/'),
        createdAt: now,
        updatedAt: now,
      ),
    );
    expect(result, isA<Success<void>>());
  }

  TaskCollection collection() {
    return TaskCollection(
      collectionId: 'collection-1',
      accountId: 'account-1',
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://example.com/calendars/demo/tasks/'),
      calendarColorHex: '#3D5A47',
      syncToken: 'sync-1',
      ctag: 'ctag-1',
      lastSyncedAt: DateTime.utc(2026, 6, 23, 9),
    );
  }

  Task task({
    required String localId,
    required String uid,
    required String title,
    DateTime? dueAt,
    bool dueIsDateOnly = false,
    int? manualOrder,
  }) {
    final now = DateTime.utc(2026, 6, 23, 9);
    return Task(
      localId: localId,
      accountId: 'account-1',
      collectionId: 'collection-1',
      remoteUri: Uri.parse(localId),
      uid: uid,
      etag: '"etag-$uid"',
      title: title,
      description: 'Stored locally',
      status: TaskStatus.needsAction,
      dueAt: dueAt,
      dueIsDateOnly: dueIsDateOnly,
      createdAt: now,
      updatedAt: now,
      lastSyncedAt: now,
      syncStatus: TaskSyncStatus.synced,
      manualOrder: manualOrder,
    );
  }

  group('unfinished move copies', () {
    const copiedTag = '"copied"';
    late TaskCollection destination;
    late Task pending;
    late Task copy;
    late Uri target;

    setUp(() async {
      await saveAccount();
      final source = collection();
      destination = source.copyWith(
        collectionId: 'archive',
        collectionUrl: source.collectionUrl.resolve('../archive/'),
      );
      final uri = source.collectionUrl.resolve('item.ics');
      target = destination.collectionUrl.resolve('item.ics');
      pending = task(
        localId: uri.toString(),
        uid: 'item',
        title: 'Offline edit',
      ).copyWith(
        localId: calDavResourceId(source.accountId, uri),
        collectionId: destination.collectionId,
        remoteCollectionId: source.collectionId,
        syncStatus: TaskSyncStatus.pendingUpdate,
      );
      copy = pending.copyWith(
        localId: calDavResourceId(source.accountId, target),
        remoteUri: target,
        remoteCollectionId: destination.collectionId,
        etag: copiedTag,
        title: 'Original',
        syncStatus: TaskSyncStatus.synced,
      );
      await taskRepository.saveTaskCollection(source);
      await taskRepository.saveTaskCollection(destination);
      expect(await taskRepository.updateTask(pending), isA<Success<Task>>());
    });

    Future<void> record() async {
      final result = await taskRepository.recordTaskCopy(
        pending,
        target,
        copiedTag,
      );
      expect(result, isA<Success<void>>());
    }

    test('single and bulk delete protect both sides of a move', () async {
      Future<void> rejectDelete(Task task) async {
        expect(
          await taskRepository.deleteTask(task.localId),
          isA<Failure<void>>(),
        );
        expect(await taskRepository.deleteTasks([task]), isA<Failure<void>>());
      }

      await rejectDelete(pending);
      await record();
      await taskRepository.updateTask(copy);
      await rejectDelete(copy);
      await rejectDelete(pending);
      expect(
        database.raw.select('SELECT * FROM task_move_copies'),
        hasLength(1),
      );
      expect(
        (await taskRepository.loadTasks() as Success<List<Task>>).value,
        hasLength(2),
      );
    });

    test('queued DELETE matches an encoded copy only in its account', () async {
      final encoded = target.resolve('person%40example.org.ics');
      final reported = target.resolve('person@example.org.ics');
      expect(
        await taskRepository.recordTaskCopy(pending, encoded, copiedTag),
        isA<Success<void>>(),
      );
      final queued = copy.copyWith(
        localId: calDavResourceId(copy.accountId, reported),
        remoteUri: reported,
        syncStatus: TaskSyncStatus.pendingDelete,
      );
      final check = taskRepository.checkDeleteAgainstMoves;
      expect(await check(queued), isA<Failure<void>>());
      // An older cache can still key the source by its URL alone.
      final source = pending.copyWith(
        localId: pending.remoteUri.toString(),
        collectionId: pending.remoteCollectionId,
        syncStatus: TaskSyncStatus.pendingDelete,
      );
      expect(await check(source), isA<Failure<void>>());
      expect(
        await check(queued.copyWith(accountId: 'other')),
        isA<Success<void>>(),
      );
      await taskRepository.removeTask(pending.localId);
      expect(await check(queued), isA<Success<void>>());
      expect(await check(source), isA<Success<void>>());
    });

    test('a receipt survives edits, rejection and restart', () async {
      final before = await taskRepository.copiedTaskEtag(pending, target);
      expect((before as Success<String?>).value, isNull);
      for (final invalid in ['*', 'W/"weak"', '"a", "b"', 'unquoted']) {
        expect(
          await taskRepository.recordTaskCopy(pending, target, invalid),
          isA<Failure<void>>(),
        );
      }
      await record();
      await record();
      final edit = pending.copyWith(title: 'Edited again');
      await taskRepository.updateTask(edit);
      final rejected = edit.copyWith(syncStatus: TaskSyncStatus.syncError);
      await taskRepository.updateTask(rejected);
      final directory = Directory.systemTemp.createTempSync('orlin_move');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}${Platform.pathSeparator}tasks.sqlite';
      database.raw.execute('VACUUM INTO ?', [path]);
      final reopened = AppDatabase.open(path);
      addTearDown(reopened.close);
      final repo = SqliteTaskRepository(database: reopened);
      final receipt = await repo.copiedTaskEtag(rejected, target);
      expect((receipt as Success<String?>).value, copiedTag);
      final other = await repo.copiedTaskEtag(
        rejected,
        target.resolve('other.ics'),
      );
      expect((other as Success<String?>).value, isNull);

      final source = pending.copyWith(
        collectionId: collection().collectionId,
        title: 'Original',
        syncStatus: TaskSyncStatus.synced,
      );
      final refresh = await repo.saveRemoteSnapshot(
        collections: [collection(), destination],
        tasks: [source, copy],
      );
      expect(refresh, isA<Success<void>>());
      final rows = await repo.loadTasks() as Success<List<Task>>;
      final saved = rows.value.single;
      expect(saved.title, edit.title);
      expect(saved.syncStatus, TaskSyncStatus.syncError);
      expect(saved.localId, pending.localId);
      await repo.updateTask(edit);
      final result = await repo.applyUploadedTask(
        submitted: edit,
        uploaded: copy.copyWith(title: edit.title),
      );
      expect((result as Success<Task>).value.localId, copy.localId);
      expect(reopened.raw.select('SELECT * FROM task_move_copies'), isEmpty);
    });

    test('a changed target surfaces and blocks automatic completion', () async {
      await record();
      final changed = copy.copyWith(title: 'Remote edit', etag: '"changed"');
      await taskRepository.saveRemoteSnapshot(
        collections: [destination],
        tasks: [changed],
      );
      final rows = await taskRepository.loadTasks() as Success<List<Task>>;
      expect(
        rows.value.map((t) => t.title),
        unorderedEquals([pending.title, changed.title]),
      );
      expect(
        await taskRepository.copiedTaskEtag(pending, target),
        isA<Failure<String?>>(),
      );
    });

    test('local edits at the target block recording and resuming', () async {
      final local = copy.copyWith(syncStatus: TaskSyncStatus.pendingUpdate);
      await taskRepository.updateTask(local);
      expect(
        await taskRepository.recordTaskCopy(pending, target, copiedTag),
        isA<Failure<void>>(),
      );
      await taskRepository.removeTask(local.localId);
      await record();
      await taskRepository.updateTask(local);
      expect(
        await taskRepository.copiedTaskEtag(pending, target),
        isA<Failure<String?>>(),
      );
      await taskRepository.removeTask(pending.localId);
      expect(database.raw.select('SELECT * FROM task_move_copies'), isEmpty);
    });

    test('only the current source and destination can record a copy', () async {
      for (final stale in [
        pending.copyWith(accountId: 'other'),
        pending.copyWith(localId: 'other'),
        pending.copyWith(uid: 'other'),
        pending.copyWith(remoteUri: pending.remoteUri!.resolve('other.ics')),
        pending.copyWith(etag: '"other"'),
        pending.copyWith(collectionId: 'other'),
      ]) {
        expect(
          await taskRepository.recordTaskCopy(stale, target, copiedTag),
          isA<Failure<void>>(),
        );
      }
      await record();
      final changed = pending.copyWith(etag: '"new-source"');
      await taskRepository.updateTask(changed);
      final fresh = await taskRepository.copiedTaskEtag(changed, target);
      expect((fresh as Success<String?>).value, isNull);
      await taskRepository.updateTask(
        changed.copyWith(syncStatus: TaskSyncStatus.syncConflict),
      );
      expect(
        await taskRepository.recordTaskCopy(changed, target, copiedTag),
        isA<Failure<void>>(),
      );
    });

    test('a new confirmed href replaces only a stale receipt', () async {
      await record();
      final next = target.resolve('next.ics');
      expect(
        await taskRepository.recordTaskCopy(pending, next, '"next"'),
        isA<Success<void>>(),
      );
      final old = await taskRepository.copiedTaskEtag(pending, target);
      expect((old as Success<String?>).value, isNull);
      final active = await taskRepository.copiedTaskEtag(pending, next);
      expect((active as Success<String?>).value, '"next"');
      expect(
        await taskRepository.recordTaskCopy(pending, next, '"other"'),
        isA<Failure<void>>(),
      );
    });
  });

  test('snapshots and pending edits round-trip the source VTODO index', () async {
    await saveAccount();
    final series = task(
      localId: 'series.ics',
      uid: 'series',
      title: 'Master',
    ).copyWith(sourceCalendarData: _overrideFirst, sourceTodoIndex: 1);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection()],
      tasks: [series],
    );
    final rows = await taskRepository.loadTasks();
    final cached = (rows as Success<List<Task>>).value.single;
    expect(cached.sourceTodoIndex, 1);
    expect(cached.sourceCalendarData, _overrideFirst);

    // When a local edit omits the server copy, retain both it and its index.
    await taskRepository.updateTask(
      cached.copyWith(
        title: 'Edited',
        clearSourceCalendarData: true,
        syncStatus: TaskSyncStatus.pendingUpdate,
      ),
    );
    final snapshot = await taskRepository.saveRemoteSnapshot(
      collections: [collection()],
      tasks: [series],
    );
    expect(snapshot, isA<Success<void>>());
    final pending = await taskRepository.loadPendingSyncTasks();
    final edit = (pending as Success<List<Task>>).value.single;
    expect(edit.title, 'Edited');
    expect(edit.sourceTodoIndex, 1);
    expect(edit.sourceCalendarData, _overrideFirst);

    // A replacement source with no explicit index must not inherit the old one.
    await taskRepository.updateTask(
      edit.copyWith(sourceCalendarData: _overrideFirst),
    );
    final updated = await taskRepository.loadPendingSyncTasks();
    expect(
      (updated as Success<List<Task>>).value.single.sourceTodoIndex,
      isNull,
    );
  });

  test(
    'upgrade preserves first-VTODO edits and permits new null indices',
    () async {
      await saveAccount();
      final old =
          task(
            localId: 'series.ics',
            uid: 'series',
            title: 'Edited override',
            manualOrder: 7,
          ).copyWith(
            sourceCalendarData: _overrideFirst,
            syncStatus: TaskSyncStatus.pendingUpdate,
          );
      await taskRepository.saveTaskCollection(collection());
      await taskRepository.updateTask(old);

      // Make a file-backed copy of the previous schema for the upgrade.
      final directory = Directory.systemTemp.createTempSync('orlin_todo_index');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}${Platform.pathSeparator}tasks.sqlite';
      database.raw
        ..execute('ALTER TABLE tasks DROP COLUMN source_todo_index')
        ..execute('ALTER TABLE tasks DROP COLUMN last_pushed_at_ms')
        ..execute('VACUUM INTO ?', [path]);
      final upgraded = AppDatabase.open(path);
      addTearDown(upgraded.close);
      final repository = SqliteTaskRepository(database: upgraded);
      final pending = await repository.loadPendingSyncTasks();
      final migrated = (pending as Success<List<Task>>).value.single;
      expect(migrated.sourceTodoIndex, 0);
      expect(migrated.sourceCalendarData, _overrideFirst);
      expect(migrated.title, old.title);
      expect(migrated.etag, old.etag);
      expect(migrated.manualOrder, old.manualOrder);
      expect(migrated.syncStatus, TaskSyncStatus.pendingUpdate);

      final fresh = task(localId: 'new.ics', uid: 'new', title: 'New');
      await repository.createTask(fresh);
      final reopened = AppDatabase.open(path);
      addTearDown(reopened.close);
      final rows = await SqliteTaskRepository(database: reopened).loadTasks();
      final tasks = (rows as Success<List<Task>>).value;
      expect(tasks.singleWhere((t) => t.uid == 'new').sourceTodoIndex, isNull);
      expect(tasks.singleWhere((t) => t.uid == 'series').sourceTodoIndex, 0);
    },
  );

  test('bulk task update commits atomically and emits once', () async {
    await saveAccount();
    final first = task(localId: 'task-1.ics', uid: 'task-1', title: 'First');
    final second = task(localId: 'task-2.ics', uid: 'task-2', title: 'Second');
    await taskRepository.saveRemoteSnapshot(
      collections: [collection()],
      tasks: [first, second],
    );
    final emissions = <List<Task>>[];
    final subscription = taskRepository.watchTasks().listen(emissions.add);
    addTearDown(subscription.cancel);
    await Future<void>.delayed(Duration.zero);
    emissions.clear();

    final result = await taskRepository.updateTasks([
      first.copyWith(priority: 1, syncStatus: TaskSyncStatus.pendingUpdate),
      second.copyWith(priority: 1, syncStatus: TaskSyncStatus.pendingUpdate),
    ]);
    await Future<void>.delayed(Duration.zero);

    expect(result, isA<Success<List<Task>>>());
    expect(emissions, hasLength(1));
    expect(emissions.single, hasLength(2));
    expect(emissions.single.every((task) => task.priority == 1), isTrue);
  });

  test('stores account metadata without credentials', () async {
    final now = DateTime.utc(2026, 6, 23, 9);
    final account = CalDavAccount(
      accountId: 'account-1',
      displayName: 'demo',
      serverUrl: Uri.parse('https://example.com/caldav/'),
      principalUrl: Uri.parse('https://example.com/principals/demo/'),
      homeSetUrl: Uri.parse('https://example.com/calendars/demo/'),
      createdAt: now,
      updatedAt: now,
    );

    final saveResult = await accountRepository.saveAccount(account);
    expect(saveResult, isA<Success<void>>());

    final loadResult = await accountRepository.loadConfiguredAccount();
    final loaded = (loadResult as Success<CalDavAccount?>).value;

    expect(loaded, isNotNull);
    expect(loaded!.accountId, 'account-1');
    expect(loaded.serverUrl, account.serverUrl);
    expect(loaded.principalUrl, account.principalUrl);
    expect(loaded.homeSetUrl, account.homeSetUrl);

    final columns = database.raw.select('PRAGMA table_info(accounts)');
    expect(columns.map((row) => row['name']), isNot(contains('password')));
  });

  test('loads multiple accounts and can pause an account', () async {
    final now = DateTime.utc(2026, 6, 23, 9);
    final firstAccount = CalDavAccount(
      accountId: 'account-1',
      displayName: 'demo',
      serverUrl: Uri.parse('https://example.com/caldav/'),
      createdAt: now,
      updatedAt: now,
    );
    final secondAccount = CalDavAccount(
      accountId: 'account-2',
      displayName: 'work',
      serverUrl: Uri.parse('https://work.example.com/caldav/'),
      createdAt: now.add(const Duration(minutes: 1)),
      updatedAt: now.add(const Duration(minutes: 1)),
    );

    expect(
      await accountRepository.saveAccount(firstAccount),
      isA<Success<void>>(),
    );
    expect(
      await accountRepository.saveAccount(secondAccount),
      isA<Success<void>>(),
    );

    final accountsResult = await accountRepository.loadAccounts();
    final accounts = (accountsResult as Success<List<CalDavAccount>>).value;
    expect(accounts.map((account) => account.accountId), [
      'account-1',
      'account-2',
    ]);
    expect(accounts.every((account) => account.isEnabled), isTrue);

    final pauseResult = await accountRepository.setAccountEnabled(
      accountId: 'account-1',
      isEnabled: false,
    );
    expect(pauseResult, isA<Success<void>>());

    final configuredResult = await accountRepository.loadConfiguredAccount();
    final configured = (configuredResult as Success<CalDavAccount?>).value;
    expect(configured?.accountId, 'account-2');

    final allAccountsResult = await accountRepository.loadAccounts();
    final allAccounts =
        (allAccountsResult as Success<List<CalDavAccount>>).value;
    expect(
      allAccounts
          .singleWhere((account) => account.accountId == 'account-1')
          .isEnabled,
      isFalse,
    );
  });

  test('updates account connection metadata', () async {
    final createdAt = DateTime.utc(2026, 6, 23, 9);
    final updatedAt = DateTime.utc(2026, 6, 24, 9);
    await accountRepository.saveAccount(
      CalDavAccount(
        accountId: 'account-1',
        displayName: 'demo',
        serverUrl: Uri.parse('https://old.example.com/caldav/'),
        createdAt: createdAt,
        updatedAt: createdAt,
      ),
    );

    final updateResult = await accountRepository.updateAccountConnection(
      CalDavAccount(
        accountId: 'account-1',
        displayName: 'demo',
        serverUrl: Uri.parse('https://new.example.com/caldav/'),
        principalUrl: Uri.parse('https://new.example.com/principals/demo/'),
        homeSetUrl: Uri.parse('https://new.example.com/calendars/demo/'),
        createdAt: createdAt,
        updatedAt: updatedAt,
      ),
    );
    expect(updateResult, isA<Success<void>>());

    final accountsResult = await accountRepository.loadAccounts();
    final account =
        (accountsResult as Success<List<CalDavAccount>>).value.single;
    expect(account.serverUrl, Uri.parse('https://new.example.com/caldav/'));
    expect(
      account.principalUrl,
      Uri.parse('https://new.example.com/principals/demo/'),
    );
    expect(account.createdAt, createdAt);
    expect(account.updatedAt, updatedAt);
  });

  test(
    'clearing an account removes its cached collections and tasks',
    () async {
      await saveAccount();
      final taskCollection = collection();
      final cachedTask = task(
        localId: 'remote-1',
        uid: 'task-1',
        title: 'Cached task',
      );
      await taskRepository.saveRemoteSnapshot(
        collections: [taskCollection],
        tasks: [cachedTask],
      );

      final clearResult = await accountRepository.clearAccount('account-1');
      expect(clearResult, isA<Success<void>>());

      final accountsResult = await accountRepository.loadAccounts();
      expect((accountsResult as Success<List<CalDavAccount>>).value, isEmpty);
      final collectionsResult = await taskRepository.loadTaskCollections(
        'account-1',
      );
      expect(
        (collectionsResult as Success<List<TaskCollection>>).value,
        isEmpty,
      );
      final tasksResult = await taskRepository.loadTasks();
      expect((tasksResult as Success<List<Task>>).value, isEmpty);
    },
  );

  test('stores and reloads task collections and tasks', () async {
    await saveAccount();

    final taskCollection = collection();
    final dueAt = DateTime.utc(2026, 6, 24, 10);
    final cachedTask = task(
      localId: 'https://example.com/calendars/demo/tasks/task-1.ics',
      uid: 'task-1',
      title: 'Review local cache',
      dueAt: dueAt,
      manualOrder: 7,
    );

    final saveResult = await taskRepository.saveRemoteSnapshot(
      collections: [taskCollection],
      tasks: [cachedTask],
    );
    expect(saveResult, isA<Success<void>>());

    final collectionsResult = await taskRepository.loadTaskCollections(
      'account-1',
    );
    final collections =
        (collectionsResult as Success<List<TaskCollection>>).value;
    expect(collections, hasLength(1));
    expect(collections.single.displayName, 'Tasks');
    expect(collections.single.calendarColorHex, '#3D5A47');

    final tasksResult = await taskRepository.loadTasks();
    final tasks = (tasksResult as Success<List<Task>>).value;
    expect(tasks, hasLength(1));
    expect(tasks.single.title, 'Review local cache');
    expect(tasks.single.dueAt, dueAt);
    expect(tasks.single.syncStatus, TaskSyncStatus.synced);
    expect(tasks.single.manualOrder, 7);
  });

  test('keeps a date-only due apart from a timed due at 00:00 UTC', () async {
    await saveAccount();

    final result = await taskRepository.saveRemoteSnapshot(
      collections: [collection()],
      tasks: [
        task(
          localId: 'https://example.com/calendars/demo/tasks/day.ics',
          uid: 'day',
          title: 'Calendar day',
          dueAt: DateTime.utc(2026, 7, 3),
          dueIsDateOnly: true,
        ),
        task(
          // 08:00 in Perth: the same clock value, but a time of day.
          localId: 'https://example.com/calendars/demo/tasks/timed.ics',
          uid: 'timed',
          title: 'Timed at midnight UTC',
          dueAt: DateTime.utc(2026, 7, 3),
        ),
        task(
          localId: 'https://example.com/calendars/demo/tasks/none.ics',
          uid: 'none',
          title: 'No due',
        ),
      ],
    );
    expect(result, isA<Success<void>>());

    final loadedTasks =
        (await taskRepository.loadTasks() as Success<List<Task>>).value;
    final tasks = {for (final loaded in loadedTasks) loaded.uid: loaded};
    expect(tasks['day']!.dueIsDateOnly, isTrue);
    expect(tasks['day']!.dueAt, DateTime.utc(2026, 7, 3));
    expect(tasks['timed']!.dueIsDateOnly, isFalse);
    expect(tasks['timed']!.dueAt, DateTime.utc(2026, 7, 3));
    expect(tasks['none']!.dueIsDateOnly, isFalse);
  });

  test('updating a task can change it between a date and a time', () async {
    await saveAccount();
    final original = task(
      localId: 'https://example.com/calendars/demo/tasks/switch.ics',
      uid: 'switch',
      title: 'Switch',
      dueAt: DateTime.utc(2026, 7, 3),
      dueIsDateOnly: true,
    );
    await taskRepository.saveRemoteSnapshot(
      collections: [collection()],
      tasks: [original],
    );

    await taskRepository.updateTask(
      original.copyWith(
        dueAt: DateTime.utc(2026, 7, 3, 1),
        syncStatus: TaskSyncStatus.pendingUpdate,
      ),
    );
    var loaded =
        (await taskRepository.loadTasks() as Success<List<Task>>).value.single;
    expect(loaded.dueIsDateOnly, isFalse);

    await taskRepository.updateTask(
      loaded.copyWith(
        dueAt: DateTime.utc(2026, 7, 4),
        dueIsDateOnly: true,
        syncStatus: TaskSyncStatus.pendingUpdate,
      ),
    );
    loaded =
        (await taskRepository.loadTasks() as Success<List<Task>>).value.single;
    expect(loaded.dueIsDateOnly, isTrue);
    expect(loaded.dueAt, DateTime.utc(2026, 7, 4));
  });

  test('stores and reloads task collection colour metadata', () async {
    await saveAccount();

    final taskCollection = collection().copyWith(
      displayName: 'Personal',
      calendarColorHex: '#8DD7A5',
      colorSelection: const TaskCollectionPaletteColor('green'),
      metadataSyncStatus: TaskCollectionMetadataSyncStatus.pendingUpdate,
    );

    final saveResult = await taskRepository.saveTaskCollection(taskCollection);
    expect(saveResult, isA<Success<TaskCollection>>());

    final collectionsResult = await taskRepository.loadTaskCollections(
      'account-1',
    );
    final collections =
        (collectionsResult as Success<List<TaskCollection>>).value;
    final savedCollection = collections.single;
    expect(savedCollection.displayName, 'Personal');
    expect(savedCollection.calendarColorHex, '#8DD7A5');
    expect(savedCollection.colorSelection, isA<TaskCollectionPaletteColor>());
    expect(
      (savedCollection.colorSelection! as TaskCollectionPaletteColor)
          .paletteKey,
      'green',
    );
    expect(
      savedCollection.metadataSyncStatus,
      TaskCollectionMetadataSyncStatus.pendingUpdate,
    );

    final pendingResult = await taskRepository.loadPendingSyncCollections();
    final pending = (pendingResult as Success<List<TaskCollection>>).value;
    expect(pending.single.collectionId, taskCollection.collectionId);

    final customSave = await taskRepository.saveTaskCollection(
      taskCollection.copyWith(
        colorSelection: const TaskCollectionCustomColor(212),
      ),
    );
    expect(customSave, isA<Success<TaskCollection>>());
    final customCollectionsResult = await taskRepository.loadTaskCollections(
      'account-1',
    );
    final customCollection =
        (customCollectionsResult as Success<List<TaskCollection>>).value.single;
    expect(customCollection.colorSelection, isA<TaskCollectionCustomColor>());
    expect(
      (customCollection.colorSelection! as TaskCollectionCustomColor).hue,
      212,
    );
  });

  test('a delayed upload survives a missing REPORT across restart', () async {
    await saveAccount();
    final list = collection();
    final other = list.copyWith(
      collectionId: 'archive',
      collectionUrl: list.collectionUrl.resolve('../archive/'),
    );
    await taskRepository.saveTaskCollection(list);
    final pushedAt = DateTime.now().toUtc();
    final editedAt = pushedAt.subtract(const Duration(days: 2));
    final draft = Task(
      localId: 'local-draft',
      accountId: list.accountId,
      collectionId: list.collectionId,
      uid: 'delayed',
      title: 'Created offline',
      status: TaskStatus.needsAction,
      createdAt: editedAt,
      updatedAt: editedAt,
      syncStatus: TaskSyncStatus.pendingCreate,
    );
    await taskRepository.createTask(draft);
    final uri = list.collectionUrl.resolve('new.ics');
    final uploaded = draft.copyWith(
      localId: calDavResourceId(list.accountId, uri),
      remoteUri: uri,
      remoteCollectionId: list.collectionId,
      etag: '"pushed"',
      lastSyncedAt: pushedAt,
      syncStatus: TaskSyncStatus.synced,
    );
    expect(
      await taskRepository.applyUploadedTask(
        submitted: draft,
        uploaded: uploaded,
      ),
      isA<Success<Task>>(),
    );
    final directory = Directory.systemTemp.createTempSync('orlin_upload');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}${Platform.pathSeparator}tasks.sqlite';
    database.raw.execute('VACUUM INTO ?', [path]);
    final reopened = AppDatabase.open(path);
    addTearDown(reopened.close);
    final repo = SqliteTaskRepository(database: reopened);
    Future<List<Task>> refresh(List<Task> snapshot) async {
      expect(
        await repo.saveRemoteSnapshot(
          collections: [list, other],
          tasks: snapshot,
        ),
        isA<Success<TaskSnapshotResult>>(),
      );
      return (await repo.loadTasks() as Success<List<Task>>).value;
    }

    final retained = (await refresh([])).single;
    expect(retained.localId, uploaded.localId);
    expect(retained.updatedAt, editedAt);
    expect(retained.lastSyncedAt, pushedAt);

    Future<TaskCollection> cached(TaskCollection target) async {
      final result = await repo.loadTaskCollections(target.accountId);
      return (result as Success<List<TaskCollection>>).value.singleWhere(
        (entry) => entry.collectionId == target.collectionId,
      );
    }

    // A subsequent sync with unchanged server markers must fetch this list
    // again, even when the other list can be reused.
    final incomplete = await cached(list);
    expect(incomplete.syncToken, isNull);
    expect(incomplete.ctag, isNull);
    final unaffected = await cached(other);
    expect(unaffected.syncToken, other.syncToken);
    expect(unaffected.ctag, other.ctag);

    // The protection belongs only to the uploaded revision. A replacement
    // from a different client can be deleted immediately.
    await refresh([uploaded.copyWith(etag: '"other"', title: 'Other edit')]);
    final restored = await cached(list);
    expect(restored.syncToken, list.syncToken);
    expect(restored.ctag, list.ctag);
    expect(await refresh([]), isEmpty);
  });

  test(
    'a missing REPORT removes expired uploads and fresh downloads',
    () async {
      await saveAccount();
      final list = collection();
      final now = DateTime.now().toUtc();
      final remote = task(
        localId: 'remote.ics',
        uid: 'remote',
        title: 'Just downloaded',
      ).copyWith(updatedAt: now, lastSyncedAt: now);
      await taskRepository.saveRemoteSnapshot(
        collections: [list],
        tasks: [remote],
      );
      final edit = task(
        localId: 'edited.ics',
        uid: 'edited',
        title: 'Edited',
      ).copyWith(syncStatus: TaskSyncStatus.pendingUpdate);
      await taskRepository.updateTask(edit);
      final result = await taskRepository.applyUploadedTask(
        submitted: edit,
        uploaded: edit.copyWith(
          etag: '"uploaded"',
          syncStatus: TaskSyncStatus.synced,
          lastSyncedAt: now.subtract(const Duration(minutes: 2, seconds: 1)),
        ),
      );
      expect(result, isA<Success<Task>>());
      await taskRepository.saveRemoteSnapshot(collections: [list], tasks: []);
      expect(
        (await taskRepository.loadTasks() as Success<List<Task>>).value,
        isEmpty,
      );
    },
  );

  test('remote snapshot removes stale synced tasks', () async {
    await saveAccount();

    final taskCollection = collection();
    await taskRepository.saveRemoteSnapshot(
      collections: [taskCollection],
      tasks: [
        task(localId: 'remote-1', uid: 'task-1', title: 'Keep me'),
        task(localId: 'remote-2', uid: 'task-2', title: 'Remove me'),
      ],
    );

    await taskRepository.saveRemoteSnapshot(
      collections: [taskCollection],
      tasks: [task(localId: 'remote-1', uid: 'task-1', title: 'Keep me')],
    );

    final tasksResult = await taskRepository.loadTasks();
    final tasks = (tasksResult as Success<List<Task>>).value;

    expect(tasks, hasLength(1));
    expect(tasks.single.uid, 'task-1');
  });

  test(
    'remote snapshot replaces a task flagged for review with the server copy',
    () async {
      await saveAccount();
      final taskCollection = collection();
      final original = task(localId: 'remote-1', uid: 'task-1', title: 'Old');
      await taskRepository.saveRemoteSnapshot(
        collections: [taskCollection],
        tasks: [original],
      );
      await taskRepository.updateTask(
        original.copyWith(syncStatus: TaskSyncStatus.syncConflict),
      );

      await taskRepository.saveRemoteSnapshot(
        collections: [taskCollection],
        tasks: [task(localId: 'remote-1', uid: 'task-1', title: 'Server copy')],
      );

      final saved = (await taskRepository.loadTasks() as Success<List<Task>>)
          .value
          .single;
      expect(saved.title, 'Server copy');
      expect(saved.syncStatus, TaskSyncStatus.synced);
    },
  );

  test(
    'remote snapshot still keeps a task with changes waiting to sync',
    () async {
      await saveAccount();
      final taskCollection = collection();
      final original = task(localId: 'remote-1', uid: 'task-1', title: 'Old');
      await taskRepository.saveRemoteSnapshot(
        collections: [taskCollection],
        tasks: [original],
      );
      await taskRepository.updateTask(
        original.copyWith(
          title: 'Local edit',
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );

      await taskRepository.saveRemoteSnapshot(
        collections: [taskCollection],
        tasks: [task(localId: 'remote-1', uid: 'task-1', title: 'Server copy')],
      );

      final saved = (await taskRepository.loadTasks() as Success<List<Task>>)
          .value
          .single;
      expect(saved.title, 'Local edit');
      expect(saved.syncStatus, TaskSyncStatus.pendingUpdate);
    },
  );

  test('remote snapshot rekeys a created task when the server href uses different encoding', () async {
    await saveAccount();

    final work = collection().copyWith(
      collectionId: 'https://example.com/dav/user@example.com/work/',
      collectionUrl: Uri.parse(
        'https://example.com/dav/user@example.com/work/',
      ),
    );
    const uid = 'orlin-account-1-created@local';
    const createdLocalId =
        'https://example.com/dav/user@example.com/work/'
        'orlin-account-1-created%40local.ics';
    const refreshedLocalId =
        'https://example.com/dav/user%40example.com/work/'
        'orlin-account-1-created%40local.ics';
    final createdAt = DateTime.utc(2026, 7, 20, 12, 57, 48);

    await taskRepository.saveRemoteSnapshot(
      collections: [work],
      tasks: [
        Task(
          localId: createdLocalId,
          accountId: 'account-1',
          collectionId: work.collectionId,
          remoteUri: Uri.parse(createdLocalId),
          uid: uid,
          etag: '"etag-1"',
          title: 'Set up session',
          status: TaskStatus.needsAction,
          createdAt: createdAt,
          updatedAt: createdAt,
          lastSyncedAt: createdAt,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    await taskRepository.saveRemoteSnapshot(
      collections: [work],
      tasks: [
        Task(
          localId: refreshedLocalId,
          accountId: 'account-1',
          collectionId: work.collectionId,
          remoteUri: Uri.parse(refreshedLocalId),
          uid: uid,
          etag: '"etag-1"',
          title: 'Set up session',
          status: TaskStatus.needsAction,
          createdAt: createdAt,
          updatedAt: createdAt,
          lastSyncedAt: createdAt.add(const Duration(minutes: 1)),
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    final tasksResult = await taskRepository.loadTasks();
    final tasks = (tasksResult as Success<List<Task>>).value;

    expect(tasks, hasLength(1));
    expect(tasks.single.localId, refreshedLocalId);
    expect(tasks.single.remoteUri, Uri.parse(refreshedLocalId));
    expect(tasks.single.collectionId, work.collectionId);
    expect(tasks.single.uid, uid);
  });

  test('a changed ETag wins over clock skew on a clean task', () async {
    await saveAccount();

    final taskCollection = collection();
    final originalUpdatedAt = DateTime.utc(2026, 6, 23, 9);
    final localUpdatedAt = DateTime.utc(2026, 6, 23, 10);
    final remoteStaleUpdatedAt = DateTime.utc(2026, 6, 23, 9, 30);
    const localId = 'https://example.com/calendars/demo/tasks/task-1.ics';

    await taskRepository.saveRemoteSnapshot(
      collections: [taskCollection],
      tasks: [
        Task(
          localId: localId,
          accountId: 'account-1',
          collectionId: 'collection-1',
          remoteUri: Uri.parse(localId),
          uid: 'task-1',
          etag: '"etag-1"',
          title: 'Premium Bonds',
          status: TaskStatus.needsAction,
          createdAt: originalUpdatedAt,
          updatedAt: originalUpdatedAt,
          lastSyncedAt: originalUpdatedAt,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    await taskRepository.updateTask(
      Task(
        localId: localId,
        accountId: 'account-1',
        collectionId: 'collection-1',
        remoteUri: Uri.parse(localId),
        uid: 'task-1',
        etag: '"etag-2"',
        title: 'Premium Bonds',
        status: TaskStatus.completed,
        completedAt: localUpdatedAt,
        createdAt: originalUpdatedAt,
        updatedAt: localUpdatedAt,
        lastSyncedAt: localUpdatedAt,
        syncStatus: TaskSyncStatus.synced,
      ),
    );

    await taskRepository.saveRemoteSnapshot(
      collections: [taskCollection],
      tasks: [
        Task(
          localId: localId,
          accountId: 'account-1',
          collectionId: 'collection-1',
          remoteUri: Uri.parse(localId),
          uid: 'task-1',
          etag: '"etag-1"',
          title: 'Premium Bonds',
          status: TaskStatus.needsAction,
          createdAt: originalUpdatedAt,
          updatedAt: remoteStaleUpdatedAt,
          lastSyncedAt: DateTime.utc(2026, 6, 23, 10, 1),
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    final tasksResult = await taskRepository.loadTasks();
    final tasks = (tasksResult as Success<List<Task>>).value;

    expect(tasks, hasLength(1));
    expect(tasks.single.status, TaskStatus.needsAction);
    expect(tasks.single.completedAt, isNull);
    expect(tasks.single.updatedAt, remoteStaleUpdatedAt);
    expect(tasks.single.etag, '"etag-1"');
  });

  test('a fresh parse corrects stale identity under the same ETag', () async {
    await saveAccount();
    final list = collection();
    final master = task(
      localId: 'series.ics',
      uid: 'series',
      title: 'Master',
    ).copyWith(
      sourceCalendarData: _overrideFirst,
      sourceTodoIndex: 1,
      remoteCollectionId: list.collectionId,
    );

    Future<void> refresh(Task remote) async {
      final result = await taskRepository.saveRemoteSnapshot(
        collections: [list],
        tasks: [remote],
      );
      expect(result, isA<Success<void>>());
    }

    await refresh(master);
    for (final stale in [
      master.copyWith(title: 'Override', sourceTodoIndex: 0),
      master.copyWith(uid: 'nested-uid'),
      master.copyWith(remoteCollectionId: 'wrong-list'),
    ]) {
      expect(await taskRepository.updateTask(stale), isA<Success<Task>>());
      await refresh(master);
      final result = await taskRepository.loadTasks();
      final corrected = (result as Success<List<Task>>).value.single;
      expect(corrected.title, 'Master');
      expect(corrected.uid, master.uid);
      expect(corrected.sourceTodoIndex, 1);
      expect(corrected.remoteCollectionId, list.collectionId);
    }

    // A marker-only snapshot has no fresh parse to replace the cached one.
    await refresh(master.copyWith(clearSourceCalendarData: true, title: 'Stub'));
    final result = await taskRepository.loadTasks();
    final kept = (result as Success<List<Task>>).value.single;
    expect(kept.title, 'Master');
    expect(kept.sourceTodoIndex, 1);
    expect(kept.sourceCalendarData, _overrideFirst);
  });

  test(
    'remote snapshot skips unchanged synced task rows when etag matches',
    () async {
      await saveAccount();

      final taskCollection = collection();
      const localId = 'https://example.com/calendars/demo/tasks/task-1.ics';
      final originalSyncedAt = DateTime.utc(2026, 6, 23, 9);
      final originalUpdatedAt = DateTime.utc(2026, 6, 23, 8, 30);

      await taskRepository.saveRemoteSnapshot(
        collections: [taskCollection],
        tasks: [
          Task(
            localId: localId,
            accountId: 'account-1',
            collectionId: 'collection-1',
            remoteUri: Uri.parse(localId),
            uid: 'task-1',
            etag: '"etag-1"',
            title: 'Keep row',
            status: TaskStatus.needsAction,
            createdAt: originalUpdatedAt,
            updatedAt: originalUpdatedAt,
            lastSyncedAt: originalSyncedAt,
            syncStatus: TaskSyncStatus.synced,
          ),
        ],
      );

      final firstRow = database.raw.select(
        'SELECT updated_at, last_synced_at FROM tasks WHERE local_id = ?',
        [localId],
      ).single;

      await taskRepository.saveRemoteSnapshot(
        collections: [
          TaskCollection(
            collectionId: taskCollection.collectionId,
            accountId: taskCollection.accountId,
            displayName: taskCollection.displayName,
            collectionUrl: taskCollection.collectionUrl,
            calendarColorHex: taskCollection.calendarColorHex,
            ctag: 'ctag-2',
            syncToken: 'sync-2',
            lastSyncedAt: DateTime.utc(2026, 6, 23, 10),
          ),
        ],
        tasks: [
          Task(
            localId: localId,
            accountId: 'account-1',
            collectionId: 'collection-1',
            remoteUri: Uri.parse(localId),
            uid: 'task-1',
            etag: '"etag-1"',
            title: 'Keep row',
            status: TaskStatus.needsAction,
            createdAt: originalUpdatedAt,
            updatedAt: DateTime.utc(2026, 6, 23, 9, 45),
            lastSyncedAt: DateTime.utc(2026, 6, 23, 10),
            syncStatus: TaskSyncStatus.synced,
          ),
        ],
      );

      final secondRow = database.raw.select(
        'SELECT updated_at, last_synced_at FROM tasks WHERE local_id = ?',
        [localId],
      ).single;

      expect(secondRow['updated_at'], firstRow['updated_at']);
      expect(secondRow['last_synced_at'], firstRow['last_synced_at']);
    },
  );

  group('single and bulk delete', () {
    final series =
        task(
          localId: 'https://example.com/calendars/demo/tasks/series.ics',
          uid: 'series',
          title: 'Master',
        ).copyWith(
          sourceCalendarData: _overrideFirst,
          sourceTodoIndex: 1,
          recurrenceRule: 'FREQ=WEEKLY',
        );
    final other = task(
      localId: 'https://example.com/calendars/demo/tasks/other.ics',
      uid: 'other',
      title: 'Other',
    );
    final draft = Task(
      localId: 'draft',
      accountId: series.accountId,
      collectionId: series.collectionId,
      uid: 'draft',
      title: 'Draft',
      status: TaskStatus.needsAction,
      createdAt: series.createdAt,
      updatedAt: series.updatedAt,
      syncStatus: TaskSyncStatus.pendingCreate,
    );

    setUp(() async {
      await saveAccount();
      await taskRepository.saveRemoteSnapshot(
        collections: [collection()],
        tasks: [series, other],
      );
      await taskRepository.createTask(draft);
    });

    Future<List<Task>> visible() async =>
        (await taskRepository.loadTasks() as Success<List<Task>>).value;

    test(
      'publishes once, drops a draft and queues the selected series',
      () async {
        final events = <List<Task>>[];
        final subscription = taskRepository.watchTasks().listen(events.add);
        addTearDown(subscription.cancel);
        await Future<void>.delayed(Duration.zero);
        expect(events.single, hasLength(3));
        events.clear();

        final result = await taskRepository.deleteTasks([draft, series]);
        expect(result, isA<Success<void>>());
        await Future<void>.delayed(Duration.zero);
        expect(events.single.single.localId, other.localId);
        final queued =
            (await taskRepository.loadPendingSyncTasks() as Success<List<Task>>)
                .value
                .single;
        expect(queued.syncStatus, TaskSyncStatus.pendingDelete);
        expect(queued.remoteUri, series.remoteUri);
        expect(queued.etag, series.etag);
        expect(queued.sourceCalendarData, _overrideFirst);
        expect(queued.sourceTodoIndex, 1);
        expect(queued.lastSyncedAt, isNull);
      },
    );

    test(
      'replaces a pending edit with a delete for the same resource',
      () async {
        final edit = other.copyWith(
          syncStatus: TaskSyncStatus.pendingUpdate,
          storageBlocked: true,
          sourceCalendarData: '''BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:other
SUMMARY:Other
END:VTODO
END:VCALENDAR''',
        );
        await taskRepository.updateTask(edit);
        final result = await taskRepository.deleteTasks([draft, edit]);
        expect(result, isA<Success<void>>());
        expect((await visible()).single.localId, series.localId);
        final pending = await taskRepository.loadPendingSyncTasks();
        final queued = (pending as Success<List<Task>>).value.single;
        expect(queued.syncStatus, TaskSyncStatus.pendingDelete);
        expect(queued.storageBlocked, isFalse);
        expect(queued.remoteUri, other.remoteUri);
        expect(queued.etag, other.etag);
      },
    );

    test(
      'rolls back all changes for a stale, missing or conflicted row',
      () async {
        for (final stale in [
          other.copyWith(etag: '"old"'),
          other.copyWith(title: 'Old title'),
          other.copyWith(localId: 'missing'),
        ]) {
          final result = await taskRepository.deleteTasks([
            draft,
            series,
            stale,
          ]);
          expect(result, isA<Failure<void>>());
          expect(await visible(), hasLength(3));
        }
        final conflict = other.copyWith(
          syncStatus: TaskSyncStatus.syncConflict,
        );
        await taskRepository.updateTask(conflict);
        final result = await taskRepository.deleteTasks([
          draft,
          series,
          conflict,
        ]);
        expect(result, isA<Failure<void>>());
        expect(await visible(), hasLength(3));
      },
    );

    test('a single confirmation cannot remove a different revision', () async {
      for (final replacement in [
        other.copyWith(etag: '"changed"'),
        other.copyWith(uid: 'replacement'),
        other.copyWith(remoteUri: other.remoteUri!.resolve('moved.ics')),
      ]) {
        await taskRepository.updateTask(replacement);
        expect(await taskRepository.deleteTasks([other]), isA<Failure<void>>());
        final current = (await visible()).singleWhere(
          (task) => task.localId == other.localId,
        );
        expect(current.uid, replacement.uid);
        expect(current.etag, replacement.etag);
        expect(current.remoteUri, replacement.remoteUri);
      }
    });

    test('RDATE on a task requires a series warning, unlike a zone', () async {
      const zoned = '''BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTIMEZONE
TZID:Sample
BEGIN:STANDARD
DTSTART:20250101T000000
TZOFFSETFROM:+0100
TZOFFSETTO:+0100
RDATE:20260101T000000
END:STANDARD
END:VTIMEZONE
BEGIN:VTODO
UID:other
DTSTART;TZID=Sample:20260623T090000
END:VTODO
END:VCALENDAR''';
      final hiddenSeries = other.copyWith(
        sourceCalendarData: zoned.replaceFirst(
          'END:VTODO',
          'rdate;TZID=Sample:20260630T090000\nEND:VTODO',
        ),
      );
      await taskRepository.updateTask(hiddenSeries);
      expect(
        await taskRepository.deleteTask(other.localId),
        isA<Failure<void>>(),
      );
      expect(
        await taskRepository.deleteTasks([draft, hiddenSeries]),
        isA<Failure<void>>(),
      );
      expect(await visible(), hasLength(3));

      await taskRepository.updateTask(
        other.copyWith(sourceCalendarData: zoned),
      );
      expect(
        await taskRepository.deleteTask(other.localId),
        isA<Success<void>>(),
      );
      expect(await visible(), hasLength(2));
    });

    test(
      'rejects an unrelated VTODO, a second master or an override alone',
      () async {
        for (final ambiguous in [
          series.copyWith(
            sourceCalendarData: _overrideFirst.replaceFirst(
              'UID:series',
              'UID:other',
            ),
            sourceTodoIndex: 1,
          ),
          series.copyWith(
            sourceCalendarData: _overrideFirst.replaceFirst(
              'RECURRENCE-ID:20260630T090000Z\n',
              '',
            ),
            sourceTodoIndex: 1,
          ),
          series.copyWith(sourceTodoIndex: 0),
          series.copyWith(clearRecurrenceRule: true),
        ]) {
          await taskRepository.updateTask(ambiguous);
          expect(
            await taskRepository.deleteTask(ambiguous.localId),
            isA<Failure<void>>(),
          );
          final result = await taskRepository.deleteTasks([draft, ambiguous]);
          expect(result, isA<Failure<void>>());
          expect(await visible(), hasLength(3));
        }
      },
    );
  });

  test('delete hides synced tasks and queues remote deletion', () async {
    await saveAccount();

    final taskCollection = collection();
    final cachedTask = task(
      localId: 'https://example.com/calendars/demo/tasks/task-1.ics',
      uid: 'task-1',
      title: 'Delete remotely',
    );
    await taskRepository.saveRemoteSnapshot(
      collections: [taskCollection],
      tasks: [cachedTask],
    );

    final deleteResult = await taskRepository.deleteTask(cachedTask.localId);
    expect(deleteResult, isA<Success<void>>());

    final visibleTasksResult = await taskRepository.loadTasks();
    final visibleTasks = (visibleTasksResult as Success<List<Task>>).value;
    expect(visibleTasks, isEmpty);

    final rows = database.raw.select(
      'SELECT sync_status FROM tasks WHERE local_id = ?',
      [cachedTask.localId],
    );
    expect(rows.single['sync_status'], TaskSyncStatus.pendingDelete.name);
  });

  test('only the matching delete can be acknowledged, even twice', () async {
    await saveAccount();
    final original = task(
      localId: 'https://example.com/calendars/demo/tasks/task-1.ics',
      uid: 'task-1',
      title: 'Queued deletion',
    );
    await taskRepository.saveRemoteSnapshot(
      collections: [collection()],
      tasks: [original],
    );
    await taskRepository.deleteTask(original.localId);
    Future<List<Task>> pending() async =>
        (await taskRepository.loadPendingSyncTasks() as Success<List<Task>>)
            .value;
    final submitted = (await pending()).single;
    Future<Result<void>> acknowledge(Task expected) =>
        taskRepository.removeTask(original.localId, expected: expected);

    for (final stale in [
      submitted.copyWith(localId: 'other'),
      submitted.copyWith(uid: 'other'),
      submitted.copyWith(remoteUri: original.remoteUri!.resolve('other.ics')),
      submitted.copyWith(etag: '"older"'),
      submitted.copyWith(updatedAt: DateTime.utc(2000)),
    ]) {
      expect(await acknowledge(stale), isA<Failure<void>>());
      expect((await pending()).single.uid, original.uid);
    }

    expect(await acknowledge(submitted), isA<Success<void>>());
    expect(await pending(), isEmpty);
    expect(await acknowledge(submitted), isA<Success<void>>());

    final replacement = original.copyWith(title: 'Replacement task');
    await taskRepository.updateTask(replacement);
    expect(await acknowledge(submitted), isA<Failure<void>>());
    final visible = await taskRepository.loadTasks() as Success<List<Task>>;
    expect(visible.value.single.title, replacement.title);
  });

  test('delete removes unsynced pending creates', () async {
    await saveAccount();

    final taskCollection = collection();
    await taskRepository.saveRemoteSnapshot(
      collections: [taskCollection],
      tasks: const [],
    );
    final now = DateTime.utc(2026, 6, 23, 10);
    final cachedTask = Task(
      localId: 'local-1',
      accountId: 'account-1',
      collectionId: 'collection-1',
      uid: 'local-1',
      title: 'Draft only',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.pendingCreate,
    );
    await taskRepository.createTask(cachedTask);

    final deleteResult = await taskRepository.deleteTask(cachedTask.localId);
    expect(deleteResult, isA<Success<void>>());

    final rows = database.raw.select(
      'SELECT sync_status FROM tasks WHERE local_id = ?',
      [cachedTask.localId],
    );
    expect(rows, isEmpty);
  });
}
