part of 'caldav_discovery_service.dart';

/// A local edit to a finite daily series whose first start is excluded.
/// Derive the edited fields from the saved master each time. This also works
/// if the first conditional retry conflicts with yet another server edit.
class RepeatDetailEdit {
  const RepeatDetailEdit._(
    this._draft,
    this._masterDue, {
    required this._title,
    required this._notes,
    required this._priority,
  });

  final Task _draft;
  final DateTime _masterDue;
  final bool _title;
  final bool _notes;
  final bool _priority;

  bool get titleOnly => _title && !_notes && !_priority;
  bool get isReverted => !_title && !_notes && !_priority;

  /// A local validation failure never reached PUT. Only this shape can
  /// start a review during an ordinary snapshot refresh.
  static RepeatDetailEdit? blocked(Task draft) =>
      draft.syncStatus == TaskSyncStatus.syncError
      ? _read(draft, restored: false)
      : null;

  /// After a conditional retry, the draft is based on the corrected master.
  /// A later server edit may include our changes plus edits to other fields.
  /// Keep the normal check for lost attachments and unmodelled properties.
  static bool matchesRetry(Task server, Task draft) {
    if (draft.syncStatus != TaskSyncStatus.pendingUpdate) return false;
    final edit = _read(draft, restored: true);
    return edit != null &&
        edit.canReconcileWith(server) &&
        edit.matches(server) &&
        retainsCalendarExtras(draft, server);
  }

  /// Recheck the current server version for both the dialog and the write.
  /// A null proposal means there's no safe field-only update to send.
  static ({Task? proposed, bool titleOnly})? review(Task server) {
    final draft = server.conflictDraft;
    if (draft == null) return null;
    final edit = draft.syncStatus == TaskSyncStatus.pendingUpdate
        ? _read(draft, restored: true)
        : blocked(draft);
    if (edit == null ||
        edit.isReverted ||
        restoresDraftCalendar(server, draft)) {
      return null;
    }
    // If the visible edits already match but the retry still needs review,
    // resending those fields cannot restore missing calendar details.
    final canRetry = edit.canReconcileWith(server) && !edit.matches(server);
    return (
      proposed: canRetry ? edit._applyTo(server) : null,
      titleOnly: edit.titleOnly,
    );
  }

  static RepeatDetailEdit? _read(Task draft, {required bool restored}) {
    final due = draft.dueAt;
    if (draft.writePaused ||
        draft.conflictDraft != null ||
        draft.remoteCollectionId != draft.collectionId ||
        draft.remoteUri == null ||
        _strongEtag(draft.etag) == null ||
        draft.status != TaskStatus.needsAction ||
        draft.completedAt != null ||
        draft.pendingRepeatStart != null ||
        draft.repeatStartDate != null ||
        draft.reminderAt != null ||
        draft.recurrenceRule == null ||
        due == null ||
        !draft.dueIsDateOnly) {
      return null;
    }
    try {
      final source = _detailMaster(draft);
      // With the original start restored, the first visible deadline is
      // one day after the master's deadline. Verify both against the source.
      final masterDue = restored ? due.subtract(const Duration(days: 1)) : due;
      if (!hasExcludedDailyStart(
        source,
        draft,
        masterDue: masterDue,
        restored: restored,
      )) {
        return null;
      }
      final fields = _parseTaskProperties(source);
      final title = draft.title != _displayTitle(fields['SUMMARY']);
      final description = recoverBetterbirdDescription(
        fields['DESCRIPTION']?.value,
      );
      final level = _parseCalDavPriority(fields['PRIORITY']?.value);
      final notes = (draft.description ?? '') != (description ?? '');
      final priority = (draft.priority ?? 0) != (level ?? 0);
      final edit = RepeatDetailEdit._(
        draft,
        masterDue,
        title: title,
        notes: notes,
        priority: priority,
      );
      // A conditional write against a corrected master must have real edits.
      // Only a local schedule rejection can be cleared by undoing them all.
      return restored && edit.isReverted ? null : edit;
    } on FormatException {
      return null;
    }
  }

  bool canReconcileWith(Task server) {
    final draft = _draft;
    final etag = _strongEtag(server.etag);
    if ((server.syncStatus != TaskSyncStatus.synced &&
            server.syncStatus != TaskSyncStatus.syncConflict) ||
        server.accountId != draft.accountId ||
        server.localId != draft.localId ||
        server.uid != draft.uid ||
        server.collectionId != draft.collectionId ||
        server.remoteCollectionId != draft.collectionId ||
        server.remoteUri != draft.remoteUri ||
        etag == null ||
        server.status != TaskStatus.needsAction ||
        !sameRuleParts(server.recurrenceRule, draft.recurrenceRule)) {
      return false;
    }
    if (isReverted &&
        (server.syncStatus != TaskSyncStatus.synced ||
            server.conflictDraft != null)) {
      return false;
    }
    if (etag == _strongEtag(draft.etag) &&
        (!isReverted ||
            server.sourceTodoIndex != draft.sourceTodoIndex ||
            server.sourceCalendarData != draft.sourceCalendarData)) {
      return false;
    }
    try {
      // With no changes left, we can adopt either the original schedule or
      // the server's correction. Never manufacture a new start locally.
      return hasExcludedDailyStart(
        _detailMaster(server),
        server,
        masterDue: _masterDue,
        restored: !isReverted || server.dueAt != _masterDue,
      );
    } on FormatException {
      return false;
    }
  }

  /// Compare only edited fields after verifying the resource and schedule.
  bool matches(Task server) =>
      (!_title || server.title == _draft.title) &&
      (!_notes || (server.description ?? '') == (_draft.description ?? '')) &&
      (!_priority || (server.priority ?? 0) == (_draft.priority ?? 0));

  /// Keep the server's corrected schedule and every field the user didn't
  /// change. Distinguish an explicit clear from an untouched empty field.
  Task _applyTo(Task server) {
    final draft = _draft;
    return server.copyWith(
      title: _title ? draft.title : null,
      description: _notes ? draft.description : null,
      clearDescription: _notes && draft.description == null,
      priority: _priority ? draft.priority : null,
      clearPriority: _priority && draft.priority == null,
      clearConflictDraft: true,
    );
  }
}

SourceCalendarParts _detailMaster(Task task) {
  final source = SourceCalendarParts.identified(
    task.sourceCalendarData,
    todoIndex: task.sourceTodoIndex,
    uid: task.uid,
  );
  source.calendarHeader();
  final seen = <String>{};
  for (final line in source.properties) {
    final name = parseContentLine(line)?.name;
    if (name == null ||
        (const {'SUMMARY', 'DESCRIPTION', 'PRIORITY'}.contains(name) &&
            !seen.add(name))) {
      throw const FormatException('Ambiguous task details.');
    }
  }
  return source;
}
