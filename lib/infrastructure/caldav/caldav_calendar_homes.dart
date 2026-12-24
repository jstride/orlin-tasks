part of 'caldav_discovery_service.dart';

/// A calendar home can itself be a calendar or contain further ordinary
/// collections (RFC 4791 §6.2.1). Keep this walk local to one refresh so a
/// failure on any branch cannot publish the other branches as a full snapshot.
class _CalendarHomes {
  _CalendarHomes({
    required this.accountId,
    required Uri principal,
    required Uri serverUrl,
    required XmlElement? homeSet,
  }) {
    if (homeSet == null) {
      _schedule(serverUrl);
      return;
    }
    // Validate every home before issuing any of the Depth 1 requests.
    for (final href in homeSet.findElements(
      'href',
      namespaceUri: davNamespace,
    )) {
      final value = href.innerText.trim();
      if (value.isEmpty ||
          href.childElements.isNotEmpty ||
          !(value.startsWith('/') || Uri.parse(value).isAbsolute)) {
        throw const FormatException('Invalid CalDAV home href.');
      }
      _schedule(_checkedUrl(serverUrl, principal.resolve(value)));
    }
  }

  final String accountId;
  final _folders = <Uri>[];
  final _scheduled = <Uri>{};
  final _calendars = <Uri>{};
  final _tasks = <TaskCollection>[];

  /// Keep the account's original single-home hint. Each refresh reads the
  /// full property again, so this hint never limits discovery.
  Uri get firstHome => _folders.first;
  List<TaskCollection> get collections => List.unmodifiable(_tasks);

  // Treat trailing slash variants as one collection during discovery only.
  // Requests and stored IDs keep the original server href.
  Uri _key(Uri uri) =>
      uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');

  void _schedule(Uri uri) {
    if (_scheduled.add(_key(uri))) _folders.add(uri);
  }

  /// A visited set stops cycles. A separate bound stops a broken server
  /// supplying a different child URL on every request.
  Iterable<Uri> get folders sync* {
    var requests = 0;
    for (var index = 0; index < _folders.length; index++) {
      final folder = _folders[index];
      if (_calendars.contains(_key(folder))) continue;
      if (++requests > 64) {
        throw const FormatException('Too many calendar home folders.');
      }
      yield folder;
    }
  }

  void readFolder(Uri folder, DavMultiStatus results) {
    if (results.responses.isEmpty) {
      throw const FormatException('Missing CalDAV home response.');
    }
    for (final response in results.responses) {
      final url = _checkedUrl(folder, folder.resolve(response.href));
      final type = response.requireProperty(davNamespace, 'resourcetype');
      if (type.getElement('calendar', namespaceUri: calDavNamespace) != null) {
        final supported = response.property(
          calDavNamespace,
          'supported-calendar-component-set',
        );
        if (!_calendars.add(_key(url))) continue;
        if (supported != null &&
            !supported
                .findElements('comp', namespaceUri: calDavNamespace)
                .any(
                  (component) =>
                      component.getAttribute('name')?.toUpperCase() == 'VTODO',
                )) {
          continue;
        }
        _tasks.add(
          TaskCollection(
            collectionId: calDavResourceId(accountId, url),
            accountId: accountId,
            displayName:
                response.text(davNamespace, 'displayname') ??
                _lastNonEmptyPathSegment(url) ??
                'Tasks',
            collectionUrl: url,
            calendarColorHex: _normalizedCalendarColor(
              response.text(appleCalendarNamespace, 'calendar-color'),
            ),
            syncToken: response.text(davNamespace, 'sync-token'),
            ctag: response.text(calendarServerNamespace, 'getctag'),
          ),
        );
      } else if (type.childElements.length == 1 &&
          type.getElement('collection', namespaceUri: davNamespace) != null) {
        // A scheduling inbox, outbox or address book is not an ordinary folder.
        _schedule(url);
      }
    }
  }

  String? _lastNonEmptyPathSegment(Uri uri) {
    for (final segment in uri.pathSegments.reversed) {
      if (segment.isNotEmpty) {
        return segment;
      }
    }
    return null;
  }

  String? _normalizedCalendarColor(String? value) {
    if (value == null) {
      return null;
    }
    final match = RegExp(r'^#?([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$')
        .firstMatch(value.trim());
    if (match == null) {
      return null;
    }
    return '#${match.group(1)!.toUpperCase()}';
  }
}
