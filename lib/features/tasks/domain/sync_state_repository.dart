import 'package:orlin_tasks/core/result/result.dart';

abstract interface class SyncStateRepository {
  Future<Result<DateTime?>> loadLastSyncAt(String accountId);

  Future<Result<void>> saveLastSyncAt({
    required String accountId,
    required DateTime syncedAt,
  });
}
