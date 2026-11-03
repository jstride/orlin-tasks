import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/domain/account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

class SqliteAccountRepository implements AccountRepository {
  const SqliteAccountRepository({required this.database});

  final AppDatabase database;

  @override
  Future<Result<CalDavAccount?>> loadConfiguredAccount() async {
    try {
      final resultSet = database.raw.select('''
SELECT account_id, display_name, server_url, principal_url, home_set_url,
       is_enabled, created_at, updated_at
FROM accounts
WHERE is_enabled = 1
ORDER BY created_at
LIMIT 1
''');

      if (resultSet.isEmpty) {
        return const Success(null);
      }

      return Success(_accountFromRow(resultSet.first));
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not load account metadata.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<List<CalDavAccount>>> loadAccounts() async {
    try {
      final resultSet = database.raw.select('''
SELECT account_id, display_name, server_url, principal_url, home_set_url,
       is_enabled, created_at, updated_at
FROM accounts
ORDER BY created_at
''');

      return Success(resultSet.map(_accountFromRow).toList(growable: false));
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not load account metadata.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> saveAccount(CalDavAccount account) async {
    try {
      database.raw.execute(
        '''
INSERT INTO accounts (
  account_id, display_name, server_url, principal_url, home_set_url,
  is_enabled, created_at, updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(account_id) DO UPDATE SET
  display_name = excluded.display_name,
  server_url = excluded.server_url,
  principal_url = excluded.principal_url,
  home_set_url = excluded.home_set_url,
  is_enabled = excluded.is_enabled,
  updated_at = excluded.updated_at
''',
        [
          account.accountId,
          account.displayName,
          account.serverUrl.toString(),
          account.principalUrl?.toString(),
          account.homeSetUrl?.toString(),
          account.isEnabled ? 1 : 0,
          _dateToText(account.createdAt),
          _dateToText(account.updatedAt),
        ],
      );
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not save account metadata.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> setAccountEnabled({
    required String accountId,
    required bool isEnabled,
  }) async {
    try {
      database.raw.execute(
        '''
UPDATE accounts
SET is_enabled = ?, updated_at = ?
WHERE account_id = ?
''',
        [isEnabled ? 1 : 0, _dateToText(DateTime.now().toUtc()), accountId],
      );
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not update account metadata.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> updateAccountDisplayName({
    required String accountId,
    required String displayName,
  }) async {
    try {
      database.raw.execute(
        '''
UPDATE accounts
SET display_name = ?, updated_at = ?
WHERE account_id = ?
''',
        [displayName, _dateToText(DateTime.now().toUtc()), accountId],
      );
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not update account name.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> updateAccountConnection(CalDavAccount account) async {
    try {
      database.raw.execute(
        '''
UPDATE accounts
SET display_name = ?,
    server_url = ?,
    principal_url = ?,
    home_set_url = ?,
    is_enabled = ?,
    updated_at = ?
WHERE account_id = ?
''',
        [
          account.displayName,
          account.serverUrl.toString(),
          account.principalUrl?.toString(),
          account.homeSetUrl?.toString(),
          account.isEnabled ? 1 : 0,
          _dateToText(account.updatedAt),
          account.accountId,
        ],
      );
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not update account metadata.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> clearAccount(String accountId) async {
    try {
      database.raw.execute('DELETE FROM accounts WHERE account_id = ?', [
        accountId,
      ]);
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.localCacheError,
          message: 'Could not clear account metadata.',
          cause: error,
        ),
      );
    }
  }

  CalDavAccount _accountFromRow(Map<String, Object?> row) {
    return CalDavAccount(
      accountId: row['account_id'] as String,
      displayName: row['display_name'] as String,
      serverUrl: Uri.parse(row['server_url'] as String),
      principalUrl: _uriOrNull(row['principal_url']),
      homeSetUrl: _uriOrNull(row['home_set_url']),
      isEnabled: (row['is_enabled'] as int? ?? 1) == 1,
      createdAt: DateTime.parse(row['created_at'] as String).toUtc(),
      updatedAt: DateTime.parse(row['updated_at'] as String).toUtc(),
    );
  }

  Uri? _uriOrNull(Object? value) {
    if (value == null) {
      return null;
    }
    return Uri.parse(value as String);
  }

  String _dateToText(DateTime value) {
    return value.toUtc().toIso8601String();
  }
}
