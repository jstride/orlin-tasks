import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

class CalendarColorPreferences {
  const CalendarColorPreferences({this.muteToTheme = true});

  final bool muteToTheme;

  CalendarColorPreferences copyWith({bool? muteToTheme}) {
    return CalendarColorPreferences(
      muteToTheme: muteToTheme ?? this.muteToTheme,
    );
  }
}

final calendarColorPreferencesRepositoryProvider =
    FutureProvider<CalendarColorPreferencesRepository>((ref) async {
      final database = await ref.watch(appDatabaseProvider.future);
      return CalendarColorPreferencesRepository(database: database);
    });

final calendarColorPreferencesControllerProvider =
    AsyncNotifierProvider<
      CalendarColorPreferencesController,
      CalendarColorPreferences
    >(CalendarColorPreferencesController.new);

class CalendarColorPreferencesController
    extends AsyncNotifier<CalendarColorPreferences> {
  @override
  Future<CalendarColorPreferences> build() async {
    final repository = await ref.watch(
      calendarColorPreferencesRepositoryProvider.future,
    );
    return repository.loadPreferences();
  }

  Future<void> setMuteToTheme(bool value) async {
    final next = (state.value ?? const CalendarColorPreferences()).copyWith(
      muteToTheme: value,
    );
    state = AsyncData(next);
    final repository = await ref.read(
      calendarColorPreferencesRepositoryProvider.future,
    );
    await repository.savePreferences(next);
  }
}

class CalendarColorPreferencesRepository {
  const CalendarColorPreferencesRepository({required this.database});

  static const _muteToThemeKey = 'calendar_colors_adjust_to_theme';

  final AppDatabase database;

  Future<CalendarColorPreferences> loadPreferences() async {
    final result = database.raw.select(
      '''
SELECT preference_value
FROM app_preferences
WHERE preference_key = ?
LIMIT 1
''',
      [_muteToThemeKey],
    );

    if (result.isEmpty) {
      return const CalendarColorPreferences();
    }

    return CalendarColorPreferences(
      muteToTheme: result.first['preference_value'] != 'false',
    );
  }

  Future<void> savePreferences(CalendarColorPreferences preferences) async {
    database.raw.execute(
      '''
INSERT INTO app_preferences (preference_key, preference_value, updated_at)
VALUES (?, ?, ?)
ON CONFLICT(preference_key) DO UPDATE SET
  preference_value = excluded.preference_value,
  updated_at = excluded.updated_at
''',
      [
        _muteToThemeKey,
        preferences.muteToTheme ? 'true' : 'false',
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }
}
