import 'package:orlin_tasks/features/tasks/domain/completed_occurrence_uid.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_identity.dart';

/// A remote href is unique only within an account. Keep its URL intact for
/// requests and use this scoped identifier for local references and keys.
/// The separator is percent-encoded in a serialized HTTP(S) URI.
String calDavResourceId(String accountId, Uri resource) =>
    '$accountId$calDavIdSeparator$resource';

const calDavIdSeparator = '|';

/// Earlier queued edits can lack a confirmed source list. Accept the
/// server's two common spellings of @ without decoding path separators.
bool isCalDavListMember(Uri resource, Uri list) {
  final path = list.path.endsWith('/') ? list.path : '${list.path}/';
  final directory = list.replace(path: path).resolve('.');
  return resource.resolve('.').toString().replaceAll('%40', '@') ==
      directory.toString().replaceAll('%40', '@');
}

/// Derive the name from the independent draft key already persisted in SQLite.
/// A history copy uses the same occurrence key across devices. Neither name
/// changes on a retry, a rename or a move to another list before upload.
String calDavCreateFileName(Task draft) {
  // Old queued PUTs may already have succeeded before an interrupted rekey.
  // Preserve their original address, including the old escaping rules.
  final prefix = 'local-${draft.accountId}-';
  if (draft.localId.startsWith(prefix)) {
    final suffix = draft.localId.substring(prefix.length);
    if (RegExp(r'^[0-9]+$').hasMatch(suffix) ||
        (draft.uid.startsWith('orlin-done-') &&
            suffix.endsWith('-${draft.uid}'))) {
      return '${Uri.encodeComponent(draft.uid)}.ics';
    }
  }
  final occurrence = completedOccurrenceKey(draft.localId);
  final key = occurrence == null
      ? taskIdentityKey('draft-resource', [draft.localId])
      : taskIdentityKey('history-resource', [occurrence]);
  return '$key.ics';
}
