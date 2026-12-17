import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/application/repeat_start.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';

void main() {
  Task withStart(String line) {
    final now = DateTime.utc(2026, 11, 19);
    return Task(
      localId: 'series',
      accountId: 'account',
      collectionId: 'list',
      uid: 'series',
      title: 'Repeat',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.synced,
      sourceCalendarData:
          'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\n'
          'DTSTART:20261120T000000Z\r\nEND:VTODO\r\n'
          'BEGIN:VTODO\r\n$line\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
      sourceTodoIndex: 1,
    );
  }

  test('date and floating end days retain their calendar date', () {
    final day = DateTime.utc(2026, 12, 24);
    expect(
      repeatEndDay('20261224', task: withStart('DTSTART;VALUE=DATE:20261119')),
      day,
    );
    expect(
      repeatEndDay(
        '20261224T235959',
        task: withStart('DTSTART:20261119T090000'),
      ),
      day,
    );
    expect(repeatEndDay('20260230'), isNull);
  });

  test('UTC ends use the selected start zone across midnight and DST', () {
    final start = withStart('DTSTART;TZID=America/Los_Angeles:20260119T180000');
    expect(repeatStartWeekday(start), DateTime.monday);
    expect(repeatEndDay('20261224', task: start), DateTime.utc(2026, 12, 24));
    expect(
      repeatEndDay('20260725T075959Z', task: start),
      DateTime.utc(2026, 7, 25),
    );
    expect(
      repeatEndDay('20261225T075959Z', task: start),
      DateTime.utc(2026, 12, 24),
    );
    expect(
      repeatEndDay(
        '20261224T235959Z',
        task: withStart('DTSTART:20261119T090000Z'),
      ),
      DateTime.utc(2026, 12, 24),
    );
    expect(
      repeatEndDay(
        '20261224T235959Z',
        task: withStart('DTSTART;TZID=Australia/Perth:20261119T090000'),
      ),
      DateTime.utc(2026, 12, 25),
    );
  });
}
