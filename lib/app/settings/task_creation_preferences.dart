import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

@immutable
class TaskCreationPreferences {
  const TaskCreationPreferences({
    this.defaultCollectionId,
    this.lastUsedCollectionId,
    this.morningTime = const TimeOfDay(hour: 9, minute: 0),
    this.afternoonTime = const TimeOfDay(hour: 13, minute: 0),
    this.eveningTime = const TimeOfDay(hour: 18, minute: 0),
    this.lastReminderLead,
  });

  final String? defaultCollectionId;
  final String? lastUsedCollectionId;

  /// How long before the due time the last saved reminder fired; suggested the
  /// next time a reminder is set.
  final Duration? lastReminderLead;
  final TimeOfDay morningTime;
  final TimeOfDay afternoonTime;
  final TimeOfDay eveningTime;

  bool get hasOrderedQuickSetTimes =>
      _minutes(morningTime) < _minutes(afternoonTime) &&
      _minutes(afternoonTime) < _minutes(eveningTime);

  bool get hasQuickSetTimesInBands =>
      _minutes(morningTime) < 12 * 60 &&
      _minutes(afternoonTime) >= 12 * 60 &&
      _minutes(afternoonTime) < 18 * 60 &&
      _minutes(eveningTime) >= 18 * 60;

  bool get hasValidQuickSetTimes =>
      hasOrderedQuickSetTimes && hasQuickSetTimesInBands;

  String? targetCollectionId(Iterable<String> availableCollectionIds) {
    final available = availableCollectionIds.toSet();
    if (defaultCollectionId case final id? when available.contains(id)) {
      return id;
    }
    if (lastUsedCollectionId case final id? when available.contains(id)) {
      return id;
    }
    return available.firstOrNull;
  }

  TaskCreationPreferences copyWith({
    String? defaultCollectionId,
    bool clearDefaultCollectionId = false,
    String? lastUsedCollectionId,
    TimeOfDay? morningTime,
    TimeOfDay? afternoonTime,
    TimeOfDay? eveningTime,
    Duration? lastReminderLead,
  }) {
    return TaskCreationPreferences(
      lastReminderLead: lastReminderLead ?? this.lastReminderLead,
      defaultCollectionId: clearDefaultCollectionId
          ? null
          : defaultCollectionId ?? this.defaultCollectionId,
      lastUsedCollectionId: lastUsedCollectionId ?? this.lastUsedCollectionId,
      morningTime: morningTime ?? this.morningTime,
      afternoonTime: afternoonTime ?? this.afternoonTime,
      eveningTime: eveningTime ?? this.eveningTime,
    );
  }

  static int _minutes(TimeOfDay value) => value.hour * 60 + value.minute;
}

final taskCreationPreferencesRepositoryProvider =
    FutureProvider<TaskCreationPreferencesRepository>((ref) async {
      final database = await ref.watch(appDatabaseProvider.future);
      return TaskCreationPreferencesRepository(database: database);
    });

final taskCreationPreferencesControllerProvider =
    AsyncNotifierProvider<
      TaskCreationPreferencesController,
      TaskCreationPreferences
    >(TaskCreationPreferencesController.new);

class TaskCreationPreferencesController
    extends AsyncNotifier<TaskCreationPreferences> {
  @override
  Future<TaskCreationPreferences> build() async {
    final repository = await ref.watch(
      taskCreationPreferencesRepositoryProvider.future,
    );
    return repository.loadPreferences();
  }

  Future<void> setDefaultCollectionId(String? collectionId) => _save(
    (state.value ?? const TaskCreationPreferences()).copyWith(
      defaultCollectionId: collectionId,
      clearDefaultCollectionId: collectionId == null,
    ),
  );

  Future<void> setLastUsedCollectionId(String collectionId) => _save(
    (state.value ?? const TaskCreationPreferences()).copyWith(
      lastUsedCollectionId: collectionId,
    ),
  );

  Future<void> setLastReminderLead(Duration lead) {
    final current = state.value ?? const TaskCreationPreferences();
    if (current.lastReminderLead == lead) {
      return Future.value();
    }
    return _save(current.copyWith(lastReminderLead: lead));
  }

  Future<bool> setQuickSetTimes({
    required TimeOfDay morning,
    required TimeOfDay afternoon,
    required TimeOfDay evening,
  }) async {
    final next = (state.value ?? const TaskCreationPreferences()).copyWith(
      morningTime: morning,
      afternoonTime: afternoon,
      eveningTime: evening,
    );
    if (!next.hasValidQuickSetTimes) {
      return false;
    }
    await _save(next);
    return true;
  }

  Future<void> _save(TaskCreationPreferences preferences) async {
    state = AsyncData(preferences);
    final repository = await ref.read(
      taskCreationPreferencesRepositoryProvider.future,
    );
    await repository.savePreferences(preferences);
  }
}

class TaskCreationPreferencesRepository {
  const TaskCreationPreferencesRepository({required this.database});

  static const _defaultListKey = 'tasks_default_collection_id';
  static const _lastUsedListKey = 'tasks_last_used_collection_id';
  static const _morningKey = 'tasks_quick_set_morning';
  static const _afternoonKey = 'tasks_quick_set_afternoon';
  static const _eveningKey = 'tasks_quick_set_evening';
  static const _reminderLeadKey = 'tasks_last_reminder_lead_minutes';

  final AppDatabase database;

  Future<TaskCreationPreferences> loadPreferences() async {
    final rows = database.raw.select(
      '''
SELECT preference_key, preference_value
FROM app_preferences
WHERE preference_key IN (?, ?, ?, ?, ?, ?)
''',
      [
        _defaultListKey,
        _lastUsedListKey,
        _morningKey,
        _afternoonKey,
        _eveningKey,
        _reminderLeadKey,
      ],
    );
    final values = {
      for (final row in rows)
        row['preference_key'] as String: row['preference_value'] as String,
    };
    return TaskCreationPreferences(
      defaultCollectionId: _nonEmpty(values[_defaultListKey]),
      lastUsedCollectionId: _nonEmpty(values[_lastUsedListKey]),
      morningTime: _time(
        values[_morningKey],
        const TimeOfDay(hour: 9, minute: 0),
      ),
      afternoonTime: _time(
        values[_afternoonKey],
        const TimeOfDay(hour: 13, minute: 0),
      ),
      eveningTime: _time(
        values[_eveningKey],
        const TimeOfDay(hour: 18, minute: 0),
      ),
      lastReminderLead: switch (int.tryParse(values[_reminderLeadKey] ?? '')) {
        final minutes? when minutes >= 0 => Duration(minutes: minutes),
        _ => null,
      },
    );
  }

  Future<void> savePreferences(TaskCreationPreferences preferences) async {
    _save(_defaultListKey, preferences.defaultCollectionId ?? '');
    _save(_lastUsedListKey, preferences.lastUsedCollectionId ?? '');
    _save(_morningKey, _encodeTime(preferences.morningTime));
    _save(_afternoonKey, _encodeTime(preferences.afternoonTime));
    _save(_eveningKey, _encodeTime(preferences.eveningTime));
    _save(
      _reminderLeadKey,
      preferences.lastReminderLead?.inMinutes.toString() ?? '',
    );
  }

  void _save(String key, String value) {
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

  static String? _nonEmpty(String? value) =>
      value == null || value.trim().isEmpty ? null : value;

  static TimeOfDay _time(String? value, TimeOfDay fallback) {
    final parts = value?.split(':');
    if (parts == null || parts.length != 2) return fallback;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null || hour > 23 || minute > 59) {
      return fallback;
    }
    return TimeOfDay(hour: hour, minute: minute);
  }

  static String _encodeTime(TimeOfDay value) =>
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}';
}
