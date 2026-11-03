import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';

class PlatformSecureCredentialStore implements SecureCredentialStore {
  const PlatformSecureCredentialStore({
    this._storage = const FlutterSecureStorage(),
  });

  const PlatformSecureCredentialStore.withStorage(this._storage);

  final FlutterSecureStorage _storage;

  @override
  Future<Result<void>> write({
    required String accountId,
    required CredentialKind kind,
    required String value,
  }) async {
    try {
      await _storage.write(key: _key(accountId, kind), value: value);
      return const Success<void>(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.secureStorageUnavailable,
          message: 'Could not save credentials securely.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) async {
    try {
      final value = await _storage.read(key: _key(accountId, kind));
      return Success(value);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.secureStorageUnavailable,
          message: 'Could not read credentials securely.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> deleteAccountCredentials(String accountId) async {
    try {
      for (final kind in CredentialKind.values) {
        await _storage.delete(key: _key(accountId, kind));
      }
      return const Success<void>(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.secureStorageUnavailable,
          message: 'Could not remove credentials securely.',
          cause: error,
        ),
      );
    }
  }

  String _key(String accountId, CredentialKind kind) {
    return 'caldav.$accountId.${kind.name}';
  }
}
