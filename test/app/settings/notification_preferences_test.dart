import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/settings/notification_preferences.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';

void main() {
  test('persists notification preferences outside task fields', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = NotificationPreferencesRepository(database: database);

    final defaults = await repository.loadPreferences();
    expect(defaults.remindersEnabled, isFalse);
    expect(defaults.dueDateReminderTiming, DueDateReminderTiming.atDueTime);

    await repository.savePreferences(
      const NotificationPreferences(
        remindersEnabled: false,
        dueDateReminderTiming: DueDateReminderTiming.fifteenMinutesBefore,
      ),
    );

    final preferences = await repository.loadPreferences();
    expect(preferences.remindersEnabled, isFalse);
    expect(
      preferences.dueDateReminderTiming,
      DueDateReminderTiming.fifteenMinutesBefore,
    );
    expect(
      preferences.dueDateReminderTiming.offset,
      const Duration(minutes: 15),
    );
  });
}
