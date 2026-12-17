import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/core/time/clock.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_controller.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_state.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

void main() {
  test('rejects URLs with credentials or a fragment before setup', () async {
    final credentials = _FakeCredentialStore();
    final container = ProviderContainer(
      overrides: [secureCredentialStoreProvider.overrideWithValue(credentials)],
    );
    addTearDown(container.dispose);
    final controller = container.read(accountSetupControllerProvider.notifier);
    controller.usernameChanged('demo');
    for (final url in [
      'https://demo:secret@caldav.example.com/',
      'https://caldav.example.com/#private',
    ]) {
      controller.serverUrlChanged(url);
      await controller.submit(password: 'secret');
      expect(
        container.read(accountSetupControllerProvider).errorMessage,
        'Enter the CalDAV URL without credentials or a fragment.',
      );
      expect(credentials.values, isEmpty);
    }
  });

  test('successful account setup stores credentials and list shells', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final credentials = _FakeCredentialStore();
    final now = DateTime.utc(2026, 6, 24, 10);
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: primaryCalDavAccountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
      syncToken: 'sync-1',
      ctag: 'ctag-1',
    );
    final calDavService = _FakeCalDavDiscoveryService(
      collections: [collection],
    );
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => database),
        calDavDiscoveryServiceProvider.overrideWithValue(calDavService),
        secureCredentialStoreProvider.overrideWithValue(credentials),
        clockProvider.overrideWithValue(_FixedClock(now)),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(accountSetupControllerProvider.notifier);
    controller.serverUrlChanged('https://caldav.example.com');
    controller.usernameChanged('demo');

    await controller.submit(password: 'secret');

    final state = container.read(accountSetupControllerProvider);
    expect(state.status, AccountSetupStatus.connected);
    expect(state.taskCollections, [collection]);
    expect(state.tasks, isEmpty);
    expect(state.successMessage, accountSetupSuccessMessage);
    expect(calDavService.loadTasksCalls, 0);
    expect(credentials.values['$primaryCalDavAccountId:username'], 'demo');
    expect(credentials.values['$primaryCalDavAccountId:password'], 'secret');

    final accountRepository = SqliteAccountRepository(database: database);
    final accountResult = await accountRepository.loadConfiguredAccount();
    final account = (accountResult as Success).value;
    expect(account.displayName, defaultAccountDisplayName);
    expect(account.serverUrl, Uri.parse('https://caldav.example.com'));

    final taskRepository = SqliteTaskRepository(database: database);
    final collectionsResult = await taskRepository.loadTaskCollections(
      primaryCalDavAccountId,
    );
    final cachedCollections =
        (collectionsResult as Success<List<TaskCollection>>).value;
    expect(cachedCollections.single.displayName, 'Tasks');
    expect(cachedCollections.single.syncToken, isNull);
    expect(cachedCollections.single.ctag, isNull);

    final tasksResult = await taskRepository.loadTasks();
    final cachedTasks = (tasksResult as Success<List<Task>>).value;
    expect(cachedTasks, isEmpty);
  });

  test('successful account setup stores a custom account name', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final credentials = _FakeCredentialStore();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => database),
        calDavDiscoveryServiceProvider.overrideWithValue(
          _FakeCalDavDiscoveryService(),
        ),
        secureCredentialStoreProvider.overrideWithValue(credentials),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(accountSetupControllerProvider.notifier);
    controller.displayNameChanged('Family');
    controller.serverUrlChanged('https://caldav.example.com');
    controller.usernameChanged('demo');

    await controller.submit(password: 'secret');

    final accountRepository = SqliteAccountRepository(database: database);
    final accountResult = await accountRepository.loadConfiguredAccount();
    final account = (accountResult as Success<CalDavAccount?>).value;
    expect(account?.displayName, 'Family');
    expect(credentials.values['$primaryCalDavAccountId:username'], 'demo');
  });

  test('account setup failure leaves credentials untouched', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final credentials = _FakeCredentialStore();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => database),
        calDavDiscoveryServiceProvider.overrideWithValue(
          _FakeCalDavDiscoveryService(
            validateResult: const Failure(
              AppError(
                code: AppErrorCode.authenticationFailed,
                message: 'Check your username or password.',
              ),
            ),
          ),
        ),
        secureCredentialStoreProvider.overrideWithValue(credentials),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(accountSetupControllerProvider.notifier);
    controller.serverUrlChanged('https://caldav.example.com');
    controller.usernameChanged('demo');

    await controller.submit(password: 'wrong');

    final state = container.read(accountSetupControllerProvider);
    expect(state.status, AccountSetupStatus.editing);
    expect(
      state.errorMessage,
      "Couldn't sign in — check your password or app-specific password.",
    );
    expect(credentials.values, isEmpty);
  });

  test('setup rejects a DAV unauthenticated principal', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final credentials = _FakeCredentialStore();
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response('''
<multistatus xmlns="DAV:">
  <response><href>/dav/</href>
    <propstat>
      <prop><current-user-principal><unauthenticated/></current-user-principal></prop>
      <status>HTTP/1.1 200 OK</status>
    </propstat>
  </response>
</multistatus>''', 207);
    });
    addTearDown(client.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => database),
        calDavHttpClientProvider.overrideWithValue(client),
        secureCredentialStoreProvider.overrideWithValue(credentials),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(accountSetupControllerProvider.notifier);
    controller.serverUrlChanged('https://caldav.example.com/dav/');
    controller.usernameChanged('demo');

    await controller.submit(password: 'wrong');

    expect(requests.single.method, 'PROPFIND');
    expect(requests.single.url.path, '/dav/');
    final state = container.read(accountSetupControllerProvider);
    expect(state.status, AccountSetupStatus.editing);
    expect(
      state.errorMessage,
      "Couldn't sign in — check your password or app-specific password.",
    );
    expect(credentials.values, isEmpty);
    final repository = SqliteAccountRepository(database: database);
    final accounts = await repository.loadAccounts();
    expect((accounts as Success<List<CalDavAccount>>).value, isEmpty);
  });

  test('discovery timeout keeps the URL and reports the outage', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final credentials = _FakeCredentialStore();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => database),
        calDavDiscoveryServiceProvider.overrideWithValue(
          _FakeCalDavDiscoveryService(
            validateResult: const Failure(
              AppError(
                code: AppErrorCode.serverUnavailable,
                message: 'The server timed out.',
              ),
            ),
          ),
        ),
        secureCredentialStoreProvider.overrideWithValue(credentials),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(accountSetupControllerProvider.notifier);
    controller.serverUrlChanged('https://caldav.example.com');
    controller.usernameChanged('demo');

    await controller.submit(password: 'secret');

    final state = container.read(accountSetupControllerProvider);
    expect(state.status, AccountSetupStatus.editing);
    expect(state.errorMessage, 'The server timed out.');
    expect(state.serverUrl, 'https://caldav.example.com');
    expect(credentials.values, isEmpty);
  });

  test('additional account setup uses a separate account id', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final credentials = _FakeCredentialStore();
    final existingAt = DateTime.utc(2026, 6, 23, 10);
    final now = DateTime.utc(2026, 6, 24, 10);
    final accountRepository = SqliteAccountRepository(database: database);
    await accountRepository.saveAccount(
      CalDavAccount(
        accountId: primaryCalDavAccountId,
        displayName: 'personal',
        serverUrl: Uri.parse('https://personal.example.com'),
        createdAt: existingAt,
        updatedAt: existingAt,
      ),
    );
    final expectedAccountId = 'caldav-${now.microsecondsSinceEpoch}';
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWith((ref) async => database),
        calDavDiscoveryServiceProvider.overrideWithValue(
          _FakeCalDavDiscoveryService(),
        ),
        secureCredentialStoreProvider.overrideWithValue(credentials),
        clockProvider.overrideWithValue(_FixedClock(now)),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(accountSetupControllerProvider.notifier);
    controller.serverUrlChanged('https://work.example.com');
    controller.usernameChanged('work');

    await controller.submit(password: 'secret');

    final state = container.read(accountSetupControllerProvider);
    expect(state.status, AccountSetupStatus.connected);
    expect(credentials.values['$expectedAccountId:username'], 'work');
    expect(credentials.values['$expectedAccountId:password'], 'secret');

    final accountsResult = await accountRepository.loadAccounts();
    final accounts = (accountsResult as Success<List<CalDavAccount>>).value;
    expect(accounts.map((account) => account.accountId), [
      primaryCalDavAccountId,
      expectedAccountId,
    ]);
  });
}

class _FakeCalDavDiscoveryService implements CalDavDiscoveryService {
  _FakeCalDavDiscoveryService({
    this.validateResult,
    this.collections = const [],
  });

  final Result<CalDavDiscoveryResult>? validateResult;
  final List<TaskCollection> collections;
  int loadTasksCalls = 0;

  @override
  Future<Result<CalDavDiscoveryResult>> validateAccount({
    required Uri serverUrl,
    required String username,
    required String password,
  }) async {
    return validateResult ??
        Success(
          CalDavDiscoveryResult(
            serverUrl: serverUrl,
            principalUrl: Uri.parse('https://caldav.example.com/principal/'),
          ),
        );
  }

  @override
  Future<Result<CalDavTaskCollectionDiscoveryResult>> discoverTaskCollections({
    required String accountId,
    required Uri serverUrl,
    required Uri? principalUrl,
    required String username,
    required String password,
  }) async {
    return Success(
      CalDavTaskCollectionDiscoveryResult(
        homeSetUrl: Uri.parse('https://caldav.example.com/home/'),
        collections: collections,
      ),
    );
  }

  @override
  Future<Result<List<Task>>> loadTasks({
    required Uri serverUrl,
    required String accountId,
    required List<TaskCollection> collections,
    required String username,
    required String password,
  }) async {
    loadTasksCalls += 1;
    return const Success([]);
  }

  @override
  Future<Result<Task>> createTask({
    required Uri serverUrl,
    required Task task,
    required TaskCollection collection,
    required String username,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<Result<Task>> updateTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<Result<void>> deleteTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<Result<TaskCollection>> updateTaskCollection({
    required Uri serverUrl,
    required TaskCollection collection,
    required String username,
    required String password,
  }) {
    throw UnimplementedError();
  }
}

class _FakeCredentialStore implements SecureCredentialStore {
  final values = <String, String>{};

  @override
  Future<Result<void>> write({
    required String accountId,
    required CredentialKind kind,
    required String value,
  }) async {
    values['$accountId:${kind.name}'] = value;
    return const Success(null);
  }

  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) async {
    return Success(values['$accountId:${kind.name}']);
  }

  @override
  Future<Result<void>> deleteAccountCredentials(String accountId) async {
    values.removeWhere((key, _) => key.startsWith('$accountId:'));
    return const Success(null);
  }
}

class _FixedClock implements Clock {
  const _FixedClock(this.value);

  final DateTime value;

  @override
  DateTime now() => value;
}
