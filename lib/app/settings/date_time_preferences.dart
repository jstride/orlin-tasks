import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

enum AppTimeZonePreference { system, utc }

enum AppDateFormatPreference { system, dayMonthYear, monthDayYear, iso }

enum AppTimeFormatPreference { system, twelveHour, twentyFourHour }

class AppDateTimePreferences {
  const AppDateTimePreferences({
    this.timeZone = AppTimeZonePreference.system,
    this.dateFormat = AppDateFormatPreference.system,
    this.timeFormat = AppTimeFormatPreference.system,
  });

  final AppTimeZonePreference timeZone;
  final AppDateFormatPreference dateFormat;
  final AppTimeFormatPreference timeFormat;

  AppDateTimePreferences copyWith({
    AppTimeZonePreference? timeZone,
    AppDateFormatPreference? dateFormat,
    AppTimeFormatPreference? timeFormat,
  }) {
    return AppDateTimePreferences(
      timeZone: timeZone ?? this.timeZone,
      dateFormat: dateFormat ?? this.dateFormat,
      timeFormat: timeFormat ?? this.timeFormat,
    );
  }
}

final dateTimePreferencesRepositoryProvider =
    FutureProvider<DateTimePreferencesRepository>((ref) async {
      final database = await ref.watch(appDatabaseProvider.future);
      return DateTimePreferencesRepository(database: database);
    });

final dateTimePreferencesControllerProvider =
    AsyncNotifierProvider<
      DateTimePreferencesController,
      AppDateTimePreferences
    >(DateTimePreferencesController.new);

class DateTimePreferencesController
    extends AsyncNotifier<AppDateTimePreferences> {
  @override
  Future<AppDateTimePreferences> build() async {
    final repository = await ref.watch(
      dateTimePreferencesRepositoryProvider.future,
    );
    return repository.loadPreferences();
  }

  Future<void> setTimeZone(AppTimeZonePreference timeZone) async {
    final next = (state.value ?? const AppDateTimePreferences()).copyWith(
      timeZone: timeZone,
    );
    await _save(next);
  }

  Future<void> setDateFormat(AppDateFormatPreference dateFormat) async {
    final next = (state.value ?? const AppDateTimePreferences()).copyWith(
      dateFormat: dateFormat,
    );
    await _save(next);
  }

  Future<void> setTimeFormat(AppTimeFormatPreference timeFormat) async {
    final next = (state.value ?? const AppDateTimePreferences()).copyWith(
      timeFormat: timeFormat,
    );
    await _save(next);
  }

  Future<void> _save(AppDateTimePreferences preferences) async {
    state = AsyncData(preferences);
    final repository = await ref.read(
      dateTimePreferencesRepositoryProvider.future,
    );
    await repository.savePreferences(preferences);
  }
}

class DateTimePreferencesRepository {
  const DateTimePreferencesRepository({required this.database});

  static const _timeZoneKey = 'date_time_timezone';
  static const _dateFormatKey = 'date_time_date_format';
  static const _timeFormatKey = 'date_time_time_format';

  final AppDatabase database;

  Future<AppDateTimePreferences> loadPreferences() async {
    final values = _loadValues([_timeZoneKey, _dateFormatKey, _timeFormatKey]);

    return AppDateTimePreferences(
      timeZone: _timeZoneFromStorage(values[_timeZoneKey]),
      dateFormat: _dateFormatFromStorage(values[_dateFormatKey]),
      timeFormat: _timeFormatFromStorage(values[_timeFormatKey]),
    );
  }

  Future<void> savePreferences(AppDateTimePreferences preferences) async {
    _saveValue(_timeZoneKey, _timeZoneToStorage(preferences.timeZone));
    _saveValue(_dateFormatKey, _dateFormatToStorage(preferences.dateFormat));
    _saveValue(_timeFormatKey, _timeFormatToStorage(preferences.timeFormat));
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

  AppTimeZonePreference _timeZoneFromStorage(String? value) {
    return switch (value) {
      'utc' => AppTimeZonePreference.utc,
      _ => AppTimeZonePreference.system,
    };
  }

  String _timeZoneToStorage(AppTimeZonePreference value) {
    return switch (value) {
      AppTimeZonePreference.system => 'system',
      AppTimeZonePreference.utc => 'utc',
    };
  }

  AppDateFormatPreference _dateFormatFromStorage(String? value) {
    return switch (value) {
      'day_month_year' => AppDateFormatPreference.dayMonthYear,
      'month_day_year' => AppDateFormatPreference.monthDayYear,
      'iso' => AppDateFormatPreference.iso,
      _ => AppDateFormatPreference.system,
    };
  }

  String _dateFormatToStorage(AppDateFormatPreference value) {
    return switch (value) {
      AppDateFormatPreference.system => 'system',
      AppDateFormatPreference.dayMonthYear => 'day_month_year',
      AppDateFormatPreference.monthDayYear => 'month_day_year',
      AppDateFormatPreference.iso => 'iso',
    };
  }

  AppTimeFormatPreference _timeFormatFromStorage(String? value) {
    return switch (value) {
      'twelve_hour' => AppTimeFormatPreference.twelveHour,
      'twenty_four_hour' => AppTimeFormatPreference.twentyFourHour,
      _ => AppTimeFormatPreference.system,
    };
  }

  String _timeFormatToStorage(AppTimeFormatPreference value) {
    return switch (value) {
      AppTimeFormatPreference.system => 'system',
      AppTimeFormatPreference.twelveHour => 'twelve_hour',
      AppTimeFormatPreference.twentyFourHour => 'twenty_four_hour',
    };
  }
}

class AppDateTimeFormatter {
  const AppDateTimeFormatter(
    this.preferences, {
    this.systemUses24HourFormat = false,
    this.systemDateFormatter,
  });

  final AppDateTimePreferences preferences;
  final bool systemUses24HourFormat;
  final String Function(DateTime dateTime)? systemDateFormatter;

  DateTime displayDateTime(DateTime dateTime) {
    return switch (preferences.timeZone) {
      AppTimeZonePreference.system => dateTime.toLocal(),
      AppTimeZonePreference.utc => dateTime.toUtc(),
    };
  }

  /// A due value placed on the display calendar.
  ///
  /// A timed due is an instant and comes back unchanged. A date-only due is a
  /// calendar day with no zone (`DateTime.utc(y, m, d)`), so converting it like
  /// an instant would show the previous day west of UTC. It comes back instead as
  /// midnight of that same day in the display zone, which every other method
  /// here then reads as the right day.
  DateTime dueInstant(DateTime dueAt, {required bool dateOnly}) {
    if (!dateOnly) {
      return dueAt;
    }
    final day = dueAt.toUtc();
    return switch (preferences.timeZone) {
      AppTimeZonePreference.system => DateTime(day.year, day.month, day.day),
      AppTimeZonePreference.utc => DateTime.utc(day.year, day.month, day.day),
    };
  }

  DateTime displayDate(DateTime dateTime) {
    return DateUtils.dateOnly(displayDateTime(dateTime));
  }

  bool isSameDisplayDay(DateTime first, DateTime second) {
    return DateUtils.isSameDay(displayDateTime(first), displayDateTime(second));
  }

  bool isBeforeDisplayDay(DateTime first, DateTime second) {
    return displayDate(first).isBefore(displayDate(second));
  }

  bool isAfterDisplayDay(DateTime first, DateTime second) {
    return displayDate(first).isAfter(displayDate(second));
  }

  bool get uses24HourFormat {
    return switch (preferences.timeFormat) {
      AppTimeFormatPreference.twentyFourHour => true,
      AppTimeFormatPreference.twelveHour => false,
      AppTimeFormatPreference.system => systemUses24HourFormat,
    };
  }

  String formatDate(DateTime dateTime) {
    final value = displayDateTime(dateTime);
    return '${_weekdayName(value)}, ${_monthName(value)} ${value.day}';
  }

  String formatNumericDate(DateTime dateTime) {
    final value = displayDateTime(dateTime);
    return switch (preferences.dateFormat) {
      AppDateFormatPreference.system =>
        systemDateFormatter?.call(value) ?? _formatDayMonthYear(value),
      AppDateFormatPreference.dayMonthYear => _formatDayMonthYear(value),
      AppDateFormatPreference.monthDayYear => _formatMonthDayYear(value),
      AppDateFormatPreference.iso => _formatIsoDate(value),
    };
  }

  String formatNumericDateTime(DateTime dateTime) {
    return '${formatNumericDate(dateTime)} ${formatTime(dateTime)}';
  }

  /// Count displayed calendar days even when the clock changes overnight.
  int displayDayDifference(DateTime dateTime, {DateTime? relativeTo}) {
    final day = displayDateTime(dateTime);
    final today = displayDateTime(relativeTo ?? DateTime.now());
    final reference = DateTime.utc(today.year, today.month, today.day);
    return DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).difference(reference).inDays;
  }

  String? relativeDayName(DateTime dateTime, {DateTime? relativeTo}) {
    return switch (displayDayDifference(dateTime, relativeTo: relativeTo)) {
      -1 => 'Yesterday',
      0 => 'Today',
      1 => 'Tomorrow',
      _ => null,
    };
  }

  /// A repeat's all-day deadline or imported start is stored at UTC midnight.
  String formatRepeatDate(DateTime date, {DateTime? relativeTo}) {
    final day = dueInstant(date, dateOnly: true);
    return relativeDayName(day, relativeTo: relativeTo) ??
        formatNumericDate(day);
  }

  String formatHumanDate(DateTime dateTime, {DateTime? relativeTo}) {
    final reference = relativeTo ?? DateTime.now();
    final difference = displayDayDifference(dateTime, relativeTo: reference);

    if (difference == 0) {
      return 'Today';
    }
    if (difference == 1) {
      return 'Tomorrow';
    }
    if (difference > 1 && difference < 7) {
      return _weekdayName(displayDateTime(dateTime));
    }
    return formatShortMonthDay(dateTime, relativeTo: reference);
  }

  String formatTime(DateTime dateTime) {
    final value = displayDateTime(dateTime);
    if (uses24HourFormat) {
      return '${value.hour.toString().padLeft(2, '0')}:'
          '${value.minute.toString().padLeft(2, '0')}';
    }
    return _formatTwelveHour(value);
  }

  String formatDateTime(DateTime dateTime) {
    return '${formatDate(dateTime)}, ${formatTime(dateTime)}';
  }

  String formatHumanDateTime(DateTime dateTime, {DateTime? relativeTo}) {
    return '${formatHumanDate(dateTime, relativeTo: relativeTo)}, '
        '${formatTime(dateTime)}';
  }

  String formatShortMonthDay(DateTime dateTime, {DateTime? relativeTo}) {
    final value = displayDateTime(dateTime);
    final month = switch (value.month) {
      DateTime.january => 'Jan',
      DateTime.february => 'Feb',
      DateTime.march => 'Mar',
      DateTime.april => 'Apr',
      DateTime.may => 'May',
      DateTime.june => 'Jun',
      DateTime.july => 'Jul',
      DateTime.august => 'Aug',
      DateTime.september => 'Sep',
      DateTime.october => 'Oct',
      DateTime.november => 'Nov',
      _ => 'Dec',
    };
    final referenceYear = displayDateTime(relativeTo ?? DateTime.now()).year;
    final yearSuffix = value.year == referenceYear ? '' : ' ${value.year}';
    return '${value.day} $month$yearSuffix';
  }

  String timeZoneLabel() {
    return switch (preferences.timeZone) {
      AppTimeZonePreference.system => 'System',
      AppTimeZonePreference.utc => 'UTC',
    };
  }

  String _formatTwelveHour(DateTime value) {
    final hour = value.hour == 0
        ? 12
        : value.hour > 12
        ? value.hour - 12
        : value.hour;
    final minute = value.minute.toString().padLeft(2, '0');
    final suffix = value.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $suffix';
  }

  String _formatDayMonthYear(DateTime value) {
    return '${value.day.toString().padLeft(2, '0')}/'
        '${value.month.toString().padLeft(2, '0')}/'
        '${value.year.toString().padLeft(4, '0')}';
  }

  String _formatMonthDayYear(DateTime value) {
    return '${value.month.toString().padLeft(2, '0')}/'
        '${value.day.toString().padLeft(2, '0')}/'
        '${value.year.toString().padLeft(4, '0')}';
  }

  String _formatIsoDate(DateTime value) {
    return '${value.year.toString().padLeft(4, '0')}-'
        '${value.month.toString().padLeft(2, '0')}-'
        '${value.day.toString().padLeft(2, '0')}';
  }

  String _weekdayName(DateTime value) {
    return switch (value.weekday) {
      DateTime.monday => 'Monday',
      DateTime.tuesday => 'Tuesday',
      DateTime.wednesday => 'Wednesday',
      DateTime.thursday => 'Thursday',
      DateTime.friday => 'Friday',
      DateTime.saturday => 'Saturday',
      _ => 'Sunday',
    };
  }

  String _monthName(DateTime value) {
    return switch (value.month) {
      DateTime.january => 'January',
      DateTime.february => 'February',
      DateTime.march => 'March',
      DateTime.april => 'April',
      DateTime.may => 'May',
      DateTime.june => 'June',
      DateTime.july => 'July',
      DateTime.august => 'August',
      DateTime.september => 'September',
      DateTime.october => 'October',
      DateTime.november => 'November',
      _ => 'December',
    };
  }
}
