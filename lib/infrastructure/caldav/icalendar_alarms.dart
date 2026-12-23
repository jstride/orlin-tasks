part of 'caldav_discovery_service.dart';

/// Resolve the same alarm as a fresh sync. Only the cache upgrade needs the
/// former selection rule, to distinguish stale values from local edits.
DateTime? calDavReminderFromSource(
  SourceCalendarParts source, {
  bool legacy = false,
  Duration dayShift = Duration.zero,
}) {
  final properties = _parseTaskProperties(source);
  if (legacy) {
    // Previously even a stray trigger on the VTODO was eligible, followed
    // by the first TRIGGER in each direct alarm, regardless of its ACTION.
    for (final line in source.properties) {
      final property = parseContentLine(line);
      if (property?.name == 'TRIGGER') properties['TRIGGER'] = property!;
    }
    for (final child in source.children) {
      final trigger = directAlarmTriggers(child).firstOrNull;
      if (trigger != null) properties['TRIGGER'] = trigger;
    }
  }
  final instant = _parseCalDavReminderAt(properties, legacy: legacy);
  final trigger = properties['TRIGGER'];
  if (instant != null &&
      dayShift != Duration.zero &&
      trigger != null &&
      parseCalDavDuration(trigger.value) != null) {
    return instant.add(dayShift);
  }
  return instant;
}

/// Whether re-reading this cached object can recover a relative reminder.
/// Uses the same unfolded properties and resolver as remote task parsing.
bool hasResolvableCalDavRelativeReminder(
  String calendarData, {
  int? todoIndex,
}) {
  try {
    final source = SourceCalendarParts.parse(
      calendarData,
      todoIndex: todoIndex,
    );
    final properties = _parseTaskProperties(source);
    final trigger = properties['TRIGGER'];
    return trigger != null &&
        parseCalDavDuration(trigger.value) != null &&
        _parseCalDavReminderAt(properties) != null;
  } on FormatException {
    return false;
  }
}

DateTime? _parseCalDavReminderAt(
  Map<String, ICalContentLine> properties, {
  bool legacy = false,
}) {
  final trigger = properties['TRIGGER'];
  if (trigger == null) {
    return null;
  }

  final absoluteTrigger = _parseCalDavICalendarDate(trigger);
  if (absoluteTrigger != null) {
    return absoluteTrigger;
  }

  final offset = parseCalDavDuration(trigger.value);
  if (offset == null || (!legacy && !_validRelativeTrigger(trigger))) {
    return null;
  }

  final relatedToEnd = trigger.parameter('RELATED')?.toUpperCase() == 'END';
  var anchorProperty = properties[relatedToEnd ? 'DUE' : 'DTSTART'];
  var anchor = _parseCalDavICalendarDate(
    properties[relatedToEnd ? 'DUE' : 'DTSTART'],
  );
  if (relatedToEnd && anchor == null && properties['DUE'] == null) {
    final start = _parseCalDavICalendarDate(properties['DTSTART']);
    final durationValue = properties['DURATION']?.value;
    final duration = durationValue == null
        ? null
        : parseCalDavDuration(durationValue);
    if (start != null && duration != null && !duration.isNegative) {
      anchorProperty = properties['DTSTART'];
      anchor = _addCalDavDuration(
        start,
        duration,
        durationValue!,
        anchorProperty,
      );
    }
  }
  return anchor == null
      ? null
      : _addCalDavDuration(anchor, offset, trigger.value, anchorProperty);
}

DateTime? _addCalDavDuration(
  DateTime anchor,
  Duration offset,
  String value,
  ICalContentLine? anchorProperty,
) {
  try {
    // RFC 5545 days/weeks are nominal calendar units, not always 24 hours.
    final match = RegExp(
      r'^([+-])?P(?:(\d+)W|(?:(\d+)D)?)',
      caseSensitive: false,
    ).firstMatch(value);
    final days = match == null
        ? 0
        : ((int.tryParse(match[2] ?? '0') ?? 0) * 7 +
                  (int.tryParse(match[3] ?? '0') ?? 0)) *
              (match[1] == '-' ? -1 : 1);
    if (days == 0) return anchor.add(offset);
    final zone = anchorProperty?.parameter('TZID');
    DateTime shifted;
    if (zone != null && zone.isNotEmpty) {
      final location = resolveCalendarZone(zone);
      if (location == null) return null;
      final local = tz.TZDateTime.from(anchor, location);
      shifted = tz.TZDateTime(
        location,
        local.year,
        local.month,
        local.day + days,
        local.hour,
        local.minute,
        local.second,
        local.millisecond,
        local.microsecond,
      ).toUtc();
    } else if (anchorProperty?.value.endsWith('Z') == false &&
        anchorProperty!.value.length > 8) {
      final local = anchor.toLocal();
      shifted = DateTime(
        local.year,
        local.month,
        local.day + days,
        local.hour,
        local.minute,
        local.second,
        local.millisecond,
        local.microsecond,
      ).toUtc();
    } else {
      shifted = anchor.add(Duration(days: days));
    }
    final result = shifted.add(offset - Duration(days: days));
    return DateTime.fromMicrosecondsSinceEpoch(
      result.microsecondsSinceEpoch,
      isUtc: true,
    );
  } on tz.LocationNotFoundException {
    return null;
  } on ArgumentError {
    // Out-of-range remote alarms must not abort the collection refresh.
    return null;
  }
}

bool _validRelativeTrigger(ICalContentLine trigger) =>
    !trigger.hasRepeatedParameter('RELATED') &&
    !trigger.hasRepeatedParameter('VALUE') &&
    trigger.parameter('TZID') == null &&
    (trigger.parameter('VALUE') ?? 'DURATION').toUpperCase() == 'DURATION' &&
    const {
      'START',
      'END',
    }.contains((trigger.parameter('RELATED') ?? 'START').toUpperCase());

const _unresolvedAlarm = FormatException('Unresolved task alarm.');

/// A relative alarm belongs to its immediate VTODO, even for an action
/// Orlin cannot perform. Validate against the dates that will be written.
extension _AlarmWriter on HttpCalDavDiscoveryService {
  List<String> _childComponentLines(
    Task task,
    SourceCalendarParts source,
    Map<String, ICalContentLine> original,
    CalendarSchedule schedule,
  ) {
    final dates = <String, ICalContentLine>{
      if (schedule.start case final line?) 'DTSTART': parseContentLine(line)!,
      if (schedule.due case final line?)
        'DUE': parseContentLine(line)!
      else
        'DURATION': ?original['DURATION'],
    };
    final reminder = task.reminderAt;
    final previous = _parseCalDavReminderAt(original);
    final lines = <String>[];
    for (final (index, child) in source.children.indexed) {
      final triggers = directAlarmTriggers(child);
      if (triggers.isEmpty) {
        lines.addAll(child);
        continue;
      }
      if (triggers.length != 1) throw _unresolvedAlarm;
      final selected = index == source.reminderChildIndex;
      if (selected && reminder == null && previous != null) continue;

      final trigger = triggers.single;
      final candidate = selected && schedule.repairedTrigger != null
          ? parseContentLine(schedule.repairedTrigger!)!
          : trigger;
      final relative = _isRelative(candidate);
      if (relative &&
          (!_validRelativeTrigger(candidate) ||
              parseCalDavDuration(candidate.rawValue) == null)) {
        throw _unresolvedAlarm;
      }
      final next = _parseCalDavReminderAt({...dates, 'TRIGGER': candidate});
      String replacement = candidate.line;
      if (selected && reminder != null && !_sameInstant(reminder, next)) {
        // A deliberate change supersedes the old reminder. An unchanged
        // clock time can also need a new offset when only DUE changed.
        if (!_sameInstant(reminder, previous)) {
          lines.addAll(_reminderAlarm(task, reminder));
          continue;
        }
        if (next != null) replacement = _reminderTrigger(task, reminder);
      }
      if (relative && next == null) {
        // An absolute trigger fires only once. Never turn a series alarm
        // into a single alert, or infer a missing START from the deadline.
        if (schedule.rule != null || _hasAnchor(candidate, dates)) {
          throw _unresolvedAlarm;
        }
        final instant = _originalAlarmInstant(candidate, original);
        replacement = _absoluteTrigger(candidate, instant);
      } else if (selected &&
          !relative &&
          reminder != null &&
          !candidate.rawValue.endsWith('Z')) {
        replacement = _absoluteTrigger(candidate, reminder);
      }
      lines.addAll(_replaceDirectTrigger(child, trigger.line, replacement));
    }
    if (source.reminderChildIndex < 0 && reminder != null) {
      lines.addAll(_reminderAlarm(task, reminder));
    }
    return lines;
  }

  String _absoluteTrigger(ICalContentLine trigger, DateTime instant) {
    if (instant.year < 0 || instant.year > 9999) throw _unresolvedAlarm;
    final header = trigger.headerWithoutParameters(const {
      'VALUE',
      'RELATED',
      'TZID',
    });
    return '$header;VALUE=DATE-TIME:${_formatICalendarDateTime(instant)}';
  }
}

bool _isRelative(ICalContentLine field) =>
    field.parameter('RELATED') != null ||
    field.parameter('VALUE')?.toUpperCase() == 'DURATION' ||
    RegExp(r'^[+-]?P', caseSensitive: false).hasMatch(field.rawValue);

bool _hasAnchor(ICalContentLine field, Map<String, ICalContentLine> dates) =>
    field.parameter('RELATED')?.toUpperCase() == 'END'
    ? dates.containsKey('DUE') ||
          (dates.containsKey('DTSTART') && dates.containsKey('DURATION'))
    : dates.containsKey('DTSTART');

DateTime _originalAlarmInstant(
  ICalContentLine trigger,
  Map<String, ICalContentLine> original,
) {
  final end = trigger.parameter('RELATED')?.toUpperCase() == 'END';
  final anchor = end && original.containsKey('DUE')
      ? original['DUE']
      : original['DTSTART'];
  final zone = anchor?.parameter('TZID');
  if (anchor == null ||
      parseCalendarFields(anchor.rawValue) == null ||
      anchor.hasRepeatedParameter('TZID') ||
      (zone != null && resolveCalendarZone(zone) == null)) {
    throw _unresolvedAlarm;
  }
  return _parseCalDavReminderAt({...original, 'TRIGGER': trigger}) ??
      (throw _unresolvedAlarm);
}

List<String> _replaceDirectTrigger(
  List<String> child,
  String original,
  String replacement,
) {
  if (original == replacement) return child;
  var depth = 0;
  for (final (i, line) in child.indexed) {
    if (depth == 1 && line == original) {
      return [...child]..[i] = replacement;
    }
    if (line.toUpperCase().startsWith('BEGIN:')) depth++;
    if (line.toUpperCase().startsWith('END:')) depth--;
  }
  throw _unresolvedAlarm;
}
