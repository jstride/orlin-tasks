import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_duration.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:timezone/timezone.dart' as tz;

/// Validate and write the related VTODO properties together. In particular,
/// the zone for UNTIL comes from DTSTART, which can differ from DUE.
class CalendarSchedule {
  const CalendarSchedule._(
    this.start,
    this.due,
    this.rule,
    this.zones, {
    this.repairedTrigger,
  });

  final String? start;
  final String? due;
  final String? rule;
  final Map<String, tz.Location> zones;
  final String? repairedTrigger;

  /// Include the first occurrence even if the series began years ago.
  int zoneStartYear(DateTime now) {
    final line = start ?? due;
    final year = line == null
        ? now.year
        : int.parse(parseDateLine(line)!.value.substring(0, 4));
    return (year < now.year ? year : now.year) - 1;
  }

  factory CalendarSchedule.forTask(
    Task task,
    SourceCalendarParts source, {
    required tz.Location? deviceZone,
    bool advancing = false,
  }) {
    final seen = <String>{};
    ICalContentLine? sourceDue;
    String? sourceRule;
    for (final line in source.properties) {
      final field = parseContentLine(line);
      final name = field?.name;
      if (name == 'DUE') sourceDue = field;
      if (name == 'RRULE') sourceRule = field?.rawValue;
      if (name != null &&
          const {'DTSTART', 'DUE', 'RRULE'}.contains(name) &&
          !seen.add(name)) {
        throw _invalid;
      }
    }
    final rule = task.recurrenceRule;
    final repeating = rule != null && rule.isNotEmpty;
    final original = source.dtstartLine;
    var start = original;
    final prior = original == null ? null : _readDate(original);
    final deadline = task.dueAt?.toUtc();
    String? due;
    final zones = <String, tz.Location>{};
    if (deadline == null) {
      final chosen = task.repeatStartDate;
      if (repeating &&
          chosen != null &&
          (prior == null ||
              prior.kind == ICalDateKind.date && prior.value != _day(chosen))) {
        start = 'DTSTART;VALUE=DATE:${_day(chosen)}';
      }
    } else {
      if (deadline.year < 0 || deadline.year > 9999) throw _invalid;
      // Compare at exactly the precision being transmitted. An extra
      // millisecond on a deadline cannot separate two iCalendar timestamps.
      final instant = task.dueIsDateOnly
          ? DateTime.utc(deadline.year, deadline.month, deadline.day)
          : DateTime.utc(
              deadline.year,
              deadline.month,
              deadline.day,
              deadline.hour,
              deadline.minute,
              deadline.second,
            );
      final floatingZone = hasFloatingRepeat(source) ? deviceZone : null;
      final retained = _unchangedDue(
        sourceDue,
        instant,
        task.dueIsDateOnly,
        prior,
        source,
        floatingZone,
      );
      final pending = task.pendingRepeatStart;
      // A completion moves both instants, but each keeps its own calendar.
      // In particular, a nominal day before DUE follows the deadline's zone.
      final movingTimes =
          pending != null &&
          !task.dueIsDateOnly &&
          prior != null &&
          prior.kind.isAbsolute;
      final String? dueId;
      if (movingTimes) {
        // A trailing Z explicitly selects UTC. Only fall back to the
        // start's clock when the source has no absolute deadline.
        final utcDue = sourceDue?.rawValue.trim().endsWith('Z') ?? false;
        dueId = utcDue ? null : sourceDue?.parameter('TZID') ?? prior.tzid;
      } else if (retained != null) {
        dueId = retained.tzid;
      } else {
        dueId = _dueZone(
          instant,
          task.dueIsDateOnly,
          deviceZone,
          prior,
          source,
        )?.name;
      }
      final startId = movingTimes ? prior.tzid : dueId;
      for (final id in {dueId, startId}.nonNulls) {
        zones[id] = source.resolveZone(id) ?? (throw _invalid);
      }
      final startZone = zones[startId];
      final floating =
          !task.dueIsDateOnly &&
          (retained?.kind ?? prior?.kind) == ICalDateKind.floating;
      final clock = floating ? _localClock(instant, floatingZone) : instant;
      String property(String name, DateTime value) {
        if (task.dueIsDateOnly) return '$name;VALUE=DATE:${_day(value)}';
        final zoneId = name == 'DUE' ? dueId : startId;
        if (zoneId != null) {
          final location = zones[zoneId]!;
          final wall = wallClockIn(location, value);
          if (calendarInstant(location, wall) != value) throw _invalid;
          return '$name;TZID=${encodeICalendarParameter(zoneId)}:${formatFloatingDateTime(wall)}';
        }
        return '$name:${formatFloatingDateTime(value)}${floating ? '' : 'Z'}';
      }

      due = retained == null ? property('DUE', clock) : sourceDue!.line;
      final parts = rule?.toUpperCase().split(';');
      if (pending != null) {
        // A completion explicitly moved both dates. Keeping the older
        // DTSTART would increase the duration on every sync.
        final first = floating
            ? _localClock(pending, floatingZone)
            : pending.toUtc();
        if (!repeating || !first.isBefore(clock)) throw _invalid;
        // A floating repeat has no offset on the wire. Like a named zone,
        // its wall times must resolve back to the exact occurrence.
        if (floating &&
            floatingZone != null &&
            (calendarInstant(floatingZone, clock) != instant ||
                calendarInstant(floatingZone, first) != pending)) {
          throw _invalid;
        }
        start = property('DTSTART', first);
        if (_excludesStart(_readDate(start), parts, null)) {
          start = property(
            'DTSTART',
            _earlierStart(clock, task.dueIsDateOnly, startZone, parts),
          );
        }
      } else if (prior == null
          ? repeating
          : !_before(
                  prior,
                  clock,
                  task.dueIsDateOnly,
                  source,
                  unchanged:
                      !advancing &&
                      retained != null &&
                      sameRuleParts(rule, sourceRule),
                ) ||
                _excludesStart(
                  prior,
                  parts,
                  sourceDue == null ? null : sourceRule,
                )) {
        final first = _earlierStart(
          clock,
          task.dueIsDateOnly,
          startZone,
          parts,
        );
        start = property('DTSTART', first);
      }
    }
    // After travel a floating exception may land in a daylight-saving gap.
    // Never substitute the cached occurrence's deadline for the master DUE.
    if (prior?.kind == ICalDateKind.floating &&
        sourceRule != null &&
        sourceDue != null &&
        due != sourceDue.line &&
        hasOccurrenceReferences(source)) {
      throw _invalid;
    }
    final movingStart = advancing || (original != null && start != original);
    final equalDays =
        prior?.kind == ICalDateKind.date && prior!.value == sourceDue?.rawValue;
    if ((movingStart || equalDays) && hasOccurrenceReferences(source)) {
      // An exceptional series advances by adding exclusions, never by
      // moving its master. Only repair the original equal dates in place.
      if (!equalDays ||
          advancing ||
          task.pendingRepeatStart != null ||
          due != sourceDue?.line ||
          !sameRuleParts(rule, sourceRule)) {
        throw _invalid;
      }
      final first = repairedDailyStart(source, task.uid);
      if (start != 'DTSTART;VALUE=DATE:${_day(first)}') throw _invalid;
    }
    String? repairedTrigger;
    if (movingStart && _startAlarms(source).isNotEmpty) {
      if (!repeating ||
          sourceRule == null ||
          prior == null ||
          start == null ||
          sourceDue == null ||
          (task.pendingRepeatStart == null && due != sourceDue.line)) {
        throw _invalid;
      }
      repairedTrigger = _checkStartAlarm(
        task,
        source,
        prior,
        sourceDue,
        start,
        deviceZone,
      );
    }
    if (start == null) return CalendarSchedule._(null, due, null, zones);
    final actual = _readDate(start);
    // Accept the legacy bare day on read, but a DATE needs an explicit type.
    if (actual.kind == ICalDateKind.date &&
        parseContentLine(start)!.parameter('VALUE') == null) {
      start =
          '${start.substring(0, start.lastIndexOf(':'))};VALUE=DATE:${actual.value}';
    }
    final id = actual.tzid;
    final location = id == null ? null : source.resolveZone(id);
    if (id != null && location == null) throw _invalid;
    if (id != null && location != null) zones[id] = location;
    var normalized = repeating
        ? normalizeRuleUntil(rule, kind: actual.kind, zone: location)
        : null;
    // A first-of-month deadline has a start on the previous month's last
    // day. Pin that generated day explicitly or February may be skipped.
    // Existing imports keep their own recurrence semantics.
    if (normalized != null &&
        task.dueIsDateOnly &&
        deadline?.day == 1 &&
        ((sourceRule == null && prior == null) ||
            (advancing &&
                task.uid.startsWith('orlin-') &&
                source.calendarProperties.contains(
                  'PRODID:-//Orlin//Orlin Tasks//EN',
                ))) &&
        normalized.startsWith('FREQ=MONTHLY') &&
        !normalized.toUpperCase().contains(';BY') &&
        actual.value == _day(deadline!.subtract(const Duration(days: 1)))) {
      normalized = '$normalized;BYMONTHDAY=-1';
    }
    return CalendarSchedule._(
      start,
      due,
      normalized,
      zones,
      repairedTrigger: repairedTrigger,
    );
  }
}

const _invalid = FormatException('Unsafe task schedule.');

ICalDateLine _readDate(String line) {
  final date = parseDateLine(line);
  if (date == null ||
      parseCalendarFields(date.value) == null ||
      (date.kind == ICalDateKind.date) != (date.value.length == 8) ||
      (date.tzid != null) != (date.kind == ICalDateKind.zoned)) {
    throw _invalid;
  }
  final field = parseContentLine(line)!;
  if (field.hasRepeatedParameter('VALUE') ||
      field.hasRepeatedParameter('TZID')) {
    throw _invalid;
  }
  final type = field.parameter('VALUE')?.toUpperCase();
  if (type != null &&
      type != (date.kind == ICalDateKind.date ? 'DATE' : 'DATE-TIME')) {
    throw _invalid;
  }
  return date;
}

/// Keep parameters and clock form on unrelated edits. A changed value,
/// missing DATE declaration or incompatible start goes through the writer.
ICalDateLine? _unchangedDue(
  ICalContentLine? field,
  DateTime instant,
  bool dateOnly,
  ICalDateLine? start,
  SourceCalendarParts source,
  tz.Location? floatingZone,
) {
  if (field == null) return null;
  final date = _readDate(field.line);
  if (dateOnly != (date.kind == ICalDateKind.date) ||
      (dateOnly && field.parameter('VALUE') == null) ||
      (start != null &&
          start.kind != date.kind &&
          !(start.kind.isAbsolute && date.kind.isAbsolute))) {
    return null;
  }
  final wall = parseCalendarFields(date.value)!;
  if (date.kind == ICalDateKind.zoned) {
    final location = source.resolveZone(date.tzid!);
    if (location == null) throw _invalid;
    return importedCalendarInstant(location, wall) == instant ? date : null;
  }
  final clock = date.kind == ICalDateKind.floating
      ? _localClock(instant, floatingZone)
      : instant;
  return wall == clock ? date : null;
}

String _day(DateTime value) => formatFloatingDateTime(value).substring(0, 8);

DateTime _localClock(DateTime instant, tz.Location? zone) {
  if (zone != null) return wallClockIn(zone, instant);
  final local = instant.toLocal();
  return DateTime.utc(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
  );
}

// Choose a clock for a new or edited deadline. A retained or advanced
// deadline already has its own clock, independent of the start.
tz.Location? _dueZone(
  DateTime due,
  bool dateOnly,
  tz.Location? device,
  ICalDateLine? prior,
  SourceCalendarParts source,
) {
  if (dateOnly ||
      prior?.kind == ICalDateKind.utc ||
      prior?.kind == ICalDateKind.floating) {
    return null;
  }
  final named = prior?.kind == ICalDateKind.zoned;
  // A preserved VTIMEZONE can redefine even the device's IANA identifier.
  // Use the same definition the receiving client will see in the object.
  final id = device?.name ?? prior?.tzid;
  final zone = id == null ? null : source.resolveZone(id);
  if (zone != null && calendarInstant(zone, wallClockIn(zone, due)) == due) {
    return zone;
  }
  if (named) throw _invalid;
  return null;
}

const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

Set<String>? _weeklyDays(List<String>? parts) {
  if (parts == null || !parts.contains('FREQ=WEEKLY')) return null;
  final days = parts.where((p) => p.startsWith('BYDAY=')).firstOrNull;
  return days?.substring(6).split(',').toSet();
}

// A new deadline or weekday selection needs a matching first occurrence.
// Preserve imported starts on unrelated edits, including reordered weekdays.
bool _excludesStart(
  ICalDateLine start,
  List<String>? parts,
  String? priorRule,
) {
  final days = _weeklyDays(parts);
  if (days == null) return false;
  final wall = parseCalendarFields(start.value)!;
  if (days.contains(_weekdays[wall.weekday - 1])) return false;
  final prior = _weeklyDays(priorRule?.toUpperCase().split(';'));
  return prior == null ||
      days.length != prior.length ||
      !days.containsAll(prior);
}

bool _before(
  ICalDateLine start,
  DateTime due,
  bool dateOnly,
  SourceCalendarParts source, {
  required bool unchanged,
}) {
  if (dateOnly != (start.kind == ICalDateKind.date)) return false;
  final wall = parseCalendarFields(start.value)!;
  if (start.kind != ICalDateKind.zoned) return wall.isBefore(due);
  final zone = source.resolveZone(start.tzid!);
  if (zone == null) throw _invalid;
  final instant = calendarInstant(zone, wall);
  if (instant != null) return instant.isBefore(due);
  // Preserve an imported start in a missing hour only when its original
  // schedule is valid. Never move that start to repair or advance a series.
  if (unchanged && importedCalendarInstant(zone, wall).isBefore(due)) {
    return true;
  }
  throw _invalid;
}

// Keep the user's deadline. Move back one unit of wire precision, respecting
// the selected weekdays for simple weekly repeats, including midnight dues.
DateTime _earlierStart(
  DateTime due,
  bool dateOnly,
  tz.Location? zone,
  List<String>? parts,
) {
  final first = due.subtract(
    dateOnly ? const Duration(days: 1) : const Duration(seconds: 1),
  );
  if (first.year < 0) throw _invalid;
  if (parts == null) return first;
  // The simple picker has no way to infer the original occurrence for
  // advanced selectors. Do not create an anchor that contradicts them.
  final weekly = parts.contains('FREQ=WEEKLY');
  for (final part in parts.where((part) => part.startsWith('BY'))) {
    if (weekly && part.startsWith('BYDAY=')) continue;
    if (dateOnly && RegExp(r'^BY(HOUR|MINUTE|SECOND)=').hasMatch(part)) {
      continue;
    }
    throw _invalid;
  }
  if (!weekly) return first;
  DateTime clock(DateTime value) =>
      zone == null ? value : wallClockIn(zone, value);
  final dueDay = _weekdays[clock(due).weekday - 1];
  final selected = _weeklyDays(parts) ?? {dueDay};
  if (selected.any((day) => !_weekdays.contains(day))) throw _invalid;
  final wall = clock(first);
  // Keep an all-day task due on its selected weekdays. For example, on
  // a Mon/Fri rule, the Monday before Friday would shift every deadline.
  final matchDueDay = selected.contains(dueDay);
  for (var i = 0; i < 7; i++) {
    final candidate = wall.subtract(Duration(days: i));
    final day = _weekdays[candidate.weekday - 1];
    if (matchDueDay ? day != dueDay : !selected.contains(day)) continue;
    if (i == 0) return first;
    if (candidate.year < 0) throw _invalid;
    if (zone == null) return candidate;
    return calendarInstant(zone, candidate) ?? (throw _invalid);
  }
  throw _invalid;
}

/// Use the same clock when serialising a date edit and checking it on retry.
/// UTC devices write Z, but floating repeats still need a local wall clock.
tz.Location? calendarWriteZone(
  SourceCalendarParts source,
  String? zoneId, {
  void Function()? onUnknownZone,
}) {
  if (zoneId == null ||
      (zoneId == 'UTC' || zoneId == 'Etc/UTC') && !hasFloatingRepeat(source)) {
    return null;
  }
  final zone = resolveCalendarZone(zoneId);
  if (zone == null) onUnknownZone?.call();
  return zone;
}

/// Use the same device clock to read, advance and write floating series,
/// even if the host has changed zone since sync began.
bool hasFloatingRepeat(SourceCalendarParts source) {
  final start = source.dtstartLine;
  return start != null &&
      parseDateLine(start)?.kind == ICalDateKind.floating &&
      (source.properties.any(
            (line) => parseContentLine(line)?.name == 'RRULE',
          ) ||
          hasOccurrenceReferences(source));
}

Iterable<ICalContentLine> _startAlarms(SourceCalendarParts source) => source
    .children
    .expand(directAlarmTriggers)
    .where(
      (field) =>
          (field.hasRepeatedParameter('RELATED') ||
              field.parameter('RELATED')?.toUpperCase() != 'END') &&
          RegExp(r'^[+-]?P', caseSensitive: false).hasMatch(field.value),
    );

// A regular completion moves both anchors by the same elapsed time or
// number of calendar days. Keep the START trigger intact. For DATE values
// only the alarm uses the device zone, so compare the dates themselves.
String? _checkStartAlarm(
  Task task,
  SourceCalendarParts source,
  ICalDateLine start,
  ICalContentLine sourceDue,
  String writtenStart,
  tz.Location? deviceZone,
) {
  final due = _readDate(sourceDue.line);
  final deadline = task.dueAt;
  final trigger = _startAlarms(source).singleOrNull;
  if (task.dueIsDateOnly != (start.kind == ICalDateKind.date) ||
      start.kind != due.kind &&
          !(start.kind.isAbsolute && due.kind.isAbsolute) ||
      deadline == null ||
      trigger == null ||
      trigger.line != source.reminderTriggerLine ||
      !isValidRelativeTrigger(trigger) ||
      parseCalDavDuration(trigger.rawValue) == null ||
      source.properties.any(
        (line) => parseContentLine(line)?.name == 'DURATION',
      )) {
    throw _invalid;
  }
  if (!task.dueIsDateOnly &&
      start.kind == due.kind &&
      start.tzid == due.tzid &&
      start.value == due.value) {
    // Correct the imported DTSTART without shifting its original alarm.
    if (!RegExp(r'^[+-]?PT', caseSensitive: false).hasMatch(trigger.rawValue)) {
      throw _invalid;
    }
    return "${trigger.headerWithout('RELATED')};RELATED=END:${trigger.rawValue}";
  }

  OccurrenceClock clock(ICalDateLine date) =>
      OccurrenceClock.forSeries(source, deviceZone?.name, scheduledStart: date);
  final startClock = clock(start);
  final dueClock = clock(due);
  final originalStart = startClock.instant(
    startClock.read(parseContentLine(source.dtstartLine!)),
  );
  final originalDue = dueClock.instant(dueClock.read(sourceDue));
  final pending = task.pendingRepeatStart;
  final actual = startClock.instant(
    startClock.read(parseContentLine(writtenStart)),
  );
  // A deadline edit or a newly selected weekday can force the writer to
  // invent an earlier start. That is never an occurrence advance.
  if (!originalDue.isAfter(originalStart) ||
      actual != (pending ?? originalStart) ||
      pending != null && !pending.isAfter(originalStart) ||
      deadline.difference(actual) != originalDue.difference(originalStart)) {
    throw _invalid;
  }
  return null;
}
