import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/settings/today_view_preferences.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

void main() {
  test('loads default today view preferences', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = TodayViewPreferencesRepository(database: database);

    final preferences = await repository.loadPreferences();

    expect(preferences.showCompleted, isFalse);
    expect(preferences.sortMode, TodaySortMode.dueTime);
    expect(preferences.listFilter, isEmpty);
    expect(preferences.hasActiveOptions, isFalse);
  });

  test('persists today view preferences', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = TodayViewPreferencesRepository(database: database);

    await repository.savePreferences(
      const TodayViewPreferences(
        showCompleted: true,
        sortMode: TodaySortMode.priority,
        listFilter: {'work', 'home'},
      ),
    );

    final preferences = await repository.loadPreferences();

    expect(preferences.showCompleted, isTrue);
    expect(preferences.sortMode, TodaySortMode.priority);
    expect(preferences.listFilter, {'home', 'work'});
    expect(preferences.hasActiveOptions, isTrue);
  });

  test(
    'keeps the old creation order and persists alphabetical sorting',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final repository = TodayViewPreferencesRepository(database: database);
      database.raw.execute(
        '''
INSERT INTO app_preferences (preference_key, preference_value, updated_at)
VALUES (?, ?, ?)
''',
        [
          'today_view_sort_mode',
          'manual',
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
      expect(
        (await repository.loadPreferences()).sortMode,
        TodaySortMode.dateCreated,
      );

      await repository.savePreferences(
        const TodayViewPreferences(sortMode: TodaySortMode.alphabetical),
      );
      expect(
        (await repository.loadPreferences()).sortMode,
        TodaySortMode.alphabetical,
      );
    },
  );

  test('falls back from invalid stored values', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = TodayViewPreferencesRepository(database: database);
    final now = DateTime.now().toUtc().toIso8601String();

    database.raw.execute(
      '''
INSERT INTO app_preferences (preference_key, preference_value, updated_at)
VALUES (?, ?, ?), (?, ?, ?)
''',
      [
        'today_view_show_completed',
        'maybe',
        now,
        'today_view_sort_mode',
        'unsupported',
        now,
      ],
    );

    final preferences = await repository.loadPreferences();

    expect(preferences.showCompleted, isFalse);
    expect(preferences.sortMode, TodaySortMode.dueTime);
  });

  test('serializes list filters as a stable set', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = TodayViewPreferencesRepository(database: database);

    await repository.savePreferences(
      const TodayViewPreferences(listFilter: {'zeta', 'alpha'}),
    );

    final stored = database.raw.select(
      '''
SELECT preference_value
FROM app_preferences
WHERE preference_key = ?
''',
      ['today_view_list_filter'],
    );
    final preferences = await repository.loadPreferences();

    expect(stored.single['preference_value'], 'alpha\nzeta');
    expect(preferences.listFilter, {'alpha', 'zeta'});
  });
}
