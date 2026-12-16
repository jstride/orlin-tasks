import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';

void main() {
  final server = Uri.parse('https://dav.example.test/');
  final list = TaskCollection(
    accountId: 'demo',
    collectionId: 'list',
    displayName: 'Tasks',
    collectionUrl: server.resolve('/tasks/'),
  );
  final draft = Task(
    localId: 'draft',
    accountId: list.accountId,
    collectionId: list.collectionId,
    uid: 'task',
    title: 'Café 📋',
    status: TaskStatus.needsAction,
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 2),
    syncStatus: TaskSyncStatus.pendingCreate,
    manualOrder: 3,
  );
  final edit = draft.copyWith(
    localId: 'existing',
    remoteUri: list.collectionUrl.resolve('existing.ics'),
    etag: '"old"',
    syncStatus: TaskSyncStatus.pendingUpdate,
    sourceCalendarData:
        'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:task\r\n'
        'SUMMARY:Original\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
  );
  final requests = <http.Request>[];
  late http.Response Function(http.Request request) respond;
  late CalDavDiscoveryService service;
  setUp(() {
    requests.clear();
    final client = MockClient((request) async {
      requests.add(request);
      return respond(request);
    });
    addTearDown(client.close);
    service = HttpCalDavDiscoveryService(client: client);
  });

  Future<Result<Task>> create() => service.createTask(
    serverUrl: server,
    task: draft,
    collection: list,
    username: 'demo',
    password: 'secret',
  );

  Future<Result<Task>> update(Task task) => service.updateTask(
    serverUrl: server,
    task: task,
    username: 'demo',
    password: 'secret',
  );

  Future<Result<void>> delete(Task task) => service.deleteTask(
    serverUrl: server,
    task: task,
    username: 'demo',
    password: 'secret',
  );

  Future<Result<List<Task>>> load() => service.loadTasks(
    serverUrl: server,
    accountId: list.accountId,
    collections: [list],
    username: 'demo',
    password: 'secret',
  );

  test('strong PUT ETags are stored with the exact submitted body', () async {
    respond = (_) => http.Response('', 201, headers: {'etag': '"new"'});
    final created = (await create() as Success<Task>).value;
    expect(created.etag, '"new"');
    expect(created.sourceCalendarData, requests.single.body);
    expect(created.sourceTodoIndex, 0);
    expect(requests.single.headers['if-none-match'], '*');

    respond = (_) => http.Response('', 204, headers: {'etag': '"updated"'});
    final saved = (await update(edit) as Success<Task>).value;
    expect(saved.etag, '"updated"');
    expect(saved.sourceCalendarData, requests.last.body);
    expect(saved.sourceCalendarData, isNot(edit.sourceCalendarData));
    expect(saved.localId, edit.localId);
    expect(requests.last.headers['if-match'], '"old"');
    expect(requests.map((request) => request.method), ['PUT', 'PUT']);
  });

  test(
    'weak create tag fetches and retains normalised data on the next edit',
    () async {
      late String stored;
      respond = (request) {
        if (request.method == 'PUT') {
          stored = request.body.replaceFirst(
            'END:VTODO',
            'X-SERVER:Normalisé\r\nEND:VTODO',
          );
          return http.Response('', 201, headers: {'etag': 'W/"weak"'});
        }
        return http.Response.bytes(
          utf8.encode(stored),
          200,
          headers: {'content-type': 'text/calendar', 'etag': '"canonical"'},
        );
      };
      final saved = (await create() as Success<Task>).value;
      expect(requests.map((r) => r.method), ['PUT', 'GET']);
      expect(requests.last.url, requests.first.url);
      expect(requests.last.followRedirects, isFalse);
      expect(requests.last.headers['cache-control'], 'no-cache');
      expect(saved.title, draft.title);
      expect(saved.manualOrder, draft.manualOrder);
      expect(saved.sourceCalendarData, stored);
      expect(saved.etag, '"canonical"');

      respond = (_) => http.Response('', 204, headers: {'etag': '"next"'});
      expect(
        await update(saved.copyWith(title: 'Edited')),
        isA<Success<Task>>(),
      );
      expect(requests.last.headers['if-match'], '"canonical"');
      expect(requests.last.body, contains('X-SERVER:Normalisé'));
    },
  );

  test(
    'a concurrent edit or different UID after PUT triggers review',
    () async {
      for (final (original, changedLine) in [
        ('SUMMARY:${edit.title}', 'SUMMARY:Changed'),
        ('UID:task', 'UID:different'),
        ('PERCENT-COMPLETE:0', 'PRIORITY:1'),
      ]) {
        requests.clear();
        respond = (request) {
          if (request.method == 'PUT') return http.Response('', 204);
          final changed = requests.first.body.replaceFirst(
            original,
            changedLine,
          );
          return http.Response.bytes(
            utf8.encode(changed),
            200,
            headers: {'etag': '"other"'},
          );
        };
        final result = await update(edit);
        expect((result as Failure<Task>).error.code, AppErrorCode.syncConflict);
        expect(requests.map((r) => r.method), ['PUT', 'GET']);
      }
    },
  );

  test(
    'failed reconciliation cannot retry a create or update unconditionally',
    () async {
      for (final isCreate in [true, false]) {
        requests.clear();
        respond = (request) {
          if (request.method == 'GET') return http.Response('', 503);
          return http.Response('', requests.length == 1 ? 201 : 412);
        };
        Future<Result<Task>> write() => isCreate ? create() : update(edit);
        expect(await write(), isA<Failure<Task>>());
        expect(await write(), isA<Failure<Task>>());
        expect(requests.map((r) => r.method), ['PUT', 'GET', 'PUT']);
        expect(requests.last.url, requests.first.url);
        for (final request in [requests.first, requests.last]) {
          expect(
            request.headers[isCreate ? 'if-none-match' : 'if-match'],
            isCreate ? '*' : '"old"',
          );
        }
      }
    },
  );

  test(
    'missing or invalid validator prevents both update and delete',
    () async {
      respond = (_) => http.Response('', 204);
      for (final tag in [
        null,
        '',
        '*',
        'W/"old"',
        'old',
        '"a","b"',
        '"has space"',
      ]) {
        final task = edit.copyWith(etag: tag, clearEtag: tag == null);
        final put = await update(task);
        final removal = await delete(task);
        expect((put as Failure<Task>).error.code, AppErrorCode.syncConflict);
        expect(
          (removal as Failure<void>).error.code,
          AppErrorCode.syncConflict,
        );
      }
      expect(requests, isEmpty);
    },
  );

  test(
    'unusable server data or validator after PUT never reports success',
    () async {
      for (final (status, etag, malformed) in [
        (200, null, false),
        (200, 'W/"weak"', false),
        (200, '"strong"', true),
        (206, '"partial"', false),
      ]) {
        requests.clear();
        respond = (request) {
          if (request.method == 'PUT') return http.Response('', 204);
          return http.Response.bytes(
            malformed
                ? utf8.encode('BEGIN:VCALENDAR')
                : requests.first.bodyBytes,
            status,
            headers: {'etag': ?etag},
          );
        };
        expect(await update(edit), isA<Failure<Task>>());
        expect(requests.map((r) => r.method), ['PUT', 'GET']);
      }
    },
  );

  test('REPORT requires one quoted strong validator per task', () async {
    for (final tag in ['W/"weak"', '*', 'unquoted', '"a", "b"', '"a,b"']) {
      respond = (_) => http.Response('''
<multistatus xmlns="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <response>
    <href>/tasks/existing.ics</href>
    <propstat><prop>
      <getetag>$tag</getetag>
      <c:calendar-data>${edit.sourceCalendarData}</c:calendar-data>
    </prop><status>HTTP/1.1 200 OK</status></propstat>
  </response>
</multistatus>''', 207);
      final result = await load();
      if (tag == '"a,b"') {
        expect((result as Success<List<Task>>).value.single.etag, tag);
      } else {
        expect(result, isA<Failure<List<Task>>>());
      }
    }
  });
}
