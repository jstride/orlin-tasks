import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

enum TodaySortMode { dueTime, priority, alphabetical, dateCreated }

class TodayViewPreferences {
  const TodayViewPreferences({
    this.showCompleted = false,
    this.sortMode = TodaySortMode.dueTime,
    this.listFilter = const {},
  });

  final bool showCompleted;
  final TodaySortMode sortMode;
  final Set<String> listFilter;

  bool get hasActiveOptions =>
      showCompleted ||
      sortMode != TodaySortMode.dueTime ||
      listFilter.isNotEmpty;

  TodayViewPreferences copyWith({
    bool? showCompleted,
    TodaySortMode? sortMode,
    Set<String>? listFilter,
  }) {
    return TodayViewPreferences(
      showCompleted: showCompleted ?? this.showCompleted,
      sortMode: sortMode ?? this.sortMode,
      listFilter: listFilter ?? this.listFilter,
    );
  }
}

final todayViewPreferencesRepositoryProvider =
    FutureProvider<TodayViewPreferencesRepository>((ref) async {
      final database = await ref.watch(appDatabaseProvider.future);
      return TodayViewPreferencesRepository(database: database);
    });

final todayViewPreferencesControllerProvider =
    AsyncNotifierProvider<TodayViewPreferencesController, TodayViewPreferences>(
      TodayViewPreferencesController.new,
    );

class TodayViewPreferencesController
    extends AsyncNotifier<TodayViewPreferences> {
  @override
  Future<TodayViewPreferences> build() async {
    final repository = await ref.watch(
      todayViewPreferencesRepositoryProvider.future,
    );
    return repository.loadPreferences();
  }

  Future<void> setShowCompleted(bool showCompleted) async {
    await _save(
      (state.value ?? const TodayViewPreferences()).copyWith(
        showCompleted: showCompleted,
      ),
    );
  }

  Future<void> setSortMode(TodaySortMode sortMode) async {
    await _save(
      (state.value ?? const TodayViewPreferences()).copyWith(
        sortMode: sortMode,
      ),
    );
  }

  Future<void> setListFilter(Set<String> listFilter) async {
    await _save(
      (state.value ?? const TodayViewPreferences()).copyWith(
        listFilter: Set.unmodifiable(listFilter),
      ),
    );
  }

  Future<void> toggleListFilter(String collectionId) async {
    final current = state.value ?? const TodayViewPreferences();
    final nextFilter = {...current.listFilter};
    if (!nextFilter.add(collectionId)) {
      nextFilter.remove(collectionId);
    }
    await setListFilter(nextFilter);
  }

  Future<void> clearListFilter() async {
    await setListFilter(const {});
  }

  Future<void> _save(TodayViewPreferences preferences) async {
    state = AsyncData(preferences);
    final repository = await ref.read(
      todayViewPreferencesRepositoryProvider.future,
    );
    await repository.savePreferences(preferences);
  }
}

class TodayViewPreferencesRepository {
  const TodayViewPreferencesRepository({required this.database});

  static const _showCompletedKey = 'today_view_show_completed';
  static const _sortModeKey = 'today_view_sort_mode';
  static const _listFilterKey = 'today_view_list_filter';

  final AppDatabase database;

  Future<TodayViewPreferences> loadPreferences() async {
    final values = _loadValues([
      _showCompletedKey,
      _sortModeKey,
      _listFilterKey,
    ]);

    return TodayViewPreferences(
      showCompleted: _boolFromStorage(values[_showCompletedKey]),
      sortMode: _sortModeFromStorage(values[_sortModeKey]),
      listFilter: _listFilterFromStorage(values[_listFilterKey]),
    );
  }

  Future<void> savePreferences(TodayViewPreferences preferences) async {
    _saveValue(_showCompletedKey, preferences.showCompleted ? 'true' : 'false');
    _saveValue(_sortModeKey, _sortModeToStorage(preferences.sortMode));
    _saveValue(_listFilterKey, _listFilterToStorage(preferences.listFilter));
  }

  Map<String, String> _loadValues(List<String> keys) {
    final placeholders = List.filled(keys.length, '?').join(', ');
    final result = database.raw.select('''
SELECT preference_key, preference_value
FROM app_preferences
WHERE preference_key IN ($placeholders)
''', keys);

    return {
      for (final row in result)
        row['preference_key'] as String: row['preference_value'] as String,
    };
  }

  void _saveValue(String key, String value) {
    database.raw.execute(
      '''
INSERT INTO app_preferences (preference_key, preference_value, updated_at)
VALUES (?, ?, ?)
ON CONFLICT(preference_key) DO UPDATE SET
  preference_value = excluded.preference_value,
  updated_at = excluded.updated_at
''',
      [key, value, DateTime.now().toUtc().toIso8601String()],
    );
  }

  bool _boolFromStorage(String? value) {
    return value == 'true';
  }

  TodaySortMode _sortModeFromStorage(String? value) {
    return switch (value) {
      'priority' => TodaySortMode.priority,
      'alphabetical' => TodaySortMode.alphabetical,
      'manual' => TodaySortMode.dateCreated,
      _ => TodaySortMode.dueTime,
    };
  }

  String _sortModeToStorage(TodaySortMode value) {
    return switch (value) {
      TodaySortMode.dueTime => 'due_time',
      TodaySortMode.priority => 'priority',
      TodaySortMode.alphabetical => 'alphabetical',
      // Preserve the preference stored when this option was called Manual.
      TodaySortMode.dateCreated => 'manual',
    };
  }

  Set<String> _listFilterFromStorage(String? value) {
    if (value == null || value.trim().isEmpty) {
      return const {};
    }
    return Set.unmodifiable(
      value
          .split('\n')
          .map((entry) => entry.trim())
          .where((entry) => entry.isNotEmpty),
    );
  }

  String _listFilterToStorage(Set<String> value) {
    final sorted = value.toList()..sort();
    return sorted.join('\n');
  }
}
