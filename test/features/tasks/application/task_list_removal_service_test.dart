import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/notification_reconciling_task_repository.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/application/task_list_removal_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

void main() {
  late AppDatabase database;
  late SqliteTaskRepository repository;
  late TaskListRemovalService service;
  late TaskCollection removed;
  late TaskCollection target;
  final now = DateTime.utc(2026, 6, 24, 10);

  TaskCollection list(String id) => TaskCollection(
    collectionId: id,
    accountId: 'account-1',
    displayName: id,
    collectionUrl: Uri.parse('https://example.com/$id/'),
  );

  Task task(String id, String collectionId, {TaskStatus? status}) => Task(
    localId: 'https://example.com/$collectionId/$id.ics',
    accountId: 'account-1',
    collectionId: collectionId,
    remoteUri: Uri.parse('https://example.com/$collectionId/$id.ics'),
    uid: 'uid-$id',
    etag: '"etag-$id"',
    title: 'Task $id',
    description: 'Notes $id',
    status: status ?? TaskStatus.needsAction,
    dueAt: DateTime.utc(2026, 7, 1, 9),
    reminderAt: DateTime.utc(2026, 7, 1, 8, 45),
    recurrenceRule: 'FREQ=WEEKLY',
    priority: 1,
    createdAt: now,
    updatedAt: now,
    lastSyncedAt: now,
    syncStatus: TaskSyncStatus.synced,
  );

  Future<List<Task>> allTasks() async =>
      (await repository.loadTasks() as Success<List<Task>>).value;

  setUp(() async {
    database = AppDatabase.inMemory();
    repository = SqliteTaskRepository(database: database);
    service = TaskListRemovalService(taskRepository: repository);
    await SqliteAccountRepository(database: database).saveAccount(
      CalDavAccount(
        accountId: 'account-1',
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://example.com/'),
        createdAt: now,
        updatedAt: now,
      ),
    );
    removed = list('gone');
    target = list('kept');
    await repository.saveRemoteSnapshot(
      collections: [removed, target],
      tasks: [
        task('a', 'gone'),
        task('b', 'gone', status: TaskStatus.completed),
        task('c', 'kept'),
      ],
    );
  });

  tearDown(() => database.close());

  test('moving re-creates every task in the other list and drops the old one', () async {
    final result = await service.moveTasks(removed: removed, target: target);

    expect((result as Success<int>).value, 2);
    final tasks = await allTasks();
    expect(tasks, hasLength(3));
    expect(tasks.every((task) => task.collectionId == 'kept'), isTrue);

    final moved = tasks.where((task) => task.uid != 'uid-c').toList();
    // New to the server: waiting to upload, with no address or ETag of the old
    // list, and everything the person wrote kept.
    expect(
      moved.every((task) => task.syncStatus == TaskSyncStatus.pendingCreate),
      isTrue,
    );
    expect(
      moved.every((task) => task.remoteUri == null && task.etag == null),
      isTrue,
    );
    final a = moved.firstWhere((task) => task.uid == 'uid-a');
    expect(a.title, 'Task a');
    expect(a.description, 'Notes a');
    expect(a.dueAt, DateTime.utc(2026, 7, 1, 9));
    expect(a.reminderAt, DateTime.utc(2026, 7, 1, 8, 45));
    expect(a.recurrenceRule, 'FREQ=WEEKLY');
    expect(a.priority, 1);
    expect(
      moved.firstWhere((task) => task.uid == 'uid-b').status,
      TaskStatus.completed,
    );

    final collections = (await repository.loadTaskCollections(
      'account-1',
    ) as Success<List<TaskCollection>>).value;
    expect(collections.map((c) => c.collectionId), ['kept']);
  });

  test('recovery retains the source, component and queued schedule', () async {
    const source =
        'BEGIN:VCALENDAR\r\n'
        'VERSION:2.0\r\n'
        'BEGIN:VTODO\r\nUID:uid-a\r\nRECURRENCE-ID:20260708T085900Z\r\n'
        'SUMMARY:Override\r\nEND:VTODO\r\n'
        'BEGIN:VTODO\r\nUID:uid-a\r\nDTSTART:20260701T085900Z\r\n'
        'DUE:20260701T090000Z\r\nRRULE:FREQ=WEEKLY\r\n'
        'X-CUSTOM:keep\r\n'
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:First\r\n'
        'TRIGGER;RELATED=END:-PT15M\r\nEND:VALARM\r\n'
        'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Second\r\n'
        'TRIGGER;RELATED=END:-PT5M\r\nEND:VALARM\r\n'
        'END:VTODO\r\nEND:VCALENDAR\r\n';
    final original = task('a', 'gone').copyWith(
      title: 'Edited offline',
      dueAt: DateTime.utc(2026, 7, 15, 9),
      reminderAt: DateTime.utc(2026, 7, 15, 8, 45),
      pendingRepeatStart: DateTime.utc(2026, 7, 15, 8, 59),
      sourceCalendarData: source,
      sourceTodoIndex: 1,
      remoteCollectionId: removed.collectionId,
      manualOrder: 4,
      syncStatus: TaskSyncStatus.pendingUpdate,
    );
    await repository.updateTask(original);
    await repository.deleteTask(task('b', 'gone').localId);

    final result = await service.moveTasks(removed: removed, target: target);

    expect((result as Success<int>).value, 1);
    final pending = await repository.loadPendingSyncTasks();
    final draft = (pending as Success<List<Task>>).value.single;
    expect(draft.syncStatus, TaskSyncStatus.pendingCreate);
    expect(draft.localId, startsWith('draft-'));
    expect(draft.remoteUri, isNull);
    expect(draft.remoteCollectionId, isNull);
    expect(draft.etag, isNull);
    expect(draft.lastSyncedAt, isNull);
    expect(draft.uid, original.uid);
    expect(draft.title, original.title);
    expect(draft.manualOrder, original.manualOrder);
    expect(draft.dueAt, original.dueAt);
    expect(draft.reminderAt, original.reminderAt);
    expect(draft.pendingRepeatStart, original.pendingRepeatStart);
    expect(draft.sourceCalendarData, source);
    expect(draft.sourceTodoIndex, 1);
    expect((await allTasks()).map((t) => t.uid), isNot(contains('uid-b')));
  });

  test(
    'failed cleanup rolls back all drafts and reminders before retry',
    () async {
      final notifications = _RecordingNotifications();
      final wrapped = TaskListRemovalService(
        taskRepository: NotificationReconcilingTaskRepository(
          delegate: repository,
          notificationService: notifications,
        ),
      );
      final originals = (await allTasks())
          .where((t) => t.collectionId == removed.collectionId)
          .map((t) => t.localId)
          .toSet();
      database.raw.execute('''
CREATE TRIGGER fail_cleanup BEFORE DELETE ON task_collections
BEGIN SELECT RAISE(ABORT, 'Forced cleanup failure'); END
''');

      final result = await wrapped.moveTasks(removed: removed, target: target);
      expect((result as Failure<int>).error.code, AppErrorCode.localCacheError);
      expect((await allTasks()).map((t) => t.localId), containsAll(originals));
      expect(await allTasks(), hasLength(3));
      expect(notifications.cancelled, isEmpty);
      expect(notifications.changes, isEmpty);

      database.raw.execute('DROP TRIGGER fail_cleanup');
      final retry = await wrapped.moveTasks(removed: removed, target: target);
      expect((retry as Success<int>).value, 2);
      final tasks = await allTasks();
      expect(tasks, hasLength(3));
      expect(notifications.cancelled, unorderedEquals(originals));
      expect(notifications.changes.single, {
        for (final t in tasks)
          if (t.syncStatus == TaskSyncStatus.pendingCreate) t.localId,
      });
      expect(
        await wrapped.moveTasks(removed: removed, target: target),
        isA<Failure<int>>(),
      );
      expect(await allTasks(), hasLength(3));
      expect(notifications.changes, hasLength(1));
    },
  );

  test('recovery checks both selected and stored account ownership', () async {
    await SqliteAccountRepository(database: database).saveAccount(
      CalDavAccount(
        accountId: 'account-2',
        displayName: 'Other account',
        serverUrl: Uri.parse('https://example.com/'),
        createdAt: now,
        updatedAt: now,
      ),
    );
    final other = list('other').copyWith(accountId: 'account-2');
    await repository.saveTaskCollection(other);
    for (final choice in [
      other,
      other.copyWith(accountId: removed.accountId),
    ]) {
      expect(
        await service.moveTasks(removed: removed, target: choice),
        isA<Failure<int>>(),
      );
    }
    final tasks = await allTasks();
    expect(tasks, hasLength(3));
    expect(
      tasks.where((t) => t.collectionId == removed.collectionId),
      hasLength(2),
    );
  });

  test('a matching destination UID leaves both copies intact', () async {
    final other = task('other', 'kept').copyWith(uid: 'uid-b');
    await repository.updateTask(other);
    final result = await service.moveTasks(removed: removed, target: target);
    expect((result as Failure<int>).error.code, AppErrorCode.syncConflict);
    final tasks = await allTasks();
    expect(tasks, hasLength(4));
    expect(tasks.every((t) => t.syncStatus == TaskSyncStatus.synced), isTrue);
  });

  test(
    'an older move cannot be mistaken for an edit on the removed list',
    () async {
      final moving = task('c', 'kept').copyWith(
        collectionId: removed.collectionId,
        syncStatus: TaskSyncStatus.pendingUpdate,
      );
      await repository.updateTask(moving);
      expect(
        await service.moveTasks(removed: removed, target: target),
        isA<Failure<int>>(),
      );
      final tasks = await allTasks();
      expect(tasks, hasLength(3));
      expect(
        tasks.singleWhere((t) => t.uid == moving.uid).remoteUri,
        moving.remoteUri,
      );
      expect(
        tasks.any((t) => t.syncStatus == TaskSyncStatus.pendingCreate),
        isFalse,
      );
    },
  );

  test('a pending move cannot be recovered as a second server task', () async {
    final moving = (await allTasks()).firstWhere((t) => t.uid == 'uid-c');
    await repository.updateTask(
      moving.copyWith(
        collectionId: removed.collectionId,
        remoteCollectionId: target.collectionId,
        syncStatus: TaskSyncStatus.pendingUpdate,
      ),
    );
    expect(
      await service.moveTasks(removed: removed, target: target),
      isA<Failure<int>>(),
    );
    final tasks = await allTasks();
    expect(tasks, hasLength(3));
    expect(
      tasks.any((task) => task.syncStatus == TaskSyncStatus.pendingCreate),
      isFalse,
    );
    expect(
      tasks.singleWhere((t) => t.uid == moving.uid).remoteUri,
      moving.remoteUri,
    );
  });

  test('moving into the same list is refused and changes nothing', () async {
    final result = await service.moveTasks(removed: removed, target: removed);

    expect(result, isA<Failure<int>>());
    expect(await allTasks(), hasLength(3));
  });

  test(
    'discarding deletes the list and its tasks from this device only',
    () async {
      final result = await service.discard(removed);

      expect((result as Success<int>).value, 2);
      expect((await allTasks()).map((task) => task.uid), ['uid-c']);
      final collections = (await repository.loadTaskCollections(
        'account-1',
      ) as Success<List<TaskCollection>>).value;
      expect(collections.map((c) => c.collectionId), ['kept']);
    },
  );
}

class _RecordingNotifications extends Fake implements TaskNotificationService {
  final cancelled = <String>[];
  final changes = <Set<String>?>[];

  @override
  Future<Result<void>> cancelForTask(
    Task task, {
    bool showUserFeedback = true,
  }) async {
    cancelled.add(task.localId);
    return const Success(null);
  }

  @override
  Future<Result<void>> reconcileWithinBudget({
    required Iterable<Task> allTasks,
    Set<String>? changedTaskIds,
    bool showUserFeedback = false,
    bool verifyPendingSchedules = true,
  }) async {
    changes.add(changedTaskIds);
    return const Success(null);
  }
}
