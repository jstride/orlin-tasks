part of 'caldav_discovery_service.dart';

const _moveRefused = Failure<Task>(
  AppError(
    code: AppErrorCode.taskMoveRejected,
    message:
        'The server could not move this task. Your changes are saved '
        'on this device. Retry or choose another list.',
  ),
);

const _occupiedTarget = Failure<Task>(
  AppError(
    code: AppErrorCode.taskMoveRejected,
    message:
        'A task already exists at the destination. Check both lists '
        'before retrying. Your changes are saved on this device.',
  ),
);

const _incompleteMove = Failure<Task>(
  AppError(
    code: AppErrorCode.taskMoveRejected,
    message:
        'The move could not be verified. Check both lists for a copy. '
        'Your changes are saved on this device.',
  ),
);

// Native MOVE may support opaque aliases. A separate DELETE must address
// exactly one direct child of the known source list, never a collection.
bool _canCopyTask(Task task, TaskCollection? collection, Uri target) {
  final source = task.remoteUri!;
  if (collection == null ||
      collection.accountId != task.accountId ||
      collection.collectionId != task.remoteCollectionId ||
      collection.collectionId == task.collectionId ||
      source.hasQuery ||
      target.hasQuery ||
      source.pathSegments.last.contains(RegExp(r'[/\\]'))) {
    return false;
  }
  String directory(Uri uri) => uri.toString().replaceAll('%40', '@');
  final list = collection.collectionUrl;
  final path = list.path.endsWith('/') ? list.path : '${list.path}/';
  final parent = directory(source.resolve('.'));
  return parent == directory(list.replace(path: path)) &&
      parent != directory(target.resolve('.'));
}

// A list-only edit needs no further PUT. Otherwise preserve the pending
// fields and base the edit on the verified destination, including extensions.
Success<Task> _verifiedMove(Task moved, Task verified, int todoIndex) {
  if (_sameEditableFields(moved, verified)) return Success(verified);
  return Success(
    moved.copyWith(
      etag: verified.etag,
      sourceCalendarData: verified.sourceCalendarData,
      sourceTodoIndex: todoIndex,
    ),
  );
}

extension _CopyMove on HttpCalDavDiscoveryService {
  // A 404 on its own is ambiguous. Only emulate a move when OPTIONS
  // explicitly lists both required methods and omits native MOVE.
  Future<Result<Task>> _copyForMove({
    required _CalDavSession session,
    required Task task,
    required Task moved,
    required TaskCollection destination,
    required http.Response source,
    required TaskMoveJournal journal,
  }) async {
    final target = moved.remoteUri!;
    final original = utf8.decode(source.bodyBytes);
    if (!equivalentMoveData(original, original, uid: task.uid)) {
      return _moveRefused;
    }
    final options = await _send(session.request('OPTIONS', task.remoteUri!));
    final methods = (options.headers['allow'] ?? '')
        .split(',')
        .map((value) => value.trim().toUpperCase())
        .toSet();
    if ((options.statusCode != 200 && options.statusCode != 204) ||
        methods.contains('MOVE') ||
        !methods.containsAll({'PUT', 'DELETE'})) {
      return _moveRefused;
    }

    // A calendar-query also checks that the destination is reachable and
    // guards against servers that accept the same UID under another href.
    final report = await _calendarQuery(
      collectionUrl: destination.collectionUrl,
      session: session,
    );
    if (report.statusCode != 207) return _moveRefused;
    final existing = await _tasksFromCalendarQuery(
      accountId: task.accountId,
      collection: destination,
      response: report,
    );
    if (existing.any((t) => t.uid == task.uid || t.remoteUri == target)) {
      return _occupiedTarget;
    }
    final before = await _readCalendarObject(session, target);
    if (before.statusCode == 200) return _occupiedTarget;
    if (before.statusCode != 404) return _moveRefused;

    // Preserve the complete resource. Local edits will use the new ETag
    // after SQLite rekeys the task, just as they do after native MOVE.
    final put = session.request('PUT', target)
      ..headers['content-type'] = 'text/calendar; charset=utf-8'
      ..headers['if-none-match'] = '*'
      ..bodyBytes = source.bodyBytes;
    final created = await _send(put);
    if (created.statusCode == 412) return _occupiedTarget;
    final copyTag = _strongEtag(created.headers['etag']);
    final location = created.headers['location'];
    if (created.statusCode != 201 ||
        copyTag == null ||
        (location != null &&
            target.resolve(location).toString().replaceAll('%40', '@') !=
                target.toString().replaceAll('%40', '@'))) {
      return _incompleteMove;
    }
    // The stored source may be a prior PUT. Keep the GET representation
    // for recovery if the server adds defaults such as SEQUENCE on read.
    final saved = await journal.recordTaskCopy(
      task.copyWith(sourceCalendarData: original),
      target,
      copyTag,
    );
    if (saved case Failure(:final error)) return Failure(error);
    return _finishCopiedMove(
      session: session,
      task: task,
      moved: moved,
      copyTag: copyTag,
      original: original,
      journal: journal,
    );
  }

  Future<Result<Task>> _finishCopiedMove({
    required _CalDavSession session,
    required Task task,
    required Task moved,
    required String copyTag,
    required String original,
    required TaskMoveJournal journal,
  }) async {
    final target = moved.remoteUri!;
    final source = task.remoteUri!;
    final fetched = await _getTask(
      session: session,
      task: moved,
      remoteUri: target,
    );
    if (fetched is! Success<Task> || fetched.value.etag != copyTag) {
      return _incompleteMove;
    }
    final verified = fetched.value;
    final data = verified.sourceCalendarData!;

    // Recheck the source immediately before DELETE. Some servers advertise
    // DELETE but do not enforce If-Match. This cannot make two writes atomic.
    final current = await _readCalendarObject(session, source);
    if (current.statusCode == 200) {
      if (_strongEtag(current.headers['etag']) != _strongEtag(task.etag)) {
        return const Failure(_missingEtag);
      }
      final latest = utf8.decode(current.bodyBytes);
      if (!equivalentMoveData(latest, data, uid: task.uid)) {
        return _incompleteMove;
      }
      final receipt = await journal.copiedTaskEtag(task, target);
      if (receipt case Failure(:final error)) return Failure(error);
      if ((receipt as Success<String?>).value != copyTag) {
        return _incompleteMove;
      }
      final delete = session.request('DELETE', source)
        ..headers['if-match'] = _strongEtag(task.etag)!;
      final response = await _send(delete);
      if (response.statusCode == 412) return const Failure(_missingEtag);
      if (response.statusCode != 200 && response.statusCode != 204) {
        return _incompleteMove;
      }
      final after = await _readCalendarObject(session, source);
      if (after.statusCode != 404 && after.statusCode != 410) {
        return _incompleteMove;
      }
    } else if ((current.statusCode != 404 && current.statusCode != 410) ||
        !equivalentMoveData(original, data, uid: task.uid)) {
      // An earlier DELETE may have committed before the app could rekey.
      return _incompleteMove;
    }
    return _verifiedMove(moved, verified, verified.sourceTodoIndex!);
  }
}
