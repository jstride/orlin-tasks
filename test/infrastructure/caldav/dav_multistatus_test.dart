import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:orlin_tasks/infrastructure/caldav/dav_multistatus.dart';

String _multi(String responses) =>
    '''
<multistatus xmlns="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"
    xmlns:a="http://apple.com/ns/ical/" xmlns:x="urn:unrelated">
  $responses
</multistatus>''';

String _resource(String body, {String href = '/tasks/'}) =>
    '<response><href>$href</href>$body</response>';

String _props(String properties, [String status = '200 OK']) => '''
<propstat><prop>$properties</prop><status>HTTP/1.1 $status</status></propstat>''';

DavMultiStatus _parse(String xml) => DavMultiStatus.parse(
  http.Response.bytes(
    utf8.encode(xml),
    207,
    headers: const {'content-type': 'application/xml'},
  ),
);

void main() {
  final url = Uri.parse('https://example.test/tasks/');
  const name = '<displayname/>';
  const color = '<a:calendar-color/>';

  group('DAV multistatus', () {
    test('uses only direct children in the expected namespace', () {
      final result = _parse(
        _multi('''
<x:response/>
<x:extension><response/></x:extension>
<response>
  <x:href>/wrong/</x:href>
  <href> /tasks/ </href>
  <x:propstat/>
  <propstat>
    <x:prop><displayname>Wrong</displayname></x:prop>
    <prop>
      <x:displayname>Wrong</x:displayname>
      <x:wrapper><displayname>Wrong</displayname></x:wrapper>
      <displayname> Café <x:noise>Wrong</x:noise><![CDATA[📋]]> </displayname>
      <c:calendar-data>UID:résumé-📋
SUMMARY:Tâche</c:calendar-data>
      <current-user-principal><unauthenticated/></current-user-principal>
    </prop>
    <x:status>HTTP/1.1 500 Failed</x:status>
    <status>HTTP/1.1 200 OK</status>
  </propstat>
</response>'''),
      );
      final entry = result.singleFor(url);
      expect(entry.href, '/tasks/');
      expect(entry.text(davNamespace, 'displayname'), 'Café 📋');
      expect(
        entry.requireText(calDavNamespace, 'calendar-data'),
        'UID:résumé-📋\nSUMMARY:Tâche',
      );
      final principal = entry.requireProperty(
        davNamespace,
        'current-user-principal',
      );
      expect(
        principal.getElement('unauthenticated', namespaceUri: davNamespace),
        isNotNull,
      );
    });

    test('valid empty REPORT contains no resources', () {
      final result = _parse('<d:multistatus xmlns:d="DAV:"/>');
      expect(result.responses, isEmpty);
      expect(() => result.singleFor(url), throwsFormatException);
    });

    test('rejects an HTTP success without a 207 status', () {
      expect(
        () => DavMultiStatus.parse(http.Response(_multi(''), 200)),
        throwsFormatException,
      );
    });

    test('a failed response invalidates the full REPORT', () {
      final success = _resource(_props(name));
      final failure = _resource(
        '<status>HTTP/1.1 403 Forbidden</status>',
        href: '/other/',
      );
      expect(() => _parse(_multi('$success$failure')), throwsFormatException);
    });

    test(
      'missing or 404 optional properties do not invalidate good properties',
      () {
        final entry = _parse(
          _multi(
            _resource(
              _props(name) +
                  _props('$color<getetag>stale</getetag>', '404 Not Found'),
            ),
          ),
        ).singleFor(url);
        expect(
          entry.property(appleCalendarNamespace, 'calendar-color'),
          isNull,
        );
        expect(entry.text(calendarServerNamespace, 'getctag'), isNull);
        expect(entry.property(davNamespace, 'displayname'), isNotNull);
        expect(entry.text(davNamespace, 'displayname'), isNull);
        expect(
          () => entry.requireText(davNamespace, 'getetag'),
          throwsFormatException,
        );
        expect(
          () => entry.requireProperty(davNamespace, 'other'),
          throwsFormatException,
        );
      },
    );

    test('does not expose a failed property or hide its error as absence', () {
      final entry = _parse(
        _multi(
          _resource(
            _props(name) +
                _props('<c:calendar-data>bad</c:calendar-data>', '503 Busy'),
          ),
        ),
      ).singleFor(url);
      expect(
        () => entry.text(calDavNamespace, 'calendar-data'),
        throwsFormatException,
      );
    });

    test('rejects malformed responses and ambiguous property results', () {
      for (final xml in [
        '',
        '   ',
        '<multistatus/>',
        '<error xmlns="DAV:"/>',
        '<multistatus xmlns="DAV:">',
        _multi('<response>${_props(name)}</response>'),
        _multi(_resource(_props(name), href: ' ')),
        _multi(_resource(_props(name), href: 'tasks/')),
        _multi(_resource(_props(name), href: '/tasks/#fragment')),
        _multi(_resource('<href>/second/</href>${_props(name)}')),
        _multi(_resource('')),
        _multi(_resource('<propstat><prop>$name</prop></propstat>')),
        _multi(
          _resource('<propstat><status>HTTP/1.1 200 OK</status></propstat>'),
        ),
        _multi(_resource(_props(name, '2000 Bad'))),
        _multi(_resource(_props(name, 'bad 200 OK'))),
        _multi(_resource('<status>HTTP/1.1 200 OK</status>${_props(name)}')),
        _multi(_resource(_props(name) + _props(name, '404 Not Found'))),
        _multi(_resource(_props(name)) * 2),
      ]) {
        expect(() => _parse(xml), throwsFormatException, reason: xml);
      }
    });

    test('requires the expected resource and tolerates a trailing slash', () {
      for (final href in ['/tasks', 'https://example.test/tasks/']) {
        final result = _parse(_multi(_resource(_props(name), href: href)));
        expect(result.singleFor(url).href, href);
      }
      for (final href in [
        '/wrong/',
        'https://other.test/tasks/',
        '/tasks/?x=1',
      ]) {
        final result = _parse(_multi(_resource(_props(name), href: href)));
        expect(() => result.singleFor(url), throwsFormatException);
      }
    });
  });

  group('PROPPATCH', () {
    test('checks each requested property even across propstat blocks', () {
      final onlyName = _parse(_multi(_resource(_props(name))));
      onlyName.verifyPatch(url, includesColor: false);
      expect(
        () => onlyName.verifyPatch(url, includesColor: true),
        throwsFormatException,
      );
      _parse(_multi(_resource(_props(name) + _props(color))))
          .verifyPatch(url, includesColor: true);
    });

    test(
      'rejects a rollback, missing or wrong resource and wrong namespace',
      () {
        for (final response in [
          _resource(
            _props(name, '424 Failed Dependency') +
                _props(color, '403 Forbidden'),
          ),
          _resource(_props(name) + _props(color, '404 Not Found')),
          _resource(_props('$name<x:calendar-color/>')),
          _resource(_props('$name$color'), href: '/other/'),
          _resource(_props('$name$color')) +
              _resource(_props(name), href: '/other/'),
          '',
        ]) {
          expect(
            () =>
                _parse(_multi(response)).verifyPatch(url, includesColor: true),
            throwsFormatException,
          );
        }
      },
    );
  });

  group('XML bytes', () {
    for (final (order, charset) in [
      (Endian.little, 'UTF-16LE'),
      (Endian.big, 'UTF-16BE'),
    ]) {
      test('reads $charset with either a BOM or an HTTP charset', () {
        const content =
            '<displayname>Équipe 📋</displayname>'
            '<c:calendar-data>UID:é📋\nSUMMARY:Crème</c:calendar-data>';
        final xml = '\uFEFF${_multi(_resource(_props(content)))}';
        final bytes = ByteData(xml.length * 2);
        for (var i = 0; i < xml.length; i++) {
          bytes.setUint16(2 * i, xml.codeUnitAt(i), order);
        }
        for (final response in [
          http.Response.bytes(bytes.buffer.asUint8List(), 207),
          http.Response.bytes(
            bytes.buffer.asUint8List(2),
            207,
            headers: {'content-type': 'text/xml; charset="$charset"'},
          ),
        ]) {
          final entry = DavMultiStatus.parse(response).singleFor(url);
          expect(entry.text(davNamespace, 'displayname'), 'Équipe 📋');
          expect(
            entry.text(calDavNamespace, 'calendar-data'),
            'UID:é📋\nSUMMARY:Crème',
          );
        }
      });
    }

    test('honours a supported explicit charset', () {
      final response = http.Response.bytes(
        latin1.encode(
          _multi(_resource(_props('<displayname>Café</displayname>'))),
        ),
        207,
        headers: const {'content-type': 'application/xml; charset=iso-8859-1'},
      );
      final resource = DavMultiStatus.parse(response).singleFor(url);
      expect(resource.text(davNamespace, 'displayname'), 'Café');
    });

    test('a UTF-8 BOM takes priority over an incorrect charset', () {
      final response = http.Response.bytes(
        utf8.encode(
          '\uFEFF${_multi(_resource(_props('<displayname>é📋</displayname>')))}',
        ),
        207,
        headers: const {'content-type': 'application/xml; charset=iso-8859-1'},
      );
      final resource = DavMultiStatus.parse(response).singleFor(url);
      expect(resource.text(davNamespace, 'displayname'), 'é📋');
    });

    test('rejects unpaired UTF-16 surrogates inside otherwise valid XML', () {
      final body = _multi(
        _resource(_props('<displayname>\ud800</displayname>')),
      );
      final bytes = ByteData(body.length * 2 + 2)..setUint16(0, 0xfeff);
      for (var i = 0; i < body.length; i++) {
        bytes.setUint16(2 + 2 * i, body.codeUnitAt(i));
      }
      final response = http.Response.bytes(bytes.buffer.asUint8List(), 207);
      expect(() => DavMultiStatus.parse(response), throwsFormatException);
    });

    test('rejects truncated UTF-16 and malformed UTF-8', () {
      for (final bytes in [
        [0xff, 0xfe, 0x3c],
        [0xc3, 0x28],
      ]) {
        expect(
          () => DavMultiStatus.parse(http.Response.bytes(bytes, 207)),
          throwsFormatException,
        );
      }
    });
  });
}
