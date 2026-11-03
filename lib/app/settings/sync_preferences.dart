import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

enum AppRefreshInterval {
  off,
  fiveMinutes,
  fifteenMinutes,
  thirtyMinutes,
  sixtyMinutes,
}

class SyncPreferences {
  const SyncPreferences({
    this.refreshInterval = AppRefreshInterval.thirtyMinutes,
  });

  final AppRefreshInterval refreshInterval;

  SyncPreferences copyWith({AppRefreshInterval? refreshInterval}) {
    return SyncPreferences(
      refreshInterval: refreshInterval ?? this.refreshInterval,
    );
  }
}

extension AppRefreshIntervalLabel on AppRefreshInterval {
  String get label {
    return switch (this) {
      AppRefreshInterval.off => 'Off',
      AppRefreshInterval.fiveMinutes => '5 min',
      AppRefreshInterval.fifteenMinutes => '15 min',
      AppRefreshInterval.thirtyMinutes => '30 min',
      AppRefreshInterval.sixtyMinutes => '60 min',
    };
  }

  Duration? get duration {
    return switch (this) {
      AppRefreshInterval.off => null,
      AppRefreshInterval.fiveMinutes => const Duration(minutes: 5),
      AppRefreshInterval.fifteenMinutes => const Duration(minutes: 15),
      AppRefreshInterval.thirtyMinutes => const Duration(minutes: 30),
      AppRefreshInterval.sixtyMinutes => const Duration(minutes: 60),
    };
  }
}

final syncPreferencesRepositoryProvider =
    FutureProvider<SyncPreferencesRepository>((ref) async {
      final database = await ref.watch(appDatabaseProvider.future);
      return SyncPreferencesRepository(database: database);
    });

final syncPreferencesControllerProvider =
    AsyncNotifierProvider<SyncPreferencesController, SyncPreferences>(
      SyncPreferencesController.new,
    );

class SyncPreferencesController extends AsyncNotifier<SyncPreferences> {
  @override
  Future<SyncPreferences> build() async {
    final repository = await ref.watch(
      syncPreferencesRepositoryProvider.future,
    );
    return repository.loadPreferences();
  }

  Future<void> setRefreshInterval(AppRefreshInterval interval) async {
    final next = (state.value ?? const SyncPreferences()).copyWith(
      refreshInterval: interval,
    );
    state = AsyncData(next);
    final repository = await ref.read(syncPreferencesRepositoryProvider.future);
    await repository.savePreferences(next);
  }
}

class SyncPreferencesRepository {
  const SyncPreferencesRepository({required this.database});

  static const _refreshIntervalKey = 'sync_refresh_interval';

  final AppDatabase database;

  Future<SyncPreferences> loadPreferences() async {
    final result = database.raw.select(
      '''
SELECT preference_value
FROM app_preferences
WHERE preference_key = ?
LIMIT 1
''',
      [_refreshIntervalKey],
    );

    if (result.isEmpty) {
      return const SyncPreferences();
    }

    return SyncPreferences(
      refreshInterval: _refreshIntervalFromStorage(
        result.first['preference_value'] as String?,
      ),
    );
  }

  Future<void> savePreferences(SyncPreferences preferences) async {
    database.raw.execute(
      '''
INSERT INTO app_preferences (preference_key, preference_value, updated_at)
VALUES (?, ?, ?)
ON CONFLICT(preference_key) DO UPDATE SET
  preference_value = excluded.preference_value,
  updated_at = excluded.updated_at
''',
      [
        _refreshIntervalKey,
        _refreshIntervalToStorage(preferences.refreshInterval),
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }

  AppRefreshInterval _refreshIntervalFromStorage(String? value) {
    return switch (value) {
      '5m' => AppRefreshInterval.fiveMinutes,
      '15m' => AppRefreshInterval.fifteenMinutes,
      '30m' => AppRefreshInterval.thirtyMinutes,
      '60m' => AppRefreshInterval.sixtyMinutes,
      _ => AppRefreshInterval.off,
    };
  }

  String _refreshIntervalToStorage(AppRefreshInterval value) {
    return switch (value) {
      AppRefreshInterval.off => 'off',
      AppRefreshInterval.fiveMinutes => '5m',
      AppRefreshInterval.fifteenMinutes => '15m',
      AppRefreshInterval.thirtyMinutes => '30m',
      AppRefreshInterval.sixtyMinutes => '60m',
    };
  }
}
