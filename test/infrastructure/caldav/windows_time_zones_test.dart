import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

void main() {
  String calendar(String id, {String definition = ''}) =>
      'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n$definition'
      'BEGIN:VTODO\r\nUID:windows\r\nSUMMARY:Meeting\r\n'
      'DUE;TZID="$id":20260703T090000\r\n'
      'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Meeting\r\n'
      'TRIGGER;RELATED=END:-PT15M\r\nEND:VALARM\r\n'
      'END:VTODO\r\nEND:VCALENDAR\r\n';

  test('Windows IDs resolve seasonal, fractional and fixed offsets', () {
    for (final (id, utc) in [
      ('Eastern Standard Time', DateTime.utc(2026, 7, 3, 13)),
      ('Eastern Daylight Time', DateTime.utc(2026, 7, 3, 13)),
      ('Pacific Daylight Time (Mexico)', DateTime.utc(2026, 7, 3, 16)),
      ('Central Asia Standard Time', DateTime.utc(2026, 7, 3, 3)),
      ('Nepal Standard Time', DateTime.utc(2026, 7, 3, 3, 15)),
      ('UTC-02', DateTime.utc(2026, 7, 3, 11)),
      ('UTC+13', DateTime.utc(2026, 7, 2, 20)),
    ]) {
      final source = SourceCalendarParts.parse(calendar(id));
      expect(calDavDueFromSource(source), utc, reason: id);
      expect(
        calDavReminderFromSource(source),
        utc.subtract(const Duration(minutes: 15)),
        reason: id,
      );
    }
  });

  test('an embedded definition overrides the Windows mapping locally', () {
    const id = 'Eastern Standard Time';
    const fixed =
        'BEGIN:VTIMEZONE\r\nTZID:$id\r\nBEGIN:STANDARD\r\n'
        'DTSTART:19700101T000000\r\nTZOFFSETFROM:-0500\r\n'
        'TZOFFSETTO:-0500\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n';
    final source = SourceCalendarParts.parse(calendar(id, definition: fixed));
    expect(calDavDueFromSource(source), DateTime.utc(2026, 7, 3, 14));
    expect(
      calDavDueFromSource(SourceCalendarParts.parse(calendar(id))),
      DateTime.utc(2026, 7, 3, 13),
    );
    final broken = fixed.replaceFirst('TZOFFSETTO:-0500', 'TZOFFSETTO:bad');
    expect(
      calDavDueFromSource(
        SourceCalendarParts.parse(calendar(id, definition: broken)),
      ),
      isNull,
    );
  });

  test('unknown IDs and ambiguous abbreviations remain unresolved', () {
    for (final id in ['CST', 'IST', 'PST', 'AEDT', 'Unknown Standard Time']) {
      final source = SourceCalendarParts.parse(calendar(id));
      expect(calDavDueFromSource(source), isNull, reason: id);
      expect(calDavReminderFromSource(source), isNull, reason: id);
    }
  });

  test('cache repair distinguishes new IDs from existing and unknown IDs', () {
    for (final id in [
      'Eastern Standard Time',
      '  Eastern Daylight Time  ',
      'Australia/West',
      'Asia/Calcutta',
      'Europe/Kiev',
      'UTC',
    ]) {
      expect(isNewCalendarZoneId(id), isTrue, reason: id);
      expect(resolveCalendarZone(id, legacy: true), isNull, reason: id);
    }
    for (final id in [
      'W. Australia Standard Time',
      'AWST',
      'Australia/Perth',
      'Etc/UTC',
      'Asia/Kolkata',
      'Europe/Kyiv',
    ]) {
      expect(isNewCalendarZoneId(id), isFalse, reason: id);
      expect(resolveCalendarZone(id, legacy: true), isNotNull, reason: id);
    }
    for (final id in ['CST', 'asia/calcutta', 'Unknown Standard Time']) {
      expect(isNewCalendarZoneId(id), isFalse, reason: id);
      expect(resolveCalendarZone(id), isNull, reason: id);
    }
  });

  test('a rename supplies rules under the original Windows TZID', () async {
    const id = 'Eastern Standard Time';
    final data = calendar(id);
    final source = SourceCalendarParts.parse(data);
    final now = DateTime.utc(2026, 7, 1);
    late String written;
    final service = HttpCalDavDiscoveryService(
      localTimeZoneId: 'Australia/Perth',
      client: MockClient((request) async {
        written = request.body;
        return http.Response('', 204, headers: {'etag': '"new"'});
      }),
    );
    await service.updateTask(
      serverUrl: Uri.parse('https://example.invalid'),
      username: 'demo',
      password: 'test',
      task: Task(
        localId: 'l',
        accountId: 'a',
        collectionId: 'c',
        uid: 'windows',
        title: 'Renamed',
        status: TaskStatus.needsAction,
        createdAt: now,
        updatedAt: now,
        syncStatus: TaskSyncStatus.pendingUpdate,
        remoteUri: Uri.parse('https://example.invalid/tasks/windows.ics'),
        etag: '"old"',
        sourceCalendarData: data,
        dueAt: calDavDueFromSource(source),
        reminderAt: calDavReminderFromSource(source),
      ),
    );
    expect(written, contains('DUE;TZID="$id":20260703T090000'));
    expect(written, contains('TZID:$id\r\n'));
    expect(written, contains('BEGIN:DAYLIGHT'));
    final saved = SourceCalendarParts.parse(written);
    expect(calDavDueFromSource(saved), DateTime.utc(2026, 7, 3, 13));
    expect(calDavReminderFromSource(saved), DateTime.utc(2026, 7, 3, 12, 45));
  });
}
