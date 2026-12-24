enum AppErrorCode {
  authenticationFailed,
  accessDenied,
  writeRejected,
  serverUnavailable,
  insufficientStorage,
  deleteUnconfirmed,
  unsupportedServer,
  taskCollectionNotFound,
  taskMoveRejected,
  syncConflict,
  localCacheError,
  secureStorageUnavailable,
  validationFailed,
  unknown,
}

/// Only these local reasons may be stored or shown for a rejected write.
enum WriteRejection {
  permission('Check your permission to make changes to this list.'),
  invalidData('The server rejected the calendar data. Check the task details.'),
  identifier('Another task uses this identifier. Check the destination list.'),
  size('This task is too large for the server. Reduce its size and retry.'),
  unsupported('This list does not support tasks. Choose another list.'),
  locked('This item is locked. Retry after it is unlocked.'),
  other('The server refused this change. Check the list and retry.');

  const WriteRejection(this.message);
  final String message;
}

class AppError {
  const AppError({required this.code, required this.message, this.cause})
    : rejection = null;

  AppError.rejected(WriteRejection reason)
    : code = AppErrorCode.writeRejected,
      message = reason.message,
      rejection = reason,
      cause = null;

  final AppErrorCode code;
  final String message;
  final Object? cause;
  final WriteRejection? rejection;

  @override
  String toString() {
    return 'AppError(code: $code, message: $message)';
  }
}
