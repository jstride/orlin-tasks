import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

class ListVisibilityPreferences {
  const ListVisibilityPreferences({this.hiddenCollectionIds = const {}});

  final Set<String> hiddenCollectionIds;

  bool isHidden(String collectionId) {
    return hiddenCollectionIds.contains(collectionId);
  }

  ListVisibilityPreferences copyWith({Set<String>? hiddenCollectionIds}) {
    return ListVisibilityPreferences(
      hiddenCollectionIds: hiddenCollectionIds ?? this.hiddenCollectionIds,
    );
  }
}

final listVisibilityPreferencesRepositoryProvider =
    FutureProvider<ListVisibilityPreferencesRepository>((ref) async {
      final database = await ref.watch(appDatabaseProvider.future);
      return ListVisibilityPreferencesRepository(database: database);
    });

final listVisibilityPreferencesControllerProvider =
    AsyncNotifierProvider<
      ListVisibilityPreferencesController,
      ListVisibilityPreferences
    >(ListVisibilityPreferencesController.new);

class ListVisibilityPreferencesController
    extends AsyncNotifier<ListVisibilityPreferences> {
  @override
  Future<ListVisibilityPreferences> build() async {
    final repository = await ref.watch(
      listVisibilityPreferencesRepositoryProvider.future,
    );
    return repository.loadPreferences();
  }

  Future<void> hide(String collectionId) async {
    final current = state.value ?? const ListVisibilityPreferences();
    await _save(
      current.copyWith(
        hiddenCollectionIds: Set.unmodifiable({
          ...current.hiddenCollectionIds,
          collectionId,
        }),
      ),
    );
  }

  Future<void> unhide(String collectionId) async {
    final current = state.value ?? const ListVisibilityPreferences();
    await _save(
      current.copyWith(
        hiddenCollectionIds: Set.unmodifiable(
          current.hiddenCollectionIds.where((id) => id != collectionId),
        ),
      ),
    );
  }

  Future<void> _save(ListVisibilityPreferences preferences) async {
    state = AsyncData(preferences);
    final repository = await ref.read(
      listVisibilityPreferencesRepositoryProvider.future,
    );
    await repository.savePreferences(preferences);
  }
}

class ListVisibilityPreferencesRepository {
  const ListVisibilityPreferencesRepository({required this.database});

  static const _hiddenCollectionIdsKey = 'hidden_task_collection_ids';

  final AppDatabase database;

  Future<ListVisibilityPreferences> loadPreferences() async {
    final result = database.raw.select(
      '''
SELECT preference_value
FROM app_preferences
WHERE preference_key = ?
LIMIT 1
''',
      [_hiddenCollectionIdsKey],
    );

    if (result.isEmpty) {
      return const ListVisibilityPreferences();
    }

    return ListVisibilityPreferences(
      hiddenCollectionIds: _idsFromStorage(
        result.first['preference_value'] as String?,
      ),
    );
  }

  Future<void> savePreferences(ListVisibilityPreferences preferences) async {
    final sortedIds = preferences.hiddenCollectionIds.toList()..sort();
    database.raw.execute(
      '''
INSERT INTO app_preferences (preference_key, preference_value, updated_at)
VALUES (?, ?, ?)
ON CONFLICT(preference_key) DO UPDATE SET
  preference_value = excluded.preference_value,
  updated_at = excluded.updated_at
''',
      [
        _hiddenCollectionIdsKey,
        sortedIds.join('\n'),
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }

  Set<String> _idsFromStorage(String? value) {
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
}
