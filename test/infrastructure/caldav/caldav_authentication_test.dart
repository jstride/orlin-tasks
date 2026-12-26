import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_controller.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';

void main() {
  final server = Uri.parse('https://example.test/dav/');
  final requests = <http.Request>[];
  late http.Response Function(http.Request) respond;
  late HttpCalDavDiscoveryService service;
  const digest =
      'Digest realm="Orlin, Test", nonce="n", qop="auth", algorithm=SHA-256';
  http.Response challenge(String header) =>
      http.Response('', 401, headers: {'www-authenticate': header});
  http.Response success() => http.Response('''
<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/</d:href>
<d:propstat><d:prop><d:current-user-principal><d:href>/user/</d:href>
</d:current-user-principal></d:prop><d:status>HTTP/1.1 200 OK</d:status>
</d:propstat></d:response></d:multistatus>''', 207);

  Future<Result<CalDavDiscoveryResult>> validate({
    String username = 'demo',
    String password = 'p:ass',
  }) => service.validateAccount(
    serverUrl: server,
    username: username,
    password: password,
  );

  setUp(() {
    requests.clear();
    respond = (_) => success();
    service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        requests.add(request);
        return respond(request);
      }),
    );
  });

  test(
    'a disconnected Digest exchange never restarts authentication',
    () async {
      respond = (_) => requests.length == 1
          ? challenge(digest)
          : throw http.ClientException('Connection closed');
      final result = await validate() as Failure<CalDavDiscoveryResult>;
      expect(result.error.code, AppErrorCode.serverUnavailable);
      expect(requests, hasLength(2));
      expect(requests.last.headers['authorization'], startsWith('Digest '));
    },
  );

  test('rejects unsafe credentials before setup, trimming or HTTP', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final setup = container.read(accountSetupControllerProvider.notifier);
    setup.serverUrlChanged(server.toString());
    for (final (username, password) in [
      ('name:part', 'secret'),
      ('demo\r', 'secret'),
      ('\tuser', 'secret'),
      ('user', 'bad\ninput'),
      ('user', 'bad\x00input'),
      ('user', 'bad\x7finput'),
    ]) {
      setup.usernameChanged(username);
      await setup.submit(password: password);
      final result = await validate(username: username, password: password);
      final error = (result as Failure<CalDavDiscoveryResult>).error;
      expect(error.code, AppErrorCode.validationFailed);
      expect(
        container.read(accountSetupControllerProvider).errorMessage,
        error.message,
      );
    }
    expect(requests, isEmpty);
  });

  test('Basic preserves colons, spaces and Unicode in passwords', () async {
    const password = ' p:äss:word ';
    final result = await validate(password: password);
    expect(result, isA<Success<CalDavDiscoveryResult>>());
    expect(
      requests.single.headers['authorization'],
      'Basic ${base64Encode(utf8.encode('demo:$password'))}',
    );
  });

  test('a Digest-only server accepts the signed discovery request', () async {
    respond = (r) => requests.length == 1 ? challenge(digest) : success();
    final result = await validate();
    expect(
      (result as Success<CalDavDiscoveryResult>).value.principalUrl,
      server.resolve('/user/'),
    );
    expect(requests.length, 2);
    final retry = requests.last;
    expect(retry.url, server);
    expect(retry.followRedirects, isFalse);
    expect(retry.headers['depth'], '0');
    expect(retry.method, 'PROPFIND');
    expect(retry.bodyBytes, requests.first.bodyBytes);
    final header = retry.headers['authorization']!;
    expect(header, startsWith('Digest '));
    expect(header, contains('realm="Orlin, Test"'));
    expect(header, contains('username="demo"'));
    expect(header, contains('uri="/dav/"'));
    expect(header, contains('qop=auth, nc=00000001'));
    expect(header, isNot(contains('p:ass')));
    final cnonce = _parameter(header, 'cnonce');
    String h(String s) => sha256.convert(utf8.encode(s)).toString();
    final ha1 = h('demo:Orlin, Test:p:ass');
    final ha2 = h('PROPFIND:/dav/');
    expect(
      _parameter(header, 'response'),
      h('$ha1:n:00000001:$cnonce:auth:$ha2'),
    );
  });

  test('a rejected password ends after one Digest attempt', () async {
    respond = (_) => challenge(digest);
    final result = await validate(password: 'wrong');
    expect(
      (result as Failure<CalDavDiscoveryResult>).error.code,
      AppErrorCode.authenticationFailed,
    );
    expect(requests, hasLength(2));
    expect(requests.last.headers['authorization'], startsWith('Digest '));
  });

  test(
    'prefers SHA-2, respects quoted directives, and hashes the username',
    () async {
      respond = (_) => requests.length == 1
          ? challenge(
              'Basic realm="ignored", Digest realm="old", nonce="m", '
              'dIgEsT realm="new", nonce="n", qop="auth,auth-int", '
              'algorithm=SHA-512-256, userhash=true, opaque="ab\\",cd"',
            )
          : success();
      await validate(username: 'a"b');
      final header = requests.last.headers['authorization']!;
      expect(header, contains('algorithm=SHA-512-256'));
      expect(header, contains('userhash=true'));
      expect(
        header,
        contains('username="${sha512256.convert(utf8.encode('a"b:new'))}"'),
      );
      expect(header, contains('opaque="ab\\",cd"'));
      expect(header, isNot(contains('old')));
    },
  );

  test('an older Digest server can omit algorithm and qop', () async {
    respond = (_) => requests.length == 1
        ? challenge('Digest realm="r", nonce="n"')
        : success();
    await validate();
    final header = requests.last.headers['authorization']!;
    String h(String s) => md5.convert(utf8.encode(s)).toString();
    expect(header, contains('algorithm=MD5'));
    expect(header, isNot(contains('qop=')));
    expect(
      _parameter(header, 'response'),
      h('${h('demo:r:p:ass')}:n:${h('PROPFIND:/dav/')}'),
    );
  });

  test(
    'auth-int covers the original conditional PUT bytes and encoded query',
    () async {
      respond = (_) => requests.length == 1
          ? challenge(
              'Digest realm="r", nonce="n", algorithm=SHA-256-sess, '
              'qop="auth-int", domain="https://other.example.test/"',
            )
          : http.Response('', 204, headers: {'etag': '"new"'});
      const target = '/dav/My%20List/task.ics?key=a%2Fb';
      final task = Task(
        localId: 'id',
        accountId: 'demo',
        collectionId: 'tasks',
        uid: 'task',
        title: 'Café toast',
        status: TaskStatus.needsAction,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        syncStatus: TaskSyncStatus.pendingUpdate,
        remoteUri: server.resolve(target),
        etag: '"previous"',
        sourceCalendarData: '''
BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Orlin//EN
BEGIN:VTODO
UID:task
DTSTAMP:20260101T000000Z
SUMMARY:Original
END:VTODO
END:VCALENDAR
''',
      );
      final result = await service.updateTask(
        serverUrl: server,
        task: task,
        username: 'demo',
        password: 'p:ass',
      );
      expect(result, isA<Success<Task>>());
      expect(requests, hasLength(2));
      final retry = requests.last;
      expect(retry.followRedirects, isFalse);
      expect(retry.method, 'PUT');
      expect(retry.url, task.remoteUri);
      expect(retry.headers['if-match'], task.etag);
      expect(retry.bodyBytes, requests.first.bodyBytes);
      final header = retry.headers['authorization']!;
      expect(header, contains('uri="$target"'));
      final cnonce = _parameter(header, 'cnonce');
      String h(String s) => sha256.convert(utf8.encode(s)).toString();
      final ha1 = h('${h('demo:r:p:ass')}:n:$cnonce');
      final ha2 = h('PUT:$target:${sha256.convert(requests.first.bodyBytes)}');
      expect(
        _parameter(header, 'response'),
        h('$ha1:n:00000001:$cnonce:auth-int:$ha2'),
      );
    },
  );

  test(
    'unsupported, incomplete or ambiguous challenges never replay',
    () async {
      for (final header in [
        'Basic realm="Digest realm=ignored"',
        'Digest realm="no-nonce"',
        'Digest realm="r", nonce="n", nonce="duplicate"',
        'Digest realm="r", nonce="n", algorithm=unknown',
        'Digest realm="r", nonce="n", qop="unknown"',
        'Digest realm="r", nonce="unterminated',
        'Digest realm="r", nonce="n\\r\\n"\r\nInjected: header',
      ]) {
        requests.clear();
        respond = (_) => challenge(header);
        final result = await validate();
        expect(
          (result as Failure<CalDavDiscoveryResult>).error.code,
          AppErrorCode.authenticationFailed,
        );
        expect(requests, hasLength(1), reason: header);
      }
    },
  );

  test('a redirect after Digest cannot forward either credential', () async {
    respond = (_) => requests.length == 1
        ? challenge(digest)
        : http.Response(
            '',
            307,
            headers: {'location': 'https://other.example.test/dav/'},
          );
    final result = await validate();
    expect(
      (result as Failure<CalDavDiscoveryResult>).error.code,
      AppErrorCode.validationFailed,
    );
    expect(requests.map((r) => r.url), [server, server]);
    expect(requests.every((r) => !r.followRedirects), isTrue);
    expect(requests.last.headers['authorization'], startsWith('Digest '));
  });

  test('a late challenge cannot retry after the request timed out', () async {
    final response = Completer<http.Response>();
    service = HttpCalDavDiscoveryService(
      requestTimeout: const Duration(milliseconds: 20),
      client: MockClient((request) async {
        requests.add(request);
        return response.future;
      }),
    );
    final result = await validate();
    expect(
      (result as Failure<CalDavDiscoveryResult>).error.code,
      AppErrorCode.serverUnavailable,
    );
    response.complete(challenge(digest));
    await Future<void>.delayed(Duration.zero);
    expect(requests, hasLength(1));
  });
}

String _parameter(String header, String name) =>
    RegExp('$name="([^"]+)"').firstMatch(header)!.group(1)!;
