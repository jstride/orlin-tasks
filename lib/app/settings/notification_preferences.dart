import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

enum DueDateReminderTiming {
  atDueTime,
  fifteenMinutesBefore,
  oneHourBefore,
  oneDayBefore,
}

class NotificationPreferences {
  const NotificationPreferences({
    this.remindersEnabled = false,
    this.dueDateReminderTiming = DueDateReminderTiming.atDueTime,
  });

  final bool remindersEnabled;
  final DueDateReminderTiming dueDateReminderTiming;

  NotificationPreferences copyWith({
    bool? remindersEnabled,
    DueDateReminderTiming? dueDateReminderTiming,
  }) {
    return NotificationPreferences(
      remindersEnabled: remindersEnabled ?? this.remindersEnabled,
      dueDateReminderTiming:
          dueDateReminderTiming ?? this.dueDateReminderTiming,
    );
  }
}

extension DueDateReminderTimingLabel on DueDateReminderTiming {
  String get label {
    return switch (this) {
      DueDateReminderTiming.atDueTime => 'At due time',
      DueDateReminderTiming.fifteenMinutesBefore => '15 min before',
      DueDateReminderTiming.oneHourBefore => '1 hour before',
      DueDateReminderTiming.oneDayBefore => '1 day before',
    };
  }

  Duration get offset {
    return switch (this) {
      DueDateReminderTiming.atDueTime => Duration.zero,
      DueDateReminderTiming.fifteenMinutesBefore => const Duration(minutes: 15),
      DueDateReminderTiming.oneHourBefore => const Duration(hours: 1),
      DueDateReminderTiming.oneDayBefore => const Duration(days: 1),
    };
  }
}

final notificationPreferencesRepositoryProvider =
    FutureProvider<NotificationPreferencesRepository>((ref) async {
      final database = await ref.watch(appDatabaseProvider.future);
      return NotificationPreferencesRepository(database: database);
    });

final notificationPreferencesControllerProvider =
    AsyncNotifierProvider<
      NotificationPreferencesController,
      NotificationPreferences
    >(NotificationPreferencesController.new);

class NotificationPreferencesController
    extends AsyncNotifier<NotificationPreferences> {
  @override
  Future<NotificationPreferences> build() async {
    final repository = await ref.watch(
      notificationPreferencesRepositoryProvider.future,
    );
    return repository.loadPreferences();
  }

  Future<void> setRemindersEnabled(bool enabled) async {
    final next = (state.value ?? const NotificationPreferences()).copyWith(
      remindersEnabled: enabled,
    );
    await _save(next);
  }

  Future<void> setDueDateReminderTiming(DueDateReminderTiming timing) async {
    final next = (state.value ?? const NotificationPreferences()).copyWith(
      dueDateReminderTiming: timing,
    );
    await _save(next);
  }

  Future<void> _save(NotificationPreferences preferences) async {
    state = AsyncData(preferences);
    final repository = await ref.read(
      notificationPreferencesRepositoryProvider.future,
    );
    await repository.savePreferences(preferences);
  }
}

class NotificationPreferencesRepository {
  const NotificationPreferencesRepository({required this.database});

  static const _enabledKey = 'notifications_enabled';
  static const _dueDateTimingKey = 'notifications_due_date_timing';

  final AppDatabase database;

  Future<NotificationPreferences> loadPreferences() async {
    final enabled = _loadValue(_enabledKey);
    final timing = _loadValue(_dueDateTimingKey);

    return NotificationPreferences(
      remindersEnabled: enabled == null ? false : enabled == 'true',
      dueDateReminderTiming: _timingFromStorage(timing),
    );
  }

  Future<void> savePreferences(NotificationPreferences preferences) async {
    final now = DateTime.now().toUtc().toIso8601String();
    _saveValue(
      _enabledKey,
      preferences.remindersEnabled ? 'true' : 'false',
      now,
    );
    _saveValue(
      _dueDateTimingKey,
      _timingToStorage(preferences.dueDateReminderTiming),
      now,
    );
  }

  String? _loadValue(String key) {
    final result = database.raw.select(
      '''
SELECT preference_value
FROM app_preferences
WHERE preference_key = ?
LIMIT 1
''',
      [key],
    );
    return result.isEmpty ? null : result.first['preference_value'] as String?;
  }

  void _saveValue(String key, String value, String updatedAt) {
    database.raw.execute(
      '''
INSERT INTO app_preferences (preference_key, preference_value, updated_at)
VALUES (?, ?, ?)
ON CONFLICT(preference_key) DO UPDATE SET
  preference_value = excluded.preference_value,
  updated_at = excluded.updated_at
''',
      [key, value, updatedAt],
    );
  }

  DueDateReminderTiming _timingFromStorage(String? value) {
    return switch (value) {
      'at_due_time' => DueDateReminderTiming.atDueTime,
      '15m' => DueDateReminderTiming.fifteenMinutesBefore,
      '1h' => DueDateReminderTiming.oneHourBefore,
      '1d' => DueDateReminderTiming.oneDayBefore,
      _ => DueDateReminderTiming.atDueTime,
    };
  }

  String _timingToStorage(DueDateReminderTiming value) {
    return switch (value) {
      DueDateReminderTiming.atDueTime => 'at_due_time',
      DueDateReminderTiming.fifteenMinutesBefore => '15m',
      DueDateReminderTiming.oneHourBefore => '1h',
      DueDateReminderTiming.oneDayBefore => '1d',
    };
  }
}
