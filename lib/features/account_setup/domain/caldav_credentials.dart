import 'package:orlin_tasks/core/errors/app_error.dart';

/// Check the original input before trimming incidental username spaces.
/// RFC 7617 §2 uses the first colon to separate the username and password.
AppError? calDavCredentialError(String username, String password) {
  if (username.contains(':') || _control.hasMatch(username)) {
    return const AppError(
      code: AppErrorCode.validationFailed,
      message: 'Remove colons and control characters from the CalDAV username.',
    );
  }
  if (_control.hasMatch(password)) {
    return const AppError(
      code: AppErrorCode.validationFailed,
      message: 'Remove control characters from the CalDAV password.',
    );
  }
  return null;
}

final _control = RegExp(r'[\x00-\x1f\x7f]');
