import 'dart:convert';
import 'dart:typed_data';

/// A read-only view of an attachment in a task's cached source. No file is
/// opened, written or fetched when building the list.
sealed class TaskAttachment {
  const TaskAttachment({required this.name, required this.mediaType});

  final String? name;
  final String mediaType;
}

final class InlineTaskAttachment extends TaskAttachment {
  const InlineTaskAttachment({
    required super.name,
    required super.mediaType,
    required this.byteLength,
    required this.readBytes,
  });

  final int byteLength;
  final Uint8List Function() readBytes;

  // Keep rendering work bounded even for a large, valid inline file.
  bool get canPreview => mediaType == 'text/plain' && byteLength <= 32 * 1024;

  String? previewText() {
    if (!canPreview) return null;
    try {
      final text = utf8.decode(readBytes());
      if (text.trim().isEmpty ||
          text.contains(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'))) {
        return null;
      }
      return text;
    } on FormatException {
      return null;
    }
  }
}

final class LinkedTaskAttachment extends TaskAttachment {
  const LinkedTaskAttachment({
    required super.name,
    required super.mediaType,
    required this.downloadUri,
  });

  /// Only the download service needs the whole link. Never display or log it.
  final Uri downloadUri;

  String get host => downloadUri.host;
  bool get isSecure => downloadUri.scheme == 'https';

  static bool accepts(Uri uri) {
    try {
      return (uri.scheme == 'https' || uri.scheme == 'http') &&
          uri.host.isNotEmpty &&
          !uri.host.contains('%') &&
          uri.userInfo.isEmpty &&
          uri.port > 0 &&
          uri.port <= 65535;
    } on FormatException {
      return false;
    }
  }
}

/// Invalid or unsupported data still belongs to the task and must round-trip.
final class UnavailableTaskAttachment extends TaskAttachment {
  const UnavailableTaskAttachment({
    required super.name,
    required super.mediaType,
  });
}
