import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/theme/theme_mode_controller.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

void main() {
  test('persists the selected theme mode', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);

    final repository = ThemePreferencesRepository(database: database);

    expect(await repository.loadThemeMode(), ThemeMode.system);

    await repository.saveThemeMode(ThemeMode.dark);

    final freshRepository = ThemePreferencesRepository(database: database);
    expect(await freshRepository.loadThemeMode(), ThemeMode.dark);
  });
}
