import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:xml/xml.dart';

abstract interface class CalDavDiscoveryService {
  Future<Result<CalDavDiscoveryResult>> validateAccount({
    required Uri serverUrl,
    required String username,
    required String password,
  });

  Future<Result<CalDavTaskCollectionDiscoveryResult>> discoverTaskCollections({
    required String accountId,
    required Uri serverUrl,
    required Uri? principalUrl,
    required String username,
    required String password,
  });

  Future<Result<List<Task>>> loadTasks({
    required String accountId,
    required List<TaskCollection> collections,
    required String username,
    required String password,
  });

  Future<Result<Task>> createTask({
    required Task task,
    required TaskCollection collection,
    required String username,
    required String password,
  });

  Future<Result<Task>> updateTask({
    required Task task,
    required String username,
    required String password,
  });

  Future<Result<void>> deleteTask({
    required Task task,
    required String username,
    required String password,
  });

  Future<Result<TaskCollection>> updateTaskCollection({
    required TaskCollection collection,
    required String username,
    required String password,
  });
}

class CalDavDiscoveryResult {
  const CalDavDiscoveryResult({
    required this.serverUrl,
    this.principalUrl,
    this.homeSetUrl,
  });

  final Uri serverUrl;
  final Uri? principalUrl;
  final Uri? homeSetUrl;
}

class CalDavTaskCollectionDiscoveryResult {
  const CalDavTaskCollectionDiscoveryResult({
    required this.homeSetUrl,
    required this.collections,
  });

  final Uri homeSetUrl;
  final List<TaskCollection> collections;
}

class _ICalendarProperty {
  const _ICalendarProperty({required this.value, required this.parameters});

  final String value;
  final Map<String, String> parameters;

  String? parameter(String name) {
    return parameters[name.toUpperCase()];
  }
}

class _CalDavTaskParseRequest {
  const _CalDavTaskParseRequest({
    required this.accountId,
    required this.collectionId,
    required this.collectionUrl,
    required this.responseBody,
  });

  final String accountId;
  final String collectionId;
  final String collectionUrl;
  final String responseBody;
}

var _parserTimezoneDataInitialized = false;

List<Task> _parseCalDavTasksFromCalendarQuery(_CalDavTaskParseRequest request) {
  final collectionUrl = Uri.parse(request.collectionUrl);
  final document = XmlDocument.parse(request.responseBody);
  final tasks = <Task>[];
  final syncedAt = DateTime.now().toUtc();

  for (final response in _parseCalDavResponseElements(document)) {
    final href = _parseCalDavFirstDescendantText(response, 'href');
    final calendarData = _parseCalDavFirstDescendantText(
      response,
      'calendar-data',
    );
    if (href == null ||
        href.isEmpty ||
        calendarData == null ||
        calendarData.isEmpty) {
      continue;
    }

    final remoteUri = collectionUrl.resolve(href);
    final properties = _parseCalDavVtodoProperties(calendarData);
    if (properties.isEmpty) {
      continue;
    }

    final uid = properties['UID']?.value ?? remoteUri.toString();
    final createdAt =
        _parseCalDavICalendarDate(properties['CREATED']) ??
        _parseCalDavICalendarDate(properties['DTSTAMP']) ??
        syncedAt;
    final updatedAt =
        _parseCalDavICalendarDate(properties['LAST-MODIFIED']) ?? createdAt;
    final summary = properties['SUMMARY']?.value;
    final title = summary?.trim().isNotEmpty == true
        ? summary!.trim()
        : 'Untitled task';

    tasks.add(
      Task(
        localId: remoteUri.toString(),
        accountId: request.accountId,
        collectionId: request.collectionId,
        remoteUri: remoteUri,
        uid: uid,
        etag: _parseCalDavFirstDescendantText(response, 'getetag'),
        title: title,
        description: properties['DESCRIPTION']?.value,
        status: _parseCalDavTaskStatus(properties['STATUS']?.value),
        dueAt: _parseCalDavICalendarDate(properties['DUE']),
        dueIsDateOnly: _isCalDavDateOnly(properties['DUE']),
        reminderAt: _parseCalDavReminderAt(properties),
        recurrenceRule: properties['RRULE']?.value,
        priority: _parseCalDavPriority(properties['PRIORITY']?.value),
        completedAt: _parseCalDavICalendarDate(properties['COMPLETED']),
        createdAt: createdAt,
        updatedAt: updatedAt,
        lastSyncedAt: syncedAt,
        sourceCalendarData: calendarData,
        syncStatus: TaskSyncStatus.synced,
      ),
    );
  }

  return tasks;
}

Iterable<XmlElement> _parseCalDavResponseElements(XmlDocument document) {
  return document.descendants.whereType<XmlElement>().where(
    (element) => element.name.local == 'response',
  );
}

String? _parseCalDavFirstDescendantText(XmlElement element, String localName) {
  for (final descendant in element.descendants.whereType<XmlElement>()) {
    if (descendant.name.local == localName) {
      final text = descendant.innerText.trim();
      return text.isEmpty ? null : text;
    }
  }
  return null;
}

Map<String, _ICalendarProperty> _parseCalDavVtodoProperties(
  String calendarData,
) {
  final lines = _parseCalDavUnfoldICalendarLines(calendarData);
  final properties = <String, _ICalendarProperty>{};
  var inTodo = false;
  var inAlarm = false;

  for (final line in lines) {
    final upperLine = line.toUpperCase();
    if (upperLine == 'BEGIN:VTODO') {
      inTodo = true;
      continue;
    }
    if (upperLine == 'END:VTODO') {
      break;
    }
    if (!inTodo) {
      continue;
    }
    if (upperLine == 'BEGIN:VALARM') {
      inAlarm = true;
      continue;
    }
    if (upperLine == 'END:VALARM') {
      inAlarm = false;
      continue;
    }

    final separatorIndex = line.indexOf(':');
    if (separatorIndex <= 0) {
      continue;
    }

    final rawName = line.substring(0, separatorIndex);
    final propertyNameParts = rawName.split(';');
    final name = propertyNameParts.first.toUpperCase();
    final parameters = <String, String>{};
    for (final parameter in propertyNameParts.skip(1)) {
      final parameterSeparatorIndex = parameter.indexOf('=');
      if (parameterSeparatorIndex <= 0) {
        continue;
      }
      final parameterName = parameter
          .substring(0, parameterSeparatorIndex)
          .toUpperCase();
      var parameterValue = parameter.substring(parameterSeparatorIndex + 1);
      if (parameterValue.length >= 2 &&
          parameterValue.startsWith('"') &&
          parameterValue.endsWith('"')) {
        parameterValue = parameterValue.substring(1, parameterValue.length - 1);
      }
      parameters[parameterName] = parameterValue;
    }
    final value = line.substring(separatorIndex + 1);
    if (inAlarm && name != 'TRIGGER') {
      continue;
    }
    properties[name] = _ICalendarProperty(
      value: _parseCalDavUnescapeICalendarText(value),
      parameters: parameters,
    );
  }

  return properties;
}

List<String> _parseCalDavUnfoldICalendarLines(String calendarData) =>
    unfoldContentLines(calendarData);

String _parseCalDavUnescapeICalendarText(String value) {
  return value
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\N', '\n')
      .replaceAll(r'\,', ',')
      .replaceAll(r'\;', ';')
      .replaceAll(r'\\', r'\');
}

/// Whether [property] is an iCalendar DATE (`VALUE=DATE` or an 8-digit value):
/// a calendar day with no time of day, as opposed to a DATE-TIME.
bool _isCalDavDateOnly(_ICalendarProperty? property) {
  final value = property?.value.trim();
  if (value == null || value.isEmpty) {
    return false;
  }
  if (property?.parameter('VALUE')?.toUpperCase() == 'DATE') {
    return true;
  }
  return RegExp(r'^\d{8}$').hasMatch(value);
}

DateTime? _parseCalDavICalendarDate(_ICalendarProperty? property) {
  final value = property?.value;
  if (value == null || value.isEmpty) {
    return null;
  }

  final isUtc = value.endsWith('Z');
  final normalized = isUtc ? value.substring(0, value.length - 1) : value;
  if (normalized.length == 8) {
    final year = int.tryParse(normalized.substring(0, 4));
    final month = int.tryParse(normalized.substring(4, 6));
    final day = int.tryParse(normalized.substring(6, 8));
    if (year == null || month == null || day == null) {
      return null;
    }
    return DateTime.utc(year, month, day);
  }

  if (normalized.length >= 15 && normalized[8] == 'T') {
    final year = int.tryParse(normalized.substring(0, 4));
    final month = int.tryParse(normalized.substring(4, 6));
    final day = int.tryParse(normalized.substring(6, 8));
    final hour = int.tryParse(normalized.substring(9, 11));
    final minute = int.tryParse(normalized.substring(11, 13));
    final second = int.tryParse(normalized.substring(13, 15));
    if (year == null ||
        month == null ||
        day == null ||
        hour == null ||
        minute == null ||
        second == null) {
      return null;
    }
    if (isUtc) {
      return DateTime.utc(year, month, day, hour, minute, second);
    }

    final timeZoneId = property?.parameter('TZID');
    if (timeZoneId != null && timeZoneId.trim().isNotEmpty) {
      return _parseCalDavDateTimeInTimeZone(
            timeZoneId: timeZoneId,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second,
          ) ??
          DateTime(year, month, day, hour, minute, second).toUtc();
    }

    return DateTime(year, month, day, hour, minute, second).toUtc();
  }

  return DateTime.tryParse(value)?.toUtc();
}

/// Whether re-reading this cached object can recover a relative reminder.
/// Uses the same unfolded properties and resolver as remote task parsing.
bool hasResolvableCalDavRelativeReminder(String calendarData) {
  final properties = _parseCalDavVtodoProperties(calendarData);
  final trigger = properties['TRIGGER'];
  return trigger != null &&
      _parseCalDavDuration(trigger.value) != null &&
      _parseCalDavReminderAt(properties) != null;
}

DateTime? _parseCalDavReminderAt(Map<String, _ICalendarProperty> properties) {
  final trigger = properties['TRIGGER'];
  if (trigger == null) {
    return null;
  }

  final absoluteTrigger = _parseCalDavICalendarDate(trigger);
  if (absoluteTrigger != null) {
    return absoluteTrigger;
  }

  final offset = _parseCalDavDuration(trigger.value);
  if (offset == null) {
    return null;
  }

  final relatedToEnd = trigger.parameter('RELATED')?.toUpperCase() == 'END';
  var anchorProperty = properties[relatedToEnd ? 'DUE' : 'DTSTART'];
  var anchor = _parseCalDavICalendarDate(
    properties[relatedToEnd ? 'DUE' : 'DTSTART'],
  );
  if (relatedToEnd && anchor == null && properties['DUE'] == null) {
    final start = _parseCalDavICalendarDate(properties['DTSTART']);
    final durationValue = properties['DURATION']?.value;
    final duration = durationValue == null
        ? null
        : _parseCalDavDuration(durationValue);
    if (start != null && duration != null && !duration.isNegative) {
      anchorProperty = properties['DTSTART'];
      anchor = _addCalDavDuration(
        start,
        duration,
        durationValue!,
        anchorProperty,
      );
    }
  }
  return anchor == null
      ? null
      : _addCalDavDuration(anchor, offset, trigger.value, anchorProperty);
}

DateTime? _addCalDavDuration(
  DateTime anchor,
  Duration offset,
  String value,
  _ICalendarProperty? anchorProperty,
) {
  try {
    // RFC 5545 days/weeks are nominal calendar units, not always 24 hours.
    final match = RegExp(
      r'^([+-])?P(?:(\d+)W|(?:(\d+)D)?)',
      caseSensitive: false,
    ).firstMatch(value);
    final days = match == null
        ? 0
        : ((int.tryParse(match[2] ?? '0') ?? 0) * 7 +
                  (int.tryParse(match[3] ?? '0') ?? 0)) *
              (match[1] == '-' ? -1 : 1);
    if (days == 0) return anchor.add(offset);
    final zone = anchorProperty?.parameter('TZID');
    DateTime shifted;
    if (zone != null && zone.isNotEmpty) {
      // Date parsing initializes the timezone database before this call.
      final location = tz.getLocation(_parseCalDavCanonicalTimeZoneId(zone));
      final local = tz.TZDateTime.from(anchor, location);
      shifted = tz.TZDateTime(
        location,
        local.year,
        local.month,
        local.day + days,
        local.hour,
        local.minute,
        local.second,
        local.millisecond,
        local.microsecond,
      ).toUtc();
    } else if (anchorProperty?.value.endsWith('Z') == false &&
        anchorProperty!.value.length > 8) {
      final local = anchor.toLocal();
      shifted = DateTime(
        local.year,
        local.month,
        local.day + days,
        local.hour,
        local.minute,
        local.second,
        local.millisecond,
        local.microsecond,
      ).toUtc();
    } else {
      shifted = anchor.add(Duration(days: days));
    }
    final result = shifted.add(offset - Duration(days: days));
    return DateTime.fromMicrosecondsSinceEpoch(
      result.microsecondsSinceEpoch,
      isUtc: true,
    );
  } on tz.LocationNotFoundException {
    return null;
  } on ArgumentError {
    // Out-of-range remote alarms must not abort the collection refresh.
    return null;
  }
}

Duration? _parseCalDavDuration(String value) {
  final match = RegExp(
    r'^([+-])?P(?:(\d+)W|(?:(\d+)D)?'
    r'(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?)$',
    caseSensitive: false,
  ).firstMatch(value);
  if (match == null ||
      match.groups([2, 3, 4, 5, 6]).every((part) => part == null)) {
    return null;
  }

  final components = match
      .groups([2, 3, 4, 5, 6])
      .map((part) => part == null ? BigInt.zero : BigInt.parse(part))
      .toList(growable: false);
  final [weeks, days, hours, minutes, seconds] = components;
  final totalSeconds =
      (weeks * BigInt.from(7) + days) * BigInt.from(86400) +
      hours * BigInt.from(3600) +
      minutes * BigInt.from(60) +
      seconds;
  // Bound before converting to native integers: Duration arithmetic can wrap.
  // Larger offsets cannot represent a useful reminder in DateTime's range.
  if (totalSeconds > BigInt.from(8640000000000)) {
    return null;
  }
  final duration = Duration(seconds: totalSeconds.toInt());
  return match[1] == '-' ? -duration : duration;
}

DateTime? _parseCalDavDateTimeInTimeZone({
  required String timeZoneId,
  required int year,
  required int month,
  required int day,
  required int hour,
  required int minute,
  required int second,
}) {
  try {
    _parseCalDavEnsureTimezoneDataInitialized();
    final location = tz.getLocation(
      _parseCalDavCanonicalTimeZoneId(timeZoneId),
    );
    final utc = tz.TZDateTime(
      location,
      year,
      month,
      day,
      hour,
      minute,
      second,
    ).toUtc();
    return DateTime.fromMicrosecondsSinceEpoch(
      utc.microsecondsSinceEpoch,
      isUtc: true,
    );
  } on Object {
    return null;
  }
}

void _parseCalDavEnsureTimezoneDataInitialized() {
  if (_parserTimezoneDataInitialized) {
    return;
  }
  tz_data.initializeTimeZones();
  _parserTimezoneDataInitialized = true;
}

String _parseCalDavCanonicalTimeZoneId(String timeZoneId) {
  return switch (timeZoneId.trim()) {
    'AWST' || 'W. Australia Standard Time' => 'Australia/Perth',
    _ => timeZoneId.trim(),
  };
}

TaskStatus _parseCalDavTaskStatus(String? value) {
  return switch (value?.toUpperCase()) {
    'COMPLETED' => TaskStatus.completed,
    'IN-PROCESS' => TaskStatus.inProcess,
    'CANCELLED' => TaskStatus.cancelled,
    _ => TaskStatus.needsAction,
  };
}

int? _parseCalDavPriority(String? value) {
  if (value == null || value.isEmpty) {
    return null;
  }
  final priority = int.tryParse(value);
  if (priority == null || priority < 0 || priority > 9) {
    return null;
  }
  return priority;
}

class HttpCalDavDiscoveryService implements CalDavDiscoveryService {
  factory HttpCalDavDiscoveryService({
    required http.Client client,
    String? localTimeZoneId,
  }) {
    return HttpCalDavDiscoveryService._(client, localTimeZoneId);
  }

  const HttpCalDavDiscoveryService._(this._client, this._localTimeZoneId);

  final http.Client _client;
  final String? _localTimeZoneId;
  static final _log = appLogger('caldav');
  static var _timezoneDataInitialized = false;

  @override
  Future<Result<CalDavDiscoveryResult>> validateAccount({
    required Uri serverUrl,
    required String username,
    required String password,
  }) async {
    try {
      final response = await _propfind(
        serverUrl: serverUrl,
        username: username,
        password: password,
      );

      if (response.statusCode == 401 || response.statusCode == 403) {
        return const Failure(
          AppError(
            code: AppErrorCode.authenticationFailed,
            message: 'The CalDAV username or password was not accepted.',
          ),
        );
      }

      if (response.statusCode == 404 || response.statusCode == 405) {
        return const Failure(
          AppError(
            code: AppErrorCode.unsupportedServer,
            message: 'The server URL does not look like a CalDAV endpoint.',
          ),
        );
      }

      if (response.statusCode >= 500) {
        return const Failure(
          AppError(
            code: AppErrorCode.serverUnavailable,
            message: 'The CalDAV server is unavailable.',
          ),
        );
      }

      if (response.statusCode != 207) {
        return Failure(
          AppError(
            code: AppErrorCode.unsupportedServer,
            message:
                'Expected a CalDAV multi-status response, '
                'but the server returned HTTP ${response.statusCode}.',
          ),
        );
      }

      return Success(
        CalDavDiscoveryResult(
          serverUrl: serverUrl,
          principalUrl: _principalUrl(serverUrl, response.body),
        ),
      );
    } on FormatException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unsupportedServer,
          message: 'The CalDAV server returned malformed XML.',
          cause: error,
        ),
      );
    } on http.ClientException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.serverUnavailable,
          message: 'Could not reach the CalDAV server.',
          cause: error,
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'CalDAV validation failed.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<CalDavTaskCollectionDiscoveryResult>> discoverTaskCollections({
    required String accountId,
    required Uri serverUrl,
    required Uri? principalUrl,
    required String username,
    required String password,
  }) async {
    try {
      final principalResponse = await _propfind(
        serverUrl: principalUrl ?? serverUrl,
        username: username,
        password: password,
        body: '''
<?xml version="1.0" encoding="utf-8" ?>
<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:prop>
    <c:calendar-home-set />
  </d:prop>
</d:propfind>
''',
      );

      final principalFailure = _failureForResponse(
        principalResponse,
        unsupportedMessage: 'The CalDAV principal could not be queried.',
      );
      if (principalFailure != null) {
        return Failure(principalFailure);
      }

      final homeSetUrl =
          _calendarHomeSetUrl(
            principalUrl ?? serverUrl,
            principalResponse.body,
          ) ??
          serverUrl;

      final collectionsResponse = await _propfind(
        serverUrl: homeSetUrl,
        username: username,
        password: password,
        depth: '1',
        body: '''
<?xml version="1.0" encoding="utf-8" ?>
<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/" xmlns:ical="http://apple.com/ns/ical/">
  <d:prop>
    <d:displayname />
    <d:resourcetype />
    <c:supported-calendar-component-set />
    <ical:calendar-color />
    <cs:getctag />
    <d:sync-token />
  </d:prop>
</d:propfind>
''',
      );

      final collectionsFailure = _failureForResponse(
        collectionsResponse,
        unsupportedMessage: 'The CalDAV task lists could not be queried.',
      );
      if (collectionsFailure != null) {
        return Failure(collectionsFailure);
      }

      final collections = _taskCollections(
        accountId: accountId,
        homeSetUrl: homeSetUrl,
        responseBody: collectionsResponse.body,
      );
      if (collections.isEmpty) {
        return const Failure(
          AppError(
            code: AppErrorCode.taskCollectionNotFound,
            message: 'No CalDAV task lists were found for this account.',
          ),
        );
      }

      return Success(
        CalDavTaskCollectionDiscoveryResult(
          homeSetUrl: homeSetUrl,
          collections: collections,
        ),
      );
    } on FormatException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unsupportedServer,
          message: 'The CalDAV server returned malformed XML.',
          cause: error,
        ),
      );
    } on http.ClientException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.serverUnavailable,
          message: 'Could not reach the CalDAV server.',
          cause: error,
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'CalDAV task list discovery failed.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<List<Task>>> loadTasks({
    required String accountId,
    required List<TaskCollection> collections,
    required String username,
    required String password,
  }) async {
    try {
      final tasks = <Task>[];

      for (final collection in collections) {
        final response = await _calendarQuery(
          collectionUrl: collection.collectionUrl,
          username: username,
          password: password,
        );

        final failure = _failureForResponse(
          response,
          unsupportedMessage:
              'Tasks could not be loaded from ${collection.displayName}.',
        );
        if (failure != null) {
          return Failure(failure);
        }

        tasks.addAll(
          await _tasksFromCalendarQuery(
            accountId: accountId,
            collection: collection,
            responseBody: response.body,
          ),
        );
      }

      return Success(tasks);
    } on FormatException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unsupportedServer,
          message: 'The CalDAV server returned malformed task data.',
          cause: error,
        ),
      );
    } on http.ClientException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.serverUnavailable,
          message: 'Could not reach the CalDAV server.',
          cause: error,
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'CalDAV task loading failed.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<Task>> createTask({
    required Task task,
    required TaskCollection collection,
    required String username,
    required String password,
  }) async {
    final remoteUri = collection.collectionUrl.resolve(
      '${Uri.encodeComponent(task.uid)}.ics',
    );
    try {
      final response = await _putTask(
        task: task.copyWith(remoteUri: remoteUri),
        remoteUri: remoteUri,
        username: username,
        password: password,
        ifNoneMatch: true,
      );

      final failure = _failureForWriteResponse(
        response,
        unsupportedMessage: 'The task could not be created.',
      );
      if (failure != null) {
        return Failure(failure);
      }

      final now = DateTime.now().toUtc();
      return Success(
        task.copyWith(
          localId: remoteUri.toString(),
          remoteUri: remoteUri,
          etag:
              response.headers['etag'] ??
              await _fetchEtag(
                remoteUri: remoteUri,
                username: username,
                password: password,
              ),
          updatedAt: now,
          lastSyncedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      );
    } on http.ClientException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.serverUnavailable,
          message: 'Could not reach the CalDAV server.',
          cause: error,
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'CalDAV task creation failed.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<Task>> updateTask({
    required Task task,
    required String username,
    required String password,
  }) async {
    final remoteUri = task.remoteUri;
    if (remoteUri == null) {
      return const Failure(
        AppError(
          code: AppErrorCode.validationFailed,
          message: 'The task has no remote CalDAV object to update.',
        ),
      );
    }

    try {
      final response = await _putTask(
        task: task,
        remoteUri: remoteUri,
        username: username,
        password: password,
        etag: task.etag,
      );

      final failure = _failureForWriteResponse(
        response,
        unsupportedMessage: 'The task could not be updated.',
      );
      if (failure != null) {
        return Failure(failure);
      }

      // A successful PUT replaces the object, so the ETag we sent is stale by
      // definition. Some servers do not return the new one: ask for it, and if
      // that fails too, forget the old one rather than send a certain-to-fail
      // If-Match on the next edit (which would look like a server conflict).
      final newEtag =
          response.headers['etag'] ??
          await _fetchEtag(
            remoteUri: remoteUri,
            username: username,
            password: password,
          );
      final now = DateTime.now().toUtc();
      return Success(
        task.copyWith(
          etag: newEtag,
          clearEtag: newEtag == null,
          updatedAt: now,
          lastSyncedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      );
    } on http.ClientException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.serverUnavailable,
          message: 'Could not reach the CalDAV server.',
          cause: error,
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'CalDAV task update failed.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> deleteTask({
    required Task task,
    required String username,
    required String password,
  }) async {
    final remoteUri = task.remoteUri;
    if (remoteUri == null) {
      return const Success(null);
    }

    try {
      final response = await _deleteTask(
        remoteUri: remoteUri,
        username: username,
        password: password,
        etag: task.etag,
      );

      if (response.statusCode == 404 || response.statusCode == 410) {
        return const Success(null);
      }

      final failure = _failureForWriteResponse(
        response,
        unsupportedMessage: 'The task could not be deleted.',
      );
      if (failure != null) {
        return Failure(failure);
      }

      return const Success(null);
    } on http.ClientException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.serverUnavailable,
          message: 'Could not reach the CalDAV server.',
          cause: error,
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'CalDAV task deletion failed.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<TaskCollection>> updateTaskCollection({
    required TaskCollection collection,
    required String username,
    required String password,
  }) async {
    try {
      final response = await _proppatchCollection(
        collection: collection,
        username: username,
        password: password,
      );

      final failure = _failureForWriteResponse(
        response,
        unsupportedMessage: 'The task list could not be updated.',
      );
      if (failure != null) {
        return Failure(failure);
      }

      return Success(
        collection.copyWith(
          metadataSyncStatus: TaskCollectionMetadataSyncStatus.synced,
        ),
      );
    } on http.ClientException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.serverUnavailable,
          message: 'Could not reach the CalDAV server.',
          cause: error,
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'CalDAV task list update failed.',
          cause: error,
        ),
      );
    }
  }

  Future<http.Response> _propfind({
    required Uri serverUrl,
    required String username,
    required String password,
    String depth = '0',
    String? body,
  }) async {
    final request = http.Request('PROPFIND', serverUrl)
      ..headers.addAll({
        'authorization': _basicAuthHeader(username, password),
        'content-type': 'application/xml; charset=utf-8',
        'depth': depth,
      })
      ..body =
          body ??
          '''
<?xml version="1.0" encoding="utf-8" ?>
<d:propfind xmlns:d="DAV:">
  <d:prop>
    <d:current-user-principal />
    <d:resourcetype />
  </d:prop>
</d:propfind>
''';

    return _send(request);
  }

  Future<http.Response> _proppatchCollection({
    required TaskCollection collection,
    required String username,
    required String password,
  }) async {
    final calendarColor = collection.calendarColorHex;
    final colorProperty = calendarColor == null || calendarColor.isEmpty
        ? ''
        : '<ical:calendar-color>${_escapeXmlText(calendarColor)}</ical:calendar-color>';
    final request = http.Request('PROPPATCH', collection.collectionUrl)
      ..headers.addAll({
        'authorization': _basicAuthHeader(username, password),
        'content-type': 'application/xml; charset=utf-8',
      })
      ..body =
          '''
<?xml version="1.0" encoding="utf-8" ?>
<d:propertyupdate xmlns:d="DAV:" xmlns:ical="http://apple.com/ns/ical/">
  <d:set>
    <d:prop>
      <d:displayname>${_escapeXmlText(collection.displayName)}</d:displayname>
      $colorProperty
    </d:prop>
  </d:set>
</d:propertyupdate>
''';

    return _send(request);
  }

  Future<http.Response> _calendarQuery({
    required Uri collectionUrl,
    required String username,
    required String password,
  }) async {
    final request = http.Request('REPORT', collectionUrl)
      ..headers.addAll({
        'authorization': _basicAuthHeader(username, password),
        'content-type': 'application/xml; charset=utf-8',
        'depth': '1',
      })
      ..body = '''
<?xml version="1.0" encoding="utf-8" ?>
<c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <d:prop>
    <d:getetag />
    <c:calendar-data />
  </d:prop>
  <c:filter>
    <c:comp-filter name="VCALENDAR">
      <c:comp-filter name="VTODO" />
    </c:comp-filter>
  </c:filter>
</c:calendar-query>
''';

    return _send(request);
  }

  Future<http.Response> _putTask({
    required Task task,
    required Uri remoteUri,
    required String username,
    required String password,
    String? etag,
    bool ifNoneMatch = false,
  }) async {
    final request = http.Request('PUT', remoteUri)
      ..headers.addAll({
        'authorization': _basicAuthHeader(username, password),
        'content-type': 'text/calendar; charset=utf-8',
      })
      ..body = _serializeTask(task);

    if (ifNoneMatch) {
      request.headers['if-none-match'] = '*';
    } else if (etag != null && etag.isNotEmpty) {
      request.headers['if-match'] = etag;
    }

    return _send(request);
  }

  /// The current ETag of one object, or null when the server will not say.
  Future<String?> _fetchEtag({
    required Uri remoteUri,
    required String username,
    required String password,
  }) async {
    try {
      final request = http.Request('PROPFIND', remoteUri)
        ..headers.addAll({
          'authorization': _basicAuthHeader(username, password),
          'content-type': 'application/xml; charset=utf-8',
          'depth': '0',
        })
        ..body = '''
<?xml version="1.0" encoding="utf-8" ?>
<d:propfind xmlns:d="DAV:">
  <d:prop><d:getetag /></d:prop>
</d:propfind>
''';
      final response = await _send(request);
      if (response.statusCode != 207) {
        return null;
      }
      for (final element in _parseCalDavResponseElements(
        XmlDocument.parse(response.body),
      )) {
        final etag = _parseCalDavFirstDescendantText(element, 'getetag');
        if (etag != null && etag.isNotEmpty) {
          return etag;
        }
      }
    } on Object {
      // Best effort: the caller falls back to "no ETag".
    }
    return null;
  }

  Future<http.Response> _deleteTask({
    required Uri remoteUri,
    required String username,
    required String password,
    String? etag,
  }) async {
    final request = http.Request('DELETE', remoteUri)
      ..headers.addAll({'authorization': _basicAuthHeader(username, password)});
    if (etag != null && etag.isNotEmpty) {
      request.headers['if-match'] = etag;
    }

    return _send(request);
  }

  Future<http.Response> _send(http.Request request) async {
    final stopwatch = Stopwatch()..start();
    _log.info(
      'Remote CalDAV ${request.method} ${safeUriForLog(request.url)} started',
    );
    try {
      final streamedResponse = await _client.send(request);
      final response = await http.Response.fromStream(streamedResponse);
      stopwatch.stop();
      final message =
          'Remote CalDAV ${request.method} ${safeUriForLog(request.url)} '
          'status=${response.statusCode} duration=${stopwatch.elapsedMilliseconds}ms';
      if (response.statusCode >= 400) {
        _log.warning(message);
        final bodySnippet = _responseSnippet(response.body);
        if (bodySnippet != null) {
          _log.warning(
            'Remote CalDAV ${request.method} ${safeUriForLog(request.url)} '
            'response=$bodySnippet',
          );
        }
      } else {
        _log.info(message);
      }
      return response;
    } on Object catch (error, stackTrace) {
      stopwatch.stop();
      _log.severe(
        'Remote CalDAV ${request.method} ${safeUriForLog(request.url)} failed '
        'duration=${stopwatch.elapsedMilliseconds}ms',
        error,
        stackTrace,
      );
      rethrow;
    }
  }

  String _basicAuthHeader(String username, String password) {
    final credentials = base64Encode(utf8.encode('$username:$password'));
    return 'Basic $credentials';
  }

  String? _responseSnippet(String body) {
    final normalized = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) {
      return null;
    }
    return redactLogText(
      normalized.length <= 240
          ? normalized
          : '${normalized.substring(0, 240)}...',
    );
  }

  Uri? _principalUrl(Uri serverUrl, String responseBody) {
    final document = XmlDocument.parse(responseBody);

    for (final element in document.descendants.whereType<XmlElement>()) {
      if (element.name.local != 'current-user-principal') {
        continue;
      }

      for (final child in element.descendants.whereType<XmlElement>()) {
        if (child.name.local != 'href') {
          continue;
        }

        final href = child.innerText.trim();
        if (href.isNotEmpty) {
          return serverUrl.resolve(href);
        }
      }
    }

    return null;
  }

  Uri? _calendarHomeSetUrl(Uri baseUrl, String responseBody) {
    final document = XmlDocument.parse(responseBody);

    for (final element in document.descendants.whereType<XmlElement>()) {
      if (element.name.local != 'calendar-home-set') {
        continue;
      }

      for (final child in element.descendants.whereType<XmlElement>()) {
        if (child.name.local != 'href') {
          continue;
        }

        final href = child.innerText.trim();
        if (href.isNotEmpty) {
          return baseUrl.resolve(href);
        }
      }
    }

    return null;
  }

  List<TaskCollection> _taskCollections({
    required String accountId,
    required Uri homeSetUrl,
    required String responseBody,
  }) {
    final document = XmlDocument.parse(responseBody);
    final collections = <TaskCollection>[];

    for (final response in _responseElements(document)) {
      final href = _firstDescendantText(response, 'href');
      if (href == null || href.isEmpty) {
        continue;
      }

      final collectionUrl = homeSetUrl.resolve(href);
      if (collectionUrl == homeSetUrl) {
        continue;
      }

      if (!_isCalendarCollection(response) || !_supportsTasks(response)) {
        continue;
      }

      final displayName =
          _firstDescendantText(response, 'displayname') ??
          _lastNonEmptyPathSegment(collectionUrl) ??
          'Tasks';

      collections.add(
        TaskCollection(
          collectionId: collectionUrl.toString(),
          accountId: accountId,
          displayName: displayName,
          collectionUrl: collectionUrl,
          calendarColorHex: _normalizedCalendarColor(
            _firstDescendantText(response, 'calendar-color'),
          ),
          syncToken: _firstDescendantText(response, 'sync-token'),
          ctag: _firstDescendantText(response, 'getctag'),
        ),
      );
    }

    return collections;
  }

  Future<List<Task>> _tasksFromCalendarQuery({
    required String accountId,
    required TaskCollection collection,
    required String responseBody,
  }) async {
    final request = _CalDavTaskParseRequest(
      accountId: accountId,
      collectionId: collection.collectionId,
      collectionUrl: collection.collectionUrl.toString(),
      responseBody: responseBody,
    );
    return Isolate.run(() => _parseCalDavTasksFromCalendarQuery(request));
  }

  Iterable<XmlElement> _responseElements(XmlDocument document) {
    return document.descendants.whereType<XmlElement>().where(
      (element) => element.name.local == 'response',
    );
  }

  String? _firstDescendantText(XmlElement element, String localName) {
    for (final descendant in element.descendants.whereType<XmlElement>()) {
      if (descendant.name.local == localName) {
        final text = descendant.innerText.trim();
        return text.isEmpty ? null : text;
      }
    }
    return null;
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

  bool _isCalendarCollection(XmlElement response) {
    return response.descendants.whereType<XmlElement>().any(
      (element) => element.name.local == 'calendar',
    );
  }

  bool _supportsTasks(XmlElement response) {
    final supportedComponents = response.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'comp');
    if (supportedComponents.isEmpty) {
      return true;
    }

    return supportedComponents.any(
      (element) => element.getAttribute('name')?.toUpperCase() == 'VTODO',
    );
  }

  String _serializeTask(Task task) {
    final now = DateTime.now().toUtc();
    final source = SourceCalendarParts.parse(task.sourceCalendarData);
    final dueZone = _dueZoneFor(task);
    final dueLine = task.dueAt == null
        ? null
        : _formatDueProperty(
            task.dueAt!,
            dateOnly: task.dueIsDateOnly,
            zone: dueZone,
          );
    final dtstartLine = _dtstartLineFor(
      recurring: _isRecurring(task),
      dueLine: dueLine,
      sourceLine: source.dtstartLine,
    );
    final lines = <String>[
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//Orlin//Orlin Tasks//EN',
      // A TZID is only valid with its VTIMEZONE in the same object. Keep the
      // server's own (a preserved property may name one) and add ours only if
      // it is not there.
      for (final zone in source.timezones) ...zone.lines,
      if (dueZone != null &&
          !source.timezones.any((zone) => zone.tzid == dueZone.name))
        ...buildVTimezoneLines(
          dueZone,
          fromYear: _vtimezoneFromYear(task.dueAt!, now),
        ),
      'BEGIN:VTODO',
      'UID:${_escapeICalendarText(task.uid)}',
      'DTSTAMP:${_formatICalendarDateTime(now)}',
      'CREATED:${_formatICalendarDateTime(task.createdAt)}',
      'LAST-MODIFIED:${_formatICalendarDateTime(task.updatedAt)}',
      'SUMMARY:${_escapeICalendarText(task.title)}',
      if (task.description != null && task.description!.isNotEmpty)
        'DESCRIPTION:${_escapeICalendarText(task.description!)}',
      'STATUS:${_statusValue(task.status)}',
      'PERCENT-COMPLETE:${task.isCompleted ? 100 : 0}',
      ?dtstartLine,
      ?dueLine,
      if (task.completedAt != null)
        'COMPLETED:${_formatICalendarDateTime(task.completedAt!)}',
      if (_isRecurring(task))
        'RRULE:${_ruleFor(task, dueLine: dueLine, zone: dueZone)}',
      if (task.priority != null) 'PRIORITY:${task.priority}',
      ..._alarmLines(task, source),
      ..._preservedVtodoProperties(
        task.sourceCalendarData,
        // DUE and DURATION must not both appear (RFC 5545 §3.6.2).
        dropDuration: dueLine != null,
      ),
      'END:VTODO',
      'END:VCALENDAR',
    ];

    return '${lines.map(foldContentLine).join('\r\n')}\r\n';
  }

  bool _isRecurring(Task task) =>
      task.recurrenceRule != null && task.recurrenceRule!.isNotEmpty;

  /// The `DTSTART` line to write, or null for none.
  ///
  /// The server's `DTSTART` is kept while it is consistent with the due: the
  /// same kind (date or date-time, UTC or local — RFC 5545 §3.8.2.3 requires a
  /// VTODO's `DUE` to match its `DTSTART`) and not after it. Otherwise it is
  /// replaced by the due itself, so a start date from another app can never make
  /// Orlin's write invalid. A repeating task also needs one (§3.8.2.4: required
  /// with `RRULE`), and takes the due as its first instance, which is how Apple
  /// Reminders writes it.
  String? _dtstartLineFor({
    required bool recurring,
    required String? dueLine,
    required String? sourceLine,
  }) {
    if (dueLine == null) {
      if (recurring && sourceLine == null) {
        _log.warning(
          'A repeating task has no due date, so it is written without the '
          'DTSTART its RRULE needs.',
        );
      }
      return sourceLine;
    }
    final due = parseDateLine(dueLine)!;
    if (sourceLine != null) {
      final start = parseDateLine(sourceLine);
      if (start != null &&
          start.kind == due.kind &&
          start.value.compareTo(due.value) <= 0) {
        return sourceLine;
      }
    } else if (!recurring) {
      return null;
    }
    return 'DTSTART${dueLine.substring('DUE'.length)}';
  }

  /// The task's `RRULE` with its `UNTIL` the same kind as the start (RFC 5545
  /// §3.3.10): a date with a date-only start, UTC with a UTC or zoned one.
  String _ruleFor(
    Task task, {
    required String? dueLine,
    required tz.Location? zone,
  }) {
    final rule = task.recurrenceRule!;
    final due = dueLine == null ? null : parseDateLine(dueLine);
    if (due == null) {
      return rule;
    }
    return normalizeRuleUntil(rule, kind: due.kind, zone: zone);
  }

  /// The task's alarms.
  ///
  /// Alarms from other clients are kept: Orlin edits only the one it shows as
  /// the reminder (the last with a `TRIGGER`). If the reminder is unchanged the
  /// server's alarms go back as they came, except that an absolute trigger
  /// written earlier with a `TZID` (not valid) is repaired to UTC.
  List<String> _alarmLines(Task task, SourceCalendarParts source) {
    final reminder = task.reminderAt;
    final sourceData = task.sourceCalendarData;
    final sourceReminder = sourceData == null || sourceData.isEmpty
        ? null
        : _parseCalDavReminderAt(_parseCalDavVtodoProperties(sourceData));
    final unchanged = _sameInstant(reminder, sourceReminder);
    final ownIndex = source.reminderAlarmIndex;

    final alarms = <List<String>>[];
    for (final (index, alarm) in source.alarms.indexed) {
      if (index != ownIndex) {
        alarms.add(alarm);
      } else if (unchanged) {
        alarms.add(_withUtcTrigger(alarm, reminder));
      } else if (reminder != null) {
        alarms.add(_reminderAlarm(task, reminder));
      }
    }
    if (!unchanged && reminder != null && ownIndex < 0) {
      alarms.add(_reminderAlarm(task, reminder));
    }
    return [for (final alarm in alarms) ...alarm];
  }

  bool _sameInstant(DateTime? a, DateTime? b) {
    if (a == null || b == null) {
      return a == null && b == null;
    }
    return a.isAtSameMomentAs(b);
  }

  List<String> _reminderAlarm(Task task, DateTime reminder) {
    return [
      'BEGIN:VALARM',
      'ACTION:DISPLAY',
      'DESCRIPTION:${_escapeICalendarText(task.title)}',
      _reminderTrigger(task, reminder),
      'END:VALARM',
    ];
  }

  /// A reminder as other apps understand it. With a timed due it is an offset
  /// from the due (`RELATED=END`, RFC 5545 §3.8.6.3), which is how Thunderbird,
  /// Betterbird and Apple Reminders write "at due time" or "15 minutes before":
  /// they show those by name instead of as a custom date, and the alarm repeats
  /// with each occurrence of a repeating task. With no due, or a date-only one
  /// (no time to measure from), it is the absolute time in UTC.
  String _reminderTrigger(Task task, DateTime reminder) {
    final due = task.dueAt;
    if (due == null || task.dueIsDateOnly) {
      return _formatReminderTrigger(reminder);
    }
    return 'TRIGGER;RELATED=END:'
        '${_formatTriggerOffset(reminder.difference(due))}';
  }

  /// [offset] as an iCalendar duration in hours, minutes and seconds only. Days
  /// are left out on purpose: a day is a calendar unit, so across a daylight
  /// saving change `P1D` and 24 hours are different instants, and the reminder
  /// the user chose must come back unchanged.
  String _formatTriggerOffset(Duration offset) {
    final totalSeconds = offset.inSeconds.abs();
    final hours = totalSeconds ~/ 3600;
    final minutes = totalSeconds % 3600 ~/ 60;
    final seconds = totalSeconds % 60;
    final time = StringBuffer();
    if (hours > 0) time.write('${hours}H');
    if (minutes > 0) time.write('${minutes}M');
    if (seconds > 0 || time.isEmpty) time.write('${seconds}S');
    return '${offset.isNegative ? '-' : ''}PT$time';
  }

  /// [alarm] with an absolute trigger that is not UTC rewritten as [instant]
  /// in UTC. Relative triggers are left exactly as they are.
  List<String> _withUtcTrigger(List<String> alarm, DateTime? instant) {
    if (instant == null) {
      return alarm;
    }
    return [
      for (final line in alarm)
        if (_isNonUtcAbsoluteTrigger(line))
          _formatReminderTrigger(instant)
        else
          line,
    ];
  }

  bool _isNonUtcAbsoluteTrigger(String line) {
    if (!line.toUpperCase().startsWith('TRIGGER')) {
      return false;
    }
    final date = parseDateLine(line);
    if (date == null) {
      return false;
    }
    final isAbsolute = RegExp(r'^\d{8}T\d{6}Z?$').hasMatch(date.value);
    return isAbsolute && date.kind != ICalDateKind.utc;
  }

  /// A year before whichever is earlier of the due date and today, so the
  /// `VTIMEZONE` covers a repeat that has already come round.
  int _vtimezoneFromYear(DateTime dueAt, DateTime now) {
    final earlier = dueAt.isBefore(now) ? dueAt : now;
    return earlier.toUtc().year - 1;
  }

  List<String> _preservedVtodoProperties(
    String? calendarData, {
    required bool dropDuration,
  }) {
    if (calendarData == null || calendarData.isEmpty) {
      return const [];
    }

    const managedProperties = <String>{
      'UID',
      'DTSTAMP',
      'CREATED',
      'LAST-MODIFIED',
      'SUMMARY',
      'DESCRIPTION',
      'STATUS',
      'PERCENT-COMPLETE',
      'DUE',
      // Written separately (kept only while consistent with the due).
      'DTSTART',
      'COMPLETED',
      'RRULE',
      'PRIORITY',
    };
    final preserved = <String>[];
    var inTodo = false;
    var nestedDepth = 0;
    for (final line in _parseCalDavUnfoldICalendarLines(calendarData)) {
      final upperLine = line.toUpperCase();
      if (!inTodo) {
        if (upperLine == 'BEGIN:VTODO') {
          inTodo = true;
        }
        continue;
      }
      if (upperLine == 'END:VTODO' && nestedDepth == 0) {
        break;
      }
      if (upperLine.startsWith('BEGIN:')) {
        nestedDepth++;
        continue;
      }
      if (upperLine.startsWith('END:') && nestedDepth > 0) {
        nestedDepth--;
        continue;
      }
      if (nestedDepth > 0) {
        continue;
      }

      final separatorIndex = line.indexOf(':');
      if (separatorIndex <= 0) {
        continue;
      }
      final propertyName = line
          .substring(0, separatorIndex)
          .split(';')
          .first
          .toUpperCase();
      if (dropDuration && propertyName == 'DURATION') {
        continue;
      }
      if (!managedProperties.contains(propertyName)) {
        preserved.add(line);
      }
    }
    return preserved;
  }

  String _escapeICalendarText(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('\n', r'\n')
        .replaceAll(',', r'\,')
        .replaceAll(';', r'\;');
  }

  String _escapeXmlText(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  String _formatICalendarDateTime(DateTime value) {
    final utc = value.toUtc();
    return '${utc.year.toString().padLeft(4, '0')}'
        '${utc.month.toString().padLeft(2, '0')}'
        '${utc.day.toString().padLeft(2, '0')}T'
        '${utc.hour.toString().padLeft(2, '0')}'
        '${utc.minute.toString().padLeft(2, '0')}'
        '${utc.second.toString().padLeft(2, '0')}Z';
  }

  /// The `DUE` line (RFC 5545 §3.8.2.3).
  ///
  /// - Date-only: `DUE;VALUE=DATE:` — the flag decides, never the clock, so a
  ///   timed due that lands on 00:00 UTC (8am in Perth) keeps its time.
  /// - Timed, with [zone]: `DUE;TZID=…:` wall-clock in that zone. Only given for
  ///   a repeating task, whose calendar object then carries the matching
  ///   `VTIMEZONE`.
  /// - Timed otherwise: `DUE:…Z`, a UTC instant. Valid everywhere and needs no
  ///   zone data.
  String _formatDueProperty(
    DateTime value, {
    required bool dateOnly,
    required tz.Location? zone,
  }) {
    if (dateOnly) {
      final utc = value.toUtc();
      return 'DUE;VALUE=DATE:'
          '${utc.year.toString().padLeft(4, '0')}'
          '${utc.month.toString().padLeft(2, '0')}'
          '${utc.day.toString().padLeft(2, '0')}';
    }
    if (zone != null) {
      return 'DUE;TZID=${zone.name}:'
          '${formatFloatingDateTime(wallClockIn(zone, value))}';
    }
    return 'DUE:${_formatICalendarDateTime(value)}';
  }

  /// An absolute alarm trigger. RFC 5545 §3.8.6.3 requires it to be UTC: a
  /// `TZID` on a `TRIGGER` is not valid.
  String _formatReminderTrigger(DateTime value) {
    return 'TRIGGER;VALUE=DATE-TIME:${_formatICalendarDateTime(value)}';
  }

  /// The zone a timed due is written in, or null to write it in UTC.
  ///
  /// Only a repeating task keeps a zone, so its time of day follows daylight
  /// saving in other apps. It needs a zone the time-zone database knows; if the
  /// device's zone cannot be resolved to one, UTC is written instead (valid, but
  /// the repeats then hold a fixed UTC time).
  tz.Location? _dueZoneFor(Task task) {
    final recurring =
        task.recurrenceRule != null && task.recurrenceRule!.isNotEmpty;
    if (task.dueAt == null || task.dueIsDateOnly || !recurring) {
      return null;
    }
    final zoneId = _resolvedLocalTimeZoneId;
    if (zoneId == null) {
      return null;
    }
    try {
      _ensureTimezoneDataInitialized();
      return tz.getLocation(zoneId);
    } on Object {
      _log.warning(
        'Unsupported local timezone "$zoneId"; writing the due of a repeating '
        'task in UTC.',
      );
      return null;
    }
  }

  String? get _resolvedLocalTimeZoneId {
    final configured = _localTimeZoneId?.trim();
    final source = configured == null || configured.isEmpty
        ? DateTime.now().timeZoneName
        : configured;
    final canonical = _canonicalTimeZoneId(source);
    if (canonical == 'UTC' || canonical == 'Etc/UTC') {
      return null;
    }
    return canonical;
  }

  void _ensureTimezoneDataInitialized() {
    if (_timezoneDataInitialized) {
      return;
    }
    tz_data.initializeTimeZones();
    _timezoneDataInitialized = true;
  }

  String _canonicalTimeZoneId(String timeZoneId) {
    return switch (timeZoneId.trim()) {
      'AWST' || 'W. Australia Standard Time' => 'Australia/Perth',
      _ => timeZoneId.trim(),
    };
  }

  String _statusValue(TaskStatus status) {
    return switch (status) {
      TaskStatus.needsAction => 'NEEDS-ACTION',
      TaskStatus.inProcess => 'IN-PROCESS',
      TaskStatus.completed => 'COMPLETED',
      TaskStatus.cancelled => 'CANCELLED',
    };
  }

  AppError? _failureForResponse(
    http.Response response, {
    required String unsupportedMessage,
  }) {
    if (response.statusCode == 401 || response.statusCode == 403) {
      return const AppError(
        code: AppErrorCode.authenticationFailed,
        message: 'The CalDAV username or password was not accepted.',
      );
    }

    if (response.statusCode >= 500) {
      return const AppError(
        code: AppErrorCode.serverUnavailable,
        message: 'The CalDAV server is unavailable.',
      );
    }

    if (response.statusCode != 207) {
      return AppError(
        code: AppErrorCode.unsupportedServer,
        message:
            '$unsupportedMessage HTTP ${response.statusCode} was returned.',
      );
    }

    return null;
  }

  AppError? _failureForWriteResponse(
    http.Response response, {
    required String unsupportedMessage,
  }) {
    if (response.statusCode == 401 || response.statusCode == 403) {
      return const AppError(
        code: AppErrorCode.authenticationFailed,
        message: 'The CalDAV username or password was not accepted.',
      );
    }

    if (response.statusCode == 409 || response.statusCode == 412) {
      return const AppError(
        code: AppErrorCode.syncConflict,
        message:
            'The task changed on the server. Review the latest version and '
            'try your change again.',
      );
    }

    if (response.statusCode >= 500) {
      return const AppError(
        code: AppErrorCode.serverUnavailable,
        message: 'The CalDAV server is unavailable.',
      );
    }

    // Not found / method not allowed / gone on a write: the list (or the task)
    // is no longer there to take the change. Not transient, so retrying every
    // sync cannot help — callers must set it aside rather than keep failing.
    if (response.statusCode == 404 ||
        response.statusCode == 405 ||
        response.statusCode == 410) {
      return const AppError(
        code: AppErrorCode.taskCollectionNotFound,
        message: 'The server no longer accepts changes to this list.',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      return AppError(
        code: AppErrorCode.unsupportedServer,
        message:
            '$unsupportedMessage HTTP ${response.statusCode} was returned.',
      );
    }

    return null;
  }
}
