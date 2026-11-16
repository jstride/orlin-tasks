import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

final themeModeControllerProvider =
    AsyncNotifierProvider<ThemeModeController, ThemeMode>(
      ThemeModeController.new,
    );

final themePreferencesRepositoryProvider =
    FutureProvider<ThemePreferencesRepository>((ref) async {
      final database = await ref.watch(appDatabaseProvider.future);
      return ThemePreferencesRepository(database: database);
    });

class ThemeModeController extends AsyncNotifier<ThemeMode> {
  @override
  Future<ThemeMode> build() async {
    final repository = await ref.watch(
      themePreferencesRepositoryProvider.future,
    );
    return repository.loadThemeMode();
  }

  Future<void> setThemeMode(ThemeMode themeMode) async {
    state = AsyncData(themeMode);
    final repository = await ref.read(
      themePreferencesRepositoryProvider.future,
    );
    await repository.saveThemeMode(themeMode);
  }
}

class ThemePreferencesRepository {
  const ThemePreferencesRepository({required this.database});

  static const _themeModeKey = 'theme_mode';

  final AppDatabase database;

  Future<ThemeMode> loadThemeMode() async {
    final result = database.raw.select(
      '''
SELECT preference_value
FROM app_preferences
WHERE preference_key = ?
LIMIT 1
''',
      [_themeModeKey],
    );

    if (result.isEmpty) {
      return ThemeMode.system;
    }

    return _themeModeFromStorage(result.first['preference_value'] as String);
  }

  Future<void> saveThemeMode(ThemeMode themeMode) async {
    database.raw.execute(
      '''
INSERT INTO app_preferences (preference_key, preference_value, updated_at)
VALUES (?, ?, ?)
ON CONFLICT(preference_key) DO UPDATE SET
  preference_value = excluded.preference_value,
  updated_at = excluded.updated_at
''',
      [
        _themeModeKey,
        _themeModeToStorage(themeMode),
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }

  ThemeMode _themeModeFromStorage(String value) {
    return switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  String _themeModeToStorage(ThemeMode themeMode) {
    return switch (themeMode) {
      ThemeMode.system => 'system',
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
    };
  }
}
