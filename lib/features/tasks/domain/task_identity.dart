import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Generate independent identities before saving a new task to the queue.
/// The local key survives offline edits and retries until the server rekey.
String newTaskLocalId() => 'draft-${_randomUuid()}';

String newTaskUid() => _randomUuid();

String _randomUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Stable opaque keys for identities that have to agree across retries or
/// devices. Separate purposes and encode each component unambiguously.
String taskIdentityKey(String purpose, List<String> parts) =>
    sha256.convert(utf8.encode(jsonEncode([purpose, ...parts]))).toString();
