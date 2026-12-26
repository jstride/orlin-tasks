part of 'caldav_discovery_service.dart';

/// One account operation. Never cache passwords, challenges or client nonces
/// globally. The session validates the HTTPS origin and credentials first.
class _CalDavAuthentication {
  _CalDavAuthentication(this._username, this._password);

  final String _username;
  final String _password;
  final _counts = <(String, String), int>{};

  Future<http.Response> send(
    http.Client client,
    http.Request request,
    Completer<void> abort,
  ) async {
    Future<http.StreamedResponse> attempt(String authorization) {
      // A sent request is finalised. Rebuild from the original bytes and
      // conditional headers, never from a response, redirect or domain hint.
      final outgoing =
          http.AbortableRequest(
              request.method,
              request.url,
              abortTrigger: abort.future,
            )
            ..followRedirects = false
            ..headers.addAll(request.headers)
            ..headers['authorization'] = authorization
            ..bodyBytes = request.bodyBytes;
      return client.send(outgoing);
    }

    final basic = base64Encode(utf8.encode('$_username:$_password'));
    // A pooled connection can close between two syncs. Retry only the
    // initial discovery/query read, before headers, under the same deadline.
    late http.StreamedResponse initial;
    try {
      initial = await attempt('Basic $basic');
    } on http.ClientException catch (error) {
      if (abort.isCompleted ||
          error is http.RequestAbortedException ||
          (request.method != 'PROPFIND' && request.method != 'REPORT')) {
        rethrow;
      }
      HttpCalDavDiscoveryService._log.info(
        'Remote CalDAV ${request.method} retrying read before headers '
        'type=${error.runtimeType}',
      );
      initial = await attempt('Basic $basic');
    }
    final response = await http.Response.fromStream(initial);
    // Only a definitive 401 can authorise a Digest attempt. A late 401
    // after timeout must not send a second write, even on a non-aborting client.
    if (response.statusCode != 401 || abort.isCompleted) return response;
    final offer = _selectDigest(response.headers['www-authenticate']);
    if (offer == null) return response;

    final key = (offer.realm, offer.nonce);
    final count = _counts[key] = (_counts[key] ?? 0) + 1;
    final digest = offer.authorization(request, _username, _password, count);
    return http.Response.fromStream(await attempt(digest));
  }
}

class _Digest {
  const _Digest({
    required this.hash,
    required this.algorithm,
    required this.realm,
    required this.nonce,
    required this.opaque,
    required this.qop,
    required this.userhash,
  });

  final Hash hash;
  final String algorithm;
  final String realm;
  final String nonce;
  final String? opaque;
  final String? qop;
  final bool userhash;

  /// RFC 7616 sections 3.4.1–3.4.4. Digest covers the encoded request target,
  /// including its query. auth-int also covers the exact bytes on the wire.
  String authorization(
    http.Request request,
    String user,
    String password,
    int count,
  ) {
    String h(String value) => hash.convert(utf8.encode(value)).toString();
    final url = request.url;
    final path = url.path.isEmpty ? '/' : url.path;
    final uri = url.hasQuery ? '$path?${url.query}' : path;
    final nc = count.toRadixString(16).padLeft(8, '0');
    final random = Random.secure();
    final cnonce = base64Url.encode(
      List.generate(18, (_) => random.nextInt(256)),
    );
    final session = algorithm.endsWith('-sess');
    final credentials = h('$user:$realm:$password');
    final ha1 = session ? h('$credentials:$nonce:$cnonce') : credentials;
    final body = qop == 'auth-int' ? ':${hash.convert(request.bodyBytes)}' : '';
    final ha2 = h('${request.method}:$uri$body');
    // Older RFC 2617 servers can omit the qop directive.
    final response = qop == null
        ? h('$ha1:$nonce:$ha2')
        : h('$ha1:$nonce:$nc:$cnonce:$qop:$ha2');
    final fields = [
      if (userhash)
        'username="${h('$user:$realm')}"'
      else if (user.codeUnits.any((c) => c > 0x7e))
        "username*=UTF-8''${_encodedUsername(user)}"
      else
        'username=${_quoted(user)}',
      'realm=${_quoted(realm)}',
      'nonce=${_quoted(nonce)}',
      'uri=${_quoted(uri)}',
      'algorithm=$algorithm',
      if (qop != null) ...['qop=$qop', 'nc=$nc'],
      if (qop != null || session) 'cnonce="$cnonce"',
      if (opaque case final value?) 'opaque=${_quoted(value)}',
      if (userhash) 'userhash=true',
      'response="$response"',
    ];
    return 'Digest ${fields.join(', ')}';
  }
}

String _encodedUsername(String value) => utf8
    .encode(value)
    .map((byte) => '%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}')
    .join();

String _quoted(String value) =>
    '"${value.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';

_Digest? _selectDigest(String? header) {
  if (header == null ||
      header.length > 16384 ||
      RegExp(r'[\x00-\x08\x0a-\x1f\x7f]').hasMatch(header)) {
    return null;
  }
  _Digest? legacy;
  for (final params in _offers(header)) {
    final realm = params['realm'];
    final nonce = params['nonce'];
    if (realm == null || nonce == null || nonce.isEmpty) continue;
    if ((params['charset'] ?? 'utf-8').toLowerCase() != 'utf-8') continue;
    final name = (params['algorithm'] ?? 'MD5').toUpperCase();
    final session = name.endsWith('-SESS');
    final base = session ? name.substring(0, name.length - 5) : name;
    final hash = switch (base) {
      'SHA-512-256' => sha512256,
      'SHA-256' => sha256,
      'MD5' => md5,
      _ => null,
    };
    if (hash == null) continue;
    String? qop;
    if (params['qop'] case final options?) {
      final values = options.toLowerCase().split(',').map((v) => v.trim());
      if (values.contains('auth')) {
        qop = 'auth';
      } else if (values.contains('auth-int')) {
        qop = 'auth-int';
      } else {
        continue;
      }
    }
    final challenge = _Digest(
      hash: hash,
      algorithm: session ? '$base-sess' : base,
      realm: realm,
      nonce: nonce,
      opaque: params['opaque'],
      qop: qop,
      userhash: params['userhash']?.toLowerCase() == 'true',
    );
    // Prefer a SHA-2 offer. Retain MD5 only for older WebDAV servers.
    if (base != 'MD5') return challenge;
    legacy ??= challenge;
  }
  return legacy;
}

// WWW-Authenticate can contain several challenges. A comma inside a quoted
// realm, opaque token or qop list must never start a new challenge.
Iterable<Map<String, String>> _offers(String header) sync* {
  final scheme = RegExp(r'^Digest +', caseSensitive: false);
  final parameter = RegExp(r'^([a-zA-Z0-9_-]+)[ \t]*=[ \t]*');
  final token = RegExp(r"^[!#$%&'*+.^_|~a-zA-Z0-9-]+$");
  final quoted = RegExp(r'^"((?:[^"\\]|\\.)*)"$');
  Map<String, String>? current;
  var start = 0;
  var inQuote = false;
  for (var i = 0; i <= header.length; i++) {
    if (i < header.length) {
      if (inQuote && header[i] == '\\') {
        i++;
        continue;
      }
      if (header[i] == '"') inQuote = !inQuote;
      if (header[i] != ',' || inQuote) continue;
    }
    if (inQuote) return;
    var field = header.substring(start, i).trim();
    start = i + 1;
    if (field.isEmpty) continue;
    if (!parameter.hasMatch(field)) {
      if (current != null) yield current;
      final match = scheme.firstMatch(field);
      current = match == null ? null : <String, String>{};
      if (match == null) continue;
      field = field.substring(match.end);
    }
    if (current == null) continue;
    final match = parameter.firstMatch(field);
    final name = match?[1]?.toLowerCase();
    if (match == null || name == null || current.containsKey(name)) {
      current = null;
      continue;
    }
    final value = field.substring(match.end);
    final unquoted = quoted.firstMatch(value)?[1];
    if (unquoted != null) {
      current[name] = unquoted.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);
    } else if (token.hasMatch(value)) {
      current[name] = value;
    } else {
      current = null;
    }
  }
  if (current != null && !inQuote) yield current;
}
