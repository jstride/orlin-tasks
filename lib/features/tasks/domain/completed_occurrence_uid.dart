import 'dart:convert';

import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_identity.dart';

/// Both devices must create the same history resource, even when they use
/// different local account IDs. Only the local key includes the account scope.
({String localId, String uid}) completedOccurrenceIdentity(
  Task series,
  DateTime occurrence,
) {
  if (series.uid.isEmpty) throw const FormatException('Missing series UID.');
  final key = taskIdentityKey('occurrence', [
    series.uid,
    occurrence.microsecondsSinceEpoch.toString(),
  ]);
  return (
    localId: '${_historyPrefix(series)}$key',
    uid: _historyUid(key, occurrence),
  );
}

String _historyPrefix(Task task) =>
    'history-${taskIdentityKey('scope', [task.accountId, task.collectionId])}-';

String _historyUid(String key, DateTime occurrence) => taskIdentityKey(
  'history-uid',
  [key, occurrence.microsecondsSinceEpoch.toString()],
);

/// Keep the original occurrence key even if a queued copy changes lists.
String? completedOccurrenceKey(String localId) =>
    _historyPattern.firstMatch(localId)?.group(1);

final _historyPattern = RegExp(r'^history-[0-9a-f]{64}-([0-9a-f]{64})$');

bool isHistoryDraft(Task draft) {
  final key = completedOccurrenceKey(draft.localId);
  if (key == null) {
    return draft.uid.startsWith('orlin-done-') &&
        draft.localId ==
            'local-${draft.accountId}-${draft.collectionId}-${draft.uid}' &&
        (draft.dueAt == null || _isLegacyOccurrence(draft.uid, draft.dueAt!));
  }
  return draft.localId == '${_historyPrefix(draft)}$key' &&
      (draft.dueAt == null || draft.uid == _historyUid(key, draft.dueAt!));
}

/// Lookup only. Older clients may already have uploaded this occurrence.
String? legacyCompletedOccurrenceUid(String seriesUid, DateTime occurrence) {
  final key = base64Url.encode(utf8.encode(seriesUid)).replaceAll('=', '');
  final uid = 'orlin-done-${occurrence.microsecondsSinceEpoch}-$key@local';
  if (key.isEmpty || uid.length > 240) {
    return null;
  }
  return uid;
}

/// Require the exact encoding and original deadline before allowing two
/// clients' independently generated completion times to differ.
bool _isLegacyOccurrence(String uid, DateTime due) {
  final prefix = 'orlin-done-${due.microsecondsSinceEpoch}-';
  const suffix = '@local';
  if (uid.length > 240 || !uid.startsWith(prefix) || !uid.endsWith(suffix)) {
    return false;
  }
  final key = uid.substring(prefix.length, uid.length - suffix.length);
  try {
    final seriesUid = utf8.decode(base64Url.decode(base64Url.normalize(key)));
    return seriesUid.trim().isNotEmpty &&
        legacyCompletedOccurrenceUid(seriesUid, due) == uid;
  } on FormatException {
    return false;
  }
}
