enum AppErrorCode {
  authenticationFailed,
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

class AppError {
  const AppError({required this.code, required this.message, this.cause});

  final AppErrorCode code;
  final String message;
  final Object? cause;

  @override
  String toString() {
    return 'AppError(code: $code, message: $message)';
  }
}
