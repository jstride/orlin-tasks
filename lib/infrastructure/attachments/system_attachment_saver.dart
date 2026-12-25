import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:orlin_tasks/features/tasks/application/attachment_transfer.dart';

/// The platform owns the destination, overwrite prompt and write. A returned
/// URI may be a document provider rather than a filesystem path.
final class SystemAttachmentSaver implements AttachmentSaver {
  const SystemAttachmentSaver();

  @override
  Future<bool> save(String suggestedName, Uint8List bytes) async {
    final result = await FilePicker.saveFile(
      dialogTitle: 'Save attachment',
      fileName: suggestedName,
      bytes: bytes,
      windowsOptions: const WindowsOptions(lockParentWindow: true),
    );
    return result != null;
  }
}
