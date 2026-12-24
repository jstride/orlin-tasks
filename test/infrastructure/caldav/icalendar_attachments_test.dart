import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_attachments.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

void main() {
  final now = DateTime.utc(2026, 12, 24);
  Task task(String properties, {int? index, String before = ''}) => Task(
    localId: 'one',
    accountId: 'demo',
    collectionId: 'list',
    uid: 'one',
    title: 'Test',
    status: TaskStatus.needsAction,
    createdAt: now,
    updatedAt: now,
    syncStatus: TaskSyncStatus.synced,
    sourceCalendarData:
        'BEGIN:VCALENDAR\r\n${before}BEGIN:VTODO\r\n'
        'UID:one\r\n$properties\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
    sourceTodoIndex: index,
  );

  const textHeader = 'ATTACH;FMTTYPE=text/plain;ENCODING=BASE64;VALUE=BINARY:';
  const link = 'ATTACH:https://files.example.test/plan?token=hidden';
  const override =
      'BEGIN:VTODO\r\nUID:one\r\nRECURRENCE-ID:20261224T090000Z\r\n'
      '$link\r\nEND:VTODO\r\n';

  test('the G01 import fixture previews offline and retains binary data', () {
    final data = File('test/fixtures/phase5a-attachments.ics')
        .readAsStringSync();
    final sample = task('')
        .copyWith(uid: 'phase5a-g01@orlin.invalid', sourceCalendarData: data);
    final files = readTaskAttachments(sample);
    expect(files, hasLength(3));
    expect(
      (files[0] as InlineTaskAttachment).previewText(),
      'Orlin can read this offline.',
    );
    expect((files[1] as InlineTaskAttachment).readBytes(), [0, 1, 2]);
    expect((files[2] as LinkedTaskAttachment).host, 'files.example.invalid');
  });

  test('repeated files belong to the selected task, excluding alarm media', () {
    final sample = task(
      'ATT\r\n ACH;FMTTYPE=TEXT/PLAIN;FILENAME="Notes; 1:2.txt";'
      'value=binary;encoding=base64:SGV\r\n\tsbG8=\r\n'
      '$link\r\n$link\r\n'
      'BEGIN:VALARM\r\nACTION:AUDIO\r\nATTACH:cid:alarm\r\nEND:VALARM',
      before: override,
      index: 1,
    );
    final files = readTaskAttachments(sample);
    expect(files, hasLength(3));
    final first = files.first as InlineTaskAttachment;
    expect(first.name, 'Notes; 1:2.txt');
    expect(first.byteLength, 5);
    expect(first.previewText(), 'Hello');
    expect(files.skip(1).cast<LinkedTaskAttachment>().map((f) => f.host), [
      'files.example.test',
      'files.example.test',
    ]);
    expect(
      readTaskAttachments(sample.copyWith(sourceTodoIndex: 0)),
      hasLength(1),
    );
  });

  test('missing, mismatched or ambiguous task identity exposes no file', () {
    for (final sample in [
      task(link).copyWith(clearSourceCalendarData: true),
      task(link).copyWith(uid: 'other'),
      task(link, before: override),
      task(link, index: 9),
      task('UID:one\r\n$link'),
      task('ATTACH;FILENAME="open:bad'),
      task('BEGIN:VALARM\r\n$link\r\nEND:VALARM'),
    ]) {
      expect(readTaskAttachments(sample), isEmpty);
    }
  });

  test('folded inline bytes round-trip without guessing a media type', () {
    final bytes = List.generate(128 * 1024, (i) => i % 256);
    final line = 'ATTACH;VALUE=BINARY;ENCODING=BASE64:${base64.encode(bytes)}';
    final folded = foldContentLine(line);
    expect(unfoldContentLines(folded), [line]);
    final file =
        readTaskAttachments(task(folded)).single as InlineTaskAttachment;
    expect(file.mediaType, 'application/octet-stream');
    expect(file.byteLength, bytes.length);
    expect(file.readBytes(), bytes);
    expect(file.canPreview, isFalse);
  });

  test('only small UTF-8 plain text can be previewed', () {
    final value = base64.encode(utf8.encode('Café 📋\n<test>'));
    InlineTaskAttachment inline(String line) =>
        readTaskAttachments(task(line)).single as InlineTaskAttachment;
    expect(inline('$textHeader$value').previewText(), 'Café 📋\n<test>');
    expect(inline('$textHeader/w==').previewText(), isNull);
    expect(inline('${textHeader}AA==').previewText(), isNull);
    expect(
      inline('$textHeader$value'.replaceFirst('plain', 'html')).previewText(),
      isNull,
    );
    final large = inline('$textHeader${'YWFh' * 11000}');
    expect(large.canPreview, isFalse);
    expect(large.previewText(), isNull);
    expect(large.readBytes(), hasLength(33000));
  });

  test('invalid encodings and unsupported links do not hide later files', () {
    for (final bad in [
      'ATTACH;VALUE=BINARY:SGVsbG8=',
      'ATTACH;ENCODING=BASE64:SGVsbG8=',
      'ATTACH;VALUE=URI;VALUE=BINARY;ENCODING=BASE64:SGVsbG8=',
      'ATTACH;ENCODING=BASE64;ENCODING=8BIT;VALUE=BINARY:SGVsbG8=',
      for (final data in ['', 'AA', 'AA!A', 'AA-_', 'A===', 'AB==', '%2BA'])
        '$textHeader$data',
      'ATTACH:file:///local/file',
      'ATTACH:javascript:open()',
      'ATTACH:https://user:pass@files.example.test/plan',
      'ATTACH:https:///missing',
      'ATTACH:/relative',
    ]) {
      final files = readTaskAttachments(task('$bad\r\n$link'));
      expect(files.first, isA<UnavailableTaskAttachment>(), reason: bad);
      expect(files.last, isA<LinkedTaskAttachment>());
    }
  });

  test('linked metadata hides paths, tokens and unsafe file labels', () {
    for (final bad in ['../file', 'x^ny', 'a\u202Etxt.exe', 'C:\\notes']) {
      final file =
          readTaskAttachments(
                task(
                  'ATTACH;VALUE=URI;FILENAME="$bad":http://example.test/secret?key=123',
                ),
              ).single
              as LinkedTaskAttachment;
      expect(file.name, isNull);
      expect(file.host, 'example.test');
    }
  });
}
