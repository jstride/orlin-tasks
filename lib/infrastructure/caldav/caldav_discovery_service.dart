import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';
import 'package:orlin_tasks/infrastructure/caldav/dav_multistatus.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_schedule.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_task_status.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:xml/xml.dart';

part 'caldav_move_fallback.dart';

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
    required Uri serverUrl,
    required String accountId,
    required List<TaskCollection> collections,
    required String username,
    required String password,
  });

  Future<Result<Task>> createTask({
    required Uri serverUrl,
    required Task task,
    required TaskCollection collection,
    required String username,
    required String password,
  });

  Future<Result<Task>> updateTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  });

  Future<Result<void>> deleteTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  });

  Future<Result<TaskCollection>> updateTaskCollection({
    required Uri serverUrl,
    required TaskCollection collection,
    required String username,
    required String password,
  });
}

/// Relocate an existing resource without overwriting a destination task.
/// The resulting task is still pending if it also needs a content update.
abstract interface class CalDavTaskMover {
  Future<Result<Task>> moveTask({
    required Uri serverUrl,
    required Task task,
    required TaskCollection destination,
    TaskCollection? sourceCollection,
    TaskMoveJournal? journal,
    required String username,
    required String password,
  });
}

/// Check a cached list directly when it is absent from discovery.
abstract interface class CalDavCollectionVerifier {
  Future<Result<bool>> collectionIsGone({
    required Uri serverUrl,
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

class _CalDavUnavailable implements Exception {
  _CalDavUnavailable(String message, {Object? cause})
    : error = AppError(
        code: AppErrorCode.serverUnavailable,
        message: message,
        cause: cause,
      );

  final AppError error;
}

class _UnsafeCalDavUrl implements Exception {
  const _UnsafeCalDavUrl();

  static const error = AppError(
    code: AppErrorCode.validationFailed,
    message: 'CalDAV requires a secure URL on the configured server.',
  );
}

Uri _checkedUrl(Uri serverUrl, Uri target) {
  bool secure(Uri url) =>
      url.scheme == 'https' &&
      url.host.isNotEmpty &&
      url.userInfo.isEmpty &&
      !url.hasFragment;
  if (!secure(serverUrl) ||
      !secure(target) ||
      serverUrl.origin != target.origin) {
    throw const _UnsafeCalDavUrl();
  }
  return target;
}

class _CalDavRequest extends http.Request with http.Abortable {
  _CalDavRequest(super.method, super.url);

  final _abort = Completer<void>();

  @override
  Future<void> get abortTrigger => _abort.future;

  void abort() => _abort.complete();
}

/// Scope authentication to one account operation. Cached URLs and newly
/// discovered links must pass the same check before attaching credentials.
class _CalDavSession {
  const _CalDavSession(this.serverUrl, this.username, this.password);

  final Uri serverUrl;
  final String username;
  final String password;

  _CalDavRequest request(String method, Uri target) {
    final url = _checkedUrl(serverUrl, target);
    return _CalDavRequest(method, url)
      ..followRedirects = false
      ..headers['authorization'] =
          'Basic ${base64Encode(utf8.encode('$username:$password'))}';
  }
}

class _CalDavTaskParseRequest {
  const _CalDavTaskParseRequest({
    required this.accountId,
    required this.collectionId,
    required this.collectionUrl,
    required this.response,
  });

  final String accountId;
  final String collectionId;
  final String collectionUrl;
  final http.Response response;
}

// A single opaque tag suitable for If-Match (RFC 9110 §§8.8.3, 13.1.1).
// A wildcard, a list or a weak tag cannot guard an edit of one known version.
final _strongEtagPattern = RegExp(
  r'^[ \t]*("[\x21\x23-\x7e\x80-\xff]*")[ \t]*$',
);

String? _strongEtag(String? value) =>
    value == null ? null : _strongEtagPattern.firstMatch(value)?.group(1);

const _missingEtag = AppError(
  code: AppErrorCode.syncConflict,
  message: 'The task version could not be verified. Review the server copy.',
);

const missingRepeatStart = AppError(
  code: AppErrorCode.validationFailed,
  message: 'Open Repeat and choose a due date before syncing this task.',
);

const invalidTaskSchedule = AppError(
  code: AppErrorCode.validationFailed,
  message:
      'Check the start, due date and repeat settings before syncing this task.',
);

const invalidTaskText = AppError(
  code: AppErrorCode.validationFailed,
  message: 'Remove unsupported control characters from the task before syncing.',
);

const unsafeCalendarEdit = AppError(
  code: AppErrorCode.validationFailed,
  message:
      'Your changes are saved here. Check the original calendar data '
      'before syncing this task.',
);

typedef _SerializedTask = ({String body, String? rule});

// Rows without source data can only recover their original status after
// fetching the matching revision. Keep intentional completions and advances.
Task _restoreLegacyStatus(Task task, Task verified) {
  final data = verified.sourceCalendarData;
  if (data == null ||
      task.status != TaskStatus.needsAction ||
      task.pendingRepeatStart != null) {
    return task;
  }
  final status = legacyCalendarStatus(data, task.uid, task.sourceTodoIndex);
  return status == null ? task : task.copyWith(status: status);
}

bool _sameEditableFields(Task left, Task right) =>
    left.title == right.title &&
    left.description == right.description &&
    left.status == right.status &&
    left.dueAt == right.dueAt &&
    left.dueIsDateOnly == right.dueIsDateOnly &&
    left.reminderAt == right.reminderAt &&
    _sameRuleParts(left.recurrenceRule, right.recurrenceRule) &&
    left.repeatStartDate == right.repeatStartDate &&
    left.priority == right.priority &&
    left.completedAt == right.completedAt;

// Servers can reorder rule parts during PUT. Compare every part (including
// unknown extensions) before accepting the newly fetched validator.
bool _sameRuleParts(String? left, String? right) {
  if (left == right) return true;
  if (left == null || right == null) return false;
  String ordered(String rule) => (rule.split(';')..sort()).join(';');
  return ordered(left) == ordered(right);
}

List<Task> _parseCalDavTasksFromCalendarQuery(_CalDavTaskParseRequest request) {
  final collectionUrl = Uri.parse(request.collectionUrl);
  final results = DavMultiStatus.parse(request.response);
  final tasks = <Task>[];
  final seen = <Uri>{};
  final syncedAt = DateTime.now().toUtc();

  for (final response in results.responses) {
    final remoteUri = _checkedUrl(
      collectionUrl,
      collectionUrl.resolve(response.href),
    );
    if (!seen.add(remoteUri)) {
      throw const FormatException('Duplicate CalDAV resource.');
    }
    final etag = _strongEtag(response.text(davNamespace, 'getetag'));
    if (etag == null) {
      throw const FormatException('Missing strong CalDAV entity tag.');
    }
    tasks.add(
      _parseTaskFromCalendarData(
        localId: calDavResourceId(request.accountId, remoteUri),
        accountId: request.accountId,
        collectionId: request.collectionId,
        remoteUri: remoteUri,
        etag: etag,
        calendarData: response.requireText(calDavNamespace, 'calendar-data'),
        syncedAt: syncedAt,
      ),
    );
  }

  return tasks;
}

Task _parseTaskFromCalendarData({
  required String localId,
  required String accountId,
  required String collectionId,
  required Uri remoteUri,
  required String? etag,
  required String calendarData,
  required DateTime syncedAt,
}) {
  final source = SourceCalendarParts.parse(calendarData);
  final properties = _parseTaskProperties(source);
  final uid = properties['UID']?.value;
  if (uid == null || uid.trim().isEmpty) {
    throw const FormatException('Expected a VTODO with a UID.');
  }
  // In a scheduling message DTSTAMP dates the message itself. For a
  // stored component it dates the latest revision (RFC 5545 §3.8.7.2).
  final hasMethod = source.calendarProperties.any(
    (line) => parseContentLine(line)?.name == 'METHOD',
  );
  final revisionStamp = hasMethod
      ? null
      : _parseCalDavICalendarDate(properties['DTSTAMP']);
  final createdAt =
      _parseCalDavICalendarDate(properties['CREATED']) ??
      revisionStamp ??
      syncedAt;
  final updatedAt =
      _parseCalDavICalendarDate(properties['LAST-MODIFIED']) ??
      revisionStamp ??
      createdAt;
  return projectCalendarOccurrence(
    Task(
      localId: localId,
      accountId: accountId,
      collectionId: collectionId,
      remoteCollectionId: collectionId,
      remoteUri: remoteUri,
      uid: uid,
      etag: etag,
      title: _displayTitle(properties['SUMMARY']),
      description: recoverBetterbirdDescription(
        properties['DESCRIPTION']?.value,
      ),
      status:
          calendarTaskStatus(properties['STATUS']?.value) ??
          TaskStatus.needsAction,
      dueAt: _parseCalDavICalendarDate(properties['DUE']),
      dueIsDateOnly: _isCalDavDateOnly(properties['DUE']),
      reminderAt: _parseCalDavReminderAt(properties),
      recurrenceRule: properties['RRULE']?.rawValue,
      repeatStartDate:
          properties['RRULE'] != null &&
              properties['DUE'] == null &&
              _isCalDavDateOnly(properties['DTSTART'])
          ? _parseCalDavICalendarDate(properties['DTSTART'])
          : null,
      priority: _parseCalDavPriority(properties['PRIORITY']?.value),
      completedAt: _parseCalDavICalendarDate(properties['COMPLETED']),
      createdAt: createdAt,
      updatedAt: updatedAt,
      lastSyncedAt: syncedAt,
      sourceCalendarData: calendarData,
      sourceTodoIndex: source.todoIndex,
      syncStatus: TaskSyncStatus.synced,
    ),
  );
}

String _displayTitle(ICalContentLine? summary) {
  final text = summary?.value.trim();
  return text == null || text.isEmpty ? 'Untitled task' : text;
}

Map<String, ICalContentLine> _parseTaskProperties(
  SourceCalendarParts source, {
  String? expectedUid,
}) {
  final properties = <String, ICalContentLine>{};
  for (final line in [...source.properties, ?source.reminderTriggerLine]) {
    final property = parseContentLine(line);
    if (property != null) properties[property.name] = property;
  }

  // Older cache rows can carry a nested component's UID. Never change or
  // delete the entire resource using a different task's identity.
  if (expectedUid != null && properties['UID']?.value != expectedUid) {
    throw const FormatException('Cached task and VTODO identifiers differ.');
  }
  return properties;
}

/// Whether [property] is an iCalendar DATE (`VALUE=DATE` or an 8-digit value):
/// a calendar day with no time of day, as opposed to a DATE-TIME.
bool _isCalDavDateOnly(ICalContentLine? property) {
  final value = property?.value.trim();
  if (value == null || value.isEmpty) {
    return false;
  }
  if (property?.parameter('VALUE')?.toUpperCase() == 'DATE') {
    return true;
  }
  return RegExp(r'^\d{8}$').hasMatch(value);
}

DateTime? _parseCalDavICalendarDate(ICalContentLine? property) {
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
bool hasResolvableCalDavRelativeReminder(
  String calendarData, {
  int? todoIndex,
}) {
  try {
    final source = SourceCalendarParts.parse(
      calendarData,
      todoIndex: todoIndex,
    );
    final properties = _parseTaskProperties(source);
    final trigger = properties['TRIGGER'];
    return trigger != null &&
        parseCalDavDuration(trigger.value) != null &&
        _parseCalDavReminderAt(properties) != null;
  } on FormatException {
    return false;
  }
}

DateTime? _parseCalDavReminderAt(Map<String, ICalContentLine> properties) {
  final trigger = properties['TRIGGER'];
  if (trigger == null) {
    return null;
  }

  final absoluteTrigger = _parseCalDavICalendarDate(trigger);
  if (absoluteTrigger != null) {
    return absoluteTrigger;
  }

  final offset = parseCalDavDuration(trigger.value);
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
        : parseCalDavDuration(durationValue);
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
  ICalContentLine? anchorProperty,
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
      final location = resolveCalendarZone(zone);
      if (location == null) return null;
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
    final location = resolveCalendarZone(timeZoneId);
    if (location == null) return null;
    return importedCalendarInstant(
      location,
      DateTime.utc(year, month, day, hour, minute, second),
    );
  } on Object {
    return null;
  }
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

class HttpCalDavDiscoveryService
    implements
        CalDavDiscoveryService,
        CalDavTaskMover,
        CalDavCollectionVerifier {
  factory HttpCalDavDiscoveryService({
    required http.Client client,
    String? localTimeZoneId,
    Duration requestTimeout = const Duration(seconds: 60),
  }) {
    return HttpCalDavDiscoveryService._(
      client,
      localTimeZoneId,
      requestTimeout,
    );
  }

  const HttpCalDavDiscoveryService._(
    this._client,
    this._localTimeZoneId,
    this._requestTimeout,
  );

  final http.Client _client;
  final String? _localTimeZoneId;
  final Duration _requestTimeout;
  static final _log = appLogger('caldav');

  @override
  Future<Result<CalDavDiscoveryResult>> validateAccount({
    required Uri serverUrl,
    required String username,
    required String password,
  }) async {
    try {
      final session = _CalDavSession(serverUrl, username, password);
      var endpoint = serverUrl;
      final visited = <Uri>{};
      late http.Response response;
      while (true) {
        if (!visited.add(endpoint) || visited.length > 6) {
          throw const FormatException('Too many CalDAV discovery redirects.');
        }
        response = await _propfind(url: endpoint, session: session);
        if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          break;
        }
        final location = response.headers['location']?.trim();
        if (location == null || location.isEmpty) {
          throw const FormatException('Missing CalDAV redirect location.');
        }
        endpoint = _checkedUrl(serverUrl, endpoint.resolve(location));
      }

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

      final principal = DavMultiStatus.parse(response)
          .singleFor(endpoint)
          .property(davNamespace, 'current-user-principal');
      if (principal?.getElement(
            'unauthenticated',
            namespaceUri: davNamespace,
          ) !=
          null) {
        return const Failure(
          AppError(
            code: AppErrorCode.authenticationFailed,
            message: 'The CalDAV username or password was not accepted.',
          ),
        );
      }
      return Success(
        CalDavDiscoveryResult(
          serverUrl: endpoint,
          principalUrl: _propertyUrl(endpoint, principal),
        ),
      );
    } on FormatException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unsupportedServer,
          message: 'The CalDAV server returned an invalid discovery response.',
          cause: error,
        ),
      );
    } on _UnsafeCalDavUrl {
      return const Failure(_UnsafeCalDavUrl.error);
    } on _CalDavUnavailable catch (failure) {
      return Failure(failure.error);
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
      final session = _CalDavSession(serverUrl, username, password);
      final principalResponse = await _propfind(
        url: principalUrl ?? serverUrl,
        session: session,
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

      final principal = principalUrl ?? serverUrl;
      final homeSet = DavMultiStatus.parse(principalResponse)
          .singleFor(principal)
          .property(calDavNamespace, 'calendar-home-set');
      final homeSetUrl = _propertyUrl(principal, homeSet) ?? serverUrl;

      final collectionsResponse = await _propfind(
        url: homeSetUrl,
        session: session,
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
        results: DavMultiStatus.parse(collectionsResponse),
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
          message: 'The CalDAV server returned an invalid discovery response.',
          cause: error,
        ),
      );
    } on _UnsafeCalDavUrl {
      return const Failure(_UnsafeCalDavUrl.error);
    } on _CalDavUnavailable catch (failure) {
      return Failure(failure.error);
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
    required Uri serverUrl,
    required String accountId,
    required List<TaskCollection> collections,
    required String username,
    required String password,
  }) async {
    try {
      final session = _CalDavSession(serverUrl, username, password);
      final tasks = <Task>[];

      for (final collection in collections) {
        final response = await _calendarQuery(
          collectionUrl: collection.collectionUrl,
          session: session,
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
            response: response,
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
    } on _UnsafeCalDavUrl {
      return const Failure(_UnsafeCalDavUrl.error);
    } on _CalDavUnavailable catch (failure) {
      return Failure(failure.error);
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
    required Uri serverUrl,
    required Task task,
    required TaskCollection collection,
    required String username,
    required String password,
  }) async {
    try {
      final list = _checkedUrl(serverUrl, collection.collectionUrl);
      final directory = list.path.endsWith('/')
          ? list
          : list.replace(path: '${list.path}/');
      final remoteUri = directory.resolve(calDavCreateFileName(task));
      final session = _CalDavSession(serverUrl, username, password);
      return await _putTask(
        task: task.copyWith(
          localId: calDavResourceId(task.accountId, remoteUri),
          remoteUri: remoteUri,
        ),
        remoteUri: remoteUri,
        session: session,
        ifMatch: null,
      );
    } on FormatException {
      return const Failure(
        AppError(
          code: AppErrorCode.validationFailed,
          message: 'The cached calendar data could not be safely updated.',
        ),
      );
    } on _UnsafeCalDavUrl {
      return const Failure(_UnsafeCalDavUrl.error);
    } on _CalDavUnavailable catch (failure) {
      return Failure(failure.error);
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
    required Uri serverUrl,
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
      final session = _CalDavSession(serverUrl, username, password);
      final etag = _strongEtag(task.etag);
      if (etag == null) {
        return const Failure(_missingEtag);
      }
      // Older rows can have a validator but no source. A PUT reconstructed
      // from the editable fields alone would discard other clients' data.
      if (task.sourceCalendarData?.isNotEmpty != true) {
        final original = await _getTask(
          session: session,
          task: task,
          remoteUri: remoteUri,
        );
        if (original case Failure(:final error)) return Failure(error);
        final verified = (original as Success<Task>).value;
        if (verified.etag != etag) return const Failure(_missingEtag);
        // An override shares its master's UID and ETag. Neither tells us
        // which component an older cached edit targeted.
        if (task.sourceTodoIndex == null) {
          final parts = SourceCalendarParts.parse(verified.sourceCalendarData);
          if (parts.todosBefore.isNotEmpty || parts.todosAfter.isNotEmpty) {
            return const Failure(_missingEtag);
          }
        }
        task = _restoreLegacyStatus(task, verified).copyWith(
          sourceCalendarData: verified.sourceCalendarData,
          sourceTodoIndex: task.sourceTodoIndex ?? verified.sourceTodoIndex,
        );
      }
      return await _putTask(
        task: task,
        remoteUri: remoteUri,
        session: session,
        ifMatch: etag,
      );
    } on FormatException {
      return const Failure(
        AppError(
          code: AppErrorCode.validationFailed,
          message: 'The cached calendar data could not be safely updated.',
        ),
      );
    } on _UnsafeCalDavUrl {
      return const Failure(_UnsafeCalDavUrl.error);
    } on _CalDavUnavailable catch (failure) {
      return Failure(failure.error);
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
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) async {
    final remoteUri = task.remoteUri;
    if (remoteUri == null) {
      return const Success(null);
    }

    try {
      final session = _CalDavSession(serverUrl, username, password);
      final etag = _strongEtag(task.etag);
      if (etag == null) {
        return const Failure(_missingEtag);
      }
      if (task.sourceCalendarData case final source?) {
        _parseTaskProperties(
          SourceCalendarParts.parse(source, todoIndex: task.sourceTodoIndex),
          expectedUid: task.uid,
        );
      }
      final request = session.request('DELETE', remoteUri)
        ..headers['if-match'] = etag;
      final response = await _send(request);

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
    } on FormatException {
      return const Failure(
        AppError(
          code: AppErrorCode.validationFailed,
          message: 'The cached calendar data could not be safely deleted.',
        ),
      );
    } on _UnsafeCalDavUrl {
      return const Failure(_UnsafeCalDavUrl.error);
    } on _CalDavUnavailable catch (failure) {
      return Failure(failure.error);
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
    required Uri serverUrl,
    required TaskCollection collection,
    required String username,
    required String password,
  }) async {
    try {
      final session = _CalDavSession(serverUrl, username, password);
      final response = await _proppatchCollection(
        collection: collection,
        session: session,
      );

      final failure = _failureForWriteResponse(
        response,
        unsupportedMessage: 'The task list could not be updated.',
      );
      if (failure != null) {
        return Failure(failure);
      }

      DavMultiStatus.parse(response).verifyPatch(
        collection.collectionUrl,
        includesColor: collection.calendarColorHex?.isNotEmpty == true,
      );

      return Success(
        collection.copyWith(
          metadataSyncStatus: TaskCollectionMetadataSyncStatus.synced,
        ),
      );
    } on FormatException catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unsupportedServer,
          message: 'The CalDAV server did not confirm the task list changes.',
          cause: error,
        ),
      );
    } on _UnsafeCalDavUrl {
      return const Failure(_UnsafeCalDavUrl.error);
    } on _CalDavUnavailable catch (failure) {
      return Failure(failure.error);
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

  @override
  Future<Result<bool>> collectionIsGone({
    required Uri serverUrl,
    required TaskCollection collection,
    required String username,
    required String password,
  }) async {
    const message = 'The CalDAV task list could not be verified.';
    try {
      final response = await _propfind(
        url: collection.collectionUrl,
        session: _CalDavSession(serverUrl, username, password),
        body: '''
<d:propfind xmlns:d="DAV:">
  <d:prop><d:resourcetype /></d:prop>
</d:propfind>
''',
      );
      // A failed property inside a 207 is not evidence of a deleted list.
      if (response.statusCode == 404 || response.statusCode == 410) {
        return const Success(true);
      }
      final failure = _failureForResponse(
        response,
        unsupportedMessage: message,
      );
      if (failure != null) return Failure(failure);

      final type = DavMultiStatus.parse(response)
          .singleFor(collection.collectionUrl)
          .requireProperty(davNamespace, 'resourcetype');
      if (type.getElement('collection', namespaceUri: davNamespace) == null) {
        throw const FormatException('Expected a DAV collection.');
      }
      return const Success(false);
    } on _UnsafeCalDavUrl {
      return const Failure(_UnsafeCalDavUrl.error);
    } on _CalDavUnavailable catch (failure) {
      return Failure(failure.error);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: error is FormatException
              ? AppErrorCode.unsupportedServer
              : AppErrorCode.unknown,
          message: message,
          cause: error,
        ),
      );
    }
  }

  Future<http.Response> _propfind({
    required Uri url,
    required _CalDavSession session,
    String depth = '0',
    String? body,
  }) async {
    final request = session.request('PROPFIND', url)
      ..headers.addAll({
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
    required _CalDavSession session,
  }) async {
    final calendarColor = collection.calendarColorHex;
    final colorProperty = calendarColor == null || calendarColor.isEmpty
        ? ''
        : '<ical:calendar-color>${_escapeXmlText(calendarColor)}</ical:calendar-color>';
    final request = session.request('PROPPATCH', collection.collectionUrl)
      ..headers.addAll({'content-type': 'application/xml; charset=utf-8'})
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
    required _CalDavSession session,
  }) async {
    final request = session.request('REPORT', collectionUrl)
      ..headers.addAll({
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

  Future<Result<Task>> _putTask({
    required Task task,
    required Uri remoteUri,
    required _CalDavSession session,
    required String? ifMatch,
  }) async {
    final request = session.request('PUT', remoteUri)
      ..headers['content-type'] = 'text/calendar; charset=utf-8'
      ..headers[ifMatch == null ? 'if-none-match' : 'if-match'] =
          ifMatch ?? '*';
    // A rename queued by an older parser may still carry the leaked ALTREP.
    final correction = confirmedBetterbirdCorrection(
      cached: task.description,
      calendarData: task.sourceCalendarData,
      uid: task.uid,
      todoIndex: task.sourceTodoIndex,
    );
    final notes = correction ?? task.description;
    try {
      task = task.copyWith(
        title: normalizeICalendarText(task.title),
        description: notes == null ? null : normalizeICalendarText(notes),
      );
    } on FormatException {
      return const Failure(invalidTaskText);
    }
    final Result<_SerializedTask> serialized;
    try {
      serialized = _serializeTask(task);
    } on FormatException {
      return const Failure(unsafeCalendarEdit);
    }
    if (serialized case Failure(:final error)) return Failure(error);
    final (:body, :rule) = (serialized as Success<_SerializedTask>).value;
    request.body = body;
    final response = await _send(request);
    if (ifMatch == null && response.statusCode == 412) {
      // A previous conditional PUT may have succeeded before its response
      // or the local rekey was lost. Only accept the exact stored object at
      // this address with a strong validator. Never retry as an overwrite.
      final existing = await _getTask(
        session: session,
        task: task,
        remoteUri: remoteUri,
      );
      if (existing case Success(:final value)
          when value.sourceCalendarData == body) {
        return existing;
      }
    }
    final failure = _failureForWriteResponse(
      response,
      unsupportedMessage: ifMatch == null
          ? 'The task could not be created.'
          : 'The task could not be updated.',
    );
    if (failure != null) {
      return Failure(failure);
    }
    if (response.statusCode != 200 &&
        response.statusCode != 201 &&
        response.statusCode != 204) {
      return const Failure(_missingEtag);
    }

    // RFC 4791 §5.3.4 permits a strong PUT tag only for byte-identical data.
    final etag = _strongEtag(response.headers['etag']);
    final now = DateTime.now().toUtc();
    if (etag != null) {
      return Success(
        task.copyWith(
          etag: etag,
          recurrenceRule: rule,
          clearPendingRepeatStart: true,
          remoteCollectionId: task.collectionId,
          sourceCalendarData: body,
          sourceTodoIndex:
              task.sourceTodoIndex ?? SourceCalendarParts.parse(body).todoIndex,
          lastSyncedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      );
    }

    // The server may have normalised the object, or another client may
    // already have changed it. Never attach a newly fetched tag to old data.
    final result = await _getTask(
      session: session,
      task: task,
      remoteUri: remoteUri,
    );
    if (result case Success(:final value)) {
      // Compare what went on the wire, including date precision and RRULE
      // normalisation. Retain the full server copy and any metadata it added.
      final submitted = _parseTaskFromCalendarData(
        localId: task.localId,
        accountId: task.accountId,
        collectionId: task.collectionId,
        remoteUri: remoteUri,
        etag: null,
        calendarData: body,
        syncedAt: now,
      );
      // A list recovery can be the only surviving copy of other clients'
      // data. Confirm the whole upload before discarding the local source.
      final recovered = ifMatch == null && task.sourceCalendarData != null;
      final stored = value.sourceCalendarData!;
      if (!_sameEditableFields(submitted, value) ||
          (body != stored &&
              (recovered
                  ? !equivalentMoveData(body, stored, uid: task.uid)
                  : !retainsCalendarExtras(submitted, value))) ||
          (task.pendingRepeatStart != null &&
              !sameUploadedSchedule(submitted, value))) {
        return const Failure(
          AppError(
            code: AppErrorCode.syncConflict,
            message:
                'The server copy differs from your edit. Review both versions.',
          ),
        );
      }
    }
    return result;
  }

  Future<http.Response> _readCalendarObject(_CalDavSession session, Uri uri) {
    final request = session.request('GET', uri)
      ..headers['accept'] = 'text/calendar'
      ..headers['cache-control'] = 'no-cache';
    return _send(request);
  }

  Future<Result<Task>> _getTask({
    required _CalDavSession session,
    required Task task,
    required Uri remoteUri,
  }) async {
    final response = await _readCalendarObject(session, remoteUri);
    final etag = _strongEtag(response.headers['etag']);
    if (response.statusCode != 200 || etag == null) {
      return const Failure(_missingEtag);
    }
    try {
      final fetched = _parseTaskFromCalendarData(
        localId: task.localId,
        accountId: task.accountId,
        collectionId: task.collectionId,
        remoteUri: remoteUri,
        etag: etag,
        calendarData: utf8.decode(response.bodyBytes),
        syncedAt: DateTime.now().toUtc(),
      );
      if (fetched.uid != task.uid) {
        return const Failure(_missingEtag);
      }
      return Success(fetched.copyWith(manualOrder: task.manualOrder));
    } on FormatException {
      return const Failure(_missingEtag);
    }
  }

  Future<http.Response> _send(_CalDavRequest request) async {
    final stopwatch = Stopwatch()..start();
    _log.info(
      'Remote CalDAV ${request.method} ${safeUriForLog(request.url)} started',
    );
    try {
      // Bound the entire exchange even if the transport ignores cancellation.
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            _requestTimeout,
            onTimeout: () {
              request.abort();
              throw TimeoutException(
                'CalDAV request timed out',
                _requestTimeout,
              );
            },
          );
      stopwatch.stop();
      final message =
          'Remote CalDAV ${request.method} ${safeUriForLog(request.url)} '
          'status=${response.statusCode} duration=${stopwatch.elapsedMilliseconds}ms';
      if (response.statusCode >= 400) {
        _log.warning(message);
        // A write may already have reached the server. Report the temporary
        // failure and leave any retry to the guarded sync operation.
        final status = response.statusCode;
        if (status == 408 || status == 429 || status >= 500) {
          throw _CalDavUnavailable(switch (status) {
            408 => 'The CalDAV request timed out (HTTP 408).',
            429 => 'The CalDAV server is limiting requests (HTTP 429).',
            _ => 'The CalDAV server is unavailable (HTTP $status).',
          });
        }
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
    } on _CalDavUnavailable {
      rethrow;
    } on Object catch (error, stackTrace) {
      stopwatch.stop();
      _log.severe(
        'Remote CalDAV ${request.method} ${safeUriForLog(request.url)} failed '
        'duration=${stopwatch.elapsedMilliseconds}ms',
        error,
        stackTrace,
      );
      if (error is TimeoutException || error is http.ClientException) {
        throw _CalDavUnavailable(
          error is TimeoutException
              ? 'The CalDAV request timed out.'
              : 'Could not reach the CalDAV server.',
          cause: error,
        );
      }
      rethrow;
    }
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

  Uri? _propertyUrl(Uri baseUrl, XmlElement? property) {
    if (property == null) return null;
    final href = property.getElement('href', namespaceUri: davNamespace);
    final value = href?.innerText.trim();
    if (value == null || value.isEmpty || href!.childElements.isNotEmpty) {
      throw const FormatException('Missing or invalid DAV:href.');
    }
    return _checkedUrl(baseUrl, baseUrl.resolve(value));
  }

  List<TaskCollection> _taskCollections({
    required String accountId,
    required Uri homeSetUrl,
    required DavMultiStatus results,
  }) {
    final collections = <TaskCollection>[];
    final seen = <Uri>{};
    for (final response in results.responses) {
      final collectionUrl = _checkedUrl(
        homeSetUrl,
        homeSetUrl.resolve(response.href),
      );
      if (!seen.add(collectionUrl)) {
        throw const FormatException('Duplicate CalDAV collection.');
      }
      if (collectionUrl == homeSetUrl) continue;

      final type = response.requireProperty(davNamespace, 'resourcetype');
      if (type.getElement('calendar', namespaceUri: calDavNamespace) == null) {
        continue;
      }
      final supported = response.property(
        calDavNamespace,
        'supported-calendar-component-set',
      );
      if (supported != null &&
          !supported
              .findElements('comp', namespaceUri: calDavNamespace)
              .any(
                (component) =>
                    component.getAttribute('name')?.toUpperCase() == 'VTODO',
              )) {
        continue;
      }
      final displayName =
          response.text(davNamespace, 'displayname') ??
          _lastNonEmptyPathSegment(collectionUrl) ??
          'Tasks';
      collections.add(
        TaskCollection(
          collectionId: calDavResourceId(accountId, collectionUrl),
          accountId: accountId,
          displayName: displayName,
          collectionUrl: collectionUrl,
          calendarColorHex: _normalizedCalendarColor(
            response.text(appleCalendarNamespace, 'calendar-color'),
          ),
          syncToken: response.text(davNamespace, 'sync-token'),
          ctag: response.text(calendarServerNamespace, 'getctag'),
        ),
      );
    }
    return collections;
  }

  Future<List<Task>> _tasksFromCalendarQuery({
    required String accountId,
    required TaskCollection collection,
    required http.Response response,
  }) async {
    // Keep the HTTP client, request and its credentials out of the parser isolate.
    final request = _CalDavTaskParseRequest(
      accountId: accountId,
      collectionId: collection.collectionId,
      collectionUrl: collection.collectionUrl.toString(),
      response: http.Response.bytes(
        response.bodyBytes,
        response.statusCode,
        headers: response.headers,
      ),
    );
    return Isolate.run(() => _parseCalDavTasksFromCalendarQuery(request));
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

  /// Some servers advertise a literal @ in a list href but route task
  /// operations through an escaped account path. Preserve that spelling only
  /// in the shared prefix, leaving the destination list and filename intact.
  Uri _moveTarget(Uri source, Uri list) {
    final directory = list.path.endsWith('/') ? list.path : '${list.path}/';
    final target = directory.split('/');
    final original = source.path.split('/');
    for (var i = 0; i < original.length - 2 && i < target.length - 2; i++) {
      if (original[i] == target[i]) continue;
      if (original[i].replaceAll('%40', '@') != target[i]) break;
      target[i] = original[i];
    }
    return list.replace(path: target.join('/')).resolve('./${original.last}');
  }

  @override
  Future<Result<Task>> moveTask({
    required Uri serverUrl,
    required Task task,
    required TaskCollection destination,
    TaskCollection? sourceCollection,
    TaskMoveJournal? journal,
    required String username,
    required String password,
  }) async {
    const failed = Failure<Task>(
      AppError(
        code: AppErrorCode.validationFailed,
        message: 'The task could not be moved safely. Check both lists.',
      ),
    );
    final source = task.remoteUri;
    final tag = _strongEtag(task.etag);
    if (source == null ||
        source.pathSegments.isEmpty ||
        source.pathSegments.last.isEmpty ||
        destination.accountId != task.accountId ||
        destination.collectionId != task.collectionId) {
      return failed;
    }
    if (tag == null) return const Failure(_missingEtag);
    try {
      final list = _checkedUrl(serverUrl, destination.collectionUrl);
      final target = _checkedUrl(serverUrl, _moveTarget(source, list));
      if (target == source) return failed;
      final session = _CalDavSession(serverUrl, username, password);
      var moved = task.copyWith(
        localId: calDavResourceId(task.accountId, target),
        remoteCollectionId: destination.collectionId,
        remoteUri: target,
        clearEtag: true,
        clearLastSyncedAt: true,
        syncStatus: TaskSyncStatus.pendingUpdate,
      );
      var original = task.sourceCalendarData;
      if (original == null || original.isEmpty) {
        // A task created by an earlier build can have a tag but no source.
        final before = await _getTask(
          session: session,
          task: task,
          remoteUri: source,
        );
        if (before is! Success<Task>) return failed;
        if (before.value.etag != tag) return const Failure(_missingEtag);
        moved = _restoreLegacyStatus(moved, before.value);
        original = before.value.sourceCalendarData;
      }
      final parts = SourceCalendarParts.parse(
        original,
        todoIndex: task.sourceTodoIndex,
      );
      if (original == null) return failed;
      _parseTaskProperties(parts, expectedUid: task.uid);

      // Once a conditional copy has been acknowledged, repeating MOVE or
      // creating another resource could overwrite an intervening edit.
      final canCopy = _canCopyTask(task, sourceCollection, target);
      if (journal != null && canCopy) {
        final receipt = await journal.copiedTaskEtag(task, target);
        if (receipt case Failure(:final error)) return Failure(error);
        final copyTag = (receipt as Success<String?>).value;
        if (copyTag != null) {
          return await _finishCopiedMove(
            session: session,
            task: task,
            moved: moved,
            copyTag: copyTag,
            original: original,
            journal: journal,
          );
        }
      }

      // If-Match guards the source only. Overwrite: F protects the destination.
      final request = session.request('MOVE', source)
        ..headers['if-match'] = tag
        ..headers['destination'] = target.toString()
        ..headers['overwrite'] = 'F';
      final response = await _send(request);
      final committed =
          response.statusCode == 201 || response.statusCode == 204;
      if (!committed) {
        // A previous MOVE may have completed before its local rekey. Never
        // adopt a collision while the source still exists or is unreadable.
        if (response.statusCode == 401 || response.statusCode == 403) {
          return Failure(
            _failureForWriteResponse(
              response,
              unsupportedMessage: failed.error.message,
            )!,
          );
        }
        if (response.statusCode != 404 &&
            response.statusCode != 405 &&
            response.statusCode != 409 &&
            response.statusCode != 412) {
          return failed;
        }
        final old = await _readCalendarObject(session, source);
        if (old.statusCode == 200) {
          // A source edit needs a conflict against the original list. An
          // unchanged source means only this move should be set aside.
          final current = SourceCalendarParts.parse(utf8.decode(old.bodyBytes));
          _parseTaskProperties(current, expectedUid: task.uid);
          if (_strongEtag(old.headers['etag']) != tag) {
            return const Failure(_missingEtag);
          }
          if ((response.statusCode == 404 || response.statusCode == 405) &&
              canCopy && journal != null) {
            return await _copyForMove(
              session: session,
              task: task,
              moved: moved,
              destination: destination,
              source: old,
              journal: journal,
            );
          }
          return response.statusCode == 412 ? _occupiedTarget : _moveRefused;
        }
        if (old.statusCode != 404 && old.statusCode != 410) return failed;
      }

      // Only an acknowledged MOVE can change the local URL without a verified
      // destination. In that case discard the old tag until reconciliation.
      final unverified = committed ? Success(moved) : failed;
      try {
        final result = await _getTask(
          session: session,
          task: moved,
          remoteUri: target,
        );
        if (result is! Success<Task>) return unverified;
        final verified = result.value;
        final data = verified.sourceCalendarData;
        if (data == null ||
            unfoldContentLines(data.trim()).join('\n') !=
                unfoldContentLines(original.trim()).join('\n')) {
          return unverified;
        }
        return _verifiedMove(moved, verified, parts.todoIndex);
      } on _CalDavUnavailable {
        if (!committed) rethrow;
        return unverified;
      } on Object {
        return unverified;
      }
    } on _UnsafeCalDavUrl {
      return const Failure(_UnsafeCalDavUrl.error);
    } on _CalDavUnavailable catch (failure) {
      return Failure(failure.error);
    } on Object {
      return failed;
    }
  }

  Result<_SerializedTask> _serializeTask(Task task) {
    final exclusions = <String>[];
    task = calendarMasterForWrite(task, extraProperties: exclusions);
    final now = DateTime.now().toUtc();
    final source = SourceCalendarParts.parse(
      task.sourceCalendarData,
      todoIndex: task.sourceTodoIndex,
    );
    if (task.sourceTodoIndex == null &&
        (source.todosBefore.isNotEmpty || source.todosAfter.isNotEmpty)) {
      // A UID alone cannot identify the component of a legacy queued edit.
      return const Failure(unsafeCalendarEdit);
    }
    final sourceProperties = _parseTaskProperties(
      source,
      expectedUid: task.sourceCalendarData?.isNotEmpty == true
          ? task.uid
          : null,
    );
    final CalendarSchedule schedule;
    // An unreadable deadline looks empty in the editor. Do not interpret
    // a title edit as permission to remove that field.
    if (task.dueAt == null &&
        sourceProperties.containsKey('DUE') &&
        _parseCalDavICalendarDate(sourceProperties['DUE']) == null) {
      return const Failure(invalidTaskSchedule);
    }
    try {
      schedule = CalendarSchedule.forTask(
        task,
        source,
        deviceZone: _dueZoneFor(task),
      );
    } on FormatException {
      return const Failure(invalidTaskSchedule);
    }
    if (task.recurrenceRule?.isNotEmpty == true && schedule.start == null) {
      return const Failure(missingRepeatStart);
    }
    final lines = <String>[
      'BEGIN:VCALENDAR',
      ...source.calendarHeader(),
      // A TZID is only valid with its VTIMEZONE in the same object. Keep the
      // server's own (a preserved property may name one) and add ours only if
      // it is not there.
      for (final zone in source.timezones) ...zone.lines,
      for (final zone in schedule.zones.entries)
        if (!source.timezones.any((original) => original.tzid == zone.key))
          ...buildVTimezoneLines(
            zone.value,
            tzid: zone.key,
            fromYear: schedule.zoneStartYear(now),
          ),
      ...source.todosBefore,
      'BEGIN:VTODO',
      ..._taskPropertyLines(task, source, sourceProperties, schedule),
      ...exclusions,
      ..._childComponentLines(
        task,
        source,
        _parseCalDavReminderAt(sourceProperties),
        schedule.repairedTrigger,
      ),
      'END:VTODO',
      ...source.todosAfter,
      'END:VCALENDAR',
    ];

    // Validate preserved lines too. Folding itself inserts legitimate CRLF.
    if (lines.any(hasInvalidCalendarControls)) {
      return const Failure(invalidTaskText);
    }
    return Success((
      body: '${lines.map(foldContentLine).join('\r\n')}\r\n',
      rule: schedule.rule,
    ));
  }

  /// The task's child components, in their original order.
  ///
  /// Alarms from other clients are kept: Orlin edits only the one it shows as
  /// the reminder (the last with a `TRIGGER`). Preserve the alarm when
  /// correcting an invalid absolute trigger to UTC or moving an equivalent
  /// start-relative trigger to the deadline.
  List<String> _childComponentLines(
    Task task,
    SourceCalendarParts source,
    DateTime? sourceReminder,
    String? repairedTrigger,
  ) {
    final reminder = task.reminderAt;
    // Advancing a repeat moves the displayed reminder, but an unchanged
    // relative alarm still has the same offset. Keep its action and metadata.
    final trigger = source.reminderTriggerLine;
    final field = trigger == null ? null : parseContentLine(trigger);
    final sameOffset =
        reminder != null &&
        task.dueAt != null &&
        field != null &&
        parseCalDavDuration(field.rawValue) == reminder.difference(task.dueAt!);
    final unchanged = repairedTrigger != null
        ? sameOffset
        : _sameInstant(reminder, sourceReminder) ||
              (task.pendingRepeatStart != null &&
                  field?.parameter('RELATED')?.toUpperCase() == 'END' &&
                  sameOffset);
    final ownIndex = source.reminderChildIndex;

    final lines = <String>[];
    for (final (index, child) in source.children.indexed) {
      if (index != ownIndex) {
        lines.addAll(child);
      } else if (unchanged && repairedTrigger != null) {
        lines.addAll(
          child.map((line) => line == trigger ? repairedTrigger : line),
        );
      } else if (unchanged) {
        lines.addAll(_withUtcTrigger(child, reminder));
      } else if (reminder != null) {
        lines.addAll(_reminderAlarm(task, reminder));
      }
    }
    if (!unchanged && reminder != null && ownIndex < 0) {
      lines.addAll(_reminderAlarm(task, reminder));
    }
    return lines;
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
      'DESCRIPTION:${escapeICalendarText(task.title)}',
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

  /// Edit only the selected VTODO. An absent entry in `changes` means
  /// retain the original property verbatim. A null value removes it.
  List<String> _taskPropertyLines(
    Task task,
    SourceCalendarParts source,
    Map<String, ICalContentLine> fields,
    CalendarSchedule schedule,
  ) {
    final creating = source.properties.isEmpty;
    final status =
        calendarTaskStatus(fields['STATUS']?.value) ?? TaskStatus.needsAction;
    final completionChanged =
        (status == TaskStatus.completed) != task.isCompleted;

    String scalar(String name, String value) =>
        fields[name]?.withRawValue(value) ?? '$name:$value';

    String text(String name, String value) {
      // A plain-text edit invalidates any alternate representation. Keep
      // LANGUAGE and other parameters with their original encoding.
      final header = fields[name]?.headerWithout('ALTREP') ?? name;
      return '$header:${escapeICalendarText(value)}';
    }

    final notes = task.description;
    // calendarHeader rejects METHOD. Both values must describe the same
    // edit, even if the upload is queued for days or retried.
    final revision = _formatICalendarDateTime(task.updatedAt);
    final changes = <String, String?>{
      if (creating) 'UID': 'UID:${escapeICalendarText(task.uid)}',
      'DTSTAMP': scalar('DTSTAMP', revision),
      if (creating)
        'CREATED': 'CREATED:${_formatICalendarDateTime(task.createdAt)}',
      'LAST-MODIFIED': scalar('LAST-MODIFIED', revision),
      if (creating || task.title != _displayTitle(fields['SUMMARY']))
        'SUMMARY': text('SUMMARY', task.title),
      if (notes != fields['DESCRIPTION']?.value)
        'DESCRIPTION': notes == null || notes.isEmpty
            ? null
            : text('DESCRIPTION', notes),
      if (creating || status != task.status)
        'STATUS': scalar('STATUS', calendarStatusValue(task.status)),
      if (creating || completionChanged)
        'PERCENT-COMPLETE': scalar(
          'PERCENT-COMPLETE',
          task.isCompleted ? '100' : '0',
        ),
      'DTSTART': schedule.start,
      'DUE': schedule.due,
      if (schedule.due != null) 'DURATION': null,
      if (completionChanged ||
          !_sameInstant(
            task.completedAt,
            _parseCalDavICalendarDate(fields['COMPLETED']),
          ))
        'COMPLETED': task.completedAt == null || !task.isCompleted
            ? null
            : scalar('COMPLETED', _formatICalendarDateTime(task.completedAt!)),
      'RRULE': schedule.rule == null ? null : scalar('RRULE', schedule.rule!),
      if (task.priority != _parseCalDavPriority(fields['PRIORITY']?.value))
        'PRIORITY': task.priority == null
            ? null
            : scalar('PRIORITY', task.priority.toString()),
    };

    final lines = <String>[];
    final seen = <String>{};
    for (final line in source.properties) {
      final name = parseContentLine(line)?.name;
      if (name == null) throw const FormatException('Invalid VTODO property.');
      // Single-value properties cannot be merged without guessing which
      // version the user edited. Repeated categories and extensions are fine.
      if (const {
            'UID',
            'DTSTAMP',
            'CREATED',
            'LAST-MODIFIED',
            'SUMMARY',
            'DESCRIPTION',
            'STATUS',
            'PERCENT-COMPLETE',
            'COMPLETED',
            'PRIORITY',
            'DURATION',
          }.contains(name) &&
          !seen.add(name)) {
        throw const FormatException('Ambiguous VTODO property.');
      }
      final replacement = changes.containsKey(name)
          ? changes.remove(name)
          : line;
      if (replacement != null) lines.add(replacement);
    }
    lines.addAll(changes.values.whereType<String>());
    return lines;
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


  /// An absolute alarm trigger. RFC 5545 §3.8.6.3 requires it to be UTC: a
  /// `TZID` on a `TRIGGER` is not valid.
  String _formatReminderTrigger(DateTime value) {
    return 'TRIGGER;VALUE=DATE-TIME:${_formatICalendarDateTime(value)}';
  }

  /// The zone a timed due is written in, or null to write it in UTC.
  ///
  /// By default a timed due carries the device's zone, so apps show the local
  /// time (Apple Reminders labels a UTC time "GMT") and a repeat's time of day
  /// follows daylight saving. The zone must be one the time-zone database knows;
  /// if the device's cannot be resolved, UTC is written instead (valid, but a
  /// repeat then holds a fixed UTC time).
  tz.Location? _dueZoneFor(Task task) {
    if (task.dueAt == null || task.dueIsDateOnly) {
      return null;
    }
    final zoneId = _resolvedLocalTimeZoneId;
    if (zoneId == null) {
      return null;
    }
    final zone = resolveCalendarZone(zoneId);
    if (zone == null) {
      _log.warning(
        'Unsupported local timezone "$zoneId"; writing the due in UTC.',
      );
    }
    return zone;
  }

  /// The configured zone id, else the device's, worked out from its offsets.
  String? get _resolvedLocalTimeZoneId {
    final configured = _localTimeZoneId?.trim();
    final id = configured == null || configured.isEmpty
        ? detectDeviceTimeZoneId()
        : configured;
    if (id == null || id == 'UTC' || id == 'Etc/UTC') {
      return null;
    }
    return id;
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
