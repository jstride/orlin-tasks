import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';

abstract interface class AccountRepository {
  Future<Result<CalDavAccount?>> loadConfiguredAccount();

  Future<Result<List<CalDavAccount>>> loadAccounts();

  Future<Result<void>> saveAccount(CalDavAccount account);

  Future<Result<void>> setAccountEnabled({
    required String accountId,
    required bool isEnabled,
  });

  Future<Result<void>> updateAccountDisplayName({
    required String accountId,
    required String displayName,
  });

  Future<Result<void>> updateAccountConnection(CalDavAccount account);

  Future<Result<void>> clearAccount(String accountId);
}
