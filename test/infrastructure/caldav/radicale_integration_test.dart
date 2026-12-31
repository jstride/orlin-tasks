import 'dart:io';

import 'isolated_caldav_server.dart';

void main() {
  final python = Platform.environment['ORLIN_RADICALE_PYTHON'] ?? '';
  testIsolatedServer(
    name: 'Radicale',
    python: python,
    arguments: const ['test/infrastructure/caldav/radicale_fixture.py'],
    principalPath: '/orlin_test/',
    skipReason: python.isEmpty
        ? 'Set ORLIN_RADICALE_PYTHON to enable the disposable Radicale test.'
        : null,
  );
}
