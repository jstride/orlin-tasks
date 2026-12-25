import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';

/// Native file pickers may need multiple copies of the complete buffer.
const maxAttachmentBytes = 10 * 1024 * 1024;

enum AttachmentFailure {
  cancelled,
  tooLarge,
  unsafeLink,
  downloadFailed,
  saveFailed,
  unavailable,
}

final class AttachmentCancellation {
  final _cancelled = Completer<void>();

  Future<void> get whenCancelled => _cancelled.future;
  bool get isCancelled => _cancelled.isCompleted;

  void cancel() {
    if (!isCancelled) _cancelled.complete();
  }

  void throwIfCancelled() {
    if (isCancelled) throw AttachmentFailure.cancelled;
  }
}

abstract interface class AttachmentDownloader {
  Future<Uint8List> download(Uri uri, AttachmentCancellation cancellation);
}

abstract interface class AttachmentSaver {
  /// Returns false when the user dismissed the system picker.
  Future<bool> save(String suggestedName, Uint8List bytes);
}

/// Runs only in response to Save or Download. No intermediate file, account
/// session, destination path or task mutation is needed here.
final class AttachmentTransfer {
  const AttachmentTransfer({required this.downloader, required this.saver});

  final AttachmentDownloader downloader;
  final AttachmentSaver saver;

  Future<bool> save(
    TaskAttachment file, {
    required int number,
    required AttachmentCancellation cancellation,
    required void Function() onChoosingDestination,
  }) async {
    cancellation.throwIfCancelled();
    final Uint8List bytes;
    switch (file) {
      case UnavailableTaskAttachment():
        throw AttachmentFailure.unavailable;
      case InlineTaskAttachment():
        if (file.byteLength > maxAttachmentBytes) {
          throw AttachmentFailure.tooLarge;
        }
        try {
          bytes = file.readBytes();
        } on FormatException {
          throw AttachmentFailure.unavailable;
        }
        if (bytes.length != file.byteLength) {
          throw AttachmentFailure.unavailable;
        }
      case LinkedTaskAttachment():
        bytes = await downloader.download(file.downloadUri, cancellation);
    }

    cancellation.throwIfCancelled();
    if (bytes.length > maxAttachmentBytes) throw AttachmentFailure.tooLarge;
    onChoosingDestination();
    cancellation.throwIfCancelled();
    try {
      return await saver.save(attachmentSaveName(file, number), bytes);
    } catch (_) {
      // Native failures can include private paths and file contents.
      throw AttachmentFailure.saveFailed;
    }
  }
}

final _invalid = RegExp(
  r'[\x00-\x1f\x7f-\x9f<>:"/\\|?*\u200B-\u200F\u2028-\u202E\u2060-\u206F\uFEFF]',
);
final _reserved = RegExp(
  r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³]|conin\$|conout\$)$',
  caseSensitive: false,
);

/// Only suggest a single portable filename. Never derive a name from a URL,
/// an HTTP header or a local path. Avoid executable or shell shortcut names.
String attachmentSaveName(TaskAttachment file, int number) {
  final name = file.name?.trim();
  if (name != null &&
      name.isNotEmpty &&
      !name.startsWith('.') &&
      !name.endsWith('.') &&
      utf8.encode(name).length <= 200 &&
      !_invalid.hasMatch(name) &&
      !_reserved.hasMatch(name.split('.').first.trimRight())) {
    final extension = name.split('.').last.toLowerCase();
    if (name.contains('.') && _fileExtensions.contains(extension)) return name;
    return '$name.bin';
  }
  final suffix = file.mediaType == 'text/plain' ? 'txt' : 'bin';
  return 'attachment-$number.$suffix';
}

const _fileExtensions = {
  'bin',
  'txt',
  'md',
  'pdf',
  'csv',
  'json',
  'ics',
  'vcf',
  'png',
  'jpg',
  'jpeg',
  'heic',
  'gif',
  'webp',
  'tif',
  'tiff',
  'mp3',
  'wav',
  'm4a',
  'mp4',
  'mov',
  'zip',
  'gz',
  'docx',
  'xlsx',
  'pptx',
  'odt',
  'ods',
  'odp',
};
