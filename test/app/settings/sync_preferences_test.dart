import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/settings/sync_preferences.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

void main() {
  test('persists periodic refresh interval', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = SyncPreferencesRepository(database: database);

    expect(
      (await repository.loadPreferences()).refreshInterval,
      AppRefreshInterval.thirtyMinutes,
    );

    await repository.savePreferences(
      const SyncPreferences(refreshInterval: AppRefreshInterval.fifteenMinutes),
    );

    final preferences = await repository.loadPreferences();
    expect(preferences.refreshInterval, AppRefreshInterval.fifteenMinutes);
    expect(preferences.refreshInterval.duration, const Duration(minutes: 15));
  });
}
