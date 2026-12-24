import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:xml/xml.dart';

const davNamespace = 'DAV:';
const calDavNamespace = 'urn:ietf:params:xml:ns:caldav';
const appleCalendarNamespace = 'http://apple.com/ns/ical/';
const calendarServerNamespace = 'http://calendarserver.org/ns/';

/// RFC 4791 §5.3.2.1. Only the direct children of DAV:error identify
/// preconditions. Never follow a collision href or display the server body.
WriteRejection? davWriteRejection(http.Response response) {
  final status = response.statusCode;
  if (status == 413) return WriteRejection.size;
  if (status == 423) return WriteRejection.locked;
  if (!const {400, 403, 409, 415, 422}.contains(status)) return null;
  if (response.bodyBytes.isNotEmpty) {
    try {
      final root = XmlDocument.parse(_decodeXml(response)).rootElement;
      if (root.namespaceUri == davNamespace && root.localName == 'error') {
        for (final condition in root.childElements) {
          final reason = switch ((
            condition.namespaceUri,
            condition.localName,
          )) {
            (
              davNamespace,
              'need-privileges' || 'cannot-modify-protected-property',
            ) =>
              WriteRejection.permission,
            (calDavNamespace, 'no-uid-conflict') => WriteRejection.identifier,
            (calDavNamespace, 'max-resource-size') => WriteRejection.size,
            (calDavNamespace, 'supported-calendar-component') =>
              WriteRejection.unsupported,
            (
              calDavNamespace,
              'valid-calendar-data' ||
                  'valid-calendar-object-resource' ||
                  'supported-calendar-data' ||
                  'min-date-time' ||
                  'max-date-time' ||
                  'max-instances' ||
                  'max-attendees-per-instance',
            ) =>
              WriteRejection.invalidData,
            _ => null,
          };
          if (reason != null) return reason;
        }
      }
    } on FormatException {
      // Some servers supply HTML or a malformed error document.
    }
  }
  return switch (status) {
    403 => WriteRejection.permission,
    415 || 422 => WriteRejection.invalidData,
    _ => WriteRejection.other,
  };
}

/// A write failed for lack of space, even when the outer HTTP status was 207.
class DavInsufficientStorage extends FormatException {
  const DavInsufficientStorage()
    : super('WebDAV reported insufficient storage.');
}

class DavPropertyDenied extends FormatException {
  const DavPropertyDenied() : super('WebDAV denied a property change.');
}

/// The property results returned by PROPFIND, calendar-query and PROPPATCH.
/// Only direct children at each level carry DAV semantics (RFC 4918 §17).
class DavMultiStatus {
  const DavMultiStatus._(this.responses);

  factory DavMultiStatus.parse(
    http.Response response, {
    bool forWrite = false,
  }) {
    if (response.statusCode != 207) {
      throw const FormatException('Expected a WebDAV Multi-Status response.');
    }
    final XmlElement root;
    try {
      root = XmlDocument.parse(_decodeXml(response)).rootElement;
    } on FormatException {
      // The parser exception can include the full private response body.
      throw const FormatException('Malformed WebDAV XML.');
    }
    if (root.namespaceUri != davNamespace || root.localName != 'multistatus') {
      throw const FormatException('Missing DAV:multistatus root.');
    }

    final elements = root.findElements('response', namespaceUri: davNamespace);
    // A failed dependency can precede the actual cause. Check direct DAV
    // resource and property statuses before reporting any generic failure.
    if (forWrite && elements.any(_insufficientStorage)) {
      throw const DavInsufficientStorage();
    }
    final resources = <DavResource>[];
    final hrefs = <String>{};
    for (final element in elements) {
      final resource = DavResource._parse(element);
      if (!hrefs.add(resource.href)) {
        throw const FormatException('Duplicate DAV:response href.');
      }
      resources.add(resource);
    }
    return DavMultiStatus._(List.unmodifiable(resources));
  }

  final List<DavResource> responses;

  static bool _insufficientStorage(XmlElement response) {
    final results = response.findElements(
      'propstat',
      namespaceUri: davNamespace,
    );
    if (results.isEmpty) return _status(response) == 507;
    return results.any((result) => _status(result) == 507);
  }

  /// Depth-zero queries and list updates must describe the requested resource.
  DavResource singleFor(Uri requestUrl) {
    final resource = responses.singleOrNull;
    if (resource != null) {
      final target = requestUrl.resolve(resource.href);
      final path = requestUrl.path;
      final alternate = requestUrl.replace(
        path: path.endsWith('/')
            ? path.substring(0, path.length - 1)
            : '$path/',
      );
      if (target == requestUrl || target == alternate) {
        return resource;
      }
    }
    throw const FormatException('Unexpected WebDAV resource.');
  }

  void verifyPatch(Uri url, {required bool includesColor}) {
    final resource = singleFor(url);
    // PROPPATCH is atomic. Failure of any property rolls back the entire edit.
    if (resource._properties.values.any((result) => result.status == 403)) {
      throw const DavPropertyDenied();
    }
    if (resource._properties.values.any((result) => result.status >= 300)) {
      throw const FormatException('WebDAV property update failed.');
    }
    resource.requireProperty(davNamespace, 'displayname');
    if (includesColor) {
      resource.requireProperty(appleCalendarNamespace, 'calendar-color');
    }
  }
}

typedef _PropertyResult = ({XmlElement element, int status});

class DavResource {
  const DavResource._(this.href, this._properties);

  factory DavResource._parse(XmlElement response) {
    final href = _directText(_oneChild(response, 'href'));
    final uri = Uri.tryParse(href);
    if (uri == null ||
        uri.hasFragment ||
        !(uri.isAbsolute || href.startsWith('/'))) {
      throw const FormatException('Invalid DAV:response href.');
    }

    final properties = <XmlName, _PropertyResult>{};
    final results = response.findElements(
      'propstat',
      namespaceUri: davNamespace,
    );
    if (results.isEmpty) {
      if (_status(response) >= 300) {
        throw const FormatException('WebDAV resource request failed.');
      }
    } else if (response.getElement('status', namespaceUri: davNamespace) !=
        null) {
      throw const FormatException('Mixed DAV:status and DAV:propstat results.');
    }
    for (final result in results) {
      final status = _status(result);
      for (final prop in _oneChild(result, 'prop').childElements) {
        if (properties.containsKey(prop.name)) {
          throw const FormatException('Duplicate WebDAV property result.');
        }
        properties[prop.name] = (element: prop, status: status);
      }
    }
    return DavResource._(href, properties);
  }

  final String href;
  final Map<XmlName, _PropertyResult> _properties;

  /// Servers commonly return 404 for unsupported optional properties.
  /// Other explicit failures must not silently select an absent-value fallback.
  XmlElement? property(String namespace, String local) {
    final result = _properties[XmlName.parts(local, namespaceUri: namespace)];
    if (result == null || result.status == 404) {
      return null;
    }
    if (result.status >= 300) {
      throw const FormatException('WebDAV property request failed.');
    }
    return result.element;
  }

  XmlElement requireProperty(String namespace, String local) =>
      property(namespace, local) ??
      (throw const FormatException('Missing required WebDAV property.'));

  String? text(String namespace, String local) {
    final element = property(namespace, local);
    if (element == null) {
      return null;
    }
    final value = _directText(element);
    return value.isEmpty ? null : value;
  }

  String requireText(String namespace, String local) =>
      text(namespace, local) ??
      (throw const FormatException('Missing required WebDAV property value.'));
}

XmlElement _oneChild(XmlElement parent, String name) =>
    parent.findElements(name, namespaceUri: davNamespace).singleOrNull ??
    (throw FormatException('Expected one DAV:$name element.'));

String _directText(XmlElement element) => element.children
    .where((node) => node is XmlText || node is XmlCDATA)
    .map((node) => node.value)
    .join()
    .trim();

final _statusLine = RegExp(r'^HTTP/\d(?:\.\d)?[ \t]+([2-5]\d\d)(?:[ \t]+.*)?$');

int _status(XmlElement parent) {
  final line = _directText(_oneChild(parent, 'status'));
  final match = _statusLine.firstMatch(line);
  if (match == null) {
    throw const FormatException('Invalid DAV:status line.');
  }
  return int.parse(match[1]!);
}

// XML defaults to UTF-8. http.Response.body would default to Latin-1 here.
String _decodeXml(http.Response response) {
  final bytes = response.bodyBytes;
  if (bytes.length >= 2) {
    switch (ByteData.sublistView(bytes).getUint16(0)) {
      case 0xfffe:
        return _decodeUtf16(ByteData.sublistView(bytes, 2), Endian.little);
      case 0xfeff:
        return _decodeUtf16(ByteData.sublistView(bytes, 2), Endian.big);
    }
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf) {
    return utf8.decode(bytes);
  }

  final contentType = response.headers['content-type'];
  final charset = contentType == null
      ? null
      : http.MediaType.parse(contentType).parameters['charset']?.toLowerCase();
  return switch (charset) {
    null => utf8.decode(bytes),
    'utf-16le' => _decodeUtf16(ByteData.sublistView(bytes), Endian.little),
    'utf-16be' => _decodeUtf16(ByteData.sublistView(bytes), Endian.big),
    _ =>
      Encoding.getByName(charset)?.decode(bytes) ??
          (throw const FormatException('Unsupported XML encoding.')),
  };
}

String _decodeUtf16(ByteData data, Endian order) {
  if (data.lengthInBytes.isOdd) {
    throw const FormatException('Truncated UTF-16 XML.');
  }
  final units = Uint16List(data.lengthInBytes ~/ 2);
  for (var i = 0; i < units.length; i++) {
    units[i] = data.getUint16(2 * i, order);
  }
  final decoded = String.fromCharCodes(units);
  if (decoded.runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff)) {
    throw const FormatException('Unpaired UTF-16 surrogate.');
  }
  return decoded;
}
