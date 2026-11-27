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

/// The parts of the server's copy that an update must carry across, because
/// Orlin does not model them.
class SourceCalendarParts {
  const SourceCalendarParts({
    required this.timezones,
    required this.alarms,
    required this.dtstartLine,
  });

  factory SourceCalendarParts.parse(String? calendarData) {
    if (calendarData == null || calendarData.isEmpty) {
      return const SourceCalendarParts(
        timezones: [],
        alarms: [],
        dtstartLine: null,
      );
    }
    final timezones = <({String tzid, List<String> lines})>[];
    final alarms = <List<String>>[];
    String? dtstartLine;

    var inTodo = false;
    var todoDone = false;
    List<String>? currentZone;
    List<String>? currentAlarm;
    var nestedDepth = 0;

    for (final line in unfoldContentLines(calendarData)) {
      final upper = line.toUpperCase();
      if (currentZone != null) {
        currentZone.add(line);
        if (upper == 'END:VTIMEZONE') {
          final tzidLine = currentZone.firstWhere(
            (entry) => entry.toUpperCase().startsWith('TZID'),
            orElse: () => '',
          );
          final colon = tzidLine.indexOf(':');
          if (colon > 0) {
            timezones.add((
              tzid: tzidLine.substring(colon + 1).trim(),
              lines: currentZone,
            ));
          }
          currentZone = null;
        }
        continue;
      }
      if (!inTodo && upper == 'BEGIN:VTIMEZONE') {
        currentZone = [line];
        continue;
      }
      if (upper == 'BEGIN:VTODO' && !todoDone) {
        inTodo = true;
        continue;
      }
      if (upper == 'END:VTODO') {
        inTodo = false;
        todoDone = true;
        continue;
      }
      if (!inTodo) {
        continue;
      }
      if (currentAlarm != null) {
        currentAlarm.add(line);
        if (upper == 'END:VALARM') {
          alarms.add(currentAlarm);
          currentAlarm = null;
        }
        continue;
      }
      if (nestedDepth == 0 && upper == 'BEGIN:VALARM') {
        currentAlarm = [line];
        continue;
      }
      if (upper.startsWith('BEGIN:')) {
        nestedDepth++;
        continue;
      }
      if (upper.startsWith('END:') && nestedDepth > 0) {
        nestedDepth--;
        continue;
      }
      if (nestedDepth == 0 &&
          dtstartLine == null &&
          upper.startsWith('DTSTART') &&
          (upper.length == 7 || upper[7] == ':' || upper[7] == ';')) {
        dtstartLine = line;
      }
    }
    return SourceCalendarParts(
      timezones: timezones,
      alarms: alarms,
      dtstartLine: dtstartLine,
    );
  }

  /// Every `VTIMEZONE` in the server's object, whole. Kept so a preserved
  /// property that names a `TZID` (a `DTSTART`, `EXDATE`, …) stays valid.
  final List<({String tzid, List<String> lines})> timezones;

  /// The VTODO's alarms, each from `BEGIN:VALARM` to `END:VALARM`.
  final List<List<String>> alarms;

  /// The VTODO's own `DTSTART` line, if it has one.
  final String? dtstartLine;

  /// Index of the alarm Orlin treats as the task's reminder: the last one with a
  /// `TRIGGER`, matching how the reminder is read.
  int get reminderAlarmIndex {
    for (var i = alarms.length - 1; i >= 0; i--) {
      if (alarms[i].any((line) => line.toUpperCase().startsWith('TRIGGER'))) {
        return i;
      }
    }
    return -1;
  }
}
