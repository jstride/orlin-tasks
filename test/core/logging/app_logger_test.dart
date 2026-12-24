import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';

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

  test('drops sensitive fields in full, including quoted and folded data', () {
    for (final value in [
      'Authorization: Basic private==',
      'Authorization: Digest username="private user", nonce="private"',
      'Proxy-Authorization: Bearer private-token',
      '{"password": "private foo, bar=baz"}',
      'Cookie: session=private',
      'Token = private',
      'UID:private',
      'ETag: W/"private"',
      'localId=private',
      'description;ALTREP="cid:private":private text',
      'response=private',
      '<d:error>private</d:error>',
      'https://private.test/tasks',
      '/principal/private/1.ics',
      'INFO\r\n forged private line',
      'BEGIN:VCALENDAR\r\nSUMMARY:private\r\nEND:VCALENDAR',
    ]) {
      expect(redactLogText(value), '<redacted>', reason: value);
    }
    expect(
      redactLogText('PROPFIND status=401 duration=25ms'),
      'PROPFIND status=401 duration=25ms',
    );
  });

  test('keeps error and stack trace contents out of log exports', () async {
    final store = AppLogStore(printToConsole: false);
    addTearDown(store.dispose);
    store.addRecord(
      LogRecord(
        Level.WARNING,
        'GET failed duration=2ms',
        'caldav',
        const FormatException('private text', 'private source'),
        StackTrace.fromString('private path'),
      ),
    );
    final exported = (await store.exportText() as Success<String>).value;
    expect(exported, contains('GET failed duration=2ms'));
    expect(exported, contains('FormatException'));
    expect(exported, isNot(contains('private')));
    expect(store.entries.single.format(), exported);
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
