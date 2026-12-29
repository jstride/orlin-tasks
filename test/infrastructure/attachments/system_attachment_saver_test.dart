import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/features/tasks/application/attachment_transfer.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';
import 'package:orlin_tasks/infrastructure/attachments/http_attachment_downloader.dart';
import 'package:orlin_tasks/infrastructure/attachments/system_attachment_saver.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_attachments.dart';

void main() {
  final now = DateTime.utc(2026, 12, 24);
  List<TaskAttachment> attachments(String fixture, String uid) =>
      readTaskAttachments(
        Task(
          localId: uid,
          uid: uid,
          accountId: 'demo',
          collectionId: 'list',
          title: 'Attachment check',
          status: TaskStatus.needsAction,
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
          sourceCalendarData: File('test/fixtures/$fixture').readAsStringSync(),
          sourceTodoIndex: 0,
        ),
      );

  late _Picker picker;
  late AttachmentTransfer transfer;
  final requests = <Uri>[];
  setUp(() {
    final previous = FilePickerPlatform.instance;
    addTearDown(() => FilePickerPlatform.instance = previous);
    picker = _Picker();
    FilePickerPlatform.instance = picker;
    requests.clear();
    transfer = AttachmentTransfer(
      downloader: HttpAttachmentDownloader(
        clientFactory: () => MockClient((request) async {
          requests.add(request.url);
          return http.Response('Request for Comments: 4791', 200);
        }),
      ),
      saver: const SystemAttachmentSaver(),
    );
  });

  Future<bool> save(TaskAttachment file) => transfer.save(
    file,
    number: 1,
    cancellation: AttachmentCancellation(),
    onChoosingDestination: () {},
  );

  test(
    'G01 passes exact offline bytes to the picker and supports retry',
    () async {
      final files = attachments(
        'phase5a-attachments.ics',
        'phase5a-g01@orlin.invalid',
      );
      picker.destination = Uri.parse('content://documents/notes');
      expect(await save(files.first), isTrue);
      expect(picker.name, 'Notes.txt');
      expect(picker.bytes, 'Orlin can read this offline.'.codeUnits);

      picker.destination = null;
      expect(await save(files[1]), isFalse);
      picker.destination = Uri.file('/output/Sample.bin');
      expect(await save(files[1]), isTrue);
      expect(picker.name, 'Sample.bin');
      expect(picker.bytes, [0, 1, 2]);
      expect(requests, isEmpty);
    },
  );

  test(
    'G02 downloads only on request and supplies the suggested filename',
    () async {
      final file = attachments(
        'phase5-followup.ics',
        'phase5-g02@orlin.invalid',
      ).single;
      expect(requests, isEmpty);
      picker.destination = Uri.parse('content://documents/caldav');
      expect(await save(file), isTrue);
      expect(requests, [
        Uri.parse('https://www.rfc-editor.org/rfc/rfc4791.txt'),
      ]);
      expect(picker.name, 'CalDAV.txt');
      expect(picker.bytes, 'Request for Comments: 4791'.codeUnits);
    },
  );
}

// Only replace the platform boundary. Exercise the real FilePicker facade.
class _Picker extends FilePickerPlatform {
  Uri? destination;
  String? name;
  Uint8List? bytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    name = fileName;
    this.bytes = bytes;
    return destination;
  }
}
