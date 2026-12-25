import 'dart:convert';

import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

/// RFC 5545 §3.8.1.1 permits several ATTACH properties. Only direct
/// properties of this VTODO qualify, never alarms or sibling occurrences.
List<TaskAttachment> readTaskAttachments(Task task) {
  final data = task.sourceCalendarData;
  if (data == null || !_hasAttachment.hasMatch(data)) return const [];
  try {
    final source = SourceCalendarParts.identified(
      data,
      todoIndex: task.sourceTodoIndex,
      uid: task.uid,
    );
    return [
      for (final field in source.properties.map(parseContentLine))
        if (field != null && field.name == 'ATTACH') _attachment(field),
    ];
  } on FormatException {
    // A corrupt or ambiguous cache entry cannot safely identify the owner.
    return const [];
  }
}

// A property name can itself be folded. Check after unfolding in that case.
final _hasAttachment = RegExp(r'ATTACH|[\r\n][ \t]', caseSensitive: false);
final _webLink = RegExp(r'^https?://', caseSensitive: false);
final _binary = RegExp(r'^[A-Za-z0-9+/]*={0,2}$');
final _mediaType = RegExp(
  r'^[a-z0-9][a-z0-9!#$&^_.+-]*/[a-z0-9][a-z0-9!#$&^_.+-]*$',
);
final _unsafeName = RegExp(r'[\x00-\x1F\x7F/\\\u202A-\u202E\u2066-\u2069]');

TaskAttachment _attachment(ICalContentLine field) {
  final label = (field.parameter('FILENAME') ?? field.parameter('X-FILENAME'))
      ?.trim();
  final name =
      label != null &&
          label.isNotEmpty &&
          label.length <= 160 &&
          !_unsafeName.hasMatch(label)
      ? label
      : null;
  final type = field.parameter('FMTTYPE')?.toLowerCase();
  final mediaType =
      type != null && type.length <= 255 && _mediaType.hasMatch(type)
      ? type
      : 'application/octet-stream';
  final unavailable = UnavailableTaskAttachment(
    name: name,
    mediaType: mediaType,
  );
  if (const [
    'VALUE',
    'ENCODING',
    'FMTTYPE',
    'FILENAME',
  ].any(field.hasRepeatedParameter)) {
    return unavailable;
  }
  final value = field.rawValue;
  final kind = field.parameter('VALUE')?.toUpperCase() ?? 'URI';
  final encoding = field.parameter('ENCODING')?.toUpperCase();
  if (kind == 'BINARY') {
    // Dart also accepts URL-safe and percent-encoded input. Require the
    // standard padded alphabet here and leave decoding until requested.
    if (encoding != 'BASE64' ||
        value.isEmpty ||
        value.length % 4 != 0 ||
        !_binary.hasMatch(value)) {
      return unavailable;
    }
    final padding = value.endsWith('==')
        ? 2
        : value.endsWith('=')
        ? 1
        : 0;
    if (padding != 0) {
      // The decoder also requires zero unused bits in the final quartet.
      try {
        base64.decode(value.substring(value.length - 4));
      } on FormatException {
        return unavailable;
      }
    }
    return InlineTaskAttachment(
      name: name,
      mediaType: mediaType,
      byteLength: value.length ~/ 4 * 3 - padding,
      readBytes: () => base64.decode(value),
    );
  }
  if (kind != 'URI' ||
      (encoding != null && encoding != '8BIT') ||
      !_webLink.hasMatch(value) ||
      value.contains(RegExp(r'[\x00-\x20\x7f\\]'))) {
    return unavailable;
  }
  final uri = Uri.tryParse(value);
  if (uri == null || !LinkedTaskAttachment.accepts(uri)) {
    return unavailable;
  }
  return LinkedTaskAttachment(
    name: name,
    mediaType: mediaType,
    downloadUri: uri,
  );
}
