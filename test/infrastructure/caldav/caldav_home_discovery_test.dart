import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

final _server = Uri.parse('https://example.test/dav/');
final _principal = _server.resolve('/principal/');

http.Response _page(List<String> resources) => http.Response('''
<multistatus xmlns="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  ${resources.join()}
</multistatus>
''', 207);

String _resource(String href, String properties) =>
    '''
<response><href>$href</href><propstat>
  <prop>$properties</prop><status>HTTP/1.1 200 OK</status>
</propstat></response>''';

http.Response _homes(List<String> paths) => _page([
  _resource('/principal/', '''
<c:calendar-home-set>
  ${paths.map((path) => '<href>$path</href>').join()}
</c:calendar-home-set>'''),
]);

String _folder(String path) =>
    _resource(path, '<resourcetype><collection/></resourcetype>');

String _calendar(String path, {String component = 'VTODO'}) =>
    _resource(path, '''
<resourcetype><collection/><c:calendar/></resourcetype>
<c:supported-calendar-component-set>
  <c:comp name="$component"/>
</c:supported-calendar-component-set>''');

void main() {
  late List<http.Request> requests;
  late HttpCalDavDiscoveryService service;
  late http.Response Function(http.Request) respond;

  setUp(() {
    requests = [];
    final client = MockClient((request) async {
      requests.add(request);
      return respond(request);
    });
    addTearDown(client.close);
    service = HttpCalDavDiscoveryService(client: client);
  });

  Future<Result<CalDavTaskCollectionDiscoveryResult>> discover() =>
      service.discoverTaskCollections(
        serverUrl: _server,
        accountId: 'demo',
        principalUrl: _principal,
        username: 'demo',
        password: 'secret',
      );

  test(
    'walks overlapping homes, ordinary folders and a home calendar once',
    () async {
      respond = (request) => switch (request.url.path) {
        '/principal/' => _homes([
          '/personal/',
          '/team/',
          'https://example.test/team',
          '/personal/sub/',
        ]),
        '/personal/' => _page([
          _folder('/personal/'),
          _calendar('/personal/work/'),
          _folder('/personal/sub/'),
          _calendar('/personal/events/', component: 'VEVENT'),
          _resource(
            '/personal/inbox/',
            '<resourcetype><collection/><c:schedule-inbox/></resourcetype>',
          ),
        ]),
        '/team/' => _page([
          _resource('/team/task.ics', '<resourcetype/>'),
          _calendar('/team/'),
        ]),
        '/personal/sub/' => _page([
          _folder('/personal/sub/'),
          _folder('/personal'),
          _calendar('/personal/work'),
          _folder('/personal/sub/deep/'),
        ]),
        '/personal/sub/deep/' => _page([
          _folder('/personal/sub/deep/'),
          _calendar('/personal/sub/deep/shared%20tasks/'),
        ]),
        _ => http.Response('', 500),
      };

      final result = await discover();
      final found =
          (result as Success<CalDavTaskCollectionDiscoveryResult>).value;
      expect(found.homeSetUrl, _server.resolve('/personal/'));
      expect(found.collections.map((list) => list.collectionId), [
        for (final path in [
          '/personal/work/',
          '/team/',
          '/personal/sub/deep/shared%20tasks/',
        ])
          calDavResourceId('demo', _server.resolve(path)),
      ]);
      expect(requests.map((r) => r.url.path), [
        '/principal/',
        '/personal/',
        '/team/',
        '/personal/sub/',
        '/personal/sub/deep/',
      ]);
      expect(requests.every((r) => r.method == 'PROPFIND'), isTrue);
      expect(requests.map((r) => r.headers['depth']), [
        '0',
        '1',
        '1',
        '1',
        '1',
      ]);
    },
  );

  test(
    'a direct server URL may itself be a calendar without a home property',
    () async {
      respond = (request) => request.url == _principal
          ? _page([_resource('/principal/', '')])
          : _page([_calendar('/dav/')]);
      final result = await discover();
      final found =
          (result as Success<CalDavTaskCollectionDiscoveryResult>).value;
      expect(found.collections.single.collectionUrl, _server);
      expect(requests.map((r) => r.url), [_principal, _server]);
    },
  );

  for (final invalid in [
    '',
    'https://other.test/home/',
    'http://example.test/home/',
  ]) {
    test(
      'validates every home before browsing any of them ($invalid)',
      () async {
        respond = (_) => _homes(['/valid/', invalid]);
        expect(
          await discover(),
          isA<Failure<CalDavTaskCollectionDiscoveryResult>>(),
        );
        expect(requests.single.url, _principal);
      },
    );
  }

  test('refuses off-origin descendants before sending credentials', () async {
    respond = (request) => request.url == _principal
        ? _homes(['/home/'])
        : _page([_calendar('/home/list/'), _folder('https://other.test/sub/')]);
    final result = await discover();
    expect(
      (result as Failure<CalDavTaskCollectionDiscoveryResult>).error.code,
      AppErrorCode.validationFailed,
    );
    expect(requests.map((r) => r.url.host), ['example.test', 'example.test']);
  });

  test('an ever-growing hierarchy cannot publish partial results', () async {
    respond = (request) => request.url == _principal
        ? _homes(['/home/'])
        : requests.length > 66
        ? http.Response('', 500)
        : _page([
            _folder(request.url.path),
            _calendar('/home/list/'),
            _folder('/nested/${requests.length}/'),
          ]);
    expect(
      await discover(),
      isA<Failure<CalDavTaskCollectionDiscoveryResult>>(),
    );
    expect(requests, hasLength(65));
  });

  test(
    'an unavailable second home cannot trigger removal of its cached lists',
    () async {
      final db = AppDatabase.inMemory();
      addTearDown(db.close);
      final account = CalDavAccount(
        accountId: 'demo',
        displayName: 'Demo',
        serverUrl: _server,
        principalUrl: _principal,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await SqliteAccountRepository(database: db).saveAccount(account);
      final repository = SqliteTaskRepository(database: db);
      final sync = TaskSyncService(
        taskRepository: repository,
        calDavService: service,
        credentialStore: _Credentials(),
      );
      var online = true;
      respond = (request) => switch (request.url.path) {
        '/principal/' => _homes(['/personal/', '/work/']),
        '/personal/' => _page([
          _folder('/personal/'),
          _calendar('/personal/list/'),
        ]),
        '/work/' when online => _page([
          _folder('/work/'),
          _calendar('/work/list/'),
        ]),
        '/work/' => http.Response('', 503),
        _ when request.method == 'REPORT' => _page([]),
        _ => http.Response('', 404),
      };
      for (var i = 0; i < 2; i++) {
        final result = await sync.syncAccount(account);
        expect(
          (result as Success<TaskSyncSummary>).value.removedLists,
          isEmpty,
        );
      }
      requests.clear();
      online = false;
      final failed = await sync.syncAccount(account);
      expect(
        (failed as Failure<TaskSyncSummary>).error.code,
        AppErrorCode.serverUnavailable,
      );
      expect(requests.map((r) => r.url.path), [
        '/principal/',
        '/personal/',
        '/work/',
      ]);
      final cached = await repository.loadTaskCollections('demo');
      expect(
        (cached as Success<List<TaskCollection>>).value.map(
          (l) => l.collectionUrl.path,
        ),
        unorderedEquals(['/personal/list/', '/work/list/']),
      );
    },
  );
}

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
