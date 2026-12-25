import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:orlin_tasks/features/tasks/application/attachment_transfer.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';

/// A separate, anonymous client for each user-requested download. Never use
/// a CalDAV session, even when the link points back to the account's server.
final class HttpAttachmentDownloader implements AttachmentDownloader {
  const HttpAttachmentDownloader({
    this._clientFactory,
    this.timeout = const Duration(seconds: 30),
  });

  final http.Client Function()? _clientFactory;
  final Duration timeout;

  @override
  Future<Uint8List> download(
    Uri uri,
    AttachmentCancellation cancellation,
  ) async {
    cancellation.throwIfCancelled();
    if (!LinkedTaskAttachment.accepts(uri)) throw AttachmentFailure.unsafeLink;
    final client =
        _clientFactory?.call() ??
        IOClient(HttpClient()..autoUncompress = false);
    final abort = Completer<void>();
    try {
      // One deadline covers DNS, redirects, response headers and all bytes.
      // Cancellation must return even while the socket is still connecting.
      return await Future.any<Uint8List>([
        _fetch(client, uri, abort, cancellation),
        cancellation.whenCancelled.then<Uint8List>(
          (_) => throw AttachmentFailure.cancelled,
        ),
      ]).timeout(timeout);
    } on AttachmentFailure {
      rethrow;
    } catch (_) {
      // Transport errors can include a signed URL or response body.
      cancellation.throwIfCancelled();
      throw AttachmentFailure.downloadFailed;
    } finally {
      abort.complete();
      client.close();
    }
  }

  Future<Uint8List> _fetch(
    http.Client client,
    Uri original,
    Completer<void> abort,
    AttachmentCancellation cancellation,
  ) async {
    var uri = original.removeFragment();
    final visited = <Uri>{};
    while (true) {
      cancellation.throwIfCancelled();
      if (abort.isCompleted) throw AttachmentFailure.downloadFailed;
      if (visited.length > 5 || !visited.add(uri)) {
        throw AttachmentFailure.unsafeLink;
      }
      final request =
          http.AbortableRequest('GET', uri, abortTrigger: abort.future)
            ..followRedirects = false
            ..headers['accept-encoding'] = 'identity';
      final response = await client.send(request);
      if (response.statusCode == HttpStatus.ok) {
        return _readBytes(response, abort, cancellation);
      }
      // Never buffer an error page or wait for a redirect body to finish.
      await response.stream.listen(null).cancel();
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        throw AttachmentFailure.downloadFailed;
      }
      final location = response.headers['location'];
      if (location == null ||
          location.isEmpty ||
          location.contains(RegExp(r'[\x00-\x20\x7f\\]'))) {
        throw AttachmentFailure.unsafeLink;
      }
      final target = Uri.tryParse(location);
      if (target == null) throw AttachmentFailure.unsafeLink;
      uri = uri.resolveUri(target).removeFragment();
      if (!LinkedTaskAttachment.accepts(uri) || uri.origin != original.origin) {
        throw AttachmentFailure.unsafeLink;
      }
    }
  }
}

Future<Uint8List> _readBytes(
  http.StreamedResponse response,
  Completer<void> abort,
  AttachmentCancellation cancellation,
) async {
  final length = response.contentLength;
  final encoding = response.headers['content-encoding']?.toLowerCase();
  if (length != null && length > maxAttachmentBytes) {
    await response.stream.listen(null).cancel();
    throw AttachmentFailure.tooLarge;
  }
  if (encoding != null && encoding != 'identity') {
    await response.stream.listen(null).cancel();
    throw AttachmentFailure.downloadFailed;
  }
  final bytes = BytesBuilder();
  await for (final chunk in response.stream) {
    cancellation.throwIfCancelled();
    if (abort.isCompleted) throw AttachmentFailure.downloadFailed;
    if (chunk.length > maxAttachmentBytes - bytes.length) {
      throw AttachmentFailure.tooLarge;
    }
    bytes.add(chunk);
  }
  if (length != null && length != bytes.length) {
    throw AttachmentFailure.downloadFailed;
  }
  return bytes.takeBytes();
}
