import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/core/time/clock.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

final _server = Uri.parse('https://example.test/dav/');
final _list = _server.resolve('/home/shared%20tasks/');
final _item = _list.resolve('same.ics');
final _now = DateTime.utc(2026, 12, 15);

CalDavAccount _account(String id) => CalDavAccount(
  accountId: id,
  displayName: id,
  serverUrl: _server,
  createdAt: _now,
  updatedAt: _now,
);

Future<List<Task>> _tasks(SqliteTaskRepository repository) async =>
    (await repository.loadTasks() as Success<List<Task>>).value;

Future<TaskCollection> _listFor(
  SqliteTaskRepository repository,
  String id,
) async => (await repository.loadTaskCollections(
  id,
) as Success<List<TaskCollection>>).value.single;

void main() {
  test(
    'sync, edit and delete isolate accounts with identical hrefs and UIDs',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accounts = SqliteAccountRepository(database: database);
      final repository = SqliteTaskRepository(database: database);
      final a = _account('personal');
      final b = _account('work');
      await accounts.saveAccount(a);
      await accounts.saveAccount(b);
      final writes = <String>[];
      final client = MockClient((request) async {
        final credentials = request.headers['authorization']!.split(' ').last;
        final owner = utf8.decode(base64Decode(credentials)).split(':').first;
        switch (request.method) {
          case 'PROPFIND':
            if (request.url == _server) {
              return _result(
                _server,
                '<c:calendar-home-set>'
                '<d:href>/home/</d:href></c:calendar-home-set>',
              );
            }
            return _result(_list, '''
<d:displayname>$owner list</d:displayname>
<d:resourcetype><d:collection/><c:calendar/></d:resourcetype>''');
          case 'REPORT':
            return _result(_item, '''
<d:getetag>"$owner"</d:getetag>
<c:calendar-data>BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Orlin//Tests//EN
BEGIN:VTODO
UID:same
DTSTAMP:20261215T000000Z
SUMMARY:$owner task
END:VTODO
END:VCALENDAR</c:calendar-data>''');
          case 'PUT':
          case 'DELETE':
            writes.add('$owner ${request.method} ${request.url}');
            return http.Response('', 204, headers: {'etag': '"edited"'});
          default:
            return http.Response('', 405);
        }
      });
      addTearDown(client.close);
      final sync = TaskSyncService(
        taskRepository: repository,
        calDavService: HttpCalDavDiscoveryService(client: client),
        credentialStore: _Credentials(),
      );
      for (final account in [a, b, a]) {
        expect(
          await sync.syncAccount(account),
          isA<Success<TaskSyncSummary>>(),
        );
      }
      final tasks = await _tasks(repository);
      expect(tasks, hasLength(2));
      final personal = tasks.singleWhere((t) => t.accountId == a.accountId);
      final work = tasks.singleWhere((t) => t.accountId == b.accountId);
      expect(personal.remoteUri, _item);
      expect(work.remoteUri, _item);
      expect(personal.localId, isNot(work.localId));
      expect(personal.collectionId, isNot(work.collectionId));
      expect(
        (await _listFor(repository, a.accountId)).displayName,
        'personal list',
      );
      expect(
        (await _listFor(repository, b.accountId)).displayName,
        'work list',
      );

      await repository.updateTask(
        personal.copyWith(
          title: 'Personal change',
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      await repository.updateTask(
        work.copyWith(
          title: 'Unsent work change',
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
      );
      expect(await sync.pushAccountChanges(a), isA<Success<TaskSyncSummary>>());
      await repository.deleteTask(personal.localId);
      expect(await sync.pushAccountChanges(a), isA<Success<TaskSyncSummary>>());
      expect(writes, ['personal PUT $_item', 'personal DELETE $_item']);
      expect((await _tasks(repository)).single.localId, work.localId);

      // Fetch another copy in the first account, then remove that account.
      expect(await sync.syncAccount(a), isA<Success<TaskSyncSummary>>());
      expect(await _tasks(repository), hasLength(2));
      expect(await accounts.clearAccount(a.accountId), isA<Success<void>>());
      final survivor = (await _tasks(repository)).single;
      expect(survivor.localId, work.localId);
      expect(survivor.title, 'Unsent work change');
      expect(survivor.etag, '"work"');
      expect(survivor.syncStatus, TaskSyncStatus.pendingUpdate);
      expect(
        (await _listFor(repository, b.accountId)).displayName,
        'work list',
      );
    },
  );

  test('upgrading URL keys preserves offline changes, list settings and relationships', () async {
    final directory = Directory.systemTemp.createTempSync('orlin_scope');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}${Platform.pathSeparator}cache.sqlite';
    final old = AppDatabase.open(path);
    try {
      final accounts = SqliteAccountRepository(database: old);
      await accounts.saveAccount(_account('personal'));
      await accounts.saveAccount(_account('work'));
      final repository = SqliteTaskRepository(database: old);
      await repository.saveTaskCollection(
        TaskCollection(
          collectionId: _list.toString(),
          collectionUrl: _list,
          accountId: 'personal',
          displayName: 'Pending rename',
          metadataSyncStatus: TaskCollectionMetadataSyncStatus.pendingUpdate,
          syncToken: 'old-token',
        ),
      );
      for (final (id, owner, status) in [
        ('same', 'personal', TaskSyncStatus.pendingUpdate),
        ('removed', 'personal', TaskSyncStatus.pendingDelete),
        ('draft', 'personal', TaskSyncStatus.pendingCreate),
        // A pre-upgrade collision left a task bound to the other owner's list.
        ('survivor', 'work', TaskSyncStatus.synced),
      ]) {
        final uri = id == 'draft' ? null : _list.resolve('$id.ics');
        final saved = await repository.createTask(
          Task(
            accountId: owner,
            localId: uri?.toString() ?? 'local-draft',
            collectionId: _list.toString(),
            remoteUri: uri,
            uid: id,
            title: 'Original $id',
            etag: uri == null ? null : '"$id"',
            status: TaskStatus.needsAction,
            syncStatus: status,
            createdAt: _now,
            updatedAt: _now,
            reminderAt: id == 'same'
                ? _now.add(const Duration(hours: 1))
                : null,
            manualOrder: 4,
            sourceCalendarData: uri == null ? null : 'cached $id',
          ),
        );
        expect(saved, isA<Success<Task>>());
      }
      for (final entry in {
        'tasks_default_collection_id': '$_list',
        'tasks_last_used_collection_id': '$_list',
        'hidden_task_collection_ids': 'other\n$_list',
        'today_view_list_filter': '$_list\nother',
        'unrelated': '$_list',
      }.entries) {
        old.raw.execute('INSERT INTO app_preferences VALUES (?, ?, ?)', [
          entry.key,
          entry.value,
          _now.toIso8601String(),
        ]);
      }
      old.raw.userVersion = 0;
    } finally {
      old.close();
    }

    // A second open must leave the migrated keys unchanged.
    final migration = AppDatabase.open(path);
    expect(migration.legacyReminderIds, {
      calDavResourceId('personal', _item): '$_item',
    });
    migration.close();
    final upgraded = AppDatabase.open(path);
    addTearDown(upgraded.close);
    expect(upgraded.legacyReminderIds, isEmpty);
    final repository = SqliteTaskRepository(database: upgraded);
    final listId = calDavResourceId('personal', _list);
    final personal = await _listFor(repository, 'personal');
    expect(personal.collectionId, listId);
    expect(personal.collectionUrl, _list);
    expect(
      personal.metadataSyncStatus,
      TaskCollectionMetadataSyncStatus.pendingUpdate,
    );
    expect(personal.syncToken, 'old-token');
    final queue = await repository.loadPendingSyncTasks();
    final pending = {
      for (final item in (queue as Success<List<Task>>).value) item.uid: item,
    };
    expect(pending, hasLength(3));
    expect(pending.values.every((task) => task.collectionId == listId), isTrue);
    expect(pending['draft']!.localId, 'local-draft');
    expect(pending['removed']!.syncStatus, TaskSyncStatus.pendingDelete);
    expect(
      pending['removed']!.localId,
      calDavResourceId('personal', _list.resolve('removed.ics')),
    );
    final edited = pending['same']!;
    expect(edited.localId, calDavResourceId('personal', _item));
    expect(edited.remoteUri, _item);
    expect(edited.manualOrder, 4);
    expect(edited.sourceCalendarData, 'cached same');
    expect(edited.etag, '"same"');
    expect(edited.syncStatus, TaskSyncStatus.pendingUpdate);
    expect(upgraded.raw.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      {
        for (final row in upgraded.raw.select('SELECT * FROM app_preferences'))
          row['preference_key']: row['preference_value'],
      },
      {
        'tasks_default_collection_id': listId,
        'tasks_last_used_collection_id': listId,
        'hidden_task_collection_ids': 'other\n$listId',
        'today_view_list_filter': '$listId\nother',
        'unrelated': '$_list',
      },
    );
    final work = await _listFor(repository, 'work');
    expect(work.collectionId, calDavResourceId('work', _list));
    expect(work.syncToken, isNull);
    expect(work.displayName, isNot(personal.displayName));
    await repository.removeTaskCollection(listId);
    final remaining = (await _tasks(repository)).single;
    expect(remaining.collectionId, work.collectionId);
    expect(remaining.uid, 'survivor');
  });

  test('only migrate a pending reminder to its original account', () async {
    final personal = Task(
      accountId: 'personal',
      localId: calDavResourceId('personal', _item),
      collectionId: calDavResourceId('personal', _list),
      remoteUri: _item,
      uid: 'same',
      title: 'Personal task',
      status: TaskStatus.needsAction,
      syncStatus: TaskSyncStatus.synced,
      createdAt: _now,
      updatedAt: _now,
      reminderAt: _now.add(const Duration(hours: 1)),
      dueAt: _now.add(const Duration(hours: 2)),
    );
    final work = personal.copyWith(
      accountId: 'work',
      localId: calDavResourceId('work', _item),
      collectionId: calDavResourceId('work', _list),
    );
    const rules = TaskNotificationRules();
    final old = rules.requestForTask(
      task: personal.copyWith(localId: '$_item'),
      now: _now,
    )!;
    final gateway = _Reminders({old.id: old.payload, 1: 'unrelated'});
    final service = TaskNotificationService(
      gateway: gateway,
      rules: rules,
      clock: _Clock(),
      legacyReminderIds: {personal.localId: '$_item'},
    );
    await service.prepareForReminders(cachedTasks: [work]);
    expect(gateway.changes, isEmpty);
    await service.prepareForReminders(cachedTasks: [work, personal]);
    final replacement = rules.requestForTask(task: personal, now: _now)!;
    expect(gateway.changes, ['schedule ${replacement.id}', 'cancel ${old.id}']);
    expect(gateway.pending, {
      replacement.id: replacement.payload,
      1: 'unrelated',
    });
  });

  test(
    'alarm repair replaces only confirmed pending alerts once per slot',
    () async {
      const rules = TaskNotificationRules();
      final task = Task(
        accountId: 'personal',
        localId: 'fixed',
        collectionId: 'tasks',
        uid: 'item',
        title: 'Task',
        status: TaskStatus.needsAction,
        syncStatus: TaskSyncStatus.synced,
        createdAt: _now,
        updatedAt: _now,
        reminderAt: _now.add(const Duration(hours: 1)),
      );
      final emailOnly = task.copyWith(
        localId: 'unsupported',
        clearReminderAt: true,
      );
      final sharedSlot = task.copyWith(
        localId: 'shared',
        dueAt: task.reminderAt,
        clearReminderAt: true,
      );
      final delivered = task.copyWith(
        localId: 'delivered',
        clearReminderAt: true,
      );
      final unrelated = task.copyWith(localId: 'unrelated');
      final fixed = rules.requestForTask(task: task, now: _now)!;
      final due = rules.requestForTask(task: sharedSlot, now: _now)!;
      int reminder(String id) => stableNotificationId(
        notificationKey(id, TaskNotificationKind.reminder),
      );
      final gateway = _Reminders({
        fixed.id: fixed.payload,
        reminder('old'): 'task:old',
        reminder('shared'): 'task:shared',
        reminder('unrelated'): 'task:a-different-task',
      });
      final service = TaskNotificationService(
        gateway: gateway,
        rules: rules,
        clock: _Clock(),
        legacyReminderIds: {emailOnly.localId: 'old'},
        repairedReminderIds: {
          'fixed',
          'shared',
          'unsupported',
          'delivered',
          'unrelated',
        },
      );
      await service.prepareForReminders(
        cachedTasks: [task, emailOnly, sharedSlot, delivered, unrelated],
      );
      expect(gateway.pending, {
        fixed.id: fixed.payload,
        due.id: due.payload,
        reminder('unrelated'): 'task:a-different-task',
      });
      expect(
        gateway.changes,
        unorderedEquals([
          'schedule ${fixed.id}',
          'cancel ${reminder('old')}',
          'schedule ${due.id}',
          'cancel ${reminder('shared')}',
        ]),
      );
    },
  );

  test('startup rebooks pending all-day deadlines for 09:00 local', () async {
    final day = Task(
      accountId: 'personal',
      localId: 'day',
      collectionId: 'tasks',
      uid: 'day',
      title: 'Task',
      status: TaskStatus.needsAction,
      syncStatus: TaskSyncStatus.synced,
      createdAt: _now,
      updatedAt: _now,
      dueAt: DateTime.utc(2026, 12, 17),
      dueIsDateOnly: true,
    );
    int due(String id) =>
        stableNotificationId(notificationKey(id, TaskNotificationKind.due));
    final gateway = _Reminders({
      due('day'): 'task:day',
      due('past'): 'task:past',
      due('other'): 'task:different',
    });
    final service = TaskNotificationService(
      gateway: gateway,
      rules: const TaskNotificationRules(),
      clock: _Clock(),
      repairedReminderIds: {'day', 'past', 'delivered', 'other'},
    );
    await service.prepareForReminders(
      cachedTasks: [
        day,
        day.copyWith(localId: 'past', dueAt: DateTime.utc(2026, 12, 13)),
        day.copyWith(localId: 'delivered'),
        day.copyWith(localId: 'other'),
      ],
    );
    expect(gateway.changes, [
      'schedule ${due('day')}',
      'cancel ${due('past')}',
    ]);
    expect(
      gateway.scheduled.single.scheduledAt,
      DateTime(2026, 12, 17, 9).toUtc(),
    );
    expect(gateway.permissions, 0);
  });

  test(
    'travel keeps a pending due slot when its reminder already fired',
    () async {
      final moved = Task(
        accountId: 'personal',
        localId: 'moved',
        collectionId: 'tasks',
        uid: 'item',
        title: 'Task',
        status: TaskStatus.needsAction,
        syncStatus: TaskSyncStatus.synced,
        createdAt: _now,
        updatedAt: _now,
        reminderAt: _now.add(const Duration(hours: 1)),
        dueAt: _now.add(const Duration(hours: 2)),
      );
      final unchanged = moved.copyWith(localId: 'startup');
      const rules = TaskNotificationRules();
      final due = rules.requestsForTask(task: moved, now: _now).last;
      final startup = rules.requestForTask(task: unchanged, now: _now)!;
      final gateway = _Reminders({
        due.id: due.payload,
        startup.id: startup.payload,
      });
      final service = TaskNotificationService(
        gateway: gateway,
        rules: rules,
        clock: _Clock(),
        repairedReminderIds: {unchanged.localId},
      );
      await service.prepareForReminders(
        cachedTasks: [moved, unchanged],
        changedTaskIds: {moved.localId},
      );
      expect(gateway.changes, ['schedule ${due.id}']);
      expect(gateway.scheduled.single.scheduledAt, moved.dueAt);
      expect(gateway.permissions, 0);
    },
  );

  for (final failure in _ReminderFailure.values) {
    test('travel reports a pending alert ${failure.name} failure', () async {
      final task = Task(
        accountId: 'personal',
        localId: 'moved',
        collectionId: 'tasks',
        uid: 'item',
        title: 'Task',
        status: TaskStatus.needsAction,
        syncStatus: TaskSyncStatus.synced,
        createdAt: _now,
        updatedAt: _now,
        dueAt: _now.add(const Duration(hours: 2)),
      );
      const rules = TaskNotificationRules();
      final due = rules.requestForTask(task: task, now: _now)!;
      final gateway = _Reminders({due.id: due.payload})..failure = failure;
      final service = TaskNotificationService(
        gateway: gateway,
        rules: rules,
        clock: _Clock(),
      );
      Future<Result<void>> refresh() => service.prepareForReminders(
        cachedTasks: [
          failure == _ReminderFailure.cancel
              ? task.copyWith(dueAt: _now.subtract(const Duration(hours: 1)))
              : task,
        ],
        changedTaskIds: {task.localId},
      );

      expect(await refresh(), isA<Failure<void>>());
      gateway.failure = null;
      expect(await refresh(), isA<Success<void>>());
      expect(gateway.changes, [
        if (failure == _ReminderFailure.cancel)
          'cancel ${due.id}'
        else
          'schedule ${due.id}',
      ]);
      expect(gateway.permissions, 0);
    });
  }
}

class _Clock implements Clock {
  @override
  DateTime now() => _now;
}

enum _ReminderFailure { read, schedule, cancel }

class _Reminders extends NoopTaskNotificationGateway
    implements PendingNotificationReader {
  _Reminders(this.pending);

  final Map<int, String> pending;
  final changes = <String>[];
  final scheduled = <TaskNotificationRequest>[];
  int permissions = 0;
  _ReminderFailure? failure;
  static const _failed = Failure<void>(
    AppError(code: AppErrorCode.unknown, message: 'Unavailable'),
  );

  @override
  Future<Result<void>> requestPermissionIfNeeded() async {
    permissions++;
    return const Success(null);
  }

  @override
  Future<Map<int, String>> pendingPayloads() async {
    if (failure == _ReminderFailure.read) throw StateError('Unavailable');
    return pending;
  }

  @override
  Future<Result<void>> schedule(
    TaskNotificationRequest request, {
    bool verifyPending = true,
  }) async {
    if (failure == _ReminderFailure.schedule) return _failed;
    changes.add('schedule ${request.id}');
    scheduled.add(request);
    pending[request.id] = request.payload;
    return const Success(null);
  }

  @override
  Future<Result<void>> cancel(int id) async {
    if (failure == _ReminderFailure.cancel) return _failed;
    changes.add('cancel $id');
    pending.remove(id);
    return const Success(null);
  }
}

http.Response _result(Uri target, String properties) => http.Response('''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>${target.path}</d:href>
    <d:propstat>
      <d:prop>$properties</d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>''', 207);

class _Credentials implements SecureCredentialStore {
  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) async => Success(kind == CredentialKind.username ? accountId : 'secret');

  @override
  Future<Result<void>> write({
    required String accountId,
    required CredentialKind kind,
    required String value,
  }) => throw UnsupportedError('Read-only credentials');

  @override
  Future<Result<void>> deleteAccountCredentials(String accountId) =>
      throw UnsupportedError('Read-only credentials');
}
