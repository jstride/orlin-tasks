const _unsupported = FormatException('Unsupported or unsafe recurrence rule.');
const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

/// Advances one occurrence of a simple rule (RFC 5545 §3.3.10).
///
/// [start] and the result use UTC as a carrier for the series' calendar
/// fields. Only a UTC UNTIL needs [toUtc] to compare the actual instant.
/// Returns null at the end of the series. Refuse unsupported rules rather
/// than silently dropping their selectors when moving DTSTART.
({DateTime start, String rule})? nextRecurrence({
  required DateTime start,
  required String rule,
  DateTime Function(DateTime wall)? toUtc,
}) {
  if (!start.isUtc ||
      start.year < 1 ||
      start.year > 9999 ||
      rule.length > 256) {
    throw _unsupported;
  }
  final parts = <String, String>{};
  for (final part in rule.toUpperCase().split(';')) {
    final pair = part.split('=');
    if (pair.length != 2 || parts.containsKey(pair.first)) throw _unsupported;
    parts[pair.first] = pair.last;
  }
  final frequency = parts.remove('FREQ');
  final interval = _positive(parts.remove('INTERVAL') ?? '1');
  final countText = parts.remove('COUNT');
  final count = countText == null ? null : _positive(countText);
  final until = parts.remove('UNTIL');
  final weekStart = _weekday(parts.remove('WKST') ?? 'MO');
  final byDay = parts.remove('BYDAY');
  final byMonthDay = frequency == 'MONTHLY' ? parts.remove('BYMONTHDAY') : null;
  final monthly =
      frequency == 'MONTHLY' && (byDay != null || byMonthDay != null)
      ? _MonthlySelectors.parse(
          byMonthDay: byMonthDay,
          byDay: byDay,
          bySetPos: parts.remove('BYSETPOS'),
        )
      : null;
  final days = monthly == null ? byDay?.split(',').map(_weekday).toSet() : null;
  if (parts.isNotEmpty ||
      (count != null && until != null) ||
      !const {'DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'}.contains(frequency)) {
    throw _unsupported;
  }
  // Moving an out-of-pattern DTSTART could change the meaning of the series.
  final currentMonth = monthly?.daysIn(start.year, start.month);
  if (currentMonth != null && !currentMonth.contains(start.day)) {
    throw _unsupported;
  }
  if (days != null) {
    if (frequency != 'DAILY' && frequency != 'WEEKLY') throw _unsupported;
    if (!days.contains(start.weekday)) throw _unsupported;
  }
  if (count == 1) return null;

  // Finish the current month before stepping by INTERVAL. BYSETPOS
  // counts from the full month, even after moving DTSTART within it.
  final laterDay = currentMonth?.where((day) => day > start.day).firstOrNull;
  final next = switch (frequency) {
    'DAILY' => _daily(start, interval, days),
    'WEEKLY' => _weekly(start, interval, days ?? {start.weekday}, weekStart),
    'MONTHLY' when laterDay != null => _addDays(start, laterDay - start.day),
    _ => _monthly(
      start,
      frequency == 'YEARLY' ? interval * 12 : interval,
      monthly,
    ),
  };
  if (until != null) {
    final limit = _until(until);
    final value = until.endsWith('Z') && toUtc != null ? toUtc(next) : next;
    if (!value.isUtc) throw _unsupported;
    if (value.isAfter(limit)) return null;
  }
  final remaining = count == null
      ? rule
      : rule.replaceFirst(
          RegExp(r'COUNT=[0-9]+', caseSensitive: false),
          'COUNT=${count - 1}',
        );
  return (start: next, rule: remaining);
}

int _positive(String value) {
  if (!RegExp(r'^[0-9]+$').hasMatch(value)) throw _unsupported;
  final number = int.tryParse(value);
  if (number == null || number < 1 || number > 2147483647) throw _unsupported;
  return number;
}

int _weekday(String code) {
  final index = _weekdays.indexOf(code);
  if (index < 0) throw _unsupported;
  return index + 1;
}

DateTime _until(String value) {
  final fields = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})Z?)?$')
      .firstMatch(value);
  if (fields == null) throw _unsupported;
  final year = int.parse(fields[1]!);
  final month = int.parse(fields[2]!);
  final day = int.parse(fields[3]!);
  final hour = int.parse(fields[4] ?? '23');
  final minute = int.parse(fields[5] ?? '59');
  final second = int.parse(fields[6] ?? '59');
  final result = DateTime.utc(year, month, day, hour, minute, second);
  if (year < 1 ||
      result.year != year ||
      result.month != month ||
      result.day != day ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    throw _unsupported;
  }
  return result;
}

DateTime _addDays(DateTime start, int days) {
  if (days > DateTime.utc(10000).difference(start).inDays) throw _unsupported;
  final result = start.add(Duration(days: days));
  if (result.year > 9999) throw _unsupported;
  return result;
}

DateTime _daily(DateTime start, int interval, Set<int>? days) {
  // The weekday repeats within seven steps, even with an interval.
  for (var step = 1; step <= 7; step++) {
    final day = _addDays(start, interval * step);
    if (days == null || days.contains(day.weekday)) return day;
  }
  throw _unsupported;
}

DateTime _weekly(DateTime start, int interval, Set<int> days, int weekStart) {
  final current = (start.weekday - weekStart) % 7;
  var delta = interval * 7;
  for (final weekday in days) {
    final offset = (weekday - weekStart) % 7;
    final distance = offset - current + (offset <= current ? interval * 7 : 0);
    if (distance < delta) delta = distance;
  }
  return _addDays(start, delta);
}

/// Check selector syntax before accepting a reordered list from a server.
/// Matching the actual DTSTART is a separate check in [nextRecurrence].
bool validMonthlySelectors({
  required String? byMonthDay,
  required String? byDay,
  required String? bySetPos,
}) {
  try {
    _MonthlySelectors.parse(
      byMonthDay: byMonthDay,
      byDay: byDay?.toUpperCase(),
      bySetPos: bySetPos,
    );
    return true;
  } on FormatException {
    return false;
  }
}

// Intersect BYMONTHDAY and BYDAY before applying BYSETPOS to the
// ordered set of distinct calendar dates (RFC 5545 §3.3.10).
class _MonthlySelectors {
  const _MonthlySelectors(this.monthDays, this.weekdays, this.positions);

  final Set<int>? monthDays;
  final Set<(int, int?)> weekdays;
  final Set<int>? positions;

  factory _MonthlySelectors.parse({
    required String? byMonthDay,
    required String? byDay,
    required String? bySetPos,
  }) {
    if (byMonthDay == null && byDay == null) throw _unsupported;
    final weekdays = <(int, int?)>{};
    final pattern = RegExp(r'^([+-]?\d{1,2})?([A-Z]{2})$');
    for (final token in byDay?.split(',') ?? const <String>[]) {
      final match = pattern.firstMatch(token);
      if (match == null) throw _unsupported;
      final ordinal = match[1] == null ? null : int.parse(match[1]!);
      if (ordinal != null && (ordinal == 0 || ordinal.abs() > 5)) {
        throw _unsupported;
      }
      weekdays.add((_weekday(match[2]!), ordinal));
    }
    return _MonthlySelectors(
      _signedList(byMonthDay, RegExp(r'^[+-]?\d{1,2}$'), 31),
      weekdays,
      _signedList(bySetPos, RegExp(r'^[+-]?\d{1,3}$'), 366),
    );
  }

  static Set<int>? _signedList(String? value, RegExp syntax, int limit) {
    if (value == null) return null;
    final numbers = <int>{};
    for (final token in value.split(',')) {
      if (!syntax.hasMatch(token)) throw _unsupported;
      final number = int.parse(token);
      if (number == 0 || number.abs() > limit) throw _unsupported;
      numbers.add(number);
    }
    return numbers;
  }

  List<int> daysIn(int year, int month) {
    final last = DateTime.utc(year, month + 1, 0);
    final matches = <int>[];
    final dates = monthDays;
    for (var day = 1; day <= last.day; day++) {
      if (dates != null &&
          !dates.contains(day) &&
          !dates.contains(day - last.day - 1)) {
        continue;
      }
      // Ordinals count from the edges of the full month, even when
      // BYMONTHDAY has filtered out earlier or later weekdays.
      final weekday = (last.weekday - 1 + day - last.day) % 7 + 1;
      final fromStart = 1 + (day - 1) ~/ 7;
      final fromEnd = -1 - (last.day - day) ~/ 7;
      if (weekdays.isEmpty ||
          weekdays.contains((weekday, null)) ||
          weekdays.contains((weekday, fromStart)) ||
          weekdays.contains((weekday, fromEnd))) {
        matches.add(day);
      }
    }
    final selected = positions;
    if (selected == null) return matches;
    return [
      for (final (index, day) in matches.indexed)
        if (selected.contains(index + 1) ||
            selected.contains(index - matches.length))
          day,
    ];
  }
}

DateTime _monthly(DateTime start, int months, _MonthlySelectors? selectors) {
  // Skip invalid dates (31 February, 29 February in a non-leap year).
  // Gregorian month lengths repeat within 400 years.
  for (var step = 1; step <= 4800; step++) {
    final offset = start.month - 1 + months * step;
    final year = start.year + offset ~/ 12;
    if (year > 9999) throw _unsupported;
    final month = offset % 12 + 1;
    final int day;
    if (selectors == null) {
      day = start.day;
      if (day > DateTime.utc(year, month + 1, 0).day) continue;
    } else {
      final selected = selectors.daysIn(year, month).firstOrNull;
      if (selected == null) continue;
      day = selected;
    }
    return DateTime.utc(
      year,
      month,
      day,
      start.hour,
      start.minute,
      start.second,
      start.millisecond,
      start.microsecond,
    );
  }
  throw _unsupported;
}
