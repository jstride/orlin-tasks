import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/application/attachment_transfer.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';

void main() {
  InlineTaskAttachment inline(String? name, {int length = 3}) =>
      InlineTaskAttachment(
        name: name,
        mediaType: 'application/octet-stream',
        byteLength: length,
        readBytes: () => Uint8List.fromList([0, 1, 2]),
      );

  test('suggestions never escape the chosen directory or use device names', () {
    for (final name in [
      null,
      '',
      '.',
      '..',
      '.env',
      'C:note',
      '../file',
      r'..\file',
      'a*.txt',
      'COM1.txt',
      'nul .txt',
      'aux',
      'LPT².bin',
      'PRN.v1.txt',
      'conout\$.txt',
      'a\nfile',
      'safe\u202Etxt.exe',
      'file\u0000.txt',
      'dir.',
      '日' * 100,
    ]) {
      expect(
        attachmentSaveName(inline(name), 2),
        'attachment-2.bin',
        reason: name,
      );
    }
    expect(attachmentSaveName(inline('Café 📋.pdf'), 2), 'Café 📋.pdf');
    expect(attachmentSaveName(inline('Notes.txt'), 2), 'Notes.txt');
    expect(attachmentSaveName(inline('Sample.bin'), 2), 'Sample.bin');
    expect(attachmentSaveName(inline('fake.txt.lnk'), 2), 'fake.txt.lnk.bin');
    expect(attachmentSaveName(inline('task.EXE'), 2), 'task.EXE.bin');
  });

  final linked = LinkedTaskAttachment(
    name: null,
    mediaType: 'text/plain',
    downloadUri: Uri.parse('https://example.test/private/name?key=secret'),
  );
  late _Ports ports;
  late AttachmentCancellation cancel;
  setUp(() {
    ports = _Ports();
    cancel = AttachmentCancellation();
  });
  Future<bool> save(TaskAttachment file) =>
      AttachmentTransfer(downloader: ports, saver: ports).save(
        file,
        number: 3,
        cancellation: cancel,
        onChoosingDestination: () => ports.choices++,
      );

  test(
    'inline files save offline, including cancellation by the picker',
    () async {
      expect(await save(inline('Sample.bin')), isTrue);
      expect(ports.fileName, 'Sample.bin');
      expect(ports.data, [0, 1, 2]);
      ports.dismiss = true;
      expect(await save(inline('Notes.txt')), isFalse);
      expect(ports.uri, isNull);
    },
  );

  test(
    'a link goes only to the downloader and never supplies a filename',
    () async {
      expect(await save(linked), isTrue);
      expect(ports.uri, linked.downloadUri);
      expect(ports.fileName, 'attachment-3.txt');
      expect(ports.data, [42, 255]);
    },
  );

  test('neither an invalid nor an oversized file opens the picker', () async {
    final large = InlineTaskAttachment(
      name: null,
      mediaType: 'text/plain',
      byteLength: maxAttachmentBytes + 1,
      readBytes: () => fail('must not decode'),
    );
    await expectLater(save(large), throwsA(AttachmentFailure.tooLarge));
    await expectLater(
      save(inline('a', length: 2)),
      throwsA(AttachmentFailure.unavailable),
    );
    await expectLater(
      save(
        const UnavailableTaskAttachment(name: null, mediaType: 'text/plain'),
      ),
      throwsA(AttachmentFailure.unavailable),
    );
    expect(ports.choices, 0);
    expect(ports.fileName, isNull);
  });

  test('a cancelled download cannot open a late picker', () async {
    final pending = save(linked);
    cancel.cancel();
    await expectLater(pending, throwsA(AttachmentFailure.cancelled));
    expect(ports.choices, 0);
    expect(ports.fileName, isNull);
  });

  test('platform errors are private', () async {
    ports.fail = true;
    await expectLater(save(linked), throwsA(AttachmentFailure.saveFailed));
  });
}

class _Ports implements AttachmentDownloader, AttachmentSaver {
  Uri? uri;
  int choices = 0;
  String? fileName;
  Uint8List? data;
  bool dismiss = false;
  bool fail = false;

  @override
  Future<Uint8List> download(
    Uri uri,
    AttachmentCancellation cancellation,
  ) async {
    this.uri = uri;
    return Uint8List.fromList([42, 255]);
  }

  @override
  Future<bool> save(String suggestedName, Uint8List bytes) async {
    if (fail) throw Exception('private path');
    fileName = suggestedName;
    data = bytes;
    return !dismiss;
  }
}
