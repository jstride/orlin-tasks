import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/features/tasks/application/attachment_transfer.dart';
import 'package:orlin_tasks/infrastructure/attachments/http_attachment_downloader.dart';

void main() {
  final url = Uri.parse('https://files.example.test/a/document?token=private');
  late AttachmentCancellation cancellation;
  setUp(() => cancellation = AttachmentCancellation());

  Future<Uint8List> fetch(MockClientHandler handler) =>
      HttpAttachmentDownloader(clientFactory: () => MockClient(handler))
          .download(url, cancellation);

  test(
    'HTTP loopback redirects anonymously and preserves arbitrary bytes',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <HttpRequest>[];
      server.listen((request) async {
        requests.add(request);
        final response = request.response;
        if (request.uri.path == '/start') {
          response.statusCode = HttpStatus.found;
          response.headers.set(HttpHeaders.locationHeader, '/finish?q=signed');
          response.cookies.add(Cookie('private', 'value'));
        } else {
          response.add([0, 255, 42]);
        }
        await response.close();
      });
      final start = Uri.parse('http://127.0.0.1:${server.port}/start#part');
      final result = await const HttpAttachmentDownloader().download(
        start,
        cancellation,
      );
      expect(result, [0, 255, 42]);
      expect(requests.map((r) => r.uri.toString()), [
        '/start',
        '/finish?q=signed',
      ]);
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.headers['authorization'], isNull);
        expect(request.headers['proxy-authorization'], isNull);
        expect(request.headers['cookie'], isNull);
        expect(request.headers['referer'], isNull);
        expect(request.headers.value('accept-encoding'), 'identity');
      }
    },
  );

  test(
    'follows at most five same-origin redirects without credentials',
    () async {
      final statuses = [301, 302, 303, 307, 308];
      final requests = <http.Request>[];
      final result = await fetch((request) async {
        requests.add(request);
        if (requests.length > statuses.length) return http.Response('OK', 200);
        return http.Response(
          '',
          statuses[requests.length - 1],
          headers: {
            'location': 'next${requests.length}',
            'set-cookie': 'private=value',
          },
        );
      });
      expect(result, 'OK'.codeUnits);
      expect(requests.first.url, url);
      expect(requests.last.url, url.resolve('next5'));
      expect(requests, hasLength(6));
      for (final request in requests) {
        expect(request.followRedirects, isFalse);
        expect(request.headers, {'accept-encoding': 'identity'});
      }
    },
  );

  test('rejects invalid source URLs before creating a client', () async {
    final service = HttpAttachmentDownloader(
      clientFactory: () => fail('No request expected'),
    );
    for (final source in [
      '/relative',
      'file:///tmp/secret',
      'https:///nohost',
      'ftp://files.example.test/file',
      'https://username:pass@files.example.test/file',
      'https://files.example.test%40elsewhere.example.test/file',
      'https://files.example.test:0/file',
      'https://files.example.test:65536/file',
      'https://files.example.test:99999999999999999999999/file',
    ]) {
      await expectLater(
        service.download(Uri.parse(source), cancellation),
        throwsA(AttachmentFailure.unsafeLink),
      );
    }
  });

  test('blocks changes of origin, userinfo, downgrade and loops before the next GET', () async {
    for (final target in [
      '//elsewhere.example.test',
      'https://files.example.test:malformed/file',
      'https://files.example.test:99999999999999999999999/file',
      'https://[not-an-address]/file',
      'https://files.example.test:8443/file',
      'https://user:pass@files.example.test/file',
      'http://files.example.test/file',
      'file:///private',
      '#same-document',
      '',
      'invalid\nheader',
    ]) {
      var count = 0;
      await expectLater(
        fetch((request) async {
          count++;
          return http.Response('', 302, headers: {'location': target});
        }),
        throwsA(AttachmentFailure.unsafeLink),
      );
      expect(count, 1);
    }
  });

  test('stops an endless chain of distinct redirects', () async {
    var count = 0;
    await expectLater(
      fetch(
        (_) async =>
            http.Response('', 301, headers: {'location': '/next${++count}'}),
      ),
      throwsA(AttachmentFailure.unsafeLink),
    );
    expect(count, 6);
  });

  test(
    'refuses oversized declared and streamed bodies, even without a length',
    () async {
      for (final declared in [maxAttachmentBytes + 1, null]) {
        var cancelled = false;
        final body = StreamController<List<int>>(
          onCancel: () => cancelled = true,
        );
        if (declared == null) {
          body.add(Uint8List(maxAttachmentBytes));
          body.add([0]);
        }
        final service = HttpAttachmentDownloader(
          clientFactory: () => MockClient.streaming(
            (_, _) async => http.StreamedResponse(
              body.stream,
              200,
              contentLength: declared,
            ),
          ),
        );
        await expectLater(
          service.download(url, cancellation),
          throwsA(AttachmentFailure.tooLarge),
        );
        expect(cancelled, isTrue);
        await body.close();
      }
    },
  );

  test(
    'never saves partial responses, errors or unsupported encodings',
    () async {
      for (final response in [
        http.Response('partial', 206),
        http.Response('error page', 401),
        http.Response('error page', 503),
        http.Response('compressed', 200, headers: {'content-encoding': 'gzip'}),
      ]) {
        await expectLater(
          fetch((_) async => response),
          throwsA(AttachmentFailure.downloadFailed),
        );
      }
      final truncated = HttpAttachmentDownloader(
        clientFactory: () => MockClient.streaming(
          (_, _) async =>
              http.StreamedResponse(Stream.value([1]), 200, contentLength: 2),
        ),
      );
      await expectLater(
        truncated.download(url, cancellation),
        throwsA(AttachmentFailure.downloadFailed),
      );
      await expectLater(
        fetch((_) async => throw http.ClientException('private', url)),
        throwsA(AttachmentFailure.downloadFailed),
      );
    },
  );

  test('pre-cancelled requests never open a client', () async {
    cancellation.cancel();
    final service = HttpAttachmentDownloader(
      clientFactory: () => fail('No client expected'),
    );
    await expectLater(
      service.download(url, cancellation),
      throwsA(AttachmentFailure.cancelled),
    );
  });

  test(
    'cancelling during a streamed response discards the partial file',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final firstChunk = Completer<void>();
      server.listen((request) async {
        final response = request.response;
        response.add([42]);
        await response.flush();
        firstChunk.complete();
        // Leave the connection open. The client must stop the download.
      });
      final source = Uri.parse('http://127.0.0.1:${server.port}/slow');
      final result = const HttpAttachmentDownloader().download(
        source,
        cancellation,
      );
      await firstChunk.future;
      cancellation.cancel();
      await expectLater(result, throwsA(AttachmentFailure.cancelled));
    },
  );

  for (final cancel in [true, false]) {
    test(
      '${cancel ? "cancel" : "timeout"} aborts pending headers and blocks late redirects',
      () async {
        final late = Completer<http.StreamedResponse>();
        final started = Completer<void>();
        var requests = 0;
        var aborted = false;
        final service = HttpAttachmentDownloader(
          timeout: cancel
              ? const Duration(seconds: 30)
              : const Duration(milliseconds: 20),
          clientFactory: () => MockClient.streaming((request, _) {
            requests++;
            (request as http.Abortable).abortTrigger!.then(
              (_) => aborted = true,
            );
            started.complete();
            return late.future;
          }),
        );
        final result = service.download(url, cancellation);
        await started.future;
        if (cancel) cancellation.cancel();
        await expectLater(
          result,
          throwsA(
            cancel
                ? AttachmentFailure.cancelled
                : AttachmentFailure.downloadFailed,
          ),
        );
        late.complete(
          http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {'location': '/after'},
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(aborted, isTrue);
        expect(requests, 1);
      },
    );
  }
}
