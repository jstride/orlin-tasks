import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

import '../../support/fake_caldav_server.dart';

// Synthetic resources. Betterbird combines D02 with the ALTREP regression.
// Reminders uses the equal dates and sort order from the 6E regression.
// Thunderbird and Nextcloud use public examples of extension fields with
// fictional values, plus the Perth zone from 6AN and a parent relationship.
// https://bugzilla.mozilla.org/show_bug.cgi?id=1119695
// https://github.com/nextcloud/tasks/issues/243
void main() {
  for (final (client, title) in const [
    ('betterbird', 'Read a chapter'),
    ('apple_reminders', 'Check the seedlings'),
    ('thunderbird', 'Inspect the display'),
    ('nextcloud', 'Check the figures'),
  ]) {
    test('6AV $client keeps the full resource across one rename', () async {
      final server = await FakeCalDavServer.start();
      addTearDown(server.close);
      final http = server.createClient();
      addTearDown(http.close);
      final service = HttpCalDavDiscoveryService(
        client: http,
        localTimeZoneId: 'UTC',
      );
      final remote = server
          .addAccount(username: 'demo', password: 'test')
          .addTaskCollection(id: 'tasks', displayName: 'Tasks');
      final collection = TaskCollection(
        accountId: 'demo',
        collectionId: remote.id,
        collectionUrl: remote.collectionUrl(server.origin),
        displayName: remote.displayName,
      );
      final original = remote.addTask(
        objectName: '$client.ics',
        calendarData: File('test/fixtures/caldav_6av_$client.ics')
            .readAsStringSync(),
      );

      Future<Task> load() async => _success(
        await service.loadTasks(
          serverUrl: server.accountUrl('demo'),
          accountId: 'demo',
          collections: [collection],
          username: 'demo',
          password: 'test',
        ),
      ).single;

      final before = await load();
      expect(before.title, title);
      expect(before.etag, original.etag);
      expect(_lines(before.sourceCalendarData!), _lines(original.calendarData));
      _checkTask(client, before);

      // Refolding prevents a strong PUT tag. Verify the GET and subsequent
      // REPORT both return the server's representation of the same edit.
      server.normalizeUpload = (body) =>
          body.replaceFirst('SUMMARY:Renamed', 'SUMMARY:Re\r\n named');
      final editTime = DateTime.utc(2026, 12, 28, 12);
      final saved = _success(
        await service.updateTask(
          serverUrl: server.accountUrl('demo'),
          task: before.copyWith(title: 'Renamed, once', updatedAt: editTime),
          username: 'demo',
          password: 'test',
        ),
      );
      final reloaded = await load();
      expect(server.requests.map((r) => r.method), [
        'REPORT',
        'PUT',
        'GET',
        'REPORT',
      ]);
      final put = server.requests.singleWhere((r) => r.method == 'PUT');
      expect(put.path, '${remote.path}$client.ics');
      expect(put.headers['if-match'], original.etag);

      // Compare every logical line, including overrides and nested alarms.
      // 6E moves the equal all-day start back one day to keep the deadline.
      final expected = _lines(original.calendarData).map((line) {
        if (line == 'SUMMARY:$title') return r'SUMMARY:Renamed\, once';
        return switch (line) {
          'DTSTAMP:20261227T000000Z' => 'DTSTAMP:20261228T120000Z',
          'LAST-MODIFIED:20261227T000000Z' => 'LAST-MODIFIED:20261228T120000Z',
          'DTSTART;VALUE=DATE:20270121' when client == 'apple_reminders' =>
            'DTSTART;VALUE=DATE:20270120',
          _ => line,
        };
      }).toList();
      expect(_lines(put.body), expected);
      final stored = remote.objects.values.single;
      expect(stored.etag, isNot(original.etag));
      expect(stored.calendarData, contains('SUMMARY:Re\r\n named'));
      expect(saved.sourceCalendarData, stored.calendarData);
      expect(
        reloaded.sourceCalendarData,
        contains(RegExp(r'SUMMARY:Re\r?\n named')),
      );
      for (final task in [saved, reloaded]) {
        expect(task.title, 'Renamed, once');
        expect(task.updatedAt, editTime);
        expect(task.etag, stored.etag);
        expect(task.remoteUri, before.remoteUri);
        expect(_lines(task.sourceCalendarData!), expected);
        _checkTask(client, task);
      }
    });
  }
}

List<String> _lines(String data) => unfoldContentLines(data.trimRight());

void _checkTask(String client, Task task) {
  expect(task.uid, '6av-$client@orlin.invalid');
  expect(task.syncStatus, TaskSyncStatus.synced);
  expect(task.sourceTodoIndex, client == 'betterbird' ? 1 : 0);
  switch (client) {
    case 'betterbird':
      expect(task.description, 'Notes Added');
      expect(task.dueAt, DateTime.utc(2026, 12, 18));
      expect(task.dueIsDateOnly, isTrue);
      expect(task.recurrenceRule, 'FREQ=DAILY');
      expect(task.isCompleted, isFalse);
    case 'apple_reminders':
      expect(task.dueAt, DateTime.utc(2027, 1, 21));
      expect(task.dueIsDateOnly, isTrue);
      expect(task.recurrenceRule, 'FREQ=DAILY;COUNT=2');
    case 'thunderbird':
      expect(task.dueAt, DateTime.utc(2026, 12, 27, 1, 30));
      expect(task.reminderAt, DateTime.utc(2026, 12, 27));
    case 'nextcloud':
      expect(task.status, TaskStatus.inProcess);
      expect(task.priority, 5);
      expect(task.description, 'Review A & B\nBring notes, too.');
  }
}

T _success<T>(Result<T> result) => switch (result) {
  Success(:final value) => value,
  Failure(:final error) => fail(error.code.name),
};
