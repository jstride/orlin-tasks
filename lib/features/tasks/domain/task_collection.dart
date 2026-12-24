class TaskCollection {
  const TaskCollection({
    required this.collectionId,
    required this.accountId,
    required this.displayName,
    required this.collectionUrl,
    this.calendarColorHex,
    this.colorSelection,
    this.syncToken,
    this.ctag,
    this.lastSyncedAt,
    this.metadataSyncStatus = TaskCollectionMetadataSyncStatus.synced,
  });

  final String collectionId;
  final String accountId;
  final String displayName;
  final Uri collectionUrl;
  final String? calendarColorHex;
  final TaskCollectionColorSelection? colorSelection;
  final String? syncToken;
  final String? ctag;
  final DateTime? lastSyncedAt;
  final TaskCollectionMetadataSyncStatus metadataSyncStatus;

  TaskCollection copyWith({
    String? collectionId,
    String? accountId,
    String? displayName,
    Uri? collectionUrl,
    String? calendarColorHex,
    bool clearCalendarColorHex = false,
    TaskCollectionColorSelection? colorSelection,
    bool clearColorSelection = false,
    String? syncToken,
    bool clearSyncToken = false,
    String? ctag,
    bool clearCtag = false,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
    TaskCollectionMetadataSyncStatus? metadataSyncStatus,
  }) {
    return TaskCollection(
      collectionId: collectionId ?? this.collectionId,
      accountId: accountId ?? this.accountId,
      displayName: displayName ?? this.displayName,
      collectionUrl: collectionUrl ?? this.collectionUrl,
      calendarColorHex: clearCalendarColorHex
          ? null
          : calendarColorHex ?? this.calendarColorHex,
      colorSelection: clearColorSelection
          ? null
          : colorSelection ?? this.colorSelection,
      syncToken: clearSyncToken ? null : syncToken ?? this.syncToken,
      ctag: clearCtag ? null : ctag ?? this.ctag,
      lastSyncedAt: clearLastSyncedAt
          ? null
          : lastSyncedAt ?? this.lastSyncedAt,
      metadataSyncStatus: metadataSyncStatus ?? this.metadataSyncStatus,
    );
  }
}

enum TaskCollectionMetadataSyncStatus {
  synced,
  pendingUpdate,
  storageBlocked,
  writeRejected,
}

sealed class TaskCollectionColorSelection {
  const TaskCollectionColorSelection();
}

class TaskCollectionPaletteColor extends TaskCollectionColorSelection {
  const TaskCollectionPaletteColor(this.paletteKey);

  final String paletteKey;
}

class TaskCollectionCustomColor extends TaskCollectionColorSelection {
  const TaskCollectionCustomColor(this.hue);

  final double hue;
}
