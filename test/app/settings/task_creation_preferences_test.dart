import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/settings/task_creation_preferences.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

void main() {
  test('loads safe task creation defaults', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = TaskCreationPreferencesRepository(database: database);

    final preferences = await repository.loadPreferences();

    expect(preferences.defaultCollectionId, isNull);
    expect(preferences.lastUsedCollectionId, isNull);
    expect(preferences.morningTime, const TimeOfDay(hour: 9, minute: 0));
    expect(preferences.afternoonTime, const TimeOfDay(hour: 13, minute: 0));
    expect(preferences.eveningTime, const TimeOfDay(hour: 18, minute: 0));
    expect(preferences.hasOrderedQuickSetTimes, isTrue);
    expect(preferences.hasValidQuickSetTimes, isTrue);
  });

  test('persists default, last-used, and quick-set times', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = TaskCreationPreferencesRepository(database: database);

    await repository.savePreferences(
      const TaskCreationPreferences(
        defaultCollectionId: 'work',
        lastUsedCollectionId: 'personal',
        morningTime: TimeOfDay(hour: 8, minute: 15),
        afternoonTime: TimeOfDay(hour: 13, minute: 30),
        eveningTime: TimeOfDay(hour: 19, minute: 45),
      ),
    );

    final preferences = await repository.loadPreferences();
    expect(preferences.defaultCollectionId, 'work');
    expect(preferences.lastUsedCollectionId, 'personal');
    expect(preferences.morningTime, const TimeOfDay(hour: 8, minute: 15));
    expect(preferences.afternoonTime, const TimeOfDay(hour: 13, minute: 30));
    expect(preferences.eveningTime, const TimeOfDay(hour: 19, minute: 45));
  });

  test('targeting prefers default, then last used, then first available', () {
    const preferences = TaskCreationPreferences(
      defaultCollectionId: 'work',
      lastUsedCollectionId: 'personal',
    );

    expect(preferences.targetCollectionId(['personal', 'work']), 'work');
    expect(preferences.targetCollectionId(['personal']), 'personal');
    expect(preferences.targetCollectionId(['inbox']), 'inbox');
    expect(preferences.targetCollectionId(const []), isNull);
  });

  test('quick-set ordering is strict', () {
    expect(
      const TaskCreationPreferences(
        morningTime: TimeOfDay(hour: 9, minute: 0),
        afternoonTime: TimeOfDay(hour: 9, minute: 0),
      ).hasOrderedQuickSetTimes,
      isFalse,
    );
    expect(
      const TaskCreationPreferences(
        morningTime: TimeOfDay(hour: 8, minute: 0),
        afternoonTime: TimeOfDay(hour: 14, minute: 0),
        eveningTime: TimeOfDay(hour: 18, minute: 0),
      ).hasOrderedQuickSetTimes,
      isTrue,
    );
  });

  test('quick-set times stay inside their Today groups', () {
    expect(
      const TaskCreationPreferences(morningTime: TimeOfDay(hour: 12, minute: 0))
          .hasValidQuickSetTimes,
      isFalse,
    );
    expect(
      const TaskCreationPreferences(
        afternoonTime: TimeOfDay(hour: 18, minute: 0),
      ).hasValidQuickSetTimes,
      isFalse,
    );
    expect(
      const TaskCreationPreferences(
        eveningTime: TimeOfDay(hour: 17, minute: 59),
      ).hasValidQuickSetTimes,
      isFalse,
    );
    expect(
      const TaskCreationPreferences(
        morningTime: TimeOfDay(hour: 11, minute: 59),
        afternoonTime: TimeOfDay(hour: 12, minute: 0),
        eveningTime: TimeOfDay(hour: 18, minute: 0),
      ).hasValidQuickSetTimes,
      isTrue,
    );
  });

  test('controller rejects out-of-band quick-set times on save', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWith((ref) async => database)],
    );
    addTearDown(container.dispose);
    await container.read(taskCreationPreferencesControllerProvider.future);

    final saved = await container
        .read(taskCreationPreferencesControllerProvider.notifier)
        .setQuickSetTimes(
          morning: const TimeOfDay(hour: 12, minute: 0),
          afternoon: const TimeOfDay(hour: 13, minute: 0),
          evening: const TimeOfDay(hour: 18, minute: 0),
        );

    expect(saved, isFalse);
    expect(
      container
          .read(taskCreationPreferencesControllerProvider)
          .requireValue
          .morningTime,
      const TimeOfDay(hour: 9, minute: 0),
    );
  });

  test(
    'remembers the last reminder lead and ignores a malformed one',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final repository = TaskCreationPreferencesRepository(database: database);

      expect((await repository.loadPreferences()).lastReminderLead, isNull);

      await repository.savePreferences(
        const TaskCreationPreferences(lastReminderLead: Duration(hours: 2)),
      );
      expect(
        (await repository.loadPreferences()).lastReminderLead,
        const Duration(hours: 2),
      );

      database.raw.execute(
        'UPDATE app_preferences SET preference_value = ? WHERE preference_key = ?',
        ['soon', 'tasks_last_reminder_lead_minutes'],
      );
      expect((await repository.loadPreferences()).lastReminderLead, isNull);
    },
  );

  test('controller stores the last reminder lead', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWith((ref) async => database)],
    );
    addTearDown(container.dispose);
    await container.read(taskCreationPreferencesControllerProvider.future);

    await container
        .read(taskCreationPreferencesControllerProvider.notifier)
        .setLastReminderLead(const Duration(minutes: 15));

    expect(
      container
          .read(taskCreationPreferencesControllerProvider)
          .requireValue
          .lastReminderLead,
      const Duration(minutes: 15),
    );
    final stored = await TaskCreationPreferencesRepository(database: database)
        .loadPreferences();
    expect(stored.lastReminderLead, const Duration(minutes: 15));
  });

  test('falls back from malformed stored times', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = TaskCreationPreferencesRepository(database: database);
    database.raw.execute(
      '''
INSERT INTO app_preferences (preference_key, preference_value, updated_at)
VALUES (?, ?, ?), (?, ?, ?)
''',
      [
        'tasks_quick_set_morning',
        'not-a-time',
        DateTime.now().toUtc().toIso8601String(),
        'tasks_quick_set_evening',
        '25:90',
        DateTime.now().toUtc().toIso8601String(),
      ],
    );

    final preferences = await repository.loadPreferences();
    expect(preferences.morningTime, const TimeOfDay(hour: 9, minute: 0));
    expect(preferences.eveningTime, const TimeOfDay(hour: 18, minute: 0));
  });
}
