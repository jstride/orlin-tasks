import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

import '../../support/fake_caldav_server.dart';

void main() {
  late FakeCalDavServer server;
  late FakeCalDavTaskCollection personal;
  late FakeCalDavTaskCollection work;
  late HttpCalDavDiscoveryService calDav;
  late String path;
  late AppDatabase database;
  late SqliteTaskRepository tasks;

  void openCache() {
    database = AppDatabase.open(path);
    tasks = SqliteTaskRepository(database: database);
  }

  Future<Result<TaskSyncSummary>> sync() async {
    server.requests.clear();
    final accounts = SqliteAccountRepository(database: database);
    return TaskSyncService(
      taskRepository: tasks,
      calDavService: calDav,
      credentialStore: _Credentials(),
    ).syncAccount(_success(await accounts.loadConfiguredAccount())!);
  }

  Iterable<String> paths(String method) => server.requests
      .where((request) => request.method == method)
      .map((request) => request.path);

  void put(FakeCalDavTaskCollection list, String title) {
    list.putObject(
      objectName: 'same.ics',
      calendarData:
          '''
BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Orlin//Test//EN
BEGIN:VTODO
UID:same
DTSTAMP:20261230T010000Z
SUMMARY:$title
END:VTODO
END:VCALENDAR
'''
              .replaceAll('\n', '\r\n'),
    );
  }

  setUp(() async {
    server = await FakeCalDavServer.start();
    addTearDown(server.close);
    final client = server.createClient();
    addTearDown(client.close);
    calDav = HttpCalDavDiscoveryService(client: client);
    final owner = server.addAccount(username: 'demo', password: 'test');
    personal = owner.addTaskCollection(id: 'personal', displayName: 'Tasks');
    work = owner.addTaskCollection(id: 'work', displayName: 'Tasks');
    put(personal, 'Personal');
    put(work, 'Work');
    _advertise(server, [personal, work]);

    final directory = Directory.systemTemp.createTempSync('orlin-homes-');
    addTearDown(() => directory.deleteSync(recursive: true));
    path = '${directory.path}/cache.sqlite';
    openCache();
    addTearDown(() => database.close());
    final accounts = SqliteAccountRepository(database: database);
    _success(
      await accounts.saveAccount(
        CalDavAccount(
          accountId: 'demo',
          displayName: 'Demo',
          serverUrl: server.accountUrl('demo'),
          principalUrl: server.principalUrl('demo'),
          homeSetUrl: personal.collectionUrl(server.origin),
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ),
    );
    expect(_success(await sync()).refreshedTasks, 2);
    expect(paths('REPORT'), [personal.path, work.path]);
  });

  test(
    'a queued edit stays in its home when homes reorder after restart',
    () async {
      final initial = _success(await tasks.loadTasks());
      final draft = initial.singleWhere((task) => task.title == 'Work');
      final other = initial.singleWhere((task) => task.title == 'Personal');
      expect(draft.uid, other.uid);
      expect(draft.collectionId, isNot(other.collectionId));
      _success(
        await tasks.updateTask(
          draft.copyWith(
            title: 'Edited work',
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        ),
      );
      database.close();
      openCache();
      _advertise(server, [work, personal]);

      final result = _success(await sync());
      expect(result.pushedChanges, 1);
      expect(result.hasWarnings, isFalse);
      expect(result.removedLists, isEmpty);
      expect(paths('PROPFIND'), [
        server.principalUrl('demo').path,
        work.path,
        personal.path,
      ]);
      final upload = server.requests.singleWhere((r) => r.method == 'PUT');
      expect(upload.path, '${work.path}same.ics');
      expect(upload.headers['if-match'], draft.etag);
      expect(paths('REPORT'), [work.path]);
      expect(
        work.objects['same.ics']!.calendarData,
        contains('SUMMARY:Edited work'),
      );
      expect(personal.objects['same.ics']!.etag, other.etag);
      expect(_success(await tasks.loadPendingSyncTasks()), isEmpty);
      expect(_success(await sync()).refreshedLists, 0);
      expect(paths('REPORT'), isEmpty);
      expect(paths('PUT'), isEmpty);
      expect(
        {
          for (final task in _success(await tasks.loadTasks()))
            task.localId: task.title,
        },
        {draft.localId: 'Edited work', other.localId: 'Personal'},
      );
    },
  );

  test(
    'a failed second REPORT keeps both snapshots and retries both homes',
    () async {
      put(personal, 'Updated personal');
      put(work, 'Updated work');
      server.fail(method: 'REPORT', path: work.path, statusCode: 503);
      final failed = await sync();
      expect(
        (failed as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.serverUnavailable,
      );
      expect(paths('REPORT'), [personal.path, work.path]);
      expect(
        _success(await tasks.loadTasks()).map((task) => task.title),
        unorderedEquals(['Personal', 'Work']),
      );

      server.clearFailure(method: 'REPORT', path: work.path);
      expect(_success(await sync()).refreshedTasks, 2);
      expect(paths('REPORT'), [personal.path, work.path]);
      expect(
        _success(await tasks.loadTasks()).map((task) => task.title),
        unorderedEquals(['Updated personal', 'Updated work']),
      );
    },
  );
}

// Override only discovery. Each home is itself a calendar and advertises its
// current token after any writes to the loopback server.
void _advertise(FakeCalDavServer server, List<FakeCalDavTaskCollection> homes) {
  final principal = server.principalUrl('demo').path;
  final hrefs = homes.map((list) => '<href>${list.path}</href>').join();
  server.beforeRequest = (request) {
    if (request.method != 'PROPFIND') return;
    final path = request.path;
    final home = homes.where((list) => list.path == path).firstOrNull;
    if (path != principal && home == null) return;
    final properties = home == null
        ? '<c:calendar-home-set>$hrefs</c:calendar-home-set>'
        : '''
<resourcetype><collection/><c:calendar/></resourcetype>
<displayname>${home.displayName}</displayname>
<sync-token>${home.syncToken}</sync-token>''';
    server.fail(
      method: 'PROPFIND',
      path: path,
      statusCode: HttpStatus.multiStatus,
      body:
          '''
<multistatus xmlns="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <response><href>$path</href><propstat>
    <prop>$properties</prop><status>HTTP/1.1 200 OK</status>
  </propstat></response>
</multistatus>''',
    );
  };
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
  }) async => Success(kind == CredentialKind.username ? accountId : 'test');
}
