import 'dart:async';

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

  Future<Result<bool>> isGone(TaskCollection collection) =>
      service.collectionIsGone(
        serverUrl: server,
        collection: collection,
        username: 'demo',
        password: 'secret',
      );

  const collectionType = '<d:resourcetype><d:collection/></d:resourcetype>';
  test('retries a disconnected PROPFIND after a successful sync read', () async {
    respond = (request) {
      if (requests.length == 2) {
        throw http.ClientException('Connection closed', request.url);
      }
      if (request.url == server) {
        return properties(
          '/dav/',
          '<c:calendar-home-set><d:href>/home/</d:href></c:calendar-home-set>',
        );
      }
      return properties(
        '/home/tasks/',
        '<d:resourcetype><d:collection/><c:calendar/></d:resourcetype>',
      );
    };
    expect((await isGone(list) as Success<bool>).value, isFalse);
    expect(
      await discover(null),
      isA<Success<CalDavTaskCollectionDiscoveryResult>>(),
    );
    expect(requests.map((r) => r.url.path), [
      '/home/tasks/',
      '/dav/',
      '/dav/',
      '/home/',
    ]);
    expect(requests[2].method, 'PROPFIND');
    expect(requests[2].followRedirects, isFalse);
    expect(requests[2].headers, requests[1].headers);
    expect(requests[2].bodyBytes, requests[1].bodyBytes);
  });

  test('retries a disconnected REPORT once and reads the tasks', () async {
    respond = (request) {
      if (requests.length == 1) throw http.ClientException('Connection reset');
      return properties('/home/tasks/item.ics', '''
<d:getetag>"v1"</d:getetag><c:calendar-data>BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:item
SUMMARY:Imported task
END:VTODO
END:VCALENDAR</c:calendar-data>''');
    };
    final result = await load(list) as Success<List<Task>>;
    expect(result.value.single.title, 'Imported task');
    expect(requests.map((r) => r.method), ['REPORT', 'REPORT']);
    expect(requests.last.bodyBytes, requests.first.bodyBytes);
  });

  test(
    'limits transport retries to one read and never repeats a PUT',
    () async {
      respond = (_) => throw http.ClientException('Disconnected');
      final result =
          await discover(null) as Failure<CalDavTaskCollectionDiscoveryResult>;
      expect(result.error.code, AppErrorCode.serverUnavailable);
      expect(await create(list), isA<Failure<Task>>());
      expect(requests.map((r) => r.method), ['PROPFIND', 'PROPFIND', 'PUT']);
    },
  );

  test('does not retry cancellation or an interrupted response body', () async {
    respond = (request) => throw http.RequestAbortedException(request.url);
    expect(await isGone(list), isA<Failure<bool>>());
    expect(requests, hasLength(1));
    var attempts = 0;
    service = HttpCalDavDiscoveryService(
      client: MockClient.streaming((request, _) async {
        attempts++;
        return http.StreamedResponse(
          Stream<List<int>>.error(http.ClientException('Disconnected')),
          207,
        );
      }),
    );
    expect(await load(list), isA<Failure<List<Task>>>());
    expect(attempts, 1);
  });

  testWidgets('a disconnect after timeout cannot start another read', (
    tester,
  ) async {
    final response = Completer<http.StreamedResponse>();
    var attempts = 0;
    service = HttpCalDavDiscoveryService(
      requestTimeout: const Duration(milliseconds: 40),
      client: MockClient.streaming((request, _) async {
        attempts++;
        return response.future;
      }),
    );
    final result = load(list);
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      (await result as Failure<List<Task>>).error.cause,
      isA<TimeoutException>(),
    );
    response.completeError(http.ClientException('Late disconnect'));
    await tester.pump();
    expect(attempts, 1);
  });

  testWidgets('read retry shares the original deadline and abort signal', (
    tester,
  ) async {
    final attempts = <Completer<http.StreamedResponse>>[];
    final signals = <Future<void>?>[];
    service = HttpCalDavDiscoveryService(
      requestTimeout: const Duration(milliseconds: 40),
      client: MockClient.streaming((request, _) async {
        signals.add((request as http.Abortable).abortTrigger);
        final response = Completer<http.StreamedResponse>();
        attempts.add(response);
        return response.future;
      }),
    );
    final result = load(list);
    await tester.pump(const Duration(milliseconds: 30));
    attempts.single.completeError(http.ClientException('Disconnected'));
    await tester.pump();
    expect(attempts, hasLength(2));
    expect(signals.last, same(signals.first));
    await tester.pump(const Duration(milliseconds: 10));
    expect(
      (await result as Failure<List<Task>>).error.cause,
      isA<TimeoutException>(),
    );
    attempts.last.completeError(http.ClientException('Late disconnect'));
    await tester.pump();
    expect(attempts, hasLength(2));
  });

  test('verifies a list with an authenticated depth-zero PROPFIND', () async {
    respond = (_) => properties('/home/tasks/', collectionType);
    expect((await isGone(list) as Success<bool>).value, isFalse);
    final request = requests.single;
    expect(request.method, 'PROPFIND');
    expect(request.url, list.collectionUrl);
    expect(request.followRedirects, isFalse);
    expect(request.headers['depth'], '0');
    expect(request.headers['authorization'], startsWith('Basic '));
    expect(request.body, contains('resourcetype'));
  });

  test('only a direct 404 or 410 confirms a missing list', () async {
    for (final status in [404, 410]) {
      respond = (_) => http.Response('', status);
      expect((await isGone(list) as Success<bool>).value, isTrue);
    }
    for (final response in [
      http.Response('', 200),
      http.Response('', 302, headers: {'location': '/gone/'}),
      http.Response('', 401),
      http.Response('', 403),
      http.Response('', 405),
      http.Response('<invalid', 207),
      properties('/home/other/', collectionType),
      properties('/home/tasks/', '<d:resourcetype/>'),
      properties('/home/tasks/', collectionType, status: 404),
    ]) {
      respond = (_) => response;
      expect(await isGone(list), isA<Failure<bool>>());
    }
  });

  for (final stalled in ['headers', 'body']) {
    testWidgets('aborts a PUT with stalled $stalled at one deadline', (
      tester,
    ) async {
      final headers = Completer<http.StreamedResponse>();
      final body = Completer<List<int>>();
      final response = http.StreamedResponse(body.future.asStream(), 201);
      final methods = <String>[];
      var aborted = false;
      service = HttpCalDavDiscoveryService(
        requestTimeout: const Duration(milliseconds: 40),
        client: MockClient.streaming((request, _) async {
          methods.add(request.method);
          final abort = (request as http.Abortable).abortTrigger!;
          unawaited(abort.then((_) => aborted = true));
          return headers.future;
        }),
      );

      final result = create(list);
      await tester.pump(const Duration(milliseconds: 30));
      if (stalled == 'body') {
        headers.complete(response);
        await tester.pump();
      }
      expect(aborted, isFalse);
      await tester.pump(const Duration(milliseconds: 10));
      expect(aborted, isTrue);
      final error = (await result as Failure<Task>).error;
      expect(error.code, AppErrorCode.serverUnavailable);
      expect(error.cause, isA<TimeoutException>());

      // Even a client that ignores cancellation and later reports success
      // cannot trigger a retry or a follow-up GET for a missing ETag.
      if (!headers.isCompleted) headers.complete(response);
      body.complete([]);
      await tester.pump();
      expect(methods, ['PUT']);
    });
  }

  for (final status in [408, 429, 500, 503, 507, null]) {
    final label = status == null ? 'transport timeout' : 'HTTP $status';
    test('classifies $label without retrying or falling back', () async {
      respond = (_) {
        if (status == null) throw TimeoutException('Timed out');
        return http.Response('', status);
      };
      final existing = task.copyWith(
        remoteUri: server.resolve('/home/old/item.ics'),
        etag: '"v1"',
        sourceCalendarData:
            'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\nUID:item\r\n'
            'SUMMARY:Local edit\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
      );
      Future<void> check<T>(Future<Result<T>> operation) async {
        final error = (await operation as Failure<T>).error;
        if (status == 507) {
          expect(error.code, AppErrorCode.insufficientStorage);
          expect(error.message, contains('Free up space'));
          return;
        }
        expect(error.code, AppErrorCode.serverUnavailable);
        if (status == null) {
          expect(error.cause, isA<TimeoutException>());
        } else {
          expect(error.message, contains('$status'));
        }
      }

      await check(validate(server));
      await check(discover(null));
      await check(isGone(list));
      await check(load(list));
      await check(create(list));
      await check(
        service.updateTask(
          serverUrl: server,
          task: existing,
          username: 'demo',
          password: 'secret',
        ),
      );
      await check(
        service.deleteTask(
          serverUrl: server,
          task: existing,
          username: 'demo',
          password: 'secret',
        ),
      );
      await check(
        service.updateTaskCollection(
          serverUrl: server,
          collection: list,
          username: 'demo',
          password: 'secret',
        ),
      );
      await check(
        service.moveTask(
          serverUrl: server,
          task: existing,
          destination: list,
          username: 'demo',
          password: 'secret',
        ),
      );
      expect(requests.map((r) => r.method), [
        'PROPFIND',
        'PROPFIND',
        'PROPFIND',
        'REPORT',
        'PUT',
        'PUT',
        'DELETE',
        'PROPPATCH',
        'MOVE',
      ]);
    });
  }

  test('a 507 during source recovery stops the conditional update', () async {
    respond = (_) => http.Response('', 507);
    final result = await service.updateTask(
      serverUrl: server,
      task: task.copyWith(
        remoteUri: server.resolve('/home/tasks/item.ics'),
        etag: '"v1"',
      ),
      username: 'demo',
      password: 'secret',
    );
    expect(
      (result as Failure<Task>).error.code,
      AppErrorCode.insufficientStorage,
    );
    expect(requests.single.method, 'GET');
  });

  test('PROPPATCH reports the 507 behind a rolled-back property', () async {
    respond = (_) => http.Response('''
<d:multistatus xmlns:d="DAV:" xmlns:a="http://apple.com/ns/ical/">
  <d:response><d:href>/home/tasks/</d:href>
    <d:propstat><d:prop><d:displayname/></d:prop>
      <d:status>HTTP/1.1 424 Failed Dependency</d:status></d:propstat>
    <d:propstat><d:prop><a:calendar-color/></d:prop>
      <d:status>HTTP/1.1 507 Insufficient Storage</d:status></d:propstat>
  </d:response>
</d:multistatus>''', 207);
    final result = await service.updateTaskCollection(
      serverUrl: server,
      collection: list.copyWith(calendarColorHex: '#228833'),
      username: 'demo',
      password: 'secret',
    );
    expect(
      (result as Failure<TaskCollection>).error.code,
      AppErrorCode.insufficientStorage,
    );
    expect(requests.single.method, 'PROPPATCH');
  });

  test('DELETE never accepts a 507 inside a 207 response as success', () async {
    respond = (_) => http.Response('''
<multistatus xmlns="DAV:"><response>
  <href>/home/tasks/item.ics</href>
  <status>HTTP/1.1 507 Insufficient Storage</status>
</response></multistatus>''', 207);
    final result = await service.deleteTask(
      serverUrl: server,
      task: task.copyWith(
        remoteUri: server.resolve('/home/tasks/item.ics'),
        etag: '"v1"',
        sourceCalendarData:
            'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\nUID:item\r\n'
            'SUMMARY:Delete me\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
      ),
      username: 'demo',
      password: 'secret',
    );
    expect(
      (result as Failure<void>).error.code,
      AppErrorCode.insufficientStorage,
    );
    expect(requests.single.method, 'DELETE');
  });

  test(
    'MOVE reports storage failure even after another resource failed',
    () async {
      respond = (_) => http.Response('''
<multistatus xmlns="DAV:">
  <response><href>/home/old/item.ics</href>
    <status>HTTP/1.1 424 Failed Dependency</status></response>
  <response><href>/home/tasks/item.ics</href>
    <status>HTTP/1.1 507 Insufficient Storage</status></response>
</multistatus>''', 207);
      final result = await service.moveTask(
        serverUrl: server,
        task: task.copyWith(
          remoteUri: server.resolve('/home/old/item.ics'),
          etag: '"v1"',
          sourceCalendarData:
              'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\nUID:item\r\n'
              'SUMMARY:Local edit\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
        ),
        destination: list,
        username: 'demo',
        password: 'secret',
      );
      expect(
        (result as Failure<Task>).error.code,
        AppErrorCode.insufficientStorage,
      );
      expect(requests.single.method, 'MOVE');
    },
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
      expect(await isGone(cachedList), isA<Failure<bool>>());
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
    'REPORT only accepts direct task resources in the requested list',
    () async {
      final target = list.copyWith(
        collectionUrl: server.resolve('/home/a%40example.com/work/'),
      );
      Future<Result<List<Task>>> report(String path) {
        respond = (_) => properties(path, '''
        <d:getetag>"v1"</d:getetag><c:calendar-data>BEGIN:VCALENDAR
BEGIN:VTODO
UID:item
SUMMARY:Imported task
END:VTODO
END:VCALENDAR</c:calendar-data>''');
        return load(target);
      }

      const directory = '/home/a@example.com/work/';
      expect(await report('${directory}task.ics'), isA<Success<List<Task>>>());
      for (final path in [
        directory,
        '${directory}nested/task.ics',
        '/home/a@example.com/work-old/task.ics',
      ]) {
        expect(await report(path), isA<Failure<List<Task>>>(), reason: path);
      }
    },
  );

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
          matches(
            RegExp(r'^/home/Family%20%26%20work%2F2026/[0-9a-f]{64}\.ics$'),
          ),
        );
        expect(requests.last.followRedirects, isFalse);
        expect(requests.last.headers['if-none-match'], '*');
      }
    },
  );
}
