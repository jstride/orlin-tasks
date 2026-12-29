/// RFC 5545 rules for the VTODO Orlin writes: content-line folding, date value
/// kinds, `UNTIL` matching, and the parts of the server's copy an update keeps.
///
/// These are pure functions over text so they can be tested without a server.
library;

import 'dart:convert';

import 'package:orlin_tasks/features/tasks/domain/recurrence_step.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:timezone/timezone.dart' as tz;

part 'icalendar_observances.dart';

// RFC 5545 §3.1 allows horizontal tab. CR and LF are permitted in user
// input only until encoded as TEXT or parameter value escapes.
final _forbiddenControls = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]');

/// Checks one logical content line before folding, including preserved data.
bool hasInvalidCalendarControls(String value) =>
    value.contains('\r') ||
    value.contains('\n') ||
    _forbiddenControls.hasMatch(value);

String _normalizeNewlines(String value) =>
    value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

/// Keeps cached text consistent with the decoded server representation.
String normalizeICalendarText(String value) {
  if (_forbiddenControls.hasMatch(value)) {
    throw const FormatException('Invalid control character in iCalendar text.');
  }
  return _normalizeNewlines(value);
}

/// Encodes one TEXT value (RFC 5545 §3.3.11), never a structured value.
String escapeICalendarText(String value) =>
    normalizeICalendarText(value)
        .replaceAll(r'\', r'\\')
        .replaceAll('\n', r'\n')
        .replaceAll(';', r'\;')
        .replaceAll(',', r'\,');

/// Encodes one parameter value (RFC 6868 §3). Some parameters, e.g. ALTREP,
/// require quotes even if their value has no delimiters.
String encodeICalendarParameter(String value, {bool forceQuotes = false}) {
  final encoded = normalizeICalendarText(value)
      .replaceAll('^', '^^')
      .replaceAll('\n', '^n')
      .replaceAll('"', "^'");
  return forceQuotes || encoded.contains(RegExp(r'[:,;]'))
      ? '"$encoded"'
      : encoded;
}

// Only these three sequences are defined. In particular, ^^n means a literal
// caret followed by n, and ^N is an unknown escape that must stay intact.
String _decodeICalendarParameter(String value) => value.replaceAllMapped(
  RegExp(r"\^(['^n])"),
  (match) => switch (match[1]) {
    'n' => '\n',
    "'" => '"',
    _ => '^',
  },
);

/// Splits iCalendar text into logical lines, undoing folding (a CRLF followed by
/// one space or tab, RFC 5545 §3.1).
List<String> unfoldContentLines(String data) {
  final rawLines = _normalizeNewlines(data).split('\n');
  final lines = <String>[];
  // An inline attachment can span thousands of physical lines. Append
  // fragments once instead of copying the entire prefix on every fold.
  StringBuffer? folded;
  for (final rawLine in rawLines) {
    if (rawLine.startsWith(' ') || rawLine.startsWith('\t')) {
      if (lines.isNotEmpty) {
        (folded ??= StringBuffer(lines.last)).write(rawLine.substring(1));
      }
      continue;
    }
    if (folded != null) {
      lines.last = folded.toString();
      folded = null;
    }
    lines.add(rawLine);
  }
  if (folded != null) lines.last = folded.toString();
  return lines;
}

/// Folds [line] so no physical line is longer than 75 **octets** (RFC 5545
/// §3.1), never splitting a character: a split inside a multi-byte UTF-8
/// sequence or a UTF-16 surrogate pair corrupts the text (an emoji in a long
/// title becomes U+FFFD).
String foldContentLine(String line) {
  const maxOctets = 75;
  if (line.length <= maxOctets && utf8.encode(line).length <= maxOctets) {
    return line;
  }
  final buffer = StringBuffer();
  var octets = 0;
  for (final rune in line.runes) {
    final width = switch (rune) {
      <= 0x7f => 1,
      <= 0x7ff => 2,
      <= 0xffff => 3,
      _ => 4,
    };
    if (octets + width > maxOctets) {
      buffer.write('\r\n ');
      octets = 1; // the leading space counts
    }
    buffer.writeCharCode(rune);
    octets += width;
  }
  return buffer.toString();
}

/// An unfolded property with its original parameter spelling and quoting.
class ICalContentLine {
  ICalContentLine._(this.line, this._fields, this._valueStart);

  final String line;
  final List<String> _fields;
  final int _valueStart;

  String get name => _fields.first.toUpperCase();

  /// Structured values such as RECUR have their own escaping rules.
  String get rawValue => line.substring(_valueStart);

  /// Keep parameters, spelling and quoting when only a scalar value changes.
  String withRawValue(String value) =>
      '${line.substring(0, _valueStart)}$value';

  // Decode TEXT escapes in one pass so a literal backslash followed by 'n'
  // stays distinct from a newline.
  late final String value = rawValue.replaceAllMapped(
    RegExp(r'\\([nN,;\\])'),
    (match) => switch (match[1]) {
      'n' || 'N' => '\n',
      _ => match[1]!,
    },
  );

  String? parameter(String name) {
    for (final field in _fields.skip(1)) {
      final equals = field.indexOf('=');
      if (equals <= 0 ||
          field.substring(0, equals).toUpperCase() != name.toUpperCase()) {
        continue;
      }
      final raw = field.substring(equals + 1);
      if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
        return _decodeICalendarParameter(raw.substring(1, raw.length - 1));
      }
      return _decodeICalendarParameter(raw);
    }
    return null;
  }

  bool hasRepeatedParameter(String name) {
    final prefix = '${name.toUpperCase()}=';
    return _fields
            .skip(1)
            .where((field) => field.toUpperCase().startsWith(prefix))
            .length >
        1;
  }

  String headerWithout(String parameter) =>
      headerWithoutParameters({parameter.toUpperCase()});

  String headerWithoutParameters(Set<String> names) => _fields
      .where((field) => !names.contains(field.split('=').first.toUpperCase()))
      .join(';');
}

/// A quoted parameter can contain colons and semicolons, e.g. an ALTREP
/// data URI. Only delimiters outside quotes separate fields (RFC 5545 §3.1).
ICalContentLine? parseContentLine(String line) {
  final fields = <String>[];
  var start = 0;
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final char = line[i];
    if (char == '"') quoted = !quoted;
    if (quoted || (char != ':' && char != ';')) continue;
    if (i == 0) return null;
    fields.add(line.substring(start, i));
    start = i + 1;
    if (char == ':') return ICalContentLine._(line, fields, start);
  }
  if (quoted) throw const FormatException('Unclosed iCalendar parameter.');
  return null;
}

/// Earlier builds could write Betterbird's ALTREP URI into the note itself.
/// Require that exact encoded wrapper. The plain suffix is already text.
String? recoverBetterbirdDescription(String? description) {
  const prefix = 'text/html,%3Cbody%20id%3D%22calendar-item-body%22%3E';
  const suffix = '%3C%2Fbody%3E":';
  if (description == null || !description.startsWith(prefix)) {
    return description;
  }
  final end = description.indexOf(suffix, prefix.length);
  if (end < 0) return description;
  final encoded = description.substring(prefix.length, end);
  final uriComponent = RegExp(r"^(?:[A-Za-z0-9_.!~*'()-]|%[0-9A-Fa-f]{2})*$");
  if (!uriComponent.hasMatch(encoded)) return description;
  return description.substring(end + suffix.length);
}

/// Return a correction only when the selected VTODO independently confirms
/// that the cached text came from an earlier misread of its DESCRIPTION.
String? confirmedBetterbirdCorrection({
  required String? cached,
  required String? calendarData,
  required String uid,
  required int? todoIndex,
}) {
  final recovered = recoverBetterbirdDescription(cached);
  if (recovered == null || recovered == cached || calendarData == null) {
    return null;
  }
  try {
    final source = SourceCalendarParts.parse(
      calendarData,
      todoIndex: todoIndex,
    );
    final properties = source.properties
        .map(parseContentLine)
        .whereType<ICalContentLine>()
        .toList(growable: false);
    ICalContentLine? unique(String name) =>
        properties.where((property) => property.name == name).singleOrNull;

    if (unique('UID')?.value != uid) return null;
    final note = unique('DESCRIPTION');
    if (note == null) return null;

    // Earlier builds started at the colon in "data:". Some copies still
    // have the correct ALTREP, others already contain the leaked URI.
    final alternate = note.parameter('ALTREP');
    if (alternate == null) return note.value == cached ? recovered : null;
    if (note.value != recovered) return null;
    return '$alternate":$recovered' == 'data:$cached' ? recovered : null;
  } on FormatException {
    return null;
  }
}

/// A DELETE removes the entire calendar resource. Only a displayed series
/// can include other VTODOs, and those must all be overrides of its master.
bool canDeleteTaskResource(
  String data, {
  required String uid,
  required int? todoIndex,
  required bool repeating,
}) {
  try {
    final source = SourceCalendarParts.identified(
      data,
      todoIndex: todoIndex,
      uid: uid,
    );
    // Reject mixed calendar types and scheduling messages.
    source.calendarHeader();
    // A direct RDATE can define a series without an RRULE. The confirmation
    // must cover that series. Ignore dates belonging to time zone rules.
    final names = source.properties
        .map((line) => parseContentLine(line)?.name)
        .toSet();
    final hasRule = names.contains('RRULE');
    if ((!repeating && (hasRule || names.contains('RDATE'))) ||
        names.contains('RECURRENCE-ID')) {
      return false;
    }
    if (source.todosBefore.isEmpty && source.todosAfter.isEmpty) return true;
    // The move validator checks every UID and rejects duplicate instances,
    // including a second master (two components without a recurrence ID).
    return hasRule && _moveContent(data, uid) != null;
  } on FormatException {
    return false;
  }
}

/// Before removing a move source, verify the full destination copy, including
/// every exception, time zone, alarm and extension. Never treat two invalid
/// objects as a match.
bool equivalentMoveData(String before, String after, {required String uid}) {
  if (uid.trim().isEmpty) return false;
  try {
    final source = _moveContent(before, uid);
    return source != null && source == _moveContent(after, uid);
  } on FormatException {
    return false;
  }
}

String? _moveContent(String data, String uid) {
  // Some servers rebuild the enclosing VCALENDAR from the list on every GET.
  const listMetadata = {
    'UID',
    'NAME',
    'PRODID',
    'DESCRIPTION',
    'URL',
    'SOURCE',
    'COLOR',
    'X-WR-CALNAME',
    'X-APPLE-CALENDAR-COLOR',
  };
  const scheduled = {'METHOD', 'ORGANIZER', 'ATTENDEE'};
  const components = {
    'VCALENDAR',
    'VTODO',
    'VTIMEZONE',
    'VEVENT',
    'VJOURNAL',
    'VFREEBUSY',
  };
  final token = RegExp(r'^[a-zA-Z0-9-]+$');
  final parameter = RegExp(
    r'^[a-zA-Z0-9-]+=(?:"[^"]*"|[^",]*)(?:,(?:"[^"]*"|[^",]*))*$',
  );
  if (data.startsWith(' ') ||
      data.startsWith('\t') ||
      _forbiddenControls.hasMatch(data)) {
    return null;
  }
  final lines = unfoldContentLines(data);
  if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
  final result = StringBuffer();
  final stack = <String>[];
  final instances = <String?>{};
  final stamps = <String>{};
  var hasVersion = false;
  var hasUid = false;
  String? recurrenceId;

  for (final (index, line) in lines.indexed) {
    if (stack.isEmpty && index != 0) return null;
    if (line.isEmpty) {
      result.writeln();
      continue;
    }
    final field = parseContentLine(line);
    if (field == null || !token.hasMatch(field.name)) return null;
    if (!field._fields.skip(1).every(parameter.hasMatch)) return null;
    final name = field.name;
    if (scheduled.contains(name)) return null;
    if (name == 'BEGIN' || name == 'END') {
      final component = field.value.toUpperCase();
      if (field._fields.length != 1 || !token.hasMatch(component)) return null;
      if (name == 'END') {
        if (stack.isEmpty || stack.removeLast() != component) return null;
        if (component == 'VTODO' && (!hasUid || !instances.add(recurrenceId))) {
          return null;
        }
      } else {
        if (stack.isEmpty && component != 'VCALENDAR') return null;
        if (stack.length == 1 &&
            component != 'VTODO' &&
            component != 'VTIMEZONE') {
          return null;
        }
        if (stack.length > 1 && components.contains(component)) return null;
        if (component == 'VTODO') {
          hasUid = false;
          recurrenceId = null;
          stamps.clear();
        }
        stack.add(component);
      }
    } else if (stack.isEmpty) {
      return null;
    } else if (stack.length == 1) {
      if (listMetadata.contains(name)) continue;
      if (name == 'VERSION') {
        if (hasVersion || field.value != '2.0') return null;
        hasVersion = true;
      }
    } else if (stack.last == 'VTODO') {
      if (name == 'UID') {
        if (hasUid || field.value != uid) return null;
        hasUid = true;
      } else if (name == 'RECURRENCE-ID') {
        if (recurrenceId != null || field.value.isEmpty) return null;
        recurrenceId = field.value;
      } else if (name == 'DTSTAMP' || name == 'LAST-MODIFIED') {
        final time = DateTime.tryParse(field.value);
        if (!stamps.add(name) ||
            time == null ||
            !time.isUtc ||
            '${formatFloatingDateTime(time)}Z' != field.value) {
          return null;
        }
        // Only the timestamp value may change, not its parameters or position.
        result.writeln(line.substring(0, field._valueStart));
        continue;
      }
    }
    result.writeln(line);
  }
  if (!hasVersion || stack.isNotEmpty || instances.isEmpty) return null;
  return result.toString();
}

/// The four forms an iCalendar date or date-time value takes (RFC 5545 §3.3.4,
/// §3.3.5). UTC and named DATE-TIME values both identify instants. An
/// imported DTSTART and DUE can use different clocks for those instants.
enum ICalDateKind {
  date,
  utc,
  floating,
  zoned;

  bool get isAbsolute => this == utc || this == zoned;
}

/// A `DUE`, `DTSTART` or similar content line, read apart.
class ICalDateLine {
  const ICalDateLine({required this.kind, required this.value, this.tzid});

  final ICalDateKind kind;

  /// The value after the colon, e.g. `20261120T080000Z`.
  final String value;
  final String? tzid;
}

ICalDateLine? parseDateLine(String line) {
  final property = parseContentLine(line);
  if (property == null) return null;
  final value = property.value.trim();
  final tzid = property.parameter('TZID');
  final ICalDateKind kind;
  if (property.parameter('VALUE')?.toUpperCase() == 'DATE' ||
      RegExp(r'^\d{8}$').hasMatch(value)) {
    kind = ICalDateKind.date;
  } else if (value.toUpperCase().endsWith('Z')) {
    kind = ICalDateKind.utc;
  } else if (tzid != null && tzid.isNotEmpty) {
    kind = ICalDateKind.zoned;
  } else {
    kind = ICalDateKind.floating;
  }
  return ICalDateLine(kind: kind, value: value, tzid: tzid);
}

/// Servers can reorder RRULE parts (RFC 5545 §3.3.10). Compare every
/// original part, including extensions. Ambiguous duplicate keys must
/// never become equivalent just because they were reordered.
bool sameRuleParts(String? left, String? right) {
  if (left == right) return true;
  if (left == null || right == null || left.length != right.length) {
    return false;
  }
  final a = _ruleParts(left);
  final b = _ruleParts(right);
  if (a == null || b == null || a.length != b.length) return false;
  var reordered = false;
  for (final entry in a.entries) {
    final other = b[entry.key];
    if (entry.value == other) continue;
    if (other == null ||
        left.length > 256 ||
        !entry.key.startsWith('BY') ||
        !_sameListValues(entry.value, other)) {
      return false;
    }
    reordered = true;
  }
  if (!reordered) return true;
  return validCalendarSelectors(
    {
      for (final entry in a.entries)
        if (entry.key.startsWith('BY'))
          entry.key: entry.value.substring(entry.key.length + 1),
    },
    frequency: a['FREQ']!.substring(5).toUpperCase(),
    weekStart: a['WKST']?.substring(5),
  );
}

// Ignore only order. Preserve spelling, signs and duplicate values.
bool _sameListValues(String left, String right) {
  final offset = left.indexOf('=') + 1;
  if (!right.startsWith(left.substring(0, offset))) return false;
  String ordered(String part) =>
      (part.substring(offset).split(',')..sort()).join(',');
  return ordered(left) == ordered(right);
}

Map<String, String>? _ruleParts(String rule) {
  final parts = <String, String>{};
  final syntax = RegExp(r'^([A-Za-z0-9-]+)=[^\x00-\x1F\x7F]+$');
  for (final part in rule.split(';')) {
    final match = syntax.firstMatch(part);
    if (match == null) return null;
    final name = match[1]!.toUpperCase();
    if (parts.containsKey(name)) return null;
    parts[name] = part;
  }
  if (!parts.containsKey('FREQ') ||
      (parts.containsKey('UNTIL') && parts.containsKey('COUNT'))) {
    return null;
  }
  return parts;
}

/// Normalize a RECUR value for the actual DTSTART (RFC 5545 §3.3.10 and
/// verified erratum 4414). Preserve the order and spelling of unrelated parts.
///
/// A [FormatException] blocks the write when a rule is ambiguous or an end
/// time cannot be placed safely in the start's [zone].
String normalizeRuleUntil(
  String rule, {
  required ICalDateKind kind,
  tz.Location? zone,
}) {
  const frequencies = {
    'SECONDLY',
    'MINUTELY',
    'HOURLY',
    'DAILY',
    'WEEKLY',
    'MONTHLY',
    'YEARLY',
  };
  const clockParts = {'BYHOUR': 23, 'BYMINUTE': 59, 'BYSECOND': 60};
  const invalid = FormatException('Invalid recurrence rule.');
  final parts = _ruleParts(rule) ?? (throw invalid);
  final frequency = parts.remove('FREQ')!.substring(5).toUpperCase();
  if (!frequencies.contains(frequency)) throw invalid;
  if (kind == ICalDateKind.date) {
    parts.removeWhere((name, _) => clockParts.containsKey(name));
  }
  if (parts.containsKey('BYSETPOS') &&
      !parts.keys.any((key) => key.startsWith('BY') && key != 'BYSETPOS')) {
    throw invalid;
  }

  final result = ['FREQ=$frequency'];
  for (final entry in parts.entries) {
    final name = entry.key;
    final value = entry.value.substring(name.length + 1);
    if (name == 'UNTIL') {
      result.add('UNTIL=${_untilFor(value.toUpperCase(), kind, zone)}');
      continue;
    }
    if (name == 'COUNT' || name == 'INTERVAL') {
      if (!RegExp(r'^\d+$').hasMatch(value) || (int.tryParse(value) ?? 0) < 1) {
        throw invalid;
      }
    }
    if (clockParts[name] case final limit?) {
      for (final number in value.split(',')) {
        if (!RegExp(r'^\d{1,2}$').hasMatch(number) ||
            int.parse(number) > limit) {
          throw invalid;
        }
      }
    }
    result.add(entry.value);
  }
  return result.join(';');
}

String _untilFor(String raw, ICalDateKind kind, tz.Location? zone) {
  const invalid = FormatException('Invalid recurrence end.');
  // The picker supplies an inclusive last day. Interpret the clock in the
  // start's frame of reference, independent of the device's current zone.
  final time = parseCalendarFields(raw.length == 8 ? '${raw}T235959' : raw);
  if (time == null) throw invalid;
  final wall = formatFloatingDateTime(time);
  if (kind == ICalDateKind.date) return raw.substring(0, 8);
  if (kind == ICalDateKind.floating) return wall;
  if (kind == ICalDateKind.utc || raw.endsWith('Z')) return '${wall}Z';
  if (zone == null) {
    throw const FormatException('Unknown recurrence start time zone.');
  }
  final instant = calendarInstant(zone, time);
  if (instant == null || instant.year < 0 || instant.year > 9999) throw invalid;
  return '${formatFloatingDateTime(instant)}Z';
}

/// The task Orlin edits and the parts of its resource a PUT must retain.
/// A single CalDAV resource can hold the master and any number of overrides
/// in any order, or just overrides (RFC 4791 §4.1).
class SourceCalendarParts {
  SourceCalendarParts._({
    required this.calendarProperties,
    required this._unsupportedComponents,
    required this.timezones,
    required this.todoIndex,
    required this.todosBefore,
    required this.todosAfter,
    required this.properties,
    required this.children,
    required this.dtstartLine,
    required this.reminderTriggerLine,
    required this.reminderChildIndex,
  });

  /// A cached task must identify its component before we display attachments
  /// or compare the user's pending changes with a server copy.
  factory SourceCalendarParts.identified(
    String? data, {
    required int? todoIndex,
    required String uid,
  }) {
    final source = SourceCalendarParts.parse(data, todoIndex: todoIndex);
    if (todoIndex == null &&
        (source.todosBefore.isNotEmpty || source.todosAfter.isNotEmpty)) {
      throw const FormatException('Ambiguous VTODO identity.');
    }
    final identity = source.properties
        .map(parseContentLine)
        .where((field) => field?.name == 'UID')
        .singleOrNull;
    if (uid.trim().isEmpty || identity?.value != uid) {
      throw const FormatException('Ambiguous VTODO identity.');
    }
    return source;
  }

  /// Select the master (or first override) on a fresh read. When updating
  /// a cached copy, retain the exact component originally selected.
  factory SourceCalendarParts.parse(String? calendarData, {int? todoIndex}) {
    final lines = unfoldContentLines(calendarData ?? '');
    final roots = _CalendarComponent.parse(lines);
    final calendar = roots.length == 1 && roots.single.name == 'VCALENDAR'
        ? roots.single
        : null;
    final components = calendar?.children ?? roots;
    final todos = components
        .where((component) => component.name == 'VTODO')
        .toList(growable: false);
    var selectedIndex = 0;
    if (todoIndex != null && calendarData?.isNotEmpty == true) {
      if (todoIndex < 0 || todoIndex >= todos.length) {
        throw const FormatException('Invalid cached VTODO index.');
      }
      selectedIndex = todoIndex;
    } else {
      final master = todos.indexWhere(
        (todo) => todo.property('RECURRENCE-ID') == null,
      );
      if (master >= 0) selectedIndex = master;
    }
    final selected = todos.isEmpty ? null : todos[selectedIndex];

    final timezones = <({String tzid, List<String> lines})>[];
    final start = selected?.property('DTSTART');
    final ownSeriesZone =
        start != null &&
            selected?.property('RRULE') != null &&
            calendar?.properties.contains('PRODID:-//Orlin//Orlin Tasks//EN') ==
                true
        ? parseDateLine(start)?.tzid
        : null;
    for (final zone in components.where((c) => c.name == 'VTIMEZONE')) {
      final tzidLine = zone.property('TZID');
      final tzid = tzidLine == null ? null : parseContentLine(tzidLine)?.value;
      if (tzid != null) {
        final id = tzid.trim();
        final original = zone.copyLines(lines);
        timezones.add((
          tzid: id,
          lines: ownSeriesZone == id
              ? _extendLegacyTable(id, original)
              : original,
        ));
      }
    }

    final before = <String>[];
    final after = <String>[];
    final children = <List<String>>[];
    String? trigger;
    var reminderIndex = -1;
    if (selected != null) {
      for (final todo in todos) {
        if (todo == selected) continue;
        final destination = todo.start < selected.start ? before : after;
        destination.addAll(todo.copyLines(lines));
      }
      for (final child in selected.children) {
        final line = child.displayTrigger;
        if (line != null) {
          trigger = line;
          reminderIndex = children.length;
        }
        children.add(child.copyLines(lines));
      }
    }

    return SourceCalendarParts._(
      calendarProperties: calendar?.properties ?? const [],
      unsupportedComponents:
          components.length != todos.length + timezones.length,
      timezones: timezones,
      todoIndex: selectedIndex,
      todosBefore: before,
      todosAfter: after,
      properties: selected?.properties ?? const [],
      children: children,
      dtstartLine: start,
      reminderTriggerLine: trigger,
      reminderChildIndex: reminderIndex,
    );
  }

  final List<String> calendarProperties;
  final bool _unsupportedComponents;

  /// A calendar has its own UID, DESCRIPTION and extensions. Never merge
  /// these into the selected VTODO. A mixed resource or scheduling message
  /// cannot be written back to a CalDAV collection (RFC 4791 §4.1).
  List<String> calendarHeader() {
    if (_unsupportedComponents) {
      throw const FormatException('Unsupported calendar component.');
    }
    final singletons = <String>{};
    for (final line in calendarProperties) {
      final field = parseContentLine(line);
      if (field == null ||
          field.name == 'METHOD' ||
          (field.name == 'VERSION' && field.value != '2.0') ||
          (const {'PRODID', 'VERSION', 'CALSCALE'}.contains(field.name) &&
              !singletons.add(field.name))) {
        throw const FormatException('Invalid calendar properties.');
      }
    }
    return [
      if (!singletons.contains('VERSION')) 'VERSION:2.0',
      if (!singletons.contains('PRODID')) 'PRODID:-//Orlin//Orlin Tasks//EN',
      ...calendarProperties,
    ];
  }

  final List<({String tzid, List<String> lines})> timezones;

  // A TZID has meaning within this VCALENDAR. Never install a server's
  // definition in the shared IANA database or reuse it for another resource.
  final _locations = <String, tz.Location?>{};

  tz.Location? resolveZone(String id) => _locations.putIfAbsent(id, () {
    final matches = timezones.where((zone) => zone.tzid == id);
    if (matches.isEmpty) return resolveCalendarZone(id);
    final definition = matches.singleOrNull;
    if (definition == null) return null;
    try {
      return _embeddedZone(id, definition.lines);
    } on FormatException {
      // Ambiguous or unsupported definitions cannot safely anchor an edit.
      return null;
    }
  });

  /// Zero-based position among the resource's VTODO components only.
  final int todoIndex;
  final List<String> todosBefore;
  final List<String> todosAfter;

  /// Only direct properties of the selected VTODO, excluding its children.
  final List<String> properties;
  final String? dtstartLine;

  /// Intact direct children, including VALARM and unrecognised extensions.
  final List<List<String>> children;

  /// Orlin edits the last direct VALARM with one DISPLAY action and trigger.
  final String? reminderTriggerLine;
  final int reminderChildIndex;
}

/// Every direct trigger matters for validating relative alarm anchors, even
/// when Orlin cannot display the action. Ignore triggers in nested extensions.
List<ICalContentLine> directAlarmTriggers(List<String> child) {
  if (child.isEmpty || child.first.toUpperCase() != 'BEGIN:VALARM') {
    return const [];
  }
  final alarm = _CalendarComponent.parse(child).singleOrNull;
  if (alarm == null) throw const FormatException('Ambiguous alarm.');
  return [
    for (final line in alarm.propertyLines('TRIGGER'))
      parseContentLine(line) ??
          (throw const FormatException('Invalid trigger.')),
  ];
}

/// Keep each component's properties in its own scope and retain the line
/// range of its entire subtree. An explicit stack avoids recursion on input
/// from a server and lets us reject a truncated object before replacing it.
class _CalendarComponent {
  _CalendarComponent(this.name, this.start);

  final String name;
  final int start;
  late final int _end;
  final properties = <String>[];
  final children = <_CalendarComponent>[];

  List<String> copyLines(List<String> lines) => lines.sublist(start, _end);

  /// Unknown actions must be ignored (RFC 5545 §3.8.6.1). Keep ambiguous or
  /// unsupported alarms intact alongside the single reminder Orlin manages.
  String? get displayTrigger {
    if (name != 'VALARM') return null;
    final action = propertyLines('ACTION').singleOrNull;
    if (action == null ||
        parseContentLine(action)?.rawValue.toUpperCase() != 'DISPLAY') {
      return null;
    }
    final trigger = propertyLines('TRIGGER').singleOrNull;
    if (trigger == null ||
        parseContentLine(trigger)?.rawValue.isNotEmpty != true) {
      return null;
    }
    return trigger;
  }

  String? property(String name) => propertyLines(name).firstOrNull;

  Iterable<String> propertyLines(String name) sync* {
    for (final line in properties) {
      if (line.length > name.length &&
          (line[name.length] == ':' || line[name.length] == ';') &&
          line.substring(0, name.length).toUpperCase() == name) {
        yield line;
      }
    }
  }

  static List<_CalendarComponent> parse(List<String> lines) {
    final roots = <_CalendarComponent>[];
    final stack = <_CalendarComponent>[];
    for (final (index, line) in lines.indexed) {
      // Avoid uppercasing entire binary attachment values.
      final prefix = (line.length > 6 ? line.substring(0, 6) : line)
          .toUpperCase();
      if (prefix == 'BEGIN:') {
        final component = _CalendarComponent(
          line.substring(6).toUpperCase(),
          index,
        );
        (stack.isEmpty ? roots : stack.last.children).add(component);
        stack.add(component);
      } else if (prefix.startsWith('END:')) {
        final name = line.substring(4).toUpperCase();
        if (stack.isEmpty || stack.last.name != name) {
          throw const FormatException('Mismatched iCalendar component.');
        }
        stack.removeLast()._end = index + 1;
      } else if (stack.isNotEmpty && line.isNotEmpty) {
        stack.last.properties.add(line);
      }
    }
    if (stack.isNotEmpty) {
      throw const FormatException('Incomplete iCalendar component.');
    }
    return roots;
  }
}
