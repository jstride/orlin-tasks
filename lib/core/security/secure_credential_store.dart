import 'package:orlin_tasks/core/result/result.dart';

abstract interface class SecureCredentialStore {
  Future<Result<void>> write({
    required String accountId,
    required CredentialKind kind,
    required String value,
  });

  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  });

  Future<Result<void>> deleteAccountCredentials(String accountId);
}

enum CredentialKind { username, password, token }
