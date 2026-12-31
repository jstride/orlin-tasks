import 'dart:io';

import 'isolated_caldav_server.dart';

void main() {
  final env = Platform.environment;
  for (final server in ['baikal', 'nextcloud']) {
    final baikal = server == 'baikal';
    final key = 'ORLIN_${server.toUpperCase()}_ARCHIVE';
    final archive = env[key] ?? '';
    testIsolatedServer(
      name: baikal ? 'Baïkal 0.13.1' : 'Nextcloud 33.0.12',
      python:
          env['ORLIN_CALDAV_PYTHON'] ??
          (Platform.isWindows ? 'wsl' : 'python3'),
      arguments: [
        'test/infrastructure/caldav/php_caldav_fixture.py',
        server,
        archive,
        env['ORLIN_CALDAV_PHP'] ?? 'php',
      ],
      basePath: baikal ? '/dav.php/' : '/remote.php/dav/',
      principalPath: baikal
          ? '/dav.php/principals/orlin_test/'
          : '/remote.php/dav/principals/users/orlin_test/',
      secondName: baikal ? 'second' : 'second (owner)',
      digest: baikal,
      // Nextcloud hides denied writes to a shared task behind a 404.
      refusalStatus: baikal ? 403 : 404,
      skipReason: archive.isEmpty
          ? 'Set $key to enable the disposable test.'
          : null,
    );
  }
}
