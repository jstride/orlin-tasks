enum TaskStatus { needsAction, inProcess, completed, cancelled }

enum TaskSyncStatus {
  synced,
  pendingCreate,
  pendingUpdate,
  pendingDelete,
  syncConflict,
  syncError,
}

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
    this.remoteUri,
    this.etag,
    this.description,
    this.dueAt,
    this.reminderAt,
    this.recurrenceRule,
    this.priority,
    this.completedAt,
    this.lastSyncedAt,
    this.manualOrder,
    this.sourceCalendarData,
  });

  final String localId;
  final String accountId;
  final String collectionId;
  final Uri? remoteUri;
  final String uid;
  final String? etag;
  final String title;
  final String? description;
  final TaskStatus status;
  final DateTime? dueAt;
  final DateTime? reminderAt;
  final String? recurrenceRule;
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
  final TaskSyncStatus syncStatus;

  bool get isCompleted => status == TaskStatus.completed;

  Task copyWith({
    String? localId,
    String? accountId,
    String? collectionId,
    Uri? remoteUri,
    String? uid,
    String? etag,
    bool clearEtag = false,
    String? title,
    String? description,
    bool clearDescription = false,
    TaskStatus? status,
    DateTime? dueAt,
    bool clearDueAt = false,
    DateTime? reminderAt,
    bool clearReminderAt = false,
    String? recurrenceRule,
    bool clearRecurrenceRule = false,
    int? priority,
    bool clearPriority = false,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    TaskSyncStatus? syncStatus,
    int? manualOrder,
    bool clearManualOrder = false,
    String? sourceCalendarData,
    bool clearSourceCalendarData = false,
  }) {
    return Task(
      localId: localId ?? this.localId,
      accountId: accountId ?? this.accountId,
      collectionId: collectionId ?? this.collectionId,
      remoteUri: remoteUri ?? this.remoteUri,
      uid: uid ?? this.uid,
      etag: clearEtag ? null : etag ?? this.etag,
      title: title ?? this.title,
      description: clearDescription ? null : description ?? this.description,
      status: status ?? this.status,
      dueAt: clearDueAt ? null : dueAt ?? this.dueAt,
      reminderAt: clearReminderAt ? null : reminderAt ?? this.reminderAt,
      recurrenceRule: clearRecurrenceRule
          ? null
          : recurrenceRule ?? this.recurrenceRule,
      priority: clearPriority ? null : priority ?? this.priority,
      completedAt: clearCompletedAt ? null : completedAt ?? this.completedAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastSyncedAt: clearLastSyncedAt
          ? null
          : lastSyncedAt ?? this.lastSyncedAt,
      syncStatus: syncStatus ?? this.syncStatus,
      manualOrder: clearManualOrder ? null : manualOrder ?? this.manualOrder,
      sourceCalendarData: clearSourceCalendarData
          ? null
          : sourceCalendarData ?? this.sourceCalendarData,
    );
  }
}
