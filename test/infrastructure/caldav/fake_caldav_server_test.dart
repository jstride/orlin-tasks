import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';

import '../../support/fake_caldav_server.dart';

void main() {
  late FakeCalDavServer server;
  late http.Client client;
  late HttpCalDavDiscoveryService service;

  setUp(() async {
    server = await FakeCalDavServer.start();
    client = server.createClient();
    service = HttpCalDavDiscoveryService(client: client);
  });

  tearDown(() async {
    client.close();
    await server.close();
  });

  test(
    'loopback adapter rejects requests outside its logical origin',
    () async {
      for (final url in [
        server.origin.replace(scheme: 'http'),
        server.origin.replace(host: 'example.test'),
        server.origin.replace(port: 443),
        server.origin.replace(userInfo: 'demo'),
      ]) {
        await expectLater(
          client.get(url),
          throwsA(isA<http.ClientException>()),
        );
      }
      expect(server.requests, isEmpty);
    },
  );

  test('discovers isolated task collections for multiple accounts', () async {
    server
        .addAccount(username: 'demo', password: 'secret')
        .addTaskCollection(id: 'personal', displayName: 'Personal');
    server
        .addAccount(username: 'work', password: 'secret')
        .addTaskCollection(id: 'tasks', displayName: 'Work');

    final personalValidation = await service.validateAccount(
      serverUrl: server.accountUrl('demo'),
      username: 'demo',
      password: 'secret',
    );
    final workValidation = await service.validateAccount(
      serverUrl: server.accountUrl('work'),
      username: 'work',
      password: 'secret',
    );

    final personalCollections = await service.discoverTaskCollections(
      accountId: 'personal-account',
      serverUrl: server.accountUrl('demo'),
      principalUrl: (personalValidation as Success<CalDavDiscoveryResult>)
          .value
          .principalUrl,
      username: 'demo',
      password: 'secret',
    );
    final workCollections = await service.discoverTaskCollections(
      accountId: 'work-account',
      serverUrl: server.accountUrl('work'),
      principalUrl:
          (workValidation as Success<CalDavDiscoveryResult>).value.principalUrl,
      username: 'work',
      password: 'secret',
    );

    final personal =
        (personalCollections as Success<CalDavTaskCollectionDiscoveryResult>)
            .value
            .collections;
    final work =
        (workCollections as Success<CalDavTaskCollectionDiscoveryResult>)
            .value
            .collections;

    expect(personal.single.accountId, 'personal-account');
    expect(personal.single.displayName, 'Personal');
    expect(personal.single.collectionUrl.path, '/calendars/demo/personal/');
    expect(work.single.accountId, 'work-account');
    expect(work.single.displayName, 'Work');
    expect(work.single.collectionUrl.path, '/calendars/work/tasks/');
  });

  test(
    'updates task collection display name and colour with PROPPATCH',
    () async {
      final account = server.addAccount(username: 'demo', password: 'secret');
      final remoteCollection = account.addTaskCollection(
        id: 'tasks',
        displayName: 'Tasks',
      );
      final collection = TaskCollection(
        collectionId: calDavResourceId(
          'account-1',
          remoteCollection.collectionUrl(server.origin),
        ),
        accountId: 'account-1',
        displayName: 'Personal',
        collectionUrl: remoteCollection.collectionUrl(server.origin),
        calendarColorHex: '#8DD7A5',
        metadataSyncStatus: TaskCollectionMetadataSyncStatus.pendingUpdate,
      );

      final result = await service.updateTaskCollection(
        serverUrl: server.accountUrl('demo'),
        collection: collection,
        username: 'demo',
        password: 'secret',
      );

      final updated = (result as Success<TaskCollection>).value;
      expect(
        updated.metadataSyncStatus,
        TaskCollectionMetadataSyncStatus.synced,
      );
      expect(remoteCollection.displayName, 'Personal');
      expect(remoteCollection.color, '#8DD7A5');
      final request = server.requests.last;
      expect(request.method, 'PROPPATCH');
      expect(request.path, '/calendars/demo/tasks/');
      expect(request.body, contains('<d:displayname>Personal</d:displayname>'));
      expect(
        request.body,
        contains('<ical:calendar-color>#8DD7A5</ical:calendar-color>'),
      );
    },
  );

  test(
    'a rename only requires a result for the requested display name',
    () async {
      final remote = server
          .addAccount(username: 'demo', password: 'secret')
          .addTaskCollection(id: 'tasks', displayName: 'Tasks');
      final url = remote.collectionUrl(server.origin);
      final result = await service.updateTaskCollection(
        serverUrl: server.accountUrl('demo'),
        collection: TaskCollection(
          collectionId: calDavResourceId('account-1', url),
          accountId: 'account-1',
          collectionUrl: url,
          displayName: 'Personal',
          metadataSyncStatus: TaskCollectionMetadataSyncStatus.pendingUpdate,
        ),
        username: 'demo',
        password: 'secret',
      );
      expect(result, isA<Success<TaskCollection>>());
      expect(server.requests.single.body, isNot(contains('calendar-color')));
      expect(remote.displayName, 'Personal');
    },
  );

  test('reports vtodo tasks with calendar data and etags', () async {
    final account = server.addAccount(username: 'demo', password: 'secret');
    final collection = account.addTaskCollection(
      id: 'tasks',
      displayName: 'Tasks',
    );
    collection.addTask(
      objectName: 'task-1.ics',
      calendarData: '''
BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:task-1
SUMMARY:Harness task
STATUS:NEEDS-ACTION
CREATED:20260620T100000Z
LAST-MODIFIED:20260621T100000Z
END:VTODO
END:VCALENDAR
''',
    );

    final result = await service.loadTasks(
      serverUrl: server.accountUrl('demo'),
      accountId: 'account-1',
      collections: [
        TaskCollection(
          collectionId: calDavResourceId(
            'account-1',
            collection.collectionUrl(server.origin),
          ),
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: collection.collectionUrl(server.origin),
        ),
      ],
      username: 'demo',
      password: 'secret',
    );

    final tasks = (result as Success<List<Task>>).value;
    expect(tasks, hasLength(1));
    expect(tasks.single.uid, 'task-1');
    expect(tasks.single.title, 'Harness task');
    expect(tasks.single.etag, '"1-task-1.ics"');
    expect(
      tasks.single.localId,
      calDavResourceId('account-1', tasks.single.remoteUri!),
    );
    expect(
      tasks.single.remoteUri,
      server.origin.resolve('/calendars/demo/tasks/task-1.ics'),
    );
  });

  test(
    'handles PUT create update and DELETE with etag preconditions',
    () async {
      final account = server.addAccount(username: 'demo', password: 'secret');
      final collection = account.addTaskCollection(
        id: 'tasks',
        displayName: 'Tasks',
      );
      final now = DateTime.utc(2026, 6, 24, 10);
      final collectionId = calDavResourceId(
        'account-1',
        collection.collectionUrl(server.origin),
      );

      final created = await service.createTask(
        serverUrl: server.accountUrl('demo'),
        task: Task(
          localId: 'local-1',
          accountId: 'account-1',
          collectionId: collectionId,
          uid: 'task-1',
          title: 'Create through harness',
          status: TaskStatus.needsAction,
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.pendingCreate,
        ),
        collection: TaskCollection(
          collectionId: collectionId,
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: collection.collectionUrl(server.origin),
        ),
        username: 'demo',
        password: 'secret',
      );

      final createdTask = (created as Success<Task>).value;
      expect(
        createdTask.localId,
        calDavResourceId('account-1', createdTask.remoteUri!),
      );
      final name = collection.objects.keys.single;
      expect(name, isNot('task-1.ics'));
      expect(createdTask.remoteUri!.pathSegments.last, name);
      expect(createdTask.etag, '"1-$name"');
      expect(server.requests.last.headers['if-none-match'], '*');

      final conflict = await service.createTask(
        serverUrl: server.accountUrl('demo'),
        task: createdTask.copyWith(
          localId: 'local-1',
          title: 'Different draft at the same address',
          syncStatus: TaskSyncStatus.pendingCreate,
        ),
        collection: TaskCollection(
          collectionId: collectionId,
          accountId: 'account-1',
          displayName: 'Tasks',
          collectionUrl: collection.collectionUrl(server.origin),
        ),
        username: 'demo',
        password: 'secret',
      );
      expect((conflict as Failure<Task>).error.code, AppErrorCode.syncConflict);
      expect(collection.objects.keys, [name]);
      expect(collection.objects[name]!.etag, createdTask.etag);

      final updated = await service.updateTask(
        serverUrl: server.accountUrl('demo'),
        task: createdTask.copyWith(
          title: 'Updated through harness',
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
        username: 'demo',
        password: 'secret',
      );
      final updatedTask = (updated as Success<Task>).value;
      expect(updatedTask.remoteUri, createdTask.remoteUri);
      expect(updatedTask.etag, '"2-$name"');
      expect(server.requests.last.headers['if-match'], createdTask.etag);

      final staleUpdate = await service.updateTask(
        serverUrl: server.accountUrl('demo'),
        task: createdTask.copyWith(syncStatus: TaskSyncStatus.pendingUpdate),
        username: 'demo',
        password: 'secret',
      );
      expect(
        (staleUpdate as Failure<Task>).error.code,
        AppErrorCode.syncConflict,
      );

      final delete = await service.deleteTask(
        serverUrl: server.accountUrl('demo'),
        task: updatedTask.copyWith(syncStatus: TaskSyncStatus.pendingDelete),
        username: 'demo',
        password: 'secret',
      );
      expect(delete, isA<Success<void>>());
      expect(collection.objects, isEmpty);
      expect(server.requests.last.headers['if-match'], updatedTask.etag);
    },
  );

  test(
    'supports configurable auth timeout conflict and malformed failures',
    () async {
      server
          .addAccount(username: 'demo', password: 'secret')
          .addTaskCollection(id: 'tasks', displayName: 'Tasks');

      final authFailure = await service.validateAccount(
        serverUrl: server.accountUrl('demo'),
        username: 'demo',
        password: 'wrong',
      );
      expect(
        (authFailure as Failure<CalDavDiscoveryResult>).error.code,
        AppErrorCode.authenticationFailed,
      );

      server.fail(
        method: 'REPORT',
        path: '/calendars/demo/tasks/',
        statusCode: HttpStatus.requestTimeout,
      );
      final timeout = await service.loadTasks(
        serverUrl: server.accountUrl('demo'),
        accountId: 'account-1',
        collections: [
          TaskCollection(
            collectionId: calDavResourceId(
              'account-1',
              server.origin.resolve('/calendars/demo/tasks/'),
            ),
            accountId: 'account-1',
            displayName: 'Tasks',
            collectionUrl: server.origin.resolve('/calendars/demo/tasks/'),
          ),
        ],
        username: 'demo',
        password: 'secret',
      );
      final error = (timeout as Failure<List<Task>>).error;
      expect(error.code, AppErrorCode.serverUnavailable);
      expect(error.message, contains('408'));

      server.fail(
        method: 'PROPFIND',
        path: '/principals/demo/',
        statusCode: 207,
        body: '<not-xml',
      );
      final malformed = await service.discoverTaskCollections(
        accountId: 'account-1',
        serverUrl: server.accountUrl('demo'),
        principalUrl: server.principalUrl('demo'),
        username: 'demo',
        password: 'secret',
      );
      expect(
        (malformed as Failure<CalDavTaskCollectionDiscoveryResult>).error.code,
        AppErrorCode.unsupportedServer,
      );
    },
  );
}
