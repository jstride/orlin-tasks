const _unsupported = FormatException('Unsupported or unsafe recurrence rule.');
const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
const _clockParts = {'BYHOUR', 'BYMINUTE', 'BYSECOND'};

/// Advances one occurrence of a simple rule (RFC 5545 §3.3.10).
///
/// [start] and the result use UTC as a carrier for the series' calendar
/// fields. Only a UTC UNTIL needs [toUtc] to compare the actual instant.
/// If [toUtc] returns null the caller must skip this missing local time
/// and try the next candidate with the original rule.
/// Set [dateOnly] for DATE starts. A midnight DATE-TIME still has a clock.
/// Returns null at the end of the series. Refuse unsupported rules rather
/// than silently dropping their selectors when moving DTSTART.
({DateTime start, String rule})? nextRecurrence({
  required DateTime start,
  required String rule,
  bool dateOnly = false,
  DateTime? Function(DateTime wall)? toUtc,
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
  if (frequency == null || (count != null && until != null)) throw _unsupported;
  if (dateOnly) parts.removeWhere((key, _) => _clockParts.contains(key));
  final selectors = _CalendarSelectors.parse(parts, frequency: frequency);

  // Validate the calendar date even when there is another time on this
  // day or COUNT=1. Moving an out-of-pattern DTSTART can change the series.
  final later = selectors.clock?.nextOnDay(start);
  final DateTime candidate;
  if (frequency == 'DAILY') {
    if (!selectors.matchesDay(start)) throw _unsupported;
    if (count == 1) return null;
    candidate = later ?? selectors.nextDay(start, interval);
  } else if (frequency == 'WEEKLY') {
    final first = start.subtract(
      Duration(days: (start.weekday - weekStart) % 7),
    );
    final current = selectors.datesInWeek(first, start.weekday);
    final index = current.indexOf(start);
    if (index < 0) throw _unsupported;
    if (count == 1) return null;
    candidate =
        later ??
        (index + 1 < current.length
            ? current[index + 1]
            : selectors.nextWeek(first, start.weekday, interval));
  } else if (selectors.weekNumbers != null) {
    // A week belongs to the year containing its fourth day. The calendar
    // year of a December or January start need not be its week year.
    final offset = (start.weekday - weekStart) % 7;
    final year = start.add(Duration(days: 3 - offset)).year;
    final current = selectors.datesInWeekYear(start, year, weekStart);
    final index = current.indexOf(start);
    if (index < 0) throw _unsupported;
    if (count == 1) return null;
    candidate =
        later ??
        (index + 1 < current.length
            ? current[index + 1]
            : selectors.nextWeekYear(start, year, weekStart, interval));
  } else {
    final current = selectors.datesIn(start.year, start.month, start.day);
    final index = current.indexOf((start.month, start.day));
    if (index < 0) throw _unsupported;
    if (count == 1) return null;

    // Apply positions to the whole period before discarding earlier starts.
    if (later != null) {
      candidate = later;
    } else if (index + 1 < current.length) {
      final (month, day) = current[index + 1];
      candidate = start.copyWith(month: month, day: day);
    } else {
      candidate = selectors.nextPeriod(start, interval);
    }
  }
  if (candidate.year > 9999) throw _unsupported;
  final next = later ?? selectors.clock?.firstOnDay(candidate) ?? candidate;
  if (until != null) {
    final limit = _until(until);
    final value = until.endsWith('Z') && toUtc != null ? toUtc(next) : next;
    if (value != null) {
      if (!value.isUtc) throw _unsupported;
      if (value.isAfter(limit)) return null;
    }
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

/// Check selector syntax before accepting a reordered list from a server.
/// Matching the actual DTSTART is a separate check in [nextRecurrence].
bool validCalendarSelectors(
  Map<String, String> selectors, {
  required String frequency,
  String? weekStart,
}) {
  try {
    if (weekStart != null) _weekday(weekStart.toUpperCase());
    _CalendarSelectors.parse(selectors, frequency: frequency);
    return true;
  } on FormatException {
    return false;
  }
}

// Advance the smallest clock field first. Never materialise a day's
// Cartesian product of hours, minutes and seconds.
class _ClockSelectors {
  _ClockSelectors(Map<String, String> parts)
    : hours = _values(parts['BYHOUR'], 23),
      minutes = _values(parts['BYMINUTE'], 59),
      seconds = _values(parts['BYSECOND'], 59);

  final List<int>? hours;
  final List<int>? minutes;
  final List<int>? seconds;

  static List<int>? _values(String? value, int limit) {
    if (value == null) return null;
    final values = <int>{};
    for (final token in value.split(',')) {
      if (!RegExp(r'^\d{1,2}$').hasMatch(token)) throw _unsupported;
      final number = int.parse(token);
      if (number > limit) throw _unsupported;
      values.add(number);
    }
    return values.toList()..sort();
  }

  bool get expandsDay =>
      [hours, minutes, seconds].any((values) => (values?.length ?? 0) > 1);

  DateTime firstOnDay(DateTime day) => day.copyWith(
    hour: hours?.first,
    minute: minutes?.first,
    second: seconds?.first,
  );

  DateTime? nextOnDay(DateTime start) {
    int? after(List<int>? values, int current) {
      if (values == null) return null;
      final index = values.indexOf(current);
      if (index < 0) throw _unsupported;
      return values.elementAtOrNull(index + 1);
    }

    final hour = after(hours, start.hour);
    final minute = after(minutes, start.minute);
    final second = after(seconds, start.second);
    if (second != null) return start.copyWith(second: second);
    if (minute != null) {
      return start.copyWith(minute: minute, second: seconds?.first);
    }
    if (hour == null) return null;
    return start.copyWith(
      hour: hour,
      minute: minutes?.first,
      second: seconds?.first,
    );
  }
}

// Intersect calendar selectors before taking positions in the ordered
// set of distinct dates for one frequency interval (RFC 5545 §3.3.10).
class _CalendarSelectors {
  const _CalendarSelectors({
    required this.yearly,
    required this.clock,
    required this.weekNumbers,
    required this.months,
    required this.yearDays,
    required this.monthDays,
    required this.weekdays,
    required this.positions,
  });

  final bool yearly;
  final _ClockSelectors? clock;
  final Set<int>? weekNumbers;
  final Set<int>? months;
  final Set<int>? yearDays;
  final Set<int>? monthDays;
  final Set<(int, int?)> weekdays;
  final Set<int>? positions;

  factory _CalendarSelectors.parse(
    Map<String, String> parts, {
    required String frequency,
  }) {
    const supported = {
      ..._clockParts,
      'BYWEEKNO',
      'BYMONTH',
      'BYYEARDAY',
      'BYMONTHDAY',
      'BYDAY',
      'BYSETPOS',
    };
    final yearly = frequency == 'YEARLY';
    final shortPeriod = frequency == 'DAILY' || frequency == 'WEEKLY';
    if ((!shortPeriod && frequency != 'MONTHLY' && !yearly) ||
        !parts.keys.every(supported.contains) ||
        (frequency == 'WEEKLY' && parts.containsKey('BYMONTHDAY')) ||
        (!yearly && parts.containsKey('BYYEARDAY')) ||
        (parts.length == 1 && parts.containsKey('BYSETPOS'))) {
      throw _unsupported;
    }
    final months = _numbers(parts['BYMONTH'], RegExp(r'^\d{1,2}$'), 12);
    final weekNumbers = _numbers(
      parts['BYWEEKNO'],
      RegExp(r'^[+-]?\d{1,2}$'),
      53,
    );
    if (weekNumbers != null &&
        (!yearly ||
            !parts.containsKey('BYDAY') ||
            months != null ||
            parts.containsKey('BYYEARDAY') ||
            parts.containsKey('BYMONTHDAY'))) {
      throw _unsupported;
    }
    final clock = parts.keys.any(_clockParts.contains)
        ? _ClockSelectors(parts)
        : null;
    // Ranking dates alone would be wrong if more than one time is selected.
    if (parts.containsKey('BYSETPOS') && clock != null && clock.expandsDay) {
      throw _unsupported;
    }
    final ordinalLimit = yearly && months == null ? 53 : 5;
    final weekdays = <(int, int?)>{};
    final pattern = RegExp(r'^([+-]?\d{1,2})?([A-Z]{2})$');
    for (final token
        in parts['BYDAY']?.toUpperCase().split(',') ?? const <String>[]) {
      final match = pattern.firstMatch(token);
      if (match == null) throw _unsupported;
      final ordinal = match[1] == null ? null : int.parse(match[1]!);
      if (ordinal != null &&
          (shortPeriod ||
              weekNumbers != null ||
              ordinal == 0 ||
              ordinal.abs() > ordinalLimit)) {
        throw _unsupported;
      }
      weekdays.add((_weekday(match[2]!), ordinal));
    }
    final signed = RegExp(r'^[+-]?\d{1,3}$');
    return _CalendarSelectors(
      yearly: yearly,
      clock: clock,
      weekNumbers: weekNumbers,
      months: months,
      yearDays: _numbers(parts['BYYEARDAY'], signed, 366),
      monthDays: _numbers(parts['BYMONTHDAY'], RegExp(r'^[+-]?\d{1,2}$'), 31),
      weekdays: weekdays,
      positions: _numbers(parts['BYSETPOS'], signed, 366),
    );
  }

  static Set<int>? _numbers(String? value, RegExp syntax, int limit) {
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

  static bool _includes(Set<int>? days, int day, int length) =>
      days == null || days.contains(day) || days.contains(day - length - 1);

  // Daily positions are supported only for a single time per day.
  bool matchesDay(DateTime date) =>
      (months == null || months!.contains(date.month)) &&
      (weekdays.isEmpty || weekdays.contains((date.weekday, null))) &&
      (monthDays == null ||
          _includes(
            monthDays,
            date.day,
            DateTime.utc(date.year, date.month + 1, 0).day,
          )) &&
      _includes(positions, 1, 1);

  // A full 400-year Gregorian cycle repeats both dates and weekdays.
  static const _cycleDays = 146097;

  DateTime nextDay(DateTime start, int interval) {
    final limit = months == null && monthDays == null ? 7 : _cycleDays;
    for (var step = 1; step <= limit; step++) {
      final day = _addDays(start, interval * step);
      if (matchesDay(day)) return day;
    }
    throw _unsupported;
  }

  // Include the entire WKST week, even across a month or year boundary.
  // The month filter applies to each date before taking positions.
  List<DateTime> datesInWeek(DateTime first, int startWeekday) {
    final matches = <DateTime>[];
    for (var offset = 0; offset < 7; offset++) {
      final weekday = (first.weekday - 1 + offset) % 7 + 1;
      if (weekdays.isEmpty
          ? weekday != startWeekday
          : !weekdays.contains((weekday, null))) {
        continue;
      }
      final date = first.add(Duration(days: offset));
      if (months == null || months!.contains(date.month)) matches.add(date);
    }
    return _byPosition(matches);
  }

  DateTime nextWeek(DateTime first, int startWeekday, int interval) {
    for (var step = 1; step <= _cycleDays ~/ 7; step++) {
      final week = _addDays(first, interval * step * 7);
      final next = datesInWeek(week, startWeekday).firstOrNull;
      if (next != null) return next;
    }
    throw _unsupported;
  }

  List<DateTime> datesInWeekYear(DateTime start, int year, int weekStart) {
    if (year < 1 || year > 9999) throw _unsupported;
    DateTime firstWeek(int y) {
      final fourth = start.copyWith(year: y, month: 1, day: 4);
      return fourth.subtract(Duration(days: (fourth.weekday - weekStart) % 7));
    }

    final first = firstWeek(year);
    final length = firstWeek(year + 1).difference(first).inDays ~/ 7;
    final matches = <DateTime>[];
    for (var week = 1; week <= length; week++) {
      if (!_includes(weekNumbers, week, length)) continue;
      for (var day = 0; day < 7; day++) {
        final weekday = (weekStart - 1 + day) % 7 + 1;
        if (weekdays.contains((weekday, null))) {
          matches.add(first.add(Duration(days: (week - 1) * 7 + day)));
        }
      }
    }
    return _byPosition(matches);
  }

  DateTime nextWeekYear(DateTime start, int year, int weekStart, int interval) {
    // Week 53 is absent in most years. Keep the original interval.
    for (var step = 1; step <= 400; step++) {
      final dates = datesInWeekYear(start, year + step * interval, weekStart);
      if (dates.isNotEmpty) return dates.first;
    }
    throw _unsupported;
  }

  List<(int, int)> datesIn(int year, int startMonth, int startDay) {
    final matches = <(int, int)>[];
    final inheritDay =
        monthDays == null && yearDays == null && weekdays.isEmpty;
    final expandMonths = yearly && (months != null || !inheritDay);
    final firstMonth = expandMonths ? 1 : startMonth;
    final lastMonth = expandMonths ? 12 : startMonth;
    final first = DateTime.utc(year);
    final yearLength = DateTime.utc(year + 1).difference(first).inDays;
    for (var month = firstMonth; month <= lastMonth; month++) {
      if (months != null && !months!.contains(month)) continue;
      final last = DateTime.utc(year, month + 1, 0);
      if (inheritDay) {
        if (startDay <= last.day) matches.add((month, startDay));
        continue;
      }
      final offset = last.difference(first).inDays + 1 - last.day;
      for (var day = 1; day <= last.day; day++) {
        if (!_includes(monthDays, day, last.day) ||
            !_includes(yearDays, offset + day, yearLength)) {
          continue;
        }
        // Weekday ordinals count across the full year only when a
        // yearly rule omits BYMONTH. Earlier filters never renumber them.
        final weekday = (last.weekday - 1 + day - last.day) % 7 + 1;
        final acrossYear = yearly && months == null;
        final position = acrossYear ? offset + day : day;
        final length = acrossYear ? yearLength : last.day;
        if (weekdays.isEmpty ||
            weekdays.contains((weekday, null)) ||
            weekdays.contains((weekday, 1 + (position - 1) ~/ 7)) ||
            weekdays.contains((weekday, -1 - (length - position) ~/ 7))) {
          matches.add((month, day));
        }
      }
    }
    return _byPosition(matches);
  }

  List<T> _byPosition<T>(List<T> matches) {
    if (positions == null) return matches;
    return [
      for (final (index, date) in matches.indexed)
        if (_includes(positions, index + 1, matches.length)) date,
    ];
  }

  DateTime nextPeriod(DateTime start, int interval) {
    // Step on the original interval even across empty months or years.
    // One Gregorian cycle bounds the search.
    final limit = yearly ? 400 : 4800;
    for (var step = 1; step <= limit; step++) {
      final offset = start.month - 1 + interval * step * (yearly ? 12 : 1);
      final year = start.year + offset ~/ 12;
      if (year > 9999) throw _unsupported;
      final date = datesIn(year, offset % 12 + 1, start.day).firstOrNull;
      if (date == null) continue;
      return start.copyWith(year: year, month: date.$1, day: date.$2);
    }
    throw _unsupported;
  }
}
