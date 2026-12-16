import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';

void main() {
  final server = Uri.parse('https://calendar.example.com/dav/');
  final list = TaskCollection(
    collectionId: 'list',
    accountId: 'demo',
    displayName: 'Tasks',
    collectionUrl: server.resolve('/home/tasks/'),
  );
  final task = Task(
    localId: 'draft',
    accountId: 'demo',
    collectionId: 'list',
    uid: 'item',
    title: 'Local edit',
    status: TaskStatus.needsAction,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    syncStatus: TaskSyncStatus.pendingCreate,
  );
  final requests = <http.Request>[];
  late HttpCalDavDiscoveryService service;
  late http.Response Function(http.Request) respond;
  setUp(() {
    requests.clear();
    respond = (_) => http.Response('', 201, headers: {'etag': '"new"'});
    service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        requests.add(request);
        return respond(request);
      }),
    );
  });

  http.Response properties(String href, String content, {int status = 200}) =>
      http.Response('''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response><d:href>$href</d:href>
    <d:propstat><d:prop>$content</d:prop>
      <d:status>HTTP/1.1 $status Result</d:status></d:propstat>
  </d:response>
</d:multistatus>''', 207);

  Future<Result<CalDavDiscoveryResult>> validate(Uri url) => service
      .validateAccount(serverUrl: url, username: 'demo', password: 'secret');

  Future<Result<CalDavTaskCollectionDiscoveryResult>> discover(
    Uri? principal,
  ) => service.discoverTaskCollections(
    accountId: 'demo',
    serverUrl: server,
    principalUrl: principal,
    username: 'demo',
    password: 'secret',
  );

  Future<Result<List<Task>>> load(TaskCollection collection) =>
      service.loadTasks(
        serverUrl: server,
        accountId: 'demo',
        collections: [collection],
        username: 'demo',
        password: 'secret',
      );

  Future<Result<Task>> create(TaskCollection collection) => service.createTask(
    serverUrl: server,
    collection: collection,
    task: task,
    username: 'demo',
    password: 'secret',
  );

  for (final status in [301, 302, 303, 307, 308]) {
    test('validates the CalDAV endpoint after a same-origin $status', () async {
      final entry = server.resolve('/.well-known/caldav');
      respond = (r) => r.url == entry
          ? http.Response('', status, headers: {'location': '/dav/'})
          : properties(
              '/dav/',
              '<d:current-user-principal><d:href>/people/demo/</d:href></d:current-user-principal>',
            );
      final result =
          (await validate(entry) as Success<CalDavDiscoveryResult>).value;
      expect(result.serverUrl, server);
      expect(result.principalUrl, server.resolve('/people/demo/'));
      expect(requests.map((r) => r.url), [entry, server]);
      expect(
        requests.every((r) => r.method == 'PROPFIND' && !r.followRedirects),
        isTrue,
      );
    });
  }

  test('stops discovery loops and unsafe redirects before sending', () async {
    for (final target in [
      '/dav/',
      'https://other.example.org/',
      'http://calendar.example.com/',
    ]) {
      requests.clear();
      respond = (_) => http.Response('', 301, headers: {'location': target});
      expect(await validate(server), isA<Failure<CalDavDiscoveryResult>>());
      expect(requests, hasLength(1));
    }
    requests.clear();
    respond = (_) => http.Response(
      '',
      307,
      headers: {'location': '/step/${requests.length}'},
    );
    expect(await validate(server), isA<Failure<CalDavDiscoveryResult>>());
    expect(requests, hasLength(6));
  });

  test('rejects cleartext and embedded credentials before transport', () async {
    for (final url in [
      server.replace(scheme: 'http'),
      server.replace(userInfo: 'someone:password'),
    ]) {
      expect(await validate(url), isA<Failure<CalDavDiscoveryResult>>());
    }
    expect(requests, isEmpty);
  });

  test(
    'refuses unauthenticated principal, tolerates unavailable property',
    () async {
      respond = (_) => properties(
        '/dav/',
        '<d:current-user-principal><d:unauthenticated/></d:current-user-principal>',
      );
      final result = await validate(server);
      expect(
        (result as Failure<CalDavDiscoveryResult>).error.code,
        AppErrorCode.authenticationFailed,
      );
      respond = (_) =>
          properties('/dav/', '<d:current-user-principal/>', status: 404);
      expect(
        (await validate(
          server,
        ) as Success<CalDavDiscoveryResult>).value.principalUrl,
        isNull,
      );
    },
  );

  for (final target in [
    'https://different.example.com/tasks/',
    'https://calendar.example.com:8443/tasks/',
    'http://calendar.example.com/tasks/',
    'https://somebody@calendar.example.com/tasks/',
  ]) {
    final uri = Uri.parse(target);
    test('refuses cached destinations outside the account ($target)', () async {
      final cachedList = list.copyWith(collectionUrl: uri);
      final cachedTask = task.copyWith(
        remoteUri: uri.resolve('remote.ics'),
        etag: '"v1"',
      );
      expect(
        await discover(uri),
        isA<Failure<CalDavTaskCollectionDiscoveryResult>>(),
      );
      expect(await load(cachedList), isA<Failure<List<Task>>>());
      expect(await create(cachedList), isA<Failure<Task>>());
      expect(
        await service.updateTask(
          serverUrl: server,
          task: cachedTask,
          username: 'demo',
          password: 'secret',
        ),
        isA<Failure<Task>>(),
      );
      expect(
        await service.deleteTask(
          serverUrl: server,
          task: cachedTask,
          username: 'demo',
          password: 'secret',
        ),
        isA<Failure<void>>(),
      );
      expect(
        await service.updateTaskCollection(
          serverUrl: server,
          collection: cachedList,
          username: 'demo',
          password: 'secret',
        ),
        isA<Failure<TaskCollection>>(),
      );
      expect(requests, isEmpty);
    });

    test('rejects unsafe hrefs before caching ($target)', () async {
      respond = (_) => properties(
        '/dav/',
        '<d:current-user-principal><d:href>$uri</d:href></d:current-user-principal>',
      );
      expect(await validate(server), isA<Failure<CalDavDiscoveryResult>>());
      respond = (_) => properties(
        '/dav/',
        '<c:calendar-home-set><d:href>$uri</d:href></c:calendar-home-set>',
      );
      expect(
        await discover(null),
        isA<Failure<CalDavTaskCollectionDiscoveryResult>>(),
      );
      respond = (request) => request.url == server
          ? properties(
              '/dav/',
              '<c:calendar-home-set><d:href>/home/</d:href></c:calendar-home-set>',
            )
          : properties(
              target,
              '<d:resourcetype><d:collection/><c:calendar/></d:resourcetype>',
            );
      expect(
        await discover(null),
        isA<Failure<CalDavTaskCollectionDiscoveryResult>>(),
      );
      respond = (_) => properties('${target}task.ics', '''
        <d:getetag>"v1"</d:getetag><c:calendar-data>BEGIN:VCALENDAR
BEGIN:VTODO
UID:item
SUMMARY:Imported task
END:VTODO
END:VCALENDAR</c:calendar-data>''');
      expect(await load(list), isA<Failure<List<Task>>>());
      expect(
        requests.every(
          (r) => r.url.origin == server.origin && r.url.userInfo.isEmpty,
        ),
        isTrue,
      );
    });
  }

  test(
    'creates inside the same encoded list with or without a slash',
    () async {
      for (final suffix in ['', '/']) {
        final uri = server.resolve('/home/Family%20%26%20work%2F2026$suffix');
        expect(
          await create(list.copyWith(collectionUrl: uri)),
          isA<Success<Task>>(),
        );
        expect(
          requests.last.url.path,
          '/home/Family%20%26%20work%2F2026/item.ics',
        );
        expect(requests.last.followRedirects, isFalse);
        expect(requests.last.headers['if-none-match'], '*');
      }
    },
  );
}
