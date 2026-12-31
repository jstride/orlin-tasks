import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

// See docs/CALDAV-EXPORT-CHECKS.md. Only read explicitly selected files.
void main() {
  for (final client in ['thunderbird', 'apple_reminders', 'nextcloud']) {
    test('6AZ $client synthetic control', () async {
      await _replay(client, File('test/fixtures/caldav_6av_$client.ics'));
    });

    final variable = 'ORLIN_${client.toUpperCase()}_EXPORT';
    final path = Platform.environment[variable];
    test(
      '6AZ $client supplied export',
      () => _replay(client, File(path!)),
      skip: path == null ? 'Set $variable to a sanitised .ics file.' : false,
    );
  }
}

Future<void> _replay(String client, File file) async {
  // Never surface a filesystem path, parser exception or calendar value in
  // test logs. Only compare booleans, fixed labels and request methods.
  try {
    final data = file.readAsStringSync();
    final source = SourceCalendarParts.parse(data);
    expect(
      source.todosBefore.isEmpty &&
          source.todosAfter.isEmpty &&
          source.properties.isNotEmpty,
      isTrue,
      reason: 'Expected one VTODO.',
    );
    final fields = {
      for (final field in source.properties.map(parseContentLine).nonNulls)
        if (field.value.isNotEmpty) field.name: field,
    };
    final requiredFields = switch (client) {
      'thunderbird' => ['DTSTART', 'DUE', 'X-MOZ-LASTACK', 'X-MOZ-SNOOZE-TIME'],
      'apple_reminders' => [
        'DTSTART',
        'DUE',
        'RRULE',
        'EXDATE',
        'X-APPLE-SORT-ORDER',
      ],
      'nextcloud' => ['RELATED-TO', 'CATEGORIES', 'X-OC-HIDESUBTASKS'],
      _ => throw ArgumentError(),
    };
    for (final name in ['UID', 'SUMMARY', ...requiredFields]) {
      expect(
        fields.containsKey(name),
        isTrue,
        reason: 'Missing 6AV field $name.',
      );
    }
    switch (client) {
      case 'thunderbird':
        expect(parseDateLine(fields['DUE']!.line)?.kind, ICalDateKind.zoned);
      case 'apple_reminders':
        expect(parseDateLine(fields['DTSTART']!.line)?.kind, ICalDateKind.date);
        expect(parseDateLine(fields['DUE']!.line)?.kind, ICalDateKind.date);
      case 'nextcloud':
        final relation = fields['RELATED-TO']!.parameter('RELTYPE') ?? 'PARENT';
        expect(
          relation.toUpperCase() == 'PARENT',
          isTrue,
          reason: 'Expected a parent.',
        );
    }
    await _rename(client, data, source);
  } on TestFailure {
    rethrow;
  } on FileSystemException {
    fail('Unable to read the selected export.');
  } on Object {
    fail('Unable to parse or replay the selected export.');
  }
}

Future<void> _rename(
  String client,
  String original,
  SourceCalendarParts source,
) async {
  final origin = Uri.https('dav.example.invalid');
  final list = TaskCollection(
    accountId: 'demo',
    collectionId: 'list',
    displayName: 'Tasks',
    collectionUrl: origin.resolve('/tasks/'),
  );
  final methods = <String>[];
  var stored = original;
  var etag = '"initial"';
  final httpClient = MockClient((request) async {
    methods.add(request.method);
    switch (request.method) {
      case 'REPORT':
        return http.Response.bytes(
          utf8.encode('''
<multistatus xmlns="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
  <response><href>/tasks/task.ics</href><propstat><prop>
    <getetag>$etag</getetag>
    <c:calendar-data>${htmlEscape.convert(stored)}</c:calendar-data>
  </prop><status>HTTP/1.1 200 OK</status></propstat></response>
</multistatus>'''),
          207,
        );
      case 'PUT':
        if (request.headers['if-match'] != etag) return http.Response('', 412);
        stored = request.body;
        etag = '"edited"';
        return http.Response('', 204);
      case 'GET':
        return http.Response.bytes(
          utf8.encode(stored),
          200,
          headers: {'etag': etag},
        );
      default:
        return http.Response('', 405);
    }
  });
  addTearDown(httpClient.close);
  final service = HttpCalDavDiscoveryService(
    client: httpClient,
    localTimeZoneId: 'UTC',
  );
  Future<Task> load() async => _success(
    await service.loadTasks(
      serverUrl: origin,
      accountId: list.accountId,
      collections: [list],
      username: 'demo',
      password: 'test',
    ),
  ).single;

  final before = await load();
  _compareLines(
    before.sourceCalendarData!,
    original,
    'Initial REPORT differs.',
  );
  if (client == 'thunderbird') {
    expect(
      before.reminderAt != null && before.dueAt != null,
      isTrue,
      reason: 'Expected a deadline and display alarm.',
    );
  }
  final title = '${before.title}, edited';
  final revision = DateTime.utc(2030);
  final saved = _success(
    await service.updateTask(
      serverUrl: origin,
      task: before.copyWith(title: title, updatedAt: revision),
      username: 'demo',
      password: 'test',
    ),
  );
  final reloaded = await load();
  expect(methods, ['REPORT', 'PUT', 'GET', 'REPORT']);
  for (final task in [saved, reloaded]) {
    expect(
      task.title == title &&
          task.uid == before.uid &&
          task.etag == etag &&
          task.updatedAt == revision,
      isTrue,
      reason: 'Rename, UID or revision mismatch.',
    );
    _compareLines(task.sourceCalendarData!, stored, 'Reload differs from PUT.');
  }

  // Compare only direct VTODO fields when allowing changes. A nested
  // SUMMARY or timestamp inside an alarm must still survive unchanged.
  final edited = SourceCalendarParts.parse(stored);
  List<String> unchanged(SourceCalendarParts parts) => [
    ...parts.calendarProperties,
    for (final zone in parts.timezones) ...zone.lines,
    for (final line in parts.properties)
      if (!const {
        'SUMMARY',
        'DTSTAMP',
        'LAST-MODIFIED',
      }.contains(parseContentLine(line)!.name))
        line,
    for (final child in parts.children) ...child,
  ];
  final expected = unchanged(source);
  // 6E repairs the invalid equal all-day dates of the Reminders example.
  if (client == 'apple_reminders') {
    String start(DateTime day) =>
        'DTSTART;VALUE=DATE:${formatFloatingDateTime(day).substring(0, 8)}';
    final due = calDavDueFromSource(source)!;
    if (source.dtstartLine == start(due)) {
      expected[expected.indexOf(start(due))] = start(
        due.subtract(const Duration(days: 1)),
      );
    }
  }
  expect(
    equals(expected).matches(unchanged(edited), {}),
    isTrue,
    reason: 'Unexpected change outside the renamed fields.',
  );
}

void _compareLines(String actual, String expected, String reason) {
  List<String> lines(String data) => unfoldContentLines(data.trimRight());
  expect(
    equals(lines(expected)).matches(lines(actual), {}),
    isTrue,
    reason: reason,
  );
}

T _success<T>(Result<T> result) => switch (result) {
  Success(:final value) => value,
  Failure(:final error) => fail(error.code.name),
};
