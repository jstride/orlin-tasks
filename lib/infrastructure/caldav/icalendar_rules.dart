/// RFC 5545 rules for the VTODO Orlin writes: content-line folding, date value
/// kinds, `UNTIL` matching, and the parts of the server's copy an update keeps.
///
/// These are pure functions over text so they can be tested without a server.
library;

import 'dart:convert';

import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:timezone/timezone.dart' as tz;

/// Splits iCalendar text into logical lines, undoing folding (a CRLF followed by
/// one space or tab, RFC 5545 §3.1).
List<String> unfoldContentLines(String data) {
  final rawLines = data
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  final lines = <String>[];
  for (final rawLine in rawLines) {
    if (rawLine.startsWith(' ') || rawLine.startsWith('\t')) {
      if (lines.isNotEmpty) {
        lines[lines.length - 1] = '${lines.last}${rawLine.substring(1)}';
      }
      continue;
    }
    lines.add(rawLine);
  }
  return lines;
}

/// Folds [line] so no physical line is longer than 75 **octets** (RFC 5545
/// §3.1), never splitting a character: a split inside a multi-byte UTF-8
/// sequence or a UTF-16 surrogate pair corrupts the text (an emoji in a long
/// title becomes U+FFFD).
String foldContentLine(String line) {
  const maxOctets = 75;
  if (utf8.encode(line).length <= maxOctets) {
    return line;
  }
  final buffer = StringBuffer();
  var octets = 0;
  for (final rune in line.runes) {
    final character = String.fromCharCode(rune);
    final width = utf8.encode(character).length;
    if (octets + width > maxOctets) {
      buffer.write('\r\n ');
      octets = 1; // the leading space counts
    }
    buffer.write(character);
    octets += width;
  }
  return buffer.toString();
}

/// The four forms an iCalendar date or date-time value takes (RFC 5545 §3.3.4,
/// §3.3.5). `DUE` and `DTSTART` in one VTODO must be the same form.
enum ICalDateKind { date, utc, floating, zoned }

/// A `DUE`, `DTSTART` or similar content line, read apart.
class ICalDateLine {
  const ICalDateLine({required this.kind, required this.value, this.tzid});

  final ICalDateKind kind;

  /// The value after the colon, e.g. `20261120T080000Z`.
  final String value;
  final String? tzid;
}

ICalDateLine? parseDateLine(String line) {
  final colon = line.indexOf(':');
  if (colon <= 0) {
    return null;
  }
  final parameters = line.substring(0, colon).split(';').skip(1);
  final value = line.substring(colon + 1).trim();
  String? parameter(String name) {
    for (final entry in parameters) {
      final equals = entry.indexOf('=');
      if (equals > 0 && entry.substring(0, equals).toUpperCase() == name) {
        return entry.substring(equals + 1).replaceAll('"', '');
      }
    }
    return null;
  }

  final tzid = parameter('TZID');
  final ICalDateKind kind;
  if (parameter('VALUE')?.toUpperCase() == 'DATE' ||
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

/// [rule] with its `UNTIL` made the same kind as `DTSTART` (RFC 5545 §3.3.10:
/// a date with a date, UTC with a UTC or TZID start). Orlin's repeat picker
/// writes a bare date, the last day the user chose; with a timed start that
/// becomes the end of that day in the task's zone (or the device's), expressed
/// in UTC, so other apps show the same day.
///
/// [zone] is the zone of a [ICalDateKind.zoned] start, used to place a bare date
/// or a local time. Anything it cannot convert is left alone.
String normalizeRuleUntil(
  String rule, {
  required ICalDateKind kind,
  tz.Location? zone,
}) {
  final match = RegExp(r'(^|;)UNTIL=([^;]+)').firstMatch(rule);
  if (match == null) {
    return rule;
  }
  final raw = match.group(2)!;
  final replacement = _untilFor(raw, kind, zone);
  if (replacement == null || replacement == raw) {
    return rule;
  }
  final valueStart = match.start + match.group(1)!.length;
  return rule.replaceRange(valueStart, match.end, 'UNTIL=$replacement');
}

String? _untilFor(String raw, ICalDateKind kind, tz.Location? zone) {
  final parts = RegExp(
    r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z)?)?$',
  ).firstMatch(raw);
  if (parts == null) {
    return null;
  }
  final year = int.parse(parts.group(1)!);
  final month = int.parse(parts.group(2)!);
  final day = int.parse(parts.group(3)!);
  final hasTime = parts.group(4) != null;
  final isUtc = parts.group(7) != null;

  switch (kind) {
    case ICalDateKind.date:
      return raw.substring(0, 8);
    case ICalDateKind.floating:
      return null;
    case ICalDateKind.utc:
    case ICalDateKind.zoned:
      if (isUtc) {
        return raw;
      }
      final hour = hasTime ? int.parse(parts.group(4)!) : 23;
      final minute = hasTime ? int.parse(parts.group(5)!) : 59;
      final second = hasTime ? int.parse(parts.group(6)!) : 59;
      // A zone-less UNTIL is a wall-clock time in the user's day, so with no
      // zone to place it in, the device's own is used.
      final instant = kind == ICalDateKind.zoned && zone != null
          ? tz.TZDateTime(zone, year, month, day, hour, minute, second).toUtc()
          : DateTime(year, month, day, hour, minute, second).toUtc();
      return '${formatFloatingDateTime(instant)}Z';
  }
}

/// The task Orlin edits and the parts of its resource a PUT must retain.
/// A single CalDAV resource can hold the master and any number of overrides
/// in any order, or just overrides (RFC 4791 §4.1).
class SourceCalendarParts {
  const SourceCalendarParts._({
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

  /// Select the master (or first override) on a fresh read. When updating
  /// a cached copy, retain the exact component originally selected.
  factory SourceCalendarParts.parse(String? calendarData, {int? todoIndex}) {
    final lines = unfoldContentLines(calendarData ?? '');
    final components = _CalendarComponent.parse(lines);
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
    for (final zone in components.where((c) => c.name == 'VTIMEZONE')) {
      final tzid = zone.property('TZID');
      if (tzid != null) {
        timezones.add((
          tzid: tzid.substring(tzid.indexOf(':') + 1).trim(),
          lines: zone.copyLines(lines),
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
        if (child.name == 'VALARM') {
          final line = child.property('TRIGGER');
          if (line != null) {
            trigger = line;
            reminderIndex = children.length;
          }
        }
        children.add(child.copyLines(lines));
      }
    }

    return SourceCalendarParts._(
      timezones: timezones,
      todoIndex: selectedIndex,
      todosBefore: before,
      todosAfter: after,
      properties: selected?.properties ?? const [],
      children: children,
      dtstartLine: selected?.property('DTSTART'),
      reminderTriggerLine: trigger,
      reminderChildIndex: reminderIndex,
    );
  }

  final List<({String tzid, List<String> lines})> timezones;

  /// Zero-based position among the resource's VTODO components only.
  final int todoIndex;
  final List<String> todosBefore;
  final List<String> todosAfter;

  /// Only direct properties of the selected VTODO, excluding its children.
  final List<String> properties;
  final String? dtstartLine;

  /// Intact direct children, including VALARM and unrecognised extensions.
  final List<List<String>> children;

  /// The last direct VALARM with a TRIGGER is the reminder Orlin displays.
  final String? reminderTriggerLine;
  final int reminderChildIndex;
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

  String? property(String name) {
    for (final line in properties) {
      final upper = line.toUpperCase();
      if (upper.startsWith('$name:') || upper.startsWith('$name;')) {
        return line;
      }
    }
    return null;
  }

  static List<_CalendarComponent> parse(List<String> lines) {
    final roots = <_CalendarComponent>[];
    final stack = <_CalendarComponent>[];
    for (final (index, line) in lines.indexed) {
      final upper = line.toUpperCase();
      if (upper.startsWith('BEGIN:')) {
        final component = _CalendarComponent(upper.substring(6), index);
        (stack.isEmpty ? roots : stack.last.children).add(component);
        stack.add(component);
      } else if (upper.startsWith('END:')) {
        if (stack.isEmpty || stack.last.name != upper.substring(4)) {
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
    if (roots.length == 1 && roots.single.name == 'VCALENDAR') {
      return roots.single.children;
    }
    return roots;
  }
}
