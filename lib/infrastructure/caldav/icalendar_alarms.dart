part of 'caldav_discovery_service.dart';

/// Resolve the same alarm as a fresh sync. Only the cache upgrade needs the
/// former selection rule, to distinguish stale values from local edits.
DateTime? calDavReminderFromSource(
  SourceCalendarParts source, {
  bool legacy = false,
  bool legacyZones = false,
  String? localTimeZoneId,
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
  return _parseCalDavReminderAt(
    properties,
    source: source,
    legacy: legacy,
    legacyZones: legacyZones,
    localTimeZoneId: legacy ? null : localTimeZoneId,
    floatingZoneId: legacy ? null : localTimeZoneId,
    dayShift: dayShift,
  );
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
        _parseCalDavReminderAt(
              properties,
              source: source,
              localTimeZoneId: detectDeviceTimeZoneId(),
            ) !=
            null;
  } on FormatException {
    return false;
  }
}

DateTime? _parseCalDavReminderAt(
  Map<String, ICalContentLine> properties, {
  required SourceCalendarParts source,
  bool legacy = false,
  bool legacyZones = false,
  required String? localTimeZoneId,
  String? floatingZoneId,
  Duration dayShift = Duration.zero,
}) {
  final trigger = properties['TRIGGER'];
  if (trigger == null) {
    return null;
  }

  final absoluteTrigger = _parseCalDavICalendarDate(
    trigger,
    source: source,
    legacyZones: legacyZones,
  );
  if (absoluteTrigger != null) {
    return absoluteTrigger;
  }

  if (!legacy && !_validRelativeTrigger(trigger)) return null;
  final end = trigger.parameter('RELATED')?.toUpperCase() == 'END';
  final useDuration = end && properties['DUE'] == null;
  final durationValue = useDuration ? properties['DURATION']?.rawValue : null;
  if (useDuration && durationValue == null) return null;
  final field = properties[end && !useDuration ? 'DUE' : 'DTSTART'];
  if (field == null) return null;

  if (_isCalDavDateOnly(field)) {
    final day = parseCalendarFields(field.rawValue);
    if (day == null || field.rawValue.length != 8) return null;
    // Project the calendar fields before consulting the zone. Adding a UTC
    // day to a resolved alarm could shift the clock after a DST transition.
    return dateAlarmInstant(
      day.add(dayShift),
      trigger,
      localTimeZoneId: localTimeZoneId,
      endDuration: durationValue,
    );
  }

  final start = _parseCalDavICalendarDate(
    field,
    source: source,
    legacyZones: legacyZones,
    floatingZoneId: floatingZoneId,
  );
  final offset = CalendarDuration.tryParse(trigger.rawValue);
  if (start == null || offset == null) return null;
  DateTime? add(DateTime anchor, CalendarDuration duration) {
    if (floatingZoneId != null &&
        field.parameter('TZID') == null &&
        !field.rawValue.endsWith('Z')) {
      final zone = resolveCalendarZone(floatingZoneId);
      return zone == null ? null : duration.addTo(anchor, zone: zone);
    }
    return duration.addToTimed(anchor, field, source, legacyZones: legacyZones);
  }

  var anchor = start;
  if (durationValue != null) {
    final duration = CalendarDuration.tryParse(durationValue);
    if (duration == null || duration.total.isNegative) return null;
    final deadline = add(start, duration);
    if (deadline == null) return null;
    anchor = deadline;
  }
  return add(anchor, offset);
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
    final localTimeZoneId = _resolvedLocalTimeZoneId;
    final previous = _parseCalDavReminderAt(
      original,
      source: source,
      localTimeZoneId: localTimeZoneId,
    );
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
      final next = _parseCalDavReminderAt(
        {...dates, 'TRIGGER': candidate},
        source: source,
        localTimeZoneId: localTimeZoneId,
      );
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
        final instant = _originalAlarmInstant(
          candidate,
          original,
          source,
          localTimeZoneId,
        );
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
  SourceCalendarParts source,
  String? localTimeZoneId,
) {
  final end = trigger.parameter('RELATED')?.toUpperCase() == 'END';
  final anchor = end && original.containsKey('DUE')
      ? original['DUE']
      : original['DTSTART'];
  final zone = anchor?.parameter('TZID');
  if (anchor == null ||
      parseCalendarFields(anchor.rawValue) == null ||
      anchor.hasRepeatedParameter('TZID') ||
      (zone != null && source.resolveZone(zone) == null)) {
    throw _unresolvedAlarm;
  }
  return _parseCalDavReminderAt(
        {...original, 'TRIGGER': trigger},
        source: source,
        localTimeZoneId: localTimeZoneId,
      ) ??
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
