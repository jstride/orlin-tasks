import 'package:orlin_tasks/core/errors/app_error.dart';

enum TaskStatus { needsAction, inProcess, completed, cancelled, pending, failed }

enum TaskSyncStatus {
  synced,
  pendingCreate,
  pendingUpdate,
  pendingDelete,
  syncConflict,
  syncError,
}

/// Read-only dates without an explicit deadline. UTC calendar fields for an
/// all-day date, otherwise a UTC instant. Never persist the inferred end.
typedef ImportedTaskSchedule = ({
  DateTime start,
  bool dateOnly,
  DateTime? derivedDue,
});

class Task {
  const Task({
    required this.localId,
    required this.accountId,
    required this.collectionId,
    required this.uid,
    required this.title,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.syncStatus,
    this.storageBlocked = false,
    this.deletePaused = false,
    this.writeRejection,
    this.remoteUri,
    this.remoteCollectionId,
    this.etag,
    this.description,
    this.dueAt,
    this.dueIsDateOnly = false,
    this.reminderAt,
    this.recurrenceRule,
    this.repeatStartDate,
    this.pendingRepeatStart,
    this.priority,
    this.completedAt,
    this.lastSyncedAt,
    this.manualOrder,
    this.sourceCalendarData,
    this.sourceTodoIndex,
    this.conflictDraft,
  });

  final String localId;
  final String accountId;
  final String collectionId;
  final Uri? remoteUri;

  /// The last list confirmed by the server. [collectionId] can differ while
  /// a move is queued, even when the server uses an alias for [remoteUri].
  final String? remoteCollectionId;
  final String uid;
  final String? etag;
  final String title;
  final String? description;
  final TaskStatus status;

  /// When the task is due.
  ///
  /// A timed due is an instant (UTC). A date-only due (iCalendar `VALUE=DATE`)
  /// is a calendar day with no time and no zone, held as `DateTime.utc(y, m, d)`
  /// so its year, month and day read back the same in every zone. Which of the
  /// two this is lives in [dueIsDateOnly], never in the clock value: a timed due
  /// can land on 00:00 UTC (8am in Perth) and must stay timed.
  final DateTime? dueAt;

  /// Whether [dueAt] is a calendar day rather than an instant. False when there
  /// is no due date.
  final bool dueIsDateOnly;
  final DateTime? reminderAt;
  final String? recurrenceRule;

  /// First calendar day of a repeat without a deadline. Stored as UTC
  /// midnight like an all-day due date. Timed starts stay in the source.
  final DateTime? repeatStartDate;

  /// Explicit next DTSTART for a dated repeat awaiting upload. The source
  /// calendar remains the last confirmed revision while edits are queued.
  final DateTime? pendingRepeatStart;
  final int? priority;
  final DateTime? completedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? lastSyncedAt;
  final int? manualOrder;

  /// The last server-supplied iCalendar object for this task.
  ///
  /// CalDAV updates use this source to retain valid properties that Orlin does
  /// not model. It is cache/sync metadata and is never interpreted by widgets.
  final String? sourceCalendarData;

  /// The zero-based VTODO represented by this row within [sourceCalendarData].
  /// The master and its overrides share a UID. The index is local to the
  /// cached resource and must be refreshed whenever the source changes.
  final int? sourceTodoIndex;

  /// The unsent local version kept alongside a conflicting server copy.
  final Task? conflictDraft;
  final TaskSyncStatus syncStatus;

  /// A server storage refusal pauses this queued write without losing its
  /// operation. In particular, a pending delete must stay a delete.
  final bool storageBlocked;

  /// A refused or unconfirmed DELETE waits for an explicit retry. Keep it
  /// hidden and queued as pendingDelete, separate from HTTP 507 failures.
  final bool deletePaused;

  /// Set only for a rejected revision. Never persist remote error text.
  final WriteRejection? writeRejection;

  bool get writePaused =>
      storageBlocked || deletePaused || writeRejection != null;

  bool get isCompleted => status == TaskStatus.completed;

  /// A rejected create still has no server resource to update. An edit,
  /// including choosing a different list, must retry it as a create.
  TaskSyncStatus get syncStatusAfterEdit {
    final rejectedCreate =
        syncStatus == TaskSyncStatus.syncError &&
        remoteUri == null &&
        remoteCollectionId == null &&
        etag == null;
    return syncStatus == TaskSyncStatus.pendingCreate || rejectedCreate
        ? TaskSyncStatus.pendingCreate
        : TaskSyncStatus.pendingUpdate;
  }

  Task copyWith({
    String? localId,
    String? accountId,
    String? collectionId,
    Uri? remoteUri,
    String? remoteCollectionId,
    String? uid,
    String? etag,
    bool clearEtag = false,
    String? title,
    String? description,
    bool clearDescription = false,
    TaskStatus? status,
    DateTime? dueAt,
    bool? dueIsDateOnly,
    bool clearDueAt = false,
    DateTime? reminderAt,
    bool clearReminderAt = false,
    String? recurrenceRule,
    bool clearRecurrenceRule = false,
    DateTime? repeatStartDate,
    DateTime? pendingRepeatStart,
    bool clearPendingRepeatStart = false,
    int? priority,
    bool clearPriority = false,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    TaskSyncStatus? syncStatus,
    bool? storageBlocked,
    bool? deletePaused,
    WriteRejection? writeRejection,
    int? manualOrder,
    bool clearManualOrder = false,
    String? sourceCalendarData,
    int? sourceTodoIndex,
    Task? conflictDraft,
    bool clearConflictDraft = false,
    bool clearSourceCalendarData = false,
  }) {
    return Task(
      localId: localId ?? this.localId,
      accountId: accountId ?? this.accountId,
      collectionId: collectionId ?? this.collectionId,
      remoteUri: remoteUri ?? this.remoteUri,
      remoteCollectionId: remoteCollectionId ?? this.remoteCollectionId,
      uid: uid ?? this.uid,
      etag: clearEtag ? null : etag ?? this.etag,
      title: title ?? this.title,
      description: clearDescription ? null : description ?? this.description,
      status: status ?? this.status,
      dueAt: clearDueAt ? null : dueAt ?? this.dueAt,
      // A new [dueAt] is timed unless the caller says otherwise, so a stale
      // flag can never be carried onto a different due value.
      dueIsDateOnly: clearDueAt
          ? false
          : dueIsDateOnly ?? (dueAt != null ? false : this.dueIsDateOnly),
      reminderAt: clearReminderAt ? null : reminderAt ?? this.reminderAt,
      recurrenceRule: clearRecurrenceRule
          ? null
          : recurrenceRule ?? this.recurrenceRule,
      repeatStartDate: clearRecurrenceRule || dueAt != null
          ? null
          : repeatStartDate ?? this.repeatStartDate,
      pendingRepeatStart:
          clearPendingRepeatStart || clearRecurrenceRule || clearDueAt
          ? null
          : pendingRepeatStart ??
                (dueAt != null &&
                        (dueAt != this.dueAt ||
                            dueIsDateOnly != this.dueIsDateOnly)
                    ? null
                    : this.pendingRepeatStart),
      priority: clearPriority ? null : priority ?? this.priority,
      completedAt: clearCompletedAt ? null : completedAt ?? this.completedAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastSyncedAt: clearLastSyncedAt
          ? null
          : lastSyncedAt ?? this.lastSyncedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      writeRejection:
          writeRejection ??
          (syncStatus == null && deletePaused == null && storageBlocked == null
              ? this.writeRejection
              : null),
      deletePaused:
          (syncStatus ?? this.syncStatus) == TaskSyncStatus.pendingDelete &&
          (deletePaused ?? this.deletePaused),
      storageBlocked:
          storageBlocked ??
          (this.storageBlocked &&
              (syncStatus == null || syncStatus == this.syncStatus)),
      manualOrder: clearManualOrder ? null : manualOrder ?? this.manualOrder,
      sourceCalendarData: clearSourceCalendarData
          ? null
          : sourceCalendarData ?? this.sourceCalendarData,
      conflictDraft: clearConflictDraft
          ? null
          : conflictDraft ?? this.conflictDraft,
      sourceTodoIndex: clearSourceCalendarData
          ? null
          : sourceTodoIndex ??
                (sourceCalendarData == null ? this.sourceTodoIndex : null),
    );
  }
}
