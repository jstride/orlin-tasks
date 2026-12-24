import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/core/time/clock.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_state.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_credentials.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';
import 'package:orlin_tasks/infrastructure/secure_storage/platform_secure_credential_store.dart';

const primaryCalDavAccountId = 'primary-caldav-account';
const accountSetupSuccessMessage = 'Connected.';

final calDavHttpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final calDavDiscoveryServiceProvider = Provider<CalDavDiscoveryService>((ref) {
  return HttpCalDavDiscoveryService(
    client: ref.watch(calDavHttpClientProvider),
  );
});

final secureCredentialStoreProvider = Provider<SecureCredentialStore>((ref) {
  return const PlatformSecureCredentialStore();
});

/// The username an account signs in with, read from secure storage so the
/// Accounts page can show it (read-only). Null when it is missing or cannot be
/// read. The value is never logged.
final accountUsernameProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, accountId) async {
      final result = await ref
          .watch(secureCredentialStoreProvider)
          .read(accountId: accountId, kind: CredentialKind.username);
      return switch (result) {
        Success(:final value) when value != null && value.trim().isNotEmpty =>
          value.trim(),
        _ => null,
      };
    });

final clockProvider = Provider<Clock>((ref) {
  return const SystemClock();
});

final accountSetupControllerProvider =
    NotifierProvider<AccountSetupController, AccountSetupState>(
      AccountSetupController.new,
    );

class AccountSetupController extends Notifier<AccountSetupState> {
  @override
  AccountSetupState build() {
    return const AccountSetupState();
  }

  void displayNameChanged(String value) {
    state = state.copyWith(
      displayName: value,
      clearErrorMessage: true,
      clearSuccessMessage: true,
    );
  }

  void serverUrlChanged(String value) {
    state = state.copyWith(
      serverUrl: value,
      clearErrorMessage: true,
      clearSuccessMessage: true,
    );
  }

  void usernameChanged(String value) {
    state = state.copyWith(
      username: value,
      clearErrorMessage: true,
      clearSuccessMessage: true,
    );
  }

  void applyLocalDevPrefill({
    required String serverUrl,
    required String username,
  }) {
    state = state.copyWith(
      serverUrl: serverUrl,
      username: username,
      clearErrorMessage: true,
      clearSuccessMessage: true,
    );
  }

  Future<void> submit({required String password}) async {
    final rawDisplayName = state.displayName.trim();
    final serverUrl = _normalizeServerUrl(state.serverUrl);
    final username = state.username.trim();

    final validationMessage = _validate(
      serverUrl: serverUrl,
      username: state.username,
      password: password,
    );

    if (validationMessage != null) {
      state = state.copyWith(
        status: AccountSetupStatus.editing,
        errorMessage: validationMessage,
        clearSuccessMessage: true,
      );
      return;
    }

    state = state.copyWith(
      status: AccountSetupStatus.submitting,
      serverUrl: serverUrl,
      clearErrorMessage: true,
      clearSuccessMessage: true,
      clearTaskData: true,
    );

    final parsedServerUrl = Uri.parse(serverUrl);
    final duplicateResult = await _hasDuplicateAccount(
      serverUrl: parsedServerUrl,
      username: username,
    );
    switch (duplicateResult) {
      case Failure(:final error):
        state = state.copyWith(
          status: AccountSetupStatus.editing,
          errorMessage: error.message,
        );
        return;
      case Success(value: true):
        state = state.copyWith(
          status: AccountSetupStatus.editing,
          errorMessage:
              'That CalDAV account is already connected on this device.',
        );
        return;
      case Success(value: false):
        break;
    }

    final discoveryResult = await ref
        .read(calDavDiscoveryServiceProvider)
        .validateAccount(
          serverUrl: parsedServerUrl,
          username: username,
          password: password,
        );

    switch (discoveryResult) {
      case Failure(:final error):
        state = state.copyWith(
          status: AccountSetupStatus.editing,
          errorMessage: _errorMessageFor(error),
        );
        return;
      case Success(:final value):
        final now = ref.read(clockProvider).now();
        final accountId = await _nextAccountId(now);

        final collectionsResult = await ref
            .read(calDavDiscoveryServiceProvider)
            .discoverTaskCollections(
              accountId: accountId,
              serverUrl: value.serverUrl,
              principalUrl: value.principalUrl,
              username: username,
              password: password,
            );

        switch (collectionsResult) {
          case Failure(:final error):
            state = state.copyWith(
              status: AccountSetupStatus.editing,
              errorMessage: _errorMessageFor(error),
            );
            return;
          case Success(value: final collectionDiscovery):
            final collections = collectionDiscovery.collections;
            final displayName = rawDisplayName.isEmpty
                ? _displayNameFromServer(value.serverUrl)
                : rawDisplayName;
            final credentialStore = ref.read(secureCredentialStoreProvider);
            final usernameWrite = await credentialStore.write(
              accountId: accountId,
              kind: CredentialKind.username,
              value: username,
            );
            final passwordWrite = await credentialStore.write(
              accountId: accountId,
              kind: CredentialKind.password,
              value: password,
            );

            final storageErrorMessage = switch ((
              usernameWrite,
              passwordWrite,
            )) {
              (Failure(:final error), _) => _errorMessageFor(error),
              (_, Failure(:final error)) => _errorMessageFor(error),
              _ => null,
            };

            if (storageErrorMessage != null) {
              state = state.copyWith(
                status: AccountSetupStatus.editing,
                errorMessage: storageErrorMessage,
              );
              return;
            }

            final accountSave = await _saveAccountMetadata(
              account: CalDavAccount(
                accountId: accountId,
                displayName: displayName,
                serverUrl: value.serverUrl,
                principalUrl: value.principalUrl,
                homeSetUrl: collectionDiscovery.homeSetUrl,
                createdAt: now,
                updatedAt: now,
              ),
            );
            if (accountSave case Failure(:final error)) {
              state = state.copyWith(
                status: AccountSetupStatus.editing,
                errorMessage: error.message,
                taskCollections: collections,
              );
              return;
            }

            final collectionSave = await _saveTaskSnapshot(
              collections: _collectionsPendingInitialSync(collections),
              tasks: const [],
            );
            if (collectionSave case Failure(:final error)) {
              state = state.copyWith(
                status: AccountSetupStatus.editing,
                errorMessage: error.message,
                taskCollections: collections,
              );
              return;
            }

            state = state.copyWith(
              status: AccountSetupStatus.connected,
              displayName: displayName,
              serverUrl: value.serverUrl.toString(),
              taskCollections: collections,
              successMessage: accountSetupSuccessMessage,
            );
            return;
        }
    }
  }

  List<TaskCollection> _collectionsPendingInitialSync(
    List<TaskCollection> collections,
  ) {
    return [
      for (final collection in collections)
        TaskCollection(
          collectionId: collection.collectionId,
          accountId: collection.accountId,
          displayName: collection.displayName,
          collectionUrl: collection.collectionUrl,
          calendarColorHex: collection.calendarColorHex,
          colorSelection: collection.colorSelection,
          metadataSyncStatus: collection.metadataSyncStatus,
        ),
    ];
  }

  String? _validate({
    required String serverUrl,
    required String username,
    required String password,
  }) {
    final parsedUrl = Uri.tryParse(serverUrl);
    if (parsedUrl == null || !parsedUrl.hasScheme || parsedUrl.host.isEmpty) {
      return 'Enter a valid CalDAV server URL.';
    }

    if (parsedUrl.scheme != 'https') {
      return 'Use an HTTPS CalDAV server URL.';
    }

    if (parsedUrl.userInfo.isNotEmpty || parsedUrl.hasFragment) {
      return 'Enter the CalDAV URL without credentials or a fragment.';
    }

    if (username.trim().isEmpty) {
      return 'Enter your CalDAV username.';
    }

    if (password.trim().isEmpty) {
      return 'Enter your CalDAV password.';
    }

    return calDavCredentialError(username, password)?.message;
  }

  String _normalizeServerUrl(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return trimmed;
    }
    final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+\-.]*://').hasMatch(trimmed);
    return hasScheme ? trimmed : 'https://$trimmed';
  }

  String _displayNameFromServer(Uri serverUrl) {
    final host = serverUrl.host.trim();
    return host.isEmpty ? 'CalDAV account' : host;
  }

  Future<Result<bool>> _hasDuplicateAccount({
    required Uri serverUrl,
    required String username,
  }) async {
    try {
      final repository = await ref.read(accountRepositoryProvider.future);
      final accountsResult = await repository.loadAccounts();
      if (accountsResult case Failure(:final error)) {
        return Failure(error);
      }

      final accountServerKey = _canonicalServerKey(serverUrl);
      final credentialStore = ref.read(secureCredentialStoreProvider);
      for (final account
          in (accountsResult as Success<List<CalDavAccount>>).value) {
        if (_canonicalServerKey(account.serverUrl) != accountServerKey) {
          continue;
        }
        final storedUsername = await credentialStore.read(
          accountId: account.accountId,
          kind: CredentialKind.username,
        );
        switch (storedUsername) {
          case Failure(:final error):
            return Failure(error);
          case Success(value: final existingUsername):
            if (existingUsername != null &&
                existingUsername.trim().toLowerCase() ==
                    username.trim().toLowerCase()) {
              return const Success(true);
            }
        }
      }
      return const Success(false);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not check connected accounts.',
          cause: error,
        ),
      );
    }
  }

  String _canonicalServerKey(Uri uri) {
    final normalizedPath = uri.path.replaceFirst(RegExp(r'/+$'), '');
    return Uri(
      scheme: uri.scheme.toLowerCase(),
      host: uri.host.toLowerCase(),
      port: uri.hasPort ? uri.port : null,
      path: normalizedPath.isEmpty ? null : normalizedPath,
    ).toString();
  }

  Future<Result<void>> _saveAccountMetadata({
    required CalDavAccount account,
  }) async {
    try {
      final repository = await ref.read(accountRepositoryProvider.future);
      return await repository.saveAccount(account);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message:
              'Could not open the local task cache. Fully quit and rebuild '
              'the app so the SQLite native library is included.',
          cause: error,
        ),
      );
    }
  }

  Future<String> _nextAccountId(DateTime now) async {
    try {
      final repository = await ref.read(accountRepositoryProvider.future);
      final accountsResult = await repository.loadAccounts();
      if (accountsResult case Success(value: final accounts)) {
        if (accounts.isEmpty) {
          return primaryCalDavAccountId;
        }
      }
    } on Object {
      // If the account list cannot be read here, keep setup moving and let the
      // later account metadata save surface any local cache error.
    }
    return 'caldav-${now.microsecondsSinceEpoch}';
  }

  Future<Result<void>> _saveTaskSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  }) async {
    try {
      final repository = await ref.read(taskRepositoryProvider.future);
      return await repository.saveRemoteSnapshot(
        collections: collections,
        tasks: tasks,
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not save tasks locally.',
          cause: error,
        ),
      );
    }
  }

  String _errorMessageFor(AppError error) {
    return switch (error.code) {
      AppErrorCode.authenticationFailed =>
        "Couldn't sign in — check your password or app-specific password.",
      AppErrorCode.accessDenied ||
      AppErrorCode.writeRejected ||
      AppErrorCode.localCacheError ||
      AppErrorCode.taskMoveRejected ||
      AppErrorCode.deleteUnconfirmed ||
      AppErrorCode.secureStorageUnavailable ||
      AppErrorCode.validationFailed => error.message,
      AppErrorCode.taskCollectionNotFound =>
        'Connected, but no task lists were found.',
      AppErrorCode.serverUnavailable ||
      AppErrorCode.insufficientStorage => error.message,
      AppErrorCode.unsupportedServer ||
      AppErrorCode.syncConflict ||
      AppErrorCode.unknown => "Couldn't reach that server. Check the URL.",
    };
  }
}
