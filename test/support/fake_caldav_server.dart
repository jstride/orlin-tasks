import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

class FakeCalDavServer {
  FakeCalDavServer._(this._server);

  final HttpServer _server;
  final Map<String, FakeCalDavAccount> _accounts = {};
  final List<FakeCalDavRequest> requests = [];
  final Map<String, FakeCalDavFailure> _failures = {};

  /// Discover lists with a literal @, but return and require %40 in task URLs.
  bool escapeTaskAccount = false;

  String allowedMethods = 'OPTIONS, GET, PUT, DELETE, MOVE, PROPFIND, REPORT';

  /// Let tests model concurrent edits and lost responses at request boundaries.
  void Function(FakeCalDavRequest request)? beforeRequest;

  /// A server that changes an uploaded calendar must omit the strong PUT tag.
  String Function(String body)? normalizeUpload;

  static Future<FakeCalDavServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeCalDavServer._(server);
    fake._listen();
    return fake;
  }

  Uri get origin => Uri.parse('https://127.0.0.1:${_server.port}/');

  /// Exposes the logical HTTPS origin to the application. Only this test client
  /// maps it to the local HTTP socket, using synthetic credentials.
  http.Client createClient() => _LoopbackClient(origin);

  Uri accountUrl(String username) => origin.resolve('/caldav/$username/');

  Uri principalUrl(String username) => origin.resolve('/principals/$username/');

  Uri homeSetUrl(String username) => origin.resolve('/calendars/$username/');

  FakeCalDavAccount account(String username) => _accounts[username]!;

  FakeCalDavAccount addAccount({
    required String username,
    required String password,
  }) {
    final account = FakeCalDavAccount(
      username: username,
      password: password,
      principalPath: '/principals/$username/',
      homeSetPath: '/calendars/$username/',
    );
    _accounts[username] = account;
    return account;
  }

  void fail({
    required String method,
    required String path,
    required int statusCode,
    String body = '',
    Duration delay = Duration.zero,
  }) {
    _failures[_failureKey(method, path)] = FakeCalDavFailure(
      statusCode: statusCode,
      body: body,
      delay: delay,
    );
  }

  void clearFailure({required String method, required String path}) {
    _failures.remove(_failureKey(method, path));
  }

  void clearFailures() {
    _failures.clear();
  }

  Future<void> close() async {
    await _server.close(force: true);
  }

  void _listen() {
    _server.listen((request) async {
      final headers = <String, String>{};
      request.headers.forEach((name, values) {
        headers[name] = values.join(',');
      });

      requests.add(
        FakeCalDavRequest(
          method: request.method,
          path: request.uri.path,
          headers: headers,
          body: await utf8.decoder.bind(request).join(),
        ),
      );

      beforeRequest?.call(requests.last);
      final failure = _failures[_failureKey(request.method, request.uri.path)];
      if (failure != null) {
        await _sendFailure(request.response, failure);
        return;
      }

      try {
        if (!_isAuthenticated(request)) {
          await _sendText(request.response, HttpStatus.unauthorized, '');
          return;
        }

        switch (request.method) {
          case 'OPTIONS':
            request.response.headers.set('allow', allowedMethods);
            await _sendText(request.response, HttpStatus.ok, '');
          case 'PROPFIND':
            await _handlePropfind(request);
          case 'REPORT':
            await _handleReport(request);
          case 'GET':
            await _handleGet(request);
          case 'MOVE':
            await _handleMove(request);
          case 'PUT':
            await _handlePut(request);
          case 'PROPPATCH':
            await _handleProppatch(request);
          case 'DELETE':
            await _handleDelete(request);
          default:
            await _sendText(request.response, HttpStatus.methodNotAllowed, '');
        }
      } on Object catch (error) {
        await _sendText(
          request.response,
          HttpStatus.internalServerError,
          error.toString(),
        );
      }
    });
  }

  bool _isAuthenticated(HttpRequest request) {
    final username = _usernameForPath(request.uri.path);
    final account = username == null ? null : _accounts[username];
    if (account == null) {
      return false;
    }

    final expected = base64Encode(
      utf8.encode('${account.username}:${account.password}'),
    );
    return request.headers.value(HttpHeaders.authorizationHeader) ==
        'Basic $expected';
  }

  Future<void> _handlePropfind(HttpRequest request) async {
    final path = request.uri.path;
    final username = _usernameForPath(path);
    final account = username == null ? null : _accounts[username];
    if (account == null) {
      await _sendText(request.response, HttpStatus.notFound, '');
      return;
    }

    if (path == '/caldav/$username/') {
      await _sendXml(request.response, '''
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/caldav/$username/</d:href>
    <d:propstat>
      <d:prop>
        <d:current-user-principal>
          <d:href>${account.principalPath}</d:href>
        </d:current-user-principal>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''');
      return;
    }

    if (path == account.principalPath) {
      await _sendXml(request.response, '''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:response>
    <d:href>${account.principalPath}</d:href>
    <d:propstat>
      <d:prop>
        <c:calendar-home-set>
          <d:href>${account.homeSetPath}</d:href>
        </c:calendar-home-set>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''');
      return;
    }

    if (path == account.homeSetPath) {
      await _sendXml(request.response, _collectionsXml(account));
      return;
    }

    await _sendText(request.response, HttpStatus.notFound, '');
  }

  Future<void> _handleReport(HttpRequest request) async {
    final collection = _collectionForPath(request.uri.path);
    if (collection == null) {
      await _sendText(request.response, HttpStatus.notFound, '');
      return;
    }

    await _sendXml(request.response, _tasksXml(collection));
  }

  Future<void> _handleGet(HttpRequest request) async {
    final collection = _collectionForPath(request.uri.path);
    final object = collection?.objects[request.uri.pathSegments.last];
    if (object == null) {
      await _sendText(request.response, HttpStatus.notFound, '');
      return;
    }
    request.response.headers.set(HttpHeaders.etagHeader, object.etag);
    await _sendText(
      request.response,
      HttpStatus.ok,
      object.calendarData,
      contentType: ContentType('text', 'calendar', charset: 'utf-8'),
    );
  }

  Future<void> _handleMove(HttpRequest request) async {
    final source = _collectionForPath(request.uri.path);
    final name = request.uri.pathSegments.last;
    final object = source?.objects[name];
    if (source == null || object == null) {
      await _sendText(request.response, HttpStatus.notFound, '');
      return;
    }
    final target = Uri.tryParse(request.headers.value('destination') ?? '');
    if (target == null ||
        !target.hasAuthority ||
        target.origin != origin.origin ||
        _usernameForPath(target.path) != _usernameForPath(request.uri.path)) {
      await _sendText(request.response, HttpStatus.forbidden, '');
      return;
    }
    if (escapeTaskAccount && target.path.contains('@')) {
      await _sendText(request.response, HttpStatus.notFound, '');
      return;
    }
    final destination = _collectionForPath(target.path);
    if (destination == null) {
      await _sendText(request.response, HttpStatus.conflict, '');
      return;
    }
    final targetName = target.pathSegments.last;
    if (request.headers.value('if-match') != object.etag ||
        request.headers.value('overwrite') != 'F' ||
        destination.objects.containsKey(targetName)) {
      await _sendText(request.response, HttpStatus.preconditionFailed, '');
      return;
    }
    destination.putObject(
      objectName: targetName,
      calendarData: object.calendarData,
    );
    source.removeObject(name);
    // Deliberately omit the ETag to require verification at the new URL.
    await _sendText(request.response, HttpStatus.created, '');
  }

  Future<void> _handlePut(HttpRequest request) async {
    final collection = _collectionForPath(request.uri.path);
    if (collection == null) {
      await _sendText(request.response, HttpStatus.notFound, '');
      return;
    }

    final objectName = request.uri.pathSegments.last;
    final existing = collection.objects[objectName];
    final ifNoneMatch = request.headers.value('if-none-match');
    final ifMatch = request.headers.value('if-match');

    if (ifNoneMatch == '*' && existing != null) {
      await _sendText(request.response, HttpStatus.preconditionFailed, '');
      return;
    }
    if (ifMatch != null && existing?.etag != ifMatch) {
      await _sendText(request.response, HttpStatus.preconditionFailed, '');
      return;
    }

    final body = requests.last.body;
    final next = collection.putObject(
      objectName: objectName,
      calendarData: normalizeUpload?.call(body) ?? body,
    );
    if (next.calendarData == body) {
      request.response.headers.set(HttpHeaders.etagHeader, next.etag);
    }
    if (escapeTaskAccount && existing == null) {
      request.response.headers.set(
        HttpHeaders.locationHeader,
        request.uri.path.replaceAll('%40', '@'),
      );
    }
    await _sendText(
      request.response,
      existing == null ? HttpStatus.created : HttpStatus.noContent,
      '',
    );
  }

  Future<void> _handleDelete(HttpRequest request) async {
    final collection = _collectionForPath(request.uri.path);
    if (collection == null) {
      await _sendText(request.response, HttpStatus.notFound, '');
      return;
    }

    final objectName = request.uri.pathSegments.last;
    final existing = collection.objects[objectName];
    if (existing == null) {
      await _sendText(request.response, HttpStatus.notFound, '');
      return;
    }

    final ifMatch = request.headers.value('if-match');
    if (ifMatch != null && existing.etag != ifMatch) {
      await _sendText(request.response, HttpStatus.preconditionFailed, '');
      return;
    }

    collection.removeObject(objectName);
    await _sendText(request.response, HttpStatus.noContent, '');
  }

  Future<void> _handleProppatch(HttpRequest request) async {
    final collection = _collectionForPath(request.uri.path);
    if (collection == null || request.uri.path != collection.path) {
      await _sendText(request.response, HttpStatus.notFound, '');
      return;
    }
    final body = requests.last.body;
    final displayName = RegExp(
      r'<d:displayname>(.*?)</d:displayname>',
      dotAll: true,
    ).firstMatch(body)?.group(1);
    final color = RegExp(
      r'<ical:calendar-color>(.*?)</ical:calendar-color>',
      dotAll: true,
    ).firstMatch(body)?.group(1);
    if (displayName != null) {
      collection.displayName = _unescapeXml(displayName);
    }
    if (color != null) {
      collection.color = _unescapeXml(color);
    }
    collection.bumpVersion();
    await _sendXml(request.response, '''
<d:multistatus xmlns:d="DAV:" xmlns:ical="http://apple.com/ns/ical/">
  <d:response>
    <d:href>${collection.path}</d:href>
    <d:propstat>
      <d:prop>
        <d:displayname />
        ${color == null ? '' : '<ical:calendar-color />'}
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''');
  }

  FakeCalDavTaskCollection? _collectionForPath(String path) {
    if (escapeTaskAccount) path = path.replaceAll('%40', '@');
    for (final account in _accounts.values) {
      for (final collection in account.collections.values) {
        if (path == collection.path || path.startsWith(collection.path)) {
          return collection;
        }
      }
    }
    return null;
  }

  String? _usernameForPath(String path) {
    final segments = Uri.parse(path).pathSegments;
    if (segments.length >= 2 &&
        (segments.first == 'caldav' ||
            segments.first == 'principals' ||
            segments.first == 'calendars')) {
      return segments[1];
    }
    return null;
  }

  String _collectionsXml(FakeCalDavAccount account) {
    final collectionResponses = account.collections.values.map((collection) {
      final supportedComponent = collection.supportsTasks ? 'VTODO' : 'VEVENT';
      return '''
  <d:response>
    <d:href>${collection.path}</d:href>
    <d:propstat>
      <d:prop>
        <d:displayname>${_escapeXml(collection.displayName)}</d:displayname>
        <d:resourcetype><d:collection /><c:calendar /></d:resourcetype>
        <c:supported-calendar-component-set>
          <c:comp name="$supportedComponent" />
        </c:supported-calendar-component-set>
        <cs:getctag>${collection.ctag}</cs:getctag>
        <ical:calendar-color>${collection.color}</ical:calendar-color>
        <d:sync-token>${collection.syncToken}</d:sync-token>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
''';
    }).join();

    return '''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:ical="http://apple.com/ns/ical/">
  <d:response>
    <d:href>${account.homeSetPath}</d:href>
    <d:propstat>
      <d:prop>
        <d:resourcetype><d:collection /></d:resourcetype>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
$collectionResponses
</d:multistatus>
''';
  }

  String _tasksXml(FakeCalDavTaskCollection collection) {
    final path = escapeTaskAccount
        ? collection.path.replaceAll('@', '%40')
        : collection.path;
    final responses = collection.objects.values.map((object) {
      return '''
  <d:response>
    <d:href>$path${object.objectName}</d:href>
    <d:propstat>
      <d:prop>
        <d:getetag>${object.etag}</d:getetag>
        <c:calendar-data>${_escapeXml(object.calendarData)}</c:calendar-data>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
''';
    }).join();

    return '''
<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
$responses
</d:multistatus>
''';
  }

  Future<void> _sendFailure(
    HttpResponse response,
    FakeCalDavFailure failure,
  ) async {
    if (failure.delay > Duration.zero) {
      await Future<void>.delayed(failure.delay);
    }
    await _sendText(
      response,
      failure.statusCode,
      failure.body,
      contentType: failure.statusCode == HttpStatus.multiStatus
          ? ContentType('application', 'xml', charset: 'utf-8')
          : null,
    );
  }

  Future<void> _sendXml(HttpResponse response, String body) async {
    await _sendText(
      response,
      207,
      '<?xml version="1.0" encoding="utf-8" ?>\n$body',
      contentType: ContentType('application', 'xml', charset: 'utf-8'),
    );
  }

  Future<void> _sendText(
    HttpResponse response,
    int statusCode,
    String body, {
    ContentType? contentType,
  }) async {
    response.statusCode = statusCode;
    response.headers.contentType = contentType ?? ContentType.text;
    response.write(body);
    await response.close();
  }

  String _failureKey(String method, String path) {
    return '${method.toUpperCase()} $path';
  }

  String _escapeXml(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  String _unescapeXml(String value) {
    return value
        .replaceAll('&apos;', "'")
        .replaceAll('&quot;', '"')
        .replaceAll('&gt;', '>')
        .replaceAll('&lt;', '<')
        .replaceAll('&amp;', '&');
  }
}

class _LoopbackClient extends http.BaseClient {
  _LoopbackClient(this._origin);

  final Uri _origin;
  final _io = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url;
    if (url.scheme != _origin.scheme ||
        url.host != _origin.host ||
        url.port != _origin.port ||
        url.userInfo.isNotEmpty) {
      throw http.ClientException('Request outside the fake server origin');
    }
    final local = http.Request(request.method, url.replace(scheme: 'http'))
      ..followRedirects = false
      ..headers.addAll(request.headers)
      ..bodyBytes = await request.finalize().toBytes();
    return _io.send(local);
  }

  @override
  void close() => _io.close();
}

class FakeCalDavAccount {
  FakeCalDavAccount({
    required this.username,
    required this.password,
    required this.principalPath,
    required this.homeSetPath,
  });

  final String username;
  final String password;
  final String principalPath;
  final String homeSetPath;
  final Map<String, FakeCalDavTaskCollection> collections = {};

  FakeCalDavTaskCollection addTaskCollection({
    required String id,
    required String displayName,
    String color = '#3D5A47FF',
    bool supportsTasks = true,
  }) {
    final collection = FakeCalDavTaskCollection(
      id: id,
      displayName: displayName,
      path: '$homeSetPath$id/',
      color: color,
      supportsTasks: supportsTasks,
    );
    collections[id] = collection;
    return collection;
  }
}

class FakeCalDavTaskCollection {
  FakeCalDavTaskCollection({
    required this.id,
    required this.displayName,
    required this.path,
    required this.color,
    required this.supportsTasks,
  });

  final String id;
  String displayName;
  final String path;
  String color;
  final bool supportsTasks;
  final Map<String, FakeCalDavObject> objects = {};
  var _version = 0;

  String get ctag => 'ctag-$_version';

  String get syncToken => 'sync-$_version';

  void bumpVersion() {
    _version += 1;
  }

  Uri collectionUrl(Uri origin) => origin.resolve(path);

  FakeCalDavObject addTask({
    required String objectName,
    required String calendarData,
  }) {
    return putObject(objectName: objectName, calendarData: calendarData);
  }

  FakeCalDavObject putObject({
    required String objectName,
    required String calendarData,
  }) {
    _version += 1;
    final object = FakeCalDavObject(
      objectName: objectName,
      calendarData: calendarData,
      etag: '"$_version-$objectName"',
    );
    objects[objectName] = object;
    return object;
  }

  void removeObject(String objectName) {
    if (objects.remove(objectName) != null) {
      _version += 1;
    }
  }
}

class FakeCalDavObject {
  const FakeCalDavObject({
    required this.objectName,
    required this.calendarData,
    required this.etag,
  });

  final String objectName;
  final String calendarData;
  final String etag;
}

class FakeCalDavRequest {
  const FakeCalDavRequest({
    required this.method,
    required this.path,
    required this.headers,
    required this.body,
  });

  final String method;
  final String path;
  final Map<String, String> headers;
  final String body;
}

class FakeCalDavFailure {
  const FakeCalDavFailure({
    required this.statusCode,
    required this.body,
    required this.delay,
  });

  final int statusCode;
  final String body;
  final Duration delay;
}
