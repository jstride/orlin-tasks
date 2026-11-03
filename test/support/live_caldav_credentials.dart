import 'dart:convert';
import 'dart:io';

class LiveCalDavCredentials {
  const LiveCalDavCredentials({
    required this.serverUrl,
    required this.username,
    required this.password,
    required this.accountId,
  });

  static const defaultPath = 'test/fixtures/caldav_credentials.local.json';

  final Uri serverUrl;
  final String username;
  final String password;
  final String accountId;

  static LiveCalDavCredentials? tryLoad({String path = defaultPath}) {
    final environmentCredentials = _tryLoadFromEnvironment();
    if (environmentCredentials != null) {
      return environmentCredentials;
    }

    final file = File(path);
    if (!file.existsSync()) {
      return null;
    }

    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final serverUrl = json['serverUrl'] as String?;
    final username = json['username'] as String?;
    final password = json['password'] as String?;
    final accountId = json['accountId'] as String? ?? 'live-caldav-test';

    if (serverUrl == null ||
        serverUrl.isEmpty ||
        username == null ||
        username.isEmpty ||
        password == null ||
        password.isEmpty) {
      throw const FormatException(
        'Live CalDAV credentials require serverUrl, username and password.',
      );
    }

    return LiveCalDavCredentials(
      serverUrl: Uri.parse(serverUrl),
      username: username,
      password: password,
      accountId: accountId,
    );
  }

  static LiveCalDavCredentials? _tryLoadFromEnvironment() {
    final filePath = Platform.environment['ORLIN_LIVE_CALDAV_CREDENTIALS_FILE'];
    final values = <String, String>{...Platform.environment};

    if (filePath != null && filePath.isNotEmpty) {
      final file = File(filePath);
      if (!file.existsSync()) {
        throw const FormatException(
          'Live CalDAV credentials file was not found.',
        );
      }
      values.addAll(_readDotEnvFile(file));
    }

    final serverUrl = values['ORLIN_LIVE_CALDAV_SERVER_URL'];
    final username = values['ORLIN_LIVE_CALDAV_USERNAME'];
    final password = values['ORLIN_LIVE_CALDAV_PASSWORD'];
    final accountId =
        values['ORLIN_LIVE_CALDAV_ACCOUNT_ID'] ?? 'live-caldav-test';

    if ((serverUrl == null || serverUrl.isEmpty) &&
        (username == null || username.isEmpty) &&
        (password == null || password.isEmpty)) {
      return null;
    }

    if (serverUrl == null ||
        serverUrl.isEmpty ||
        username == null ||
        username.isEmpty ||
        password == null ||
        password.isEmpty) {
      throw const FormatException(
        'Live CalDAV credentials require ORLIN_LIVE_CALDAV_SERVER_URL, '
        'ORLIN_LIVE_CALDAV_USERNAME and ORLIN_LIVE_CALDAV_PASSWORD.',
      );
    }

    return LiveCalDavCredentials(
      serverUrl: Uri.parse(serverUrl),
      username: username,
      password: password,
      accountId: accountId,
    );
  }
}

Map<String, String> _readDotEnvFile(File file) {
  final values = <String, String>{};
  for (final rawLine in file.readAsLinesSync()) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) {
      continue;
    }

    final separatorIndex = line.indexOf('=');
    if (separatorIndex <= 0) {
      throw FormatException('Invalid credentials line in ${file.path}.');
    }

    final key = line.substring(0, separatorIndex).trim();
    final rawValue = line.substring(separatorIndex + 1).trim();
    values[key] = _unquote(rawValue);
  }

  return values;
}

String _unquote(String value) {
  if (value.length >= 2) {
    final first = value[0];
    final last = value[value.length - 1];
    if ((first == '"' && last == '"') || (first == "'" && last == "'")) {
      return value.substring(1, value.length - 1);
    }
  }

  return value;
}
