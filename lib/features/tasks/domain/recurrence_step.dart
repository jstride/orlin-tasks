const _unsupported = FormatException('Unsupported or unsafe recurrence rule.');
const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
const _clockParts = {'BYHOUR', 'BYMINUTE', 'BYSECOND'};

/// Advances one occurrence of a simple rule (RFC 5545 §3.3.10).
///
/// [start] and the result use UTC as a carrier for the series' calendar
/// fields. [toUtc] resolves UTC limits and removes gaps before BYSETPOS.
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
  final limit = until == null ? null : _until(until);
  final zonedLimit = until != null && until.endsWith('Z') && toUtc != null;

  final next = selectors.next(
    start,
    frequency,
    interval,
    weekStart,
    last: count == 1,
    // Local starts can fall a calendar day ahead of a UTC limit. Bound
    // the period search conservatively, then compare the exact instant.
    latestWall: zonedLimit ? limit!.add(const Duration(days: 1)) : limit,
    toUtc: dateOnly ? null : toUtc,
  );
  if (next == null) return null;
  if (next.year > 9999) throw _unsupported;
  if (limit != null) {
    final value = zonedLimit ? toUtc(next) : next;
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

  int get _minuteCount => minutes?.length ?? 1;
  int get _secondCount => seconds?.length ?? 1;
  int get length => (hours?.length ?? 1) * _minuteCount * _secondCount;

  // Omitted fields inherit DTSTART. Count them as one slot in the product.
  int indexOf(DateTime start) {
    int index(List<int>? values, int current) {
      final result = values?.indexOf(current) ?? 0;
      if (result < 0) throw _unsupported;
      return result;
    }

    final hour = index(hours, start.hour);
    final minute = index(minutes, start.minute);
    final second = index(seconds, start.second);
    return (hour * _minuteCount + minute) * _secondCount + second;
  }

  DateTime at(DateTime date, int index) => date.copyWith(
    hour: hours?[index ~/ (_minuteCount * _secondCount)],
    minute: minutes?[index ~/ _secondCount % _minuteCount],
    second: seconds?[index % _secondCount],
  );
}

// Intersect calendar selectors before taking positions in the ordered
// set of distinct starts for one frequency interval (RFC 5545 §3.3.10).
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
            parts.containsKey('BYYEARDAY'))) {
      throw _unsupported;
    }
    final clock = parts.keys.any(_clockParts.contains)
        ? _ClockSelectors(parts)
        : null;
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

  bool matchesDay(DateTime date) =>
      (months == null || months!.contains(date.month)) &&
      (weekdays.isEmpty || weekdays.contains((date.weekday, null))) &&
      (monthDays == null ||
          _includes(
            monthDays,
            date.day,
            DateTime.utc(date.year, date.month + 1, 0).day,
          ));

  // A full 400-year Gregorian cycle repeats both dates and weekdays.
  static const _cycleDays = 146097;

  DateTime? next(
    DateTime start,
    String frequency,
    int interval,
    int weekStart, {
    required bool last,
    DateTime? latestWall,
    DateTime? Function(DateTime wall)? toUtc,
  }) {
    // A missing local time can change the selected positions, even in an
    // otherwise identical week. Bound work on sparse or impossible rules.
    final localPositions = positions != null && toUtc != null;
    var probes = 0;
    bool exists(DateTime wall) {
      if (++probes > 4096) throw _unsupported;
      return toUtc!(wall) != null;
    }

    final limit = switch (frequency) {
      'DAILY' =>
        months == null && monthDays == null && !localPositions ? 7 : _cycleDays,
      'WEEKLY' => _cycleDays ~/ 7,
      'MONTHLY' => 4800,
      _ => 400,
    };

    final offset = (start.weekday - weekStart) % 7;
    // The fourth day determines the week year, even across New Year.
    int weekYear(DateTime date) =>
        date.add(Duration(days: 3 - (date.weekday - weekStart) % 7)).year;

    // Only skip whole periods beyond UNTIL. Truncating the final period
    // before BYSETPOS could change which starts its positions select.
    int periodsUntil(DateTime end) {
      if (yearly) {
        return weekNumbers == null
            ? end.year - start.year
            : weekYear(end) - weekYear(start);
      }
      if (frequency == 'MONTHLY') {
        return (end.year - start.year) * 12 + end.month - start.month;
      }
      final midnight = DateTime.utc(start.year, start.month, start.day);
      final days = end.difference(midnight).inDays;
      return frequency == 'DAILY' ? days : (days + offset) ~/ 7;
    }

    final lastStep = latestWall == null
        ? null
        : periodsUntil(latestWall) ~/ interval;

    List<DateTime> datesForStep(int step) {
      final distance = interval * step;
      if (frequency == 'DAILY') {
        final day = _addDays(start, distance);
        return matchesDay(day) ? [day] : const [];
      }
      if (frequency == 'WEEKLY') {
        final first = start.subtract(Duration(days: offset));
        return datesInWeek(_addDays(first, distance * 7), start.weekday);
      }
      if (weekNumbers != null) {
        return datesInWeekYear(start, weekYear(start) + distance, weekStart);
      }
      final month = start.month - 1 + distance * (yearly ? 12 : 1);
      final year = start.year + month ~/ 12;
      if (year > 9999) throw _unsupported;
      return datesIn(year, month % 12 + 1, start);
    }

    // Keep the original interval across empty periods. Validate DTSTART
    // even for COUNT=1 before allowing the series to end.
    for (var step = 0; step <= limit; step++) {
      final result = _nextInPeriod(
        datesForStep(step),
        after: step == 0 ? start : null,
        exists: localPositions ? exists : null,
      );
      if (last) return null;
      if (result != null) return result;
      if (lastStep != null && step >= lastStep) return null;
    }
    throw _unsupported;
  }

  // BYSETPOS ranks the whole period, including times on the same date.
  // Index the sorted dates and times separately to bound memory by days.
  DateTime? _nextInPeriod(
    List<DateTime> dates, {
    DateTime? after,
    bool Function(DateTime)? exists,
  }) {
    final perDay = clock?.length ?? 1;
    final total = dates.length * perDay;
    DateTime at(int index) {
      final date = dates[index ~/ perDay];
      return clock?.at(date, index % perDay) ?? date;
    }

    if (exists != null) return _nextLocalPosition(total, at, exists, after);
    var first = 0;
    if (after != null) {
      // Each date still carries the clock fields inherited from DTSTART.
      final day = dates.indexOf(after);
      if (day < 0) throw _unsupported;
      first = day * perDay + (clock?.indexOf(after) ?? 0) + 1;
      if (!_includes(positions, first, total)) throw _unsupported;
    }
    if (first >= total) return null;
    var next = first;
    if (positions != null) {
      next = total;
      for (final position in positions!) {
        final index = position > 0 ? position - 1 : total + position;
        if (index >= first && index < next) next = index;
      }
      if (next == total) return null;
    }
    return at(next);
  }

  // Count valid wall times from each end. Even a year of second-level
  // candidates only needs the requested prefix and suffix.
  DateTime? _nextLocalPosition(
    int total,
    DateTime Function(int) at,
    bool Function(DateTime) exists,
    DateTime? after,
  ) {
    var matched = after == null;
    DateTime? next;
    for (final direction in const [1, -1]) {
      final ranks = positions!
          .map((p) => p * direction)
          .where((r) => r > 0 && r <= total)
          .toSet();
      if (ranks.isEmpty) continue;
      var rank = 0;
      for (var i = 0; i < total && ranks.isNotEmpty; i++) {
        final candidate = at(direction > 0 ? i : total - 1 - i);
        if (!exists(candidate)) continue;
        if (!ranks.remove(++rank)) continue;
        if (candidate == after) matched = true;
        if ((after == null || candidate.isAfter(after)) &&
            (next == null || candidate.isBefore(next))) {
          next = candidate;
        }
      }
    }
    if (!matched) throw _unsupported;
    return next;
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
    return matches;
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
        final date = first.add(Duration(days: (week - 1) * 7 + day));
        if (matchesDay(date)) matches.add(date);
      }
    }
    return matches;
  }

  List<DateTime> datesIn(int year, int startMonth, DateTime start) {
    final matches = <DateTime>[];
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
        if (start.day <= last.day) {
          matches.add(start.copyWith(year: year, month: month));
        }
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
          matches.add(start.copyWith(year: year, month: month, day: day));
        }
      }
    }
    return matches;
  }
}
