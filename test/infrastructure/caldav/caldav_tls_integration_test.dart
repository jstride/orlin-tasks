import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';

const _username = 'private-user';
const _password = 'private-password';

AppError _expectTlsFailure(Result<CalDavDiscoveryResult> result) {
  final error = (result as Failure<CalDavDiscoveryResult>).error;
  expect(error.code, AppErrorCode.serverUnavailable);
  expect(
    error.message,
    'Could not establish a secure connection to the CalDAV server.',
  );
  return error;
}

void main() {
  test('a TLS error is reported safely without retrying discovery', () async {
    var attempts = 0;
    const cause = HandshakeException('private certificate details');
    final client = MockClient((_) async {
      attempts++;
      throw cause;
    });
    addTearDown(client.close);
    final result = await HttpCalDavDiscoveryService(client: client)
        .validateAccount(
          serverUrl: Uri.https('orlin-test.invalid', '/private-dav/'),
          username: _username,
          password: _password,
        );
    expect(attempts, 1);
    final error = _expectTlsFailure(result);
    expect(error.cause, same(cause));
    expect(error.toString(), isNot(contains(cause.message)));
  });

  final openssl = Platform.environment['ORLIN_CALDAV_OPENSSL'] ?? '';
  group(
    'CalDAV over loopback HTTPS',
    () {
      late AppLogStore logs;
      late Uri endpoint;
      late SecurityContext trust;
      final requests = <HttpRequest>[];

      Future<void> serve({String address = '127.0.0.1'}) async {
        // Create a new identity per test. The private key stays in the pipe
        // and the certificate is trusted only by the explicit test client.
        final output = await Process.run(openssl, [
          'req',
          '-new',
          '-x509',
          '-newkey',
          'ec',
          '-pkeyopt',
          'ec_paramgen_curve:prime256v1',
          '-nodes',
          '-days',
          '1',
          '-subj',
          '/CN=orlin-test.invalid',
          '-addext',
          'subjectAltName=IP:$address',
          '-keyout',
          '-',
        ]);
        if (output.exitCode != 0) fail('OpenSSL failed: ${output.stderr}');
        final pem = output.stdout as String;
        final split = pem.indexOf('-----BEGIN CERTIFICATE-----');
        if (split <= 0) fail('Expected a private key and a certificate.');
        final certificate = ascii.encode(pem.substring(split));
        final context = SecurityContext()
          ..useCertificateChainBytes(certificate)
          ..usePrivateKeyBytes(ascii.encode(pem.substring(0, split)));
        trust = SecurityContext()..setTrustedCertificatesBytes(certificate);
        final server = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          context,
        );
        addTearDown(() => server.close(force: true));
        endpoint = Uri.parse('https://127.0.0.1:${server.port}/private-dav/');
        requests.clear();
        server.listen((request) async {
          requests.add(request);
          await request.drain<void>();
          request.response
            ..statusCode = 207
            ..write('''
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/private-dav/</d:href>
    <d:propstat><d:prop>
      <d:current-user-principal><d:href>/private-principal/</d:href></d:current-user-principal>
    </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
</d:multistatus>''');
          await request.response.close();
        });
        logs = AppLogStore(printToConsole: false);
        configureAppLogging(logs);
        addTearDown(logs.dispose);
      }

      Future<Result<CalDavDiscoveryResult>> validate({
        SecurityContext? context,
      }) {
        final client = IOClient(
          HttpClient(context: context)..findProxy = (_) => 'DIRECT',
        );
        addTearDown(client.close);
        return HttpCalDavDiscoveryService(client: client).validateAccount(
          serverUrl: endpoint,
          username: _username,
          password: _password,
        );
      }

      final basic = base64Encode(utf8.encode('$_username:$_password'));
      void checkDiagnostics(RegExp expected, {String message = ''}) {
        final text = logs.entries.map((entry) => entry.format()).join('\n');
        expect(text, contains(expected));
        for (final value in [
          _username,
          _password,
          basic,
          endpoint.host,
          endpoint.path,
          'private-principal',
          'orlin-test.invalid',
          'CERTIFICATE_VERIFY_FAILED',
        ]) {
          expect('$text $message', isNot(contains(value)));
        }
      }

      void expectRejection(Result<CalDavDiscoveryResult> result) {
        expect(requests, isEmpty);
        final error = _expectTlsFailure(result);
        expect(error.cause, isA<HandshakeException>());
        checkDiagnostics(
          RegExp(r'PROPFIND failed type=HandshakeException duration=\d+ms'),
          message: error.toString(),
        );
      }

      test('rejects an untrusted issuer before sending credentials', () async {
        await serve();
        expectRejection(await validate());
      });

      test('rejects a trusted certificate for a different host', () async {
        await serve(address: '127.0.0.2');
        expectRejection(await validate(context: trust));
      });

      test(
        'discovers a principal over an authenticated TLS connection',
        () async {
          await serve();
          final result = await validate(context: trust);
          final discovered = (result as Success<CalDavDiscoveryResult>).value;
          expect(
            discovered.principalUrl,
            endpoint.resolve('/private-principal/'),
          );
          final request = requests.single;
          expect(request.method, 'PROPFIND');
          expect(request.requestedUri, endpoint);
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            'Basic $basic',
          );
          checkDiagnostics(RegExp(r'PROPFIND status=207 duration=\d+ms'));
        },
      );
    },
    skip: openssl.isEmpty
        ? 'Set ORLIN_CALDAV_OPENSSL to run the TLS tests.'
        : false,
  );
}
