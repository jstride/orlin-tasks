/// Reads a due date and time off the end of a quick-add title.
///
/// `Call Ada tomorrow 9am` becomes the title `Call Ada` due tomorrow at 09:00.
/// Pure Dart with no storage or UI: it is given `now` in the zone the person
/// sees and returns plain date parts, which [QuickAddDue.toStored] turns into
/// the value a task stores (the same shapes the Schedule picker produces).
///
/// Only a phrase that *ends* the text is read, so `Call the 5pm club` and
/// `Flight 9 Main St` keep their titles. English only.
library;

/// A time of day, used for the "tonight" shortcut.
final class QuickAddTime {
  const QuickAddTime(this.hour, this.minute);

  final int hour;
  final int minute;
}

/// The times `morning`, `afternoon` and `evening` (and `tonight`) mean: the
/// person's quick-set times from Tasks settings.
final class QuickAddTimes {
  const QuickAddTimes({
    this.morning = const QuickAddTime(9, 0),
    this.afternoon = const QuickAddTime(13, 0),
    this.evening = const QuickAddTime(18, 0),
  });

  final QuickAddTime morning;
  final QuickAddTime afternoon;
  final QuickAddTime evening;
}

/// A due date, with a time when one was typed.
final class QuickAddDue {
  const QuickAddDue({
    required this.year,
    required this.month,
    required this.day,
    this.hour,
    this.minute,
  });

  final int year;
  final int month;
  final int day;
  final int? hour;
  final int? minute;

  bool get hasTime => hour != null && minute != null;

  /// The value a task stores as its due date.
  ///
  /// Date-only is UTC midnight (what Today and the pickers read as "no time");
  /// a timed due is the device-zone wall time converted to UTC, exactly as the
  /// Schedule picker builds it.
  DateTime toStored() {
    if (!hasTime) return DateTime.utc(year, month, day);
    return DateTime(year, month, day, hour!, minute!).toUtc();
  }

  @override
  bool operator ==(Object other) =>
      other is QuickAddDue &&
      other.year == year &&
      other.month == month &&
      other.day == day &&
      other.hour == hour &&
      other.minute == minute;

  @override
  int get hashCode => Object.hash(year, month, day, hour, minute);

  @override
  String toString() => 'QuickAddDue($year-$month-$day $hour:$minute)';
}

/// The result of reading a quick-add string.
final class QuickAddParse {
  const QuickAddParse({required this.title, this.due});

  /// The title to save: the input minus the date/time phrase (or the trimmed
  /// input unchanged when nothing was read).
  final String title;

  /// The due date read from the end of the input, or null.
  final QuickAddDue? due;
}

const _leadInWords = {'at', 'on', 'by', 'due'};

const _weekdays = <String, int>{
  'monday': DateTime.monday,
  'mon': DateTime.monday,
  'tuesday': DateTime.tuesday,
  'tue': DateTime.tuesday,
  'tues': DateTime.tuesday,
  'wednesday': DateTime.wednesday,
  'wed': DateTime.wednesday,
  'weds': DateTime.wednesday,
  'thursday': DateTime.thursday,
  'thu': DateTime.thursday,
  'thur': DateTime.thursday,
  'thurs': DateTime.thursday,
  'friday': DateTime.friday,
  'fri': DateTime.friday,
  'saturday': DateTime.saturday,
  'sat': DateTime.saturday,
  'sunday': DateTime.sunday,
  'sun': DateTime.sunday,
};

const _months = <String, int>{
  'jan': 1,
  'january': 1,
  'feb': 2,
  'february': 2,
  'mar': 3,
  'march': 3,
  'apr': 4,
  'april': 4,
  'may': 5,
  'jun': 6,
  'june': 6,
  'jul': 7,
  'july': 7,
  'aug': 8,
  'august': 8,
  'sep': 9,
  'sept': 9,
  'september': 9,
  'oct': 10,
  'october': 10,
  'nov': 11,
  'november': 11,
  'dec': 12,
  'december': 12,
};

/// The longest phrase tried, in tokens (`in 3 days at 5:30 pm` is 6 before
/// `5:30 pm` is merged into one).
const _maxPhraseTokens = 6;

/// The largest count read after `in` (`in 999 days`); anything bigger is
/// almost certainly not a due date.
const _maxRelativeCount = 999;

final _wordsPattern = RegExp(r'\S+');
final _hourOnlyPattern = RegExp(r'^\d{1,2}([:.]\d{2})?$');
final _twelveHourPattern = RegExp(r'^(\d{1,2})(?:[:.](\d{2}))?(am|pm)$');
final _twentyFourHourPattern = RegExp(r'^(\d{1,2})[:.](\d{2})$');
final _dayOfMonthPattern = RegExp(r'^(\d{1,2})(?:st|nd|rd|th)?$');
final _countPattern = RegExp(r'^\d{1,3}$');

/// Reads a trailing due date/time from [input].
///
/// [now] is the current moment in the zone the person sees. [times] are the
/// quick-set times that `morning`, `afternoon`, `evening` and `tonight` mean.
QuickAddParse parseQuickAdd(
  String input, {
  required DateTime now,
  QuickAddTimes times = const QuickAddTimes(),
}) {
  final trimmed = input.trim();
  final tokens = _tokenize(trimmed);
  final unchanged = QuickAddParse(title: trimmed);

  // Longest phrase first, so `tomorrow 9am` wins over `9am` alone.
  final longest = tokens.length < _maxPhraseTokens
      ? tokens.length
      : _maxPhraseTokens;
  for (var length = longest; length >= 1; length--) {
    final start = tokens.length - length;
    final due = _readPhrase(
      tokens.sublist(start).map((token) => token.text).toList(),
      now: now,
      times: times,
    );
    if (due == null) continue;

    var titleEnd = tokens[start].start;
    if (start > 0 && _leadInWords.contains(tokens[start - 1].text)) {
      titleEnd = tokens[start - 1].start;
    }
    final title = trimmed
        .substring(0, titleEnd)
        .replaceFirst(RegExp(r'[\s,\-–—]+$'), '');
    // `tomorrow` on its own is a title, not an empty task with a date.
    if (title.isEmpty) return unchanged;
    return QuickAddParse(title: title, due: due);
  }
  return unchanged;
}

final class _Token {
  const _Token(this.text, this.start);

  /// Lower-cased.
  final String text;
  final int start;
}

/// Splits on whitespace, gluing `9` + `am` / `pm` into `9am`.
List<_Token> _tokenize(String value) {
  final tokens = [
    for (final match in _wordsPattern.allMatches(value))
      _Token(match.group(0)!.toLowerCase(), match.start),
  ];
  final merged = <_Token>[];
  for (final token in tokens) {
    final previous = merged.lastOrNull;
    if ((token.text == 'am' || token.text == 'pm') &&
        previous != null &&
        _hourOnlyPattern.hasMatch(previous.text)) {
      merged[merged.length - 1] = _Token(
        '${previous.text}${token.text}',
        previous.start,
      );
    } else {
      merged.add(token);
    }
  }
  return merged;
}

typedef _Clock = ({int hour, int minute});

QuickAddDue? _readPhrase(
  List<String> words, {
  required DateTime now,
  required QuickAddTimes times,
}) {
  final whole = _readWholePhrase(words, now: now, times: times);
  if (whole != null) return whole;

  DateTime? date;
  _Clock? time;
  // `morning` / `afternoon` / `evening` mean something only beside a day.
  var timeIsDayPart = false;
  // Order is `<date> [at] <time>` or `<time> [on] <date>`; each part at most
  // once.
  var index = 0;
  var sawTimeFirst = false;
  while (index < words.length) {
    final word = words[index];
    final parsedDate = _readDate(words, index, now);
    if (parsedDate != null) {
      if (date != null) return null;
      date = parsedDate.date;
      index += parsedDate.consumed;
      continue;
    }
    final dayPart = _readDayPart(word, times);
    final parsedTime = dayPart ?? _readTime(word);
    if (parsedTime != null) {
      if (time != null) return null;
      time = parsedTime;
      timeIsDayPart = dayPart != null;
      sawTimeFirst = date == null;
      index++;
      continue;
    }
    // A joining word is only valid between the two parts.
    final isJoiner =
        (word == 'at' && date != null && time == null) ||
        (word == 'on' && time != null && date == null && sawTimeFirst);
    if (isJoiner && index + 1 < words.length) {
      index++;
      continue;
    }
    return null;
  }

  if (date == null && time == null) return null;
  if (date != null) return _dueOn(date, time);
  if (timeIsDayPart) return null;

  // Time only: the next time that clock reading occurs.
  final today = _today(now);
  // Built in the same kind as `now` (UTC or local) so the comparison is of
  // wall-clock readings in the zone the person sees.
  final candidate = now.isUtc
      ? DateTime.utc(
          today.year,
          today.month,
          today.day,
          time!.hour,
          time.minute,
        )
      : DateTime(today.year, today.month, today.day, time!.hour, time.minute);
  return _dueOn(candidate.isAfter(now) ? today : _addDays(today, 1), time);
}

/// Phrases that are a complete due on their own and combine with nothing else.
QuickAddDue? _readWholePhrase(
  List<String> words, {
  required DateTime now,
  required QuickAddTimes times,
}) {
  final today = _today(now);
  if (words.length == 1 && words.single == 'tonight') {
    return _dueOn(today, _clock(times.evening));
  }
  // `this morning` — today, at that quick-set time, even if it has passed.
  if (words.length == 2 && words[0] == 'this') {
    final dayPart = _readDayPart(words[1], times);
    return dayPart == null ? null : _dueOn(today, dayPart);
  }
  // `in 2 hours`, `in 90 minutes` — that long from now.
  if (words.length == 3 && words[0] == 'in') {
    final count = _readCount(words[1]);
    final minutes = switch (words[2]) {
      'minute' || 'minutes' || 'min' || 'mins' => 1,
      'hour' || 'hours' || 'hr' || 'hrs' || 'h' => 60,
      _ => null,
    };
    if (count == null || minutes == null) return null;
    final later = now.add(Duration(minutes: count * minutes));
    // The minute it lands on; a due at exactly 00:00 can't be a timed one.
    final midnight = later.hour == 0 && later.minute == 0;
    return QuickAddDue(
      year: later.year,
      month: later.month,
      day: later.day,
      hour: later.hour,
      minute: midnight ? 1 : later.minute,
    );
  }
  return null;
}

({DateTime date, int consumed})? _readDate(
  List<String> words,
  int index,
  DateTime now,
) {
  final today = _today(now);
  final word = words[index];
  switch (word) {
    case 'today':
      return (date: today, consumed: 1);
    case 'tomorrow' || 'tmrw':
      return (date: _addDays(today, 1), consumed: 1);
    case 'next' when index + 1 < words.length:
      final weekday = _weekdays[words[index + 1]];
      if (weekday == null) return null;
      return (date: _nextWeekday(today, weekday), consumed: 2);
    case 'in' when index + 2 < words.length:
      // `in 3 days`, `in 2 weeks` (hours and minutes are a whole phrase).
      final count = _readCount(words[index + 1]);
      final days = switch (words[index + 2]) {
        'day' || 'days' || 'd' => 1,
        'week' || 'weeks' || 'wk' || 'wks' || 'w' => 7,
        _ => null,
      };
      if (count == null || days == null) return null;
      return (date: _addDays(today, count * days), consumed: 3);
  }
  final weekday = _weekdays[word];
  if (weekday != null) {
    return (date: _nextWeekday(today, weekday), consumed: 1);
  }
  return _readMonthDay(words, index, today);
}

/// `20 nov`, `20th november`, `nov 20`: the next time that date comes round
/// (today counts). An impossible date (`30 feb`) is not read.
({DateTime date, int consumed})? _readMonthDay(
  List<String> words,
  int index,
  DateTime today,
) {
  if (index + 1 >= words.length) return null;
  final first = words[index];
  final second = words[index + 1];
  final int? month;
  final int? day;
  if (_months[second] != null) {
    month = _months[second];
    day = _readDayOfMonth(first);
  } else if (_months[first] != null) {
    month = _months[first];
    day = _readDayOfMonth(second);
  } else {
    return null;
  }
  if (month == null || day == null) return null;

  // A few years ahead covers 29 February.
  for (var year = today.year; year <= today.year + 4; year++) {
    final candidate = DateTime(year, month, day);
    if (candidate.month != month || candidate.day != day) continue;
    if (candidate.isBefore(today)) continue;
    return (date: candidate, consumed: 2);
  }
  return null;
}

int? _readDayOfMonth(String word) {
  final match = _dayOfMonthPattern.firstMatch(word);
  if (match == null) return null;
  final day = int.parse(match.group(1)!);
  return day >= 1 && day <= 31 ? day : null;
}

/// A whole number from 1 to [_maxRelativeCount], or `a` / `an` for one.
int? _readCount(String word) {
  if (word == 'a' || word == 'an') return 1;
  if (!_countPattern.hasMatch(word)) return null;
  final count = int.parse(word);
  return count >= 1 && count <= _maxRelativeCount ? count : null;
}

/// `morning` / `afternoon` / `evening` as the person's quick-set times. Not
/// read if that time is exactly 00:00 (see [_readTime]).
_Clock? _readDayPart(String word, QuickAddTimes times) {
  final time = switch (word) {
    'morning' => times.morning,
    'afternoon' => times.afternoon,
    'evening' => times.evening,
    _ => null,
  };
  if (time == null || (time.hour == 0 && time.minute == 0)) return null;
  return _clock(time);
}

_Clock _clock(QuickAddTime time) => (hour: time.hour, minute: time.minute);

/// Reads one time token. Exactly 00:00 is not read: the app treats a due at
/// midnight as date-only, so it could not be stored as a time.
_Clock? _readTime(String word) {
  if (word == 'noon') return (hour: 12, minute: 0);

  final twelve = _twelveHourPattern.firstMatch(word);
  if (twelve != null) {
    final hour = int.parse(twelve.group(1)!);
    final minute = int.tryParse(twelve.group(2) ?? '0')!;
    if (hour < 1 || hour > 12 || minute > 59) return null;
    final pm = twelve.group(3) == 'pm';
    final hour24 = hour % 12 + (pm ? 12 : 0);
    if (hour24 == 0 && minute == 0) return null;
    return (hour: hour24, minute: minute);
  }

  final twentyFour = _twentyFourHourPattern.firstMatch(word);
  if (twentyFour != null) {
    final hour = int.parse(twentyFour.group(1)!);
    final minute = int.parse(twentyFour.group(2)!);
    if (hour > 23 || minute > 59) return null;
    if (hour == 0 && minute == 0) return null;
    return (hour: hour, minute: minute);
  }
  return null;
}

DateTime _today(DateTime now) => DateTime(now.year, now.month, now.day);

DateTime _addDays(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

/// The next [weekday] strictly after [today] (a week on, if it is that day).
DateTime _nextWeekday(DateTime today, int weekday) {
  final ahead = (weekday - today.weekday + 7) % 7;
  return _addDays(today, ahead == 0 ? 7 : ahead);
}

QuickAddDue _dueOn(DateTime date, _Clock? time) {
  return QuickAddDue(
    year: date.year,
    month: date.month,
    day: date.day,
    hour: time?.hour,
    minute: time?.minute,
  );
}
