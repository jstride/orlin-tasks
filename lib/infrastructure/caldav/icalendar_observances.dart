part of 'icalendar_rules.dart';

const _badZone = FormatException('Unsupported or ambiguous VTIMEZONE.');

// Orlin emits a baseline followed by changes in chronological order. Match
// the entire component, including TZNAME and any extensions, before assuming
// a named zone can safely stand in for it.
int? _firstChangeYear(List<String> lines) {
  final change = lines
      .where((line) => line.startsWith('DTSTART:'))
      .skip(1)
      .firstOrNull;
  return change == null ? null : parseCalendarFields(change.substring(8))?.year;
}

bool isGeneratedCalendarZone(String id, List<String> lines) {
  final known = resolveCalendarZone(id);
  if (known == null) return false;
  final expected = buildVTimezoneLines(
    known,
    tzid: id,
    fromYear: _firstChangeYear(lines) ?? 2037,
  );
  return expected.join('\n') == lines.join('\n');
}

/// A single STANDARD onset can describe the last historical clock change
/// instead of a synthetic baseline. Only compare the resulting fixed offset
/// once that change is past. Never infer equivalence from one sample of a
/// seasonal zone or an unrecognised rule.
Duration? fixedCalendarOffsetSince(
  SourceCalendarParts source,
  String id,
  DateTime since,
) {
  final definition = source.timezones.where((z) => z.tzid == id).singleOrNull;
  if (definition == null) return null;
  final zone = _CalendarComponent.parse(definition.lines).single;
  final standard = zone.children.singleOrNull;
  if (zone.properties.length != 1 ||
      standard == null ||
      standard.name != 'STANDARD' ||
      standard.children.isNotEmpty ||
      standard.properties.any(
        (line) => !const {
          'DTSTART',
          'TZOFFSETFROM',
          'TZOFFSETTO',
          'TZNAME',
        }.contains(parseContentLine(line)?.name),
      )) {
    return null;
  }
  final location = source.resolveZone(id);
  if (location == null) return null;
  final onset = location.transitionAt.singleOrNull;
  final at = since.millisecondsSinceEpoch;
  if (onset == null || onset >= at) return null;
  return location.timeZone(at).offset;
}

/// Extend only Orlin's exact former transition table. Single observations
/// cannot establish provenance, even if their TZID is a familiar name.
List<String> _extendLegacyTable(String id, List<String> lines) {
  if (lines.any((line) => line.startsWith('RRULE:'))) return lines;
  final year = _firstChangeYear(lines);
  if (year == null || year > 2037) return lines;
  final known = resolveCalendarZone(id);
  if (known == null) return lines;
  final old = buildVTimezoneLines(
    known,
    tzid: id,
    fromYear: year,
    toYear: 2037,
  );
  if (old.join('\n') != lines.join('\n')) return lines;
  final extended = buildVTimezoneLines(known, tzid: id, fromYear: year);
  return extended.any((line) => line.startsWith('RRULE:')) ? extended : lines;
}

/// Build the transition table from the calendar's own STANDARD and DAYLIGHT
/// components. DTSTART and RDATE are local readings *before* the change
/// (RFC 5545 §3.6.5). TZURL is metadata only and is never fetched.
tz.Location _embeddedZone(String id, List<String> lines) {
  final zone = _CalendarComponent.parse(lines).single;
  if (zone.propertyLines('TZID').length != 1) throw _badZone;
  final onsets = <int, int>{};
  final rules = <_AnnualChange>[];
  final periods = <tz.TimeZone>[tz.TimeZone.UTC];
  int? earliest;
  for (final child in zone.children) {
    if (child.name != 'STANDARD' && child.name != 'DAYLIGHT') continue;
    ICalContentLine? field(String name) {
      final values = child.propertyLines(name);
      if (values.isEmpty) return null;
      final line = values.singleOrNull;
      if (line == null) throw _badZone;
      return parseContentLine(line) ?? (throw _badZone);
    }

    final from = _offset(field('TZOFFSETFROM')?.rawValue);
    final to = _offset(field('TZOFFSETTO')?.rawValue);
    final first = field('DTSTART') ?? (throw _badZone);
    final start = _localOnset(first, first.rawValue);
    final daylight = child.name == 'DAYLIGHT';
    final index = periods.length;
    periods.add(tz.TimeZone(to, isDst: daylight, abbreviation: child.name));

    void add(DateTime wall) {
      final at = wall.subtract(from).millisecondsSinceEpoch;
      final existing = onsets[at];
      if (existing != null && periods[existing].offset != to) throw _badZone;
      onsets[at] = index;
      if (earliest == null || at < earliest!) {
        earliest = at;
        // The timezone library uses the unreferenced first period for
        // instants preceding the earliest transition.
        periods[0] = tz.TimeZone(from, isDst: false, abbreviation: id);
      }
    }

    add(start);
    for (final line in child.propertyLines('RDATE')) {
      final dates = parseContentLine(line) ?? (throw _badZone);
      for (final raw in dates.rawValue.split(',')) {
        add(_localOnset(dates, raw));
      }
    }
    final rule = field('RRULE');
    if (rule != null) {
      final change = _AnnualChange(start, from, index, rule.rawValue);
      final count = change.occurrences;
      if (count == null) {
        rules.add(change);
      } else {
        // COUNT includes DTSTART. Expand a finite count just once, avoiding
        // a scan from the origin on every offset lookup.
        for (final instant in change.following(start.year).take(count - 1)) {
          add(instant.add(from));
        }
      }
    }
  }
  if (onsets.isEmpty) throw _badZone;
  final times = onsets.keys.toList()..sort();
  final indices = [for (final time in times) onsets[time]!];
  if (rules.isEmpty) return tz.Location(id, times, indices, periods);
  return _RecurringZone(id, times, indices, periods, rules);
}

DateTime _localOnset(ICalContentLine field, String raw) {
  if (raw.length != 15 ||
      field.parameter('TZID') != null ||
      field.hasRepeatedParameter('VALUE') ||
      (field.parameter('VALUE') ?? 'DATE-TIME').toUpperCase() != 'DATE-TIME') {
    throw _badZone;
  }
  return parseCalendarFields(raw) ?? (throw _badZone);
}

Duration _offset(String? raw) {
  if (raw == null || !RegExp(r'^[+-]\d{4}(\d{2})?$').hasMatch(raw)) {
    throw _badZone;
  }
  final hours = int.parse(raw.substring(1, 3));
  final minutes = int.parse(raw.substring(3, 5));
  final seconds = raw.length == 7 ? int.parse(raw.substring(5)) : 0;
  if (hours > 23 || minutes > 59 || seconds > 59) throw _badZone;
  final result = Duration(hours: hours, minutes: minutes, seconds: seconds);
  if (raw.startsWith('-') && result == Duration.zero) throw _badZone;
  return raw.startsWith('-') ? -result : result;
}

/// Compare explicit onsets with the annual changes surrounding the requested
/// instant. An indefinite rule never needs an unbounded transition table.
class _RecurringZone extends tz.Location {
  _RecurringZone(
    super.name,
    super.transitionAt,
    super.transitionZone,
    super.zones,
    this.rules,
  );

  final List<_AnnualChange> rules;

  @override
  tz.TzInstant lookupTimeZone(int millisecondsSinceEpoch) {
    final explicit = super.lookupTimeZone(millisecondsSinceEpoch);
    var start = explicit.start;
    var end = explicit.end;
    var period = explicit.timeZone;
    for (final rule in rules) {
      for (final at in rule.near(millisecondsSinceEpoch)) {
        if (at > millisecondsSinceEpoch) {
          if (at < end) end = at;
        } else if (at >= start) {
          final next = zones[rule.index];
          if (at == start && period.offset != next.offset) throw _badZone;
          start = at;
          period = next;
        }
      }
    }
    return tz.TzInstant(period, start, end);
  }
}

const _week = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

/// Annual civil-time rules. Reject filters we cannot honour instead of
/// interpreting just the DTSTART and freezing its offset indefinitely.
class _AnnualChange {
  _AnnualChange(this.start, this.from, this.index, String raw) {
    final parts = <String, String>{};
    for (final part in raw.toUpperCase().split(';')) {
      final pair = part.split('=');
      if (pair.length != 2 || parts.containsKey(pair.first)) throw _badZone;
      parts[pair.first] = pair.last;
    }
    if (parts.remove('FREQ') != 'YEARLY') throw _badZone;
    int number(String raw, int limit, {bool signed = false}) {
      final n = int.tryParse(raw, radix: 10);
      if (n == null || n == 0 || (!signed && n < 0) || n.abs() > limit) {
        throw _badZone;
      }
      return n;
    }

    interval = number(parts.remove('INTERVAL') ?? '1', 9999);
    final last = parts.remove('UNTIL');
    if (last != null) {
      if (last.length != 16 || !last.endsWith('Z')) throw _badZone;
      until = parseCalendarFields(last) ?? (throw _badZone);
    }
    final count = parts.remove('COUNT');
    if (count != null) {
      if (until != null) throw _badZone;
      occurrences = number(count, 9999);
    }
    final byYear = parts.remove('BYYEARDAY');
    final byMonth = parts.remove('BYMONTH');
    final byDate = parts.remove('BYMONTHDAY');
    if (byYear != null && (byMonth != null || byDate != null)) throw _badZone;
    if (byDate != null && byMonth == null) throw _badZone;
    month = byYear == null ? number(byMonth ?? start.month.toString(), 12) : 1;
    final days = byYear ?? byDate;
    if (days != null) {
      final limit = byYear == null ? 31 : 366;
      dayNumbers = days
          .split(',')
          .map((d) => number(d, limit, signed: true))
          .toSet();
    }
    wholeYear = byYear != null;
    final byDay = parts.remove('BYDAY');
    if (byDay != null) {
      final match = RegExp(r'^([+-]?\d{1,2})?([A-Z]{2})$').firstMatch(byDay);
      if (match == null) throw _badZone;
      weekday = _week.indexOf(match[2]!) + 1;
      if (weekday == 0 || (byMonth == null && byYear == null)) throw _badZone;
      if (match[1] != null) {
        ordinal = number(match[1]!, wholeYear ? 53 : 5, signed: true);
      }
    }
    final pos = parts.remove('BYSETPOS');
    if (pos != null) position = number(pos, 366, signed: true);
    final wkst = parts.remove('WKST');
    if (wkst != null && !_week.contains(wkst)) throw _badZone;
    if (parts.isNotEmpty) throw _badZone;
  }

  final DateTime start;
  final Duration from;
  final int index;
  late final int interval;
  late final int month;
  late final bool wholeYear;
  DateTime? until;
  int? occurrences;
  Set<int>? dayNumbers;
  int? weekday;
  int? ordinal;
  int? position;

  List<DateTime> _dates(int year) {
    final length =
        DateTime.utc(
          year,
          wholeYear ? 13 : month + 1,
          0,
        ).difference(DateTime.utc(year, month)).inDays +
        1;
    final numbers = dayNumbers;
    final days = numbers != null
        ? [for (final n in numbers) n > 0 ? n : length + n + 1]
        : weekday == null
        ? [start.day]
        : [for (var i = 1; i <= length; i++) i];
    final dates = <DateTime>[];
    for (final day in days.toSet().toList()..sort()) {
      if (day < 1 || day > length) continue;
      final date = DateTime.utc(
        year,
        month,
        day,
        start.hour,
        start.minute,
        start.second,
      );
      if (weekday != null && date.weekday != weekday) continue;
      final n = ordinal;
      if (n != null &&
          (n > 0 ? 1 + (day - 1) ~/ 7 : -1 - (length - day) ~/ 7) != n) {
        continue;
      }
      dates.add(date.subtract(from));
    }
    final pos = position;
    if (pos == null) return dates;
    final i = pos < 0 ? dates.length + pos : pos - 1;
    return i < 0 || i >= dates.length ? [] : [dates[i]];
  }

  // Even a sparse or impossible rule repeats its Gregorian date pattern
  // within 400 intervals. Never search indefinitely for another transition.
  Iterable<DateTime> following(int year) sync* {
    final first = start.subtract(from);
    final bound = until;
    var empty = 0;
    for (; year <= 9999 && empty <= 400; year += interval) {
      if (bound != null && year > bound.year + 1) return;
      empty++;
      for (final date in _dates(year)) {
        if (!date.isAfter(first)) continue;
        if (bound != null && date.isAfter(bound)) return;
        empty = 0;
        yield date;
      }
    }
  }

  Iterable<int> near(int instant) sync* {
    final first = start.subtract(from);
    if (instant < first.millisecondsSinceEpoch) return;
    final clock = DateTime.fromMillisecondsSinceEpoch(instant, isUtc: true);
    final bound = until;
    final limit = bound != null && clock.isAfter(bound) ? bound : clock;
    if (limit.isBefore(first)) return;
    final year = limit.add(from).year.clamp(start.year, 9999);
    final target = year - (year - start.year) % interval;
    if (bound == null || clock.isBefore(bound)) {
      final next = following(target)
          .where((date) => date.isAfter(clock))
          .firstOrNull;
      if (next != null) yield next.millisecondsSinceEpoch;
    }
    for (var i = 0; i <= 400; i++) {
      final candidate = target - i * interval;
      if (candidate < start.year) return;
      for (final date in _dates(candidate).reversed) {
        if (!date.isAfter(first)) return;
        if (!date.isAfter(limit)) {
          yield date.millisecondsSinceEpoch;
          return;
        }
      }
    }
  }
}
