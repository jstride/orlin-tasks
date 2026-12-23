import 'dart:convert';

/// Two devices completing the same occurrence must target the same resource.
String completedOccurrenceUid(String seriesUid, DateTime occurrence) {
  final key = base64Url.encode(utf8.encode(seriesUid)).replaceAll('=', '');
  final uid = 'orlin-done-${occurrence.microsecondsSinceEpoch}-$key@local';
  if (key.isEmpty || uid.length > 240) {
    throw const FormatException('Invalid series UID for completion.');
  }
  return uid;
}

/// Require the exact encoding and original deadline before allowing two
/// clients' independently generated completion times to differ.
bool isCompletedOccurrenceUid(String uid, DateTime due) {
  final prefix = 'orlin-done-${due.microsecondsSinceEpoch}-';
  const suffix = '@local';
  if (uid.length > 240 || !uid.startsWith(prefix) || !uid.endsWith(suffix)) {
    return false;
  }
  final key = uid.substring(prefix.length, uid.length - suffix.length);
  try {
    final seriesUid = utf8.decode(base64Url.decode(base64Url.normalize(key)));
    return seriesUid.trim().isNotEmpty &&
        completedOccurrenceUid(seriesUid, due) == uid;
  } on FormatException {
    return false;
  }
}
