import 'package:flutter_riverpod/flutter_riverpod.dart';

final localDevCalDavPrefillProvider = Provider<LocalDevCalDavPrefill?>((ref) {
  return LocalDevCalDavPrefill.fromEnvironment();
});

class LocalDevCalDavPrefill {
  const LocalDevCalDavPrefill({
    required this.serverUrl,
    required this.username,
    required this.password,
  });

  final String serverUrl;
  final String username;
  final String password;

  static LocalDevCalDavPrefill? fromEnvironment() {
    LocalDevCalDavPrefill? prefill;

    assert(() {
      const enabled = bool.fromEnvironment('ORLIN_LOCAL_DEV_PREFILL');
      if (!enabled) {
        return true;
      }

      const serverUrl = String.fromEnvironment('ORLIN_DEV_CALDAV_SERVER_URL');
      const username = String.fromEnvironment('ORLIN_DEV_CALDAV_USERNAME');
      const password = String.fromEnvironment('ORLIN_DEV_CALDAV_PASSWORD');

      if (serverUrl.isEmpty && username.isEmpty && password.isEmpty) {
        return true;
      }

      prefill = const LocalDevCalDavPrefill(
        serverUrl: serverUrl,
        username: username,
        password: password,
      );
      return true;
    }());

    return prefill;
  }
}
