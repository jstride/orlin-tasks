import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';

import '../../support/fake_caldav_server.dart';

void main() {
  late FakeCalDavServer server;
  late FakeCalDavTaskCollection remote;
  late HttpCalDavDiscoveryService service;
  late TaskCollection list;
  final created = DateTime.utc(2020, 1, 1, 9);
  final edited = DateTime.utc(2020, 1, 5, 10, 23, 42);

  setUp(() async {
    server = await FakeCalDavServer.start();
    addTearDown(server.close);
    final client = server.createClient();
    addTearDown(client.close);
    service = HttpCalDavDiscoveryService(client: client);
    remote = server
        .addAccount(username: 'demo', password: 'secret')
        .addTaskCollection(id: 'tasks', displayName: 'Tasks');
    list = TaskCollection(
      accountId: 'demo',
      collectionId: 'tasks',
      collectionUrl: remote.collectionUrl(server.origin),
      displayName: 'Tasks',
    );
  });

  Future<Task> load() async {
    final result = await service.loadTasks(
      accountId: list.accountId,
      serverUrl: server.accountUrl('demo'),
      collections: [list],
      username: 'demo',
      password: 'secret',
    );
    return (result as Success<List<Task>>).value.single;
  }

  void seed({String? modified, bool scheduling = false}) {
    remote.addTask(
      objectName: 'original.ics',
      calendarData: [
        'BEGIN:VCALENDAR',
        'VERSION:2.0',
        'PRODID:-//Example//Tests//EN',
        if (scheduling) 'METHOD:REQUEST',
        'BEGIN:VTODO',
        'UID:example',
        'CREATED:20200101T090000Z',
        'DTSTAMP;X-CLIENT=keep:20200102T110000Z',
        if (modified != null) 'LAST-MODIFIED;X-CLIENT=keep:$modified',
        'SUMMARY:Original',
        'END:VTODO',
        'END:VCALENDAR',
      ].join('\r\n'),
    );
  }

  Future<Result<Task>> rename(Task original) => service.updateTask(
    serverUrl: server.accountUrl('demo'),
    task: original.copyWith(
      title: 'Offline edit',
      updatedAt: edited,
      syncStatus: TaskSyncStatus.pendingUpdate,
    ),
    username: 'demo',
    password: 'secret',
  );

  test(
    'delayed creation uses the saved revision time on PUT and refresh',
    () async {
      final result = await service.createTask(
        serverUrl: server.accountUrl('demo'),
        collection: list,
        task: Task(
          accountId: list.accountId,
          collectionId: list.collectionId,
          localId: 'draft',
          uid: 'example',
          title: 'Offline draft',
          status: TaskStatus.needsAction,
          createdAt: created,
          updatedAt: edited,
          syncStatus: TaskSyncStatus.pendingCreate,
        ),
        username: 'demo',
        password: 'secret',
      );
      final saved = (result as Success<Task>).value;
      final lines = remote.objects.values.single.calendarData.split('\r\n');
      expect(lines, contains('CREATED:20200101T090000Z'));
      expect(lines, contains('DTSTAMP:20200105T102342Z'));
      expect(lines, contains('LAST-MODIFIED:20200105T102342Z'));
      expect(saved.updatedAt, edited);
      expect(saved.lastSyncedAt!.isAfter(edited), isTrue);
      expect((await load()).updatedAt, edited);
    },
  );

  for (final modified in [null, '20200103T120000Z']) {
    test('delayed edit with original LAST-MODIFIED=$modified', () async {
      seed(modified: modified);
      final original = await load();
      expect(original.createdAt, created);
      expect(
        original.updatedAt,
        modified == null
            ? DateTime.utc(2020, 1, 2, 11)
            : DateTime.utc(2020, 1, 3, 12),
      );

      final result = await rename(original);
      final saved = (result as Success<Task>).value;
      final lines = remote.objects.values.single.calendarData.split('\r\n');
      expect(lines, contains('CREATED:20200101T090000Z'));
      expect(lines.where((line) => line.startsWith('DTSTAMP')), [
        'DTSTAMP;X-CLIENT=keep:20200105T102342Z',
      ]);
      expect(lines.where((line) => line.startsWith('LAST-MODIFIED')), [
        if (modified == null)
          'LAST-MODIFIED:20200105T102342Z'
        else
          'LAST-MODIFIED;X-CLIENT=keep:20200105T102342Z',
      ]);
      expect(saved.updatedAt, edited);
      expect(saved.lastSyncedAt!.isAfter(edited), isTrue);
      expect((await load()).updatedAt, edited);
    });
  }

  test(
    'an unreadable LAST-MODIFIED falls back to DTSTAMP before CREATED',
    () async {
      seed(modified: 'invalid');
      expect((await load()).updatedAt, DateTime.utc(2020, 1, 2, 11));
    },
  );

  test('a scheduling message stamp is not a stored revision', () async {
    seed(scheduling: true);
    final original = await load();
    expect(original.updatedAt, created);
    expect(await rename(original), isA<Failure<Task>>());
    expect(server.requests.map((request) => request.method), ['REPORT']);
  });
}
