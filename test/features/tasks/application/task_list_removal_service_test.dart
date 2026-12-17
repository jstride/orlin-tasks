import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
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
