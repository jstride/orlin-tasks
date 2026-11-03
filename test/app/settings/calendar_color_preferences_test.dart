import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/settings/calendar_color_preferences.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

void main() {
  test('defaults to muting calendar colours to the theme', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = CalendarColorPreferencesRepository(database: database);

    expect((await repository.loadPreferences()).muteToTheme, isTrue);

    await repository.savePreferences(
      const CalendarColorPreferences(muteToTheme: false),
    );

    expect((await repository.loadPreferences()).muteToTheme, isFalse);
  });
}
