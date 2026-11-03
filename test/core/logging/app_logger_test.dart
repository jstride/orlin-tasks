import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';

void main() {
  test('redacts sensitive log values', () {
    final redacted = redactLogText(
      'authorization: Basic abc123 password=secret token=abc notes=private',
    );

    expect(redacted, isNot(contains('abc123')));
    expect(redacted, isNot(contains('secret')));
    expect(redacted, isNot(contains('private')));
    expect(redacted, contains('<redacted>'));
  });

  test('ring buffer keeps recent entries in order', () {
    final store = AppLogStore(maxEntries: 2, printToConsole: false);

    store.addRecord(LogRecord(Level.INFO, 'one', 'test'));
    store.addRecord(LogRecord(Level.WARNING, 'two', 'test'));
    store.addRecord(LogRecord(Level.SEVERE, 'three', 'test'));

    expect(store.entries.map((entry) => entry.message), ['two', 'three']);
    store.dispose();
  });
}
