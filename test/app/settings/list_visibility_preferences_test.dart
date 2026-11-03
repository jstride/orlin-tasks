import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/settings/list_visibility_preferences.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

void main() {
  test('hidden collection ids persist locally in stable order', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = ListVisibilityPreferencesRepository(database: database);

    expect((await repository.loadPreferences()).hiddenCollectionIds, isEmpty);

    await repository.savePreferences(
      const ListVisibilityPreferences(hiddenCollectionIds: {'work', 'family'}),
    );

    final reloaded = await repository.loadPreferences();
    expect(reloaded.hiddenCollectionIds, {'family', 'work'});
    expect(reloaded.isHidden('family'), isTrue);
    expect(reloaded.isHidden('personal'), isFalse);
  });
}
