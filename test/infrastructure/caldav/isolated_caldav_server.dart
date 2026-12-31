import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/task_completion.dart';
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_identity.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

const _username = 'orlin_test';

void testIsolatedServer({
  required String name,
  required String python,
  required List<String> arguments,
  required String principalPath,
  required String? skipReason,
  String basePath = '/',
  String secondName = 'second',
  bool digest = false,
  int refusalStatus = 403,
}) {
  test(
    '$name task lifecycle and recovery after losing write access',
    () async {
      final server = await Process.start(python == 'wsl' ? 'wsl.exe' : python, [
        if (python == 'wsl') ...['--exec', 'python3'],
        ...arguments,
      ]);
      final output = StreamIterator(
        server.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      final errors = server.stderr.transform(utf8.decoder).join();
      addTearDown(() async {
        await server.stdin.close();
        final code = await server.exitCode.timeout(
          const Duration(seconds: 30),
          onTimeout: () {
            server.kill();
            return -1;
          },
        );
        await output.cancel();
        if (code != 0) fail(await errors);
      });
      final password = newTaskUid();
      server.stdin.writeln(password);
      await server.stdin.flush();
      if (!await output.moveNext()) fail(await errors);
      final [version, port] = output.current.split(' ');
      printOnFailure('Server release $version');
      final origin = Uri.parse('https://127.0.0.1:$port/');
      Future<void> setRights(String command) async {
        server.stdin.writeln(command);
        await server.stdin.flush();
        expect(await output.moveNext(), isTrue);
        expect(output.current, 'ready');
      }

      final client = _LoopbackClient(origin);
      addTearDown(client.close);
      final service = HttpCalDavDiscoveryService(client: client);
      final logs = AppLogStore(printToConsole: false, maxEntries: 2000);
      configureAppLogging(logs);
      addTearDown(logs.dispose);

      final validation = _value(
        await service.validateAccount(
          serverUrl: origin.resolve(basePath),
          username: _username,
          password: password,
        ),
      );
      expect(validation.principalUrl, origin.resolve(principalPath));
      if (digest) expect(client.authenticatedWithDigest, isTrue);
      final now = DateTime.utc(2026, 12, 29);
      final account = CalDavAccount(
        accountId: 'isolated-account',
        displayName: _username,
        serverUrl: validation.serverUrl,
        principalUrl: validation.principalUrl,
        createdAt: now,
        updatedAt: now,
      );
      final directory = Directory.systemTemp.createTempSync('orlin-caldav-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/cache.sqlite';
      var database = AppDatabase.open(path);
      addTearDown(() => database.close());
      _value(
        await SqliteAccountRepository(database: database).saveAccount(account),
      );
      var tasks = SqliteTaskRepository(database: database);
      TaskSyncService syncService() => TaskSyncService(
        taskRepository: tasks,
        calDavService: service,
        credentialStore: _Credentials(password),
      );
      var sync = syncService();
      Future<void> upload(int changes) async {
        final summary = _value(await sync.syncAccount(account));
        expect(summary.hasWarnings, isFalse);
        expect(summary.pushedChanges, changes);
      }

      await upload(0);
      final lists = _value(await tasks.loadTaskCollections(account.accountId));
      expect(
        lists.map((list) => list.displayName),
        unorderedEquals(['first', secondName]),
      );
      final first = lists.singleWhere((list) => list.displayName == 'first');
      final second = lists.singleWhere(
        (list) => list.displayName == secondName,
      );
      Future<List<Task>> remote() async => _value(
        await service.loadTasks(
          accountId: account.accountId,
          serverUrl: account.serverUrl,
          collections: lists,
          username: _username,
          password: password,
        ),
      );
      Future<Task> cached() async => _value(await tasks.loadTasks()).single;
      Future<void> create(String title) async {
        _value(
          await tasks.createTask(
            Task(
              localId: newTaskLocalId(),
              uid: newTaskUid(),
              accountId: account.accountId,
              collectionId: first.collectionId,
              title: title,
              createdAt: now,
              updatedAt: now,
              status: TaskStatus.needsAction,
              syncStatus: TaskSyncStatus.pendingCreate,
            ),
          ),
        );
      }

      await create('Private draft');
      await upload(1);
      final original = (await remote()).single;
      expect(original.title, 'Private draft');
      expect(original.etag, isNotEmpty);
      _value(
        await tasks.updateTask(
          (await cached()).copyWith(
            title: 'Private edit',
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        ),
      );
      await upload(1);
      expect((await remote()).single.title, 'Private edit');
      for (final completed in [true, false]) {
        _value(
          await setTaskCompletion(
            tasks,
            await cached(),
            completed: completed,
            now: now,
          ),
        );
        await upload(1);
        final task = (await remote()).single;
        expect(task.isCompleted, completed);
        expect(task.completedAt, completed ? now : null);
      }

      _value(
        await tasks.updateTask(
          (await cached()).copyWith(
            collectionId: second.collectionId,
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        ),
      );
      await upload(1);
      final moved = (await remote()).single;
      expect(moved.uid, original.uid);
      expect(moved.collectionId, second.collectionId);
      expect(moved.remoteUri, isNot(original.remoteUri));

      await setRights('lock');
      _value(
        await tasks.updateTask(
          (await cached()).copyWith(
            title: 'Private retry',
            syncStatus: TaskSyncStatus.pendingUpdate,
          ),
        ),
      );
      final refused = _value(await sync.pushAccountChanges(account));
      expect(
        refused.rejected.single.message,
        WriteRejection.permission.message,
      );
      expect((await remote()).single.title, 'Private edit');

      database.close();
      database = AppDatabase.open(path);
      tasks = SqliteTaskRepository(database: database);
      sync = syncService();
      final queued = await cached();
      expect(queued.title, 'Private retry');
      expect(queued.etag, moved.etag);
      expect(queued.syncStatus, TaskSyncStatus.pendingUpdate);
      expect(queued.writeRejection, WriteRejection.permission);
      await create('Private neighbour');
      final automatic = _value(
        await sync.syncAccount(account, userInitiated: false),
      );
      expect(automatic.pushedChanges, 1);
      expect(automatic.rejected.single.uid, moved.uid);
      expect(
        (await remote()).map((task) => task.title),
        unorderedEquals(['Private edit', 'Private neighbour']),
      );

      await setRights('unlock');
      final paused = _value(
        await sync.syncAccount(account, userInitiated: false),
      );
      expect(paused.pushedChanges, 0);
      expect(paused.rejected.single.uid, moved.uid);
      await upload(1);
      await upload(0);
      final saved = await remote();
      expect(saved, hasLength(2));
      expect(
        saved.singleWhere((task) => task.uid == moved.uid).title,
        'Private retry',
      );
      expect(_value(await tasks.loadPendingSyncTasks()), isEmpty);
      await setRights('lock');
      _value(await tasks.deleteTasks(_value(await tasks.loadTasks())));
      final deleting = _value(await sync.pushAccountChanges(account));
      expect(deleting.pushedChanges, 1);
      expect(deleting.rejected.single.uid, moved.uid);
      final pendingDelete = _value(await tasks.loadPendingSyncTasks()).single;
      expect(pendingDelete.syncStatus, TaskSyncStatus.pendingDelete);
      expect(pendingDelete.deletePaused, isTrue);
      expect((await remote()).single.uid, moved.uid);

      await setRights('unlock');
      await upload(1);
      expect(await remote(), isEmpty);
      expect(_value(await tasks.loadTasks()), isEmpty);
      expect(_value(await tasks.loadPendingSyncTasks()), isEmpty);

      final text = logs.entries.map((entry) => entry.format()).join('\n');
      for (final method in ['PUT', 'DELETE']) {
        expect(
          RegExp('$method status=$refusalStatus duration=\\d+ms')
              .allMatches(text),
          hasLength(1),
        );
      }
      expect(text, contains(RegExp(r'MOVE status=2\d\d duration=\d+ms')));
      for (final value in [
        _username,
        password,
        base64Encode(utf8.encode('$_username:$password')),
        account.accountId,
        origin.host,
        moved.uid,
        moved.remoteUri!.path,
        moved.remoteUri!.pathSegments.last,
        'Private ',
      ]) {
        expect(text.contains(value), isFalse, reason: 'Sensitive data in logs');
      }
    },
    skip: skipReason ?? false,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

T _value<T>(Result<T> result) => switch (result) {
  Success(:final value) => value,
  Failure(:final error) => fail(error.toString()),
};

class _Credentials extends Fake implements SecureCredentialStore {
  _Credentials(this.password);
  final String password;

  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) async {
    return Success(kind == CredentialKind.username ? _username : password);
  }
}

// The application still validates HTTPS origins. Only this test transport
// connects to the private HTTP listener, bypassing any system proxy.
class _LoopbackClient extends http.BaseClient {
  _LoopbackClient(this.origin);
  final Uri origin;
  final _io = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');
  bool authenticatedWithDigest = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final url = request.url;
    if (url.origin != origin.origin || url.userInfo.isNotEmpty) {
      throw http.ClientException('Request outside the test origin');
    }
    final local = http.Request(request.method, url.replace(scheme: 'http'))
      ..followRedirects = false
      ..headers.addAll(request.headers)
      ..bodyBytes = await request.finalize().toBytes();
    final response = await _io.send(local);
    if (response.statusCode == 207 &&
        request.headers['authorization']?.startsWith('Digest ') == true) {
      authenticatedWithDigest = true;
    }
    return response;
  }

  @override
  void close() => _io.close();
}
