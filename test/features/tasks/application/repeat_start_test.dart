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

  test('propose today in the display zone or keep a future first day', () {
    final today = DateTime(2026, 12, 17, 23, 59);
    final day = DateTime.utc(2026, 12, 17);
    final future = DateTime.utc(2026, 12, 31);
    expect(proposedRepeatDue(today), day);
    expect(proposedRepeatDue(today, existingStart: future), future);
    expect(
      proposedRepeatDue(today, existingStart: DateTime.utc(2026, 11, 19)),
      day,
    );
  });

  test('Repeat accepts only schedules it can write back', () {
    expect(editableRepeatParts(null), isEmpty);
    expect(
      editableRepeatParts('byday=mo,th;until=20261225T075959Z;freq=weekly'),
      {'BYDAY': 'MO,TH', 'UNTIL': '20261225T075959Z', 'FREQ': 'WEEKLY'},
    );
    expect(
      editableRepeatParts('FREQ=MONTHLY;BYMONTHDAY=-1;INTERVAL=2;COUNT=3'),
      {'FREQ': 'MONTHLY', 'BYMONTHDAY': '-1', 'INTERVAL': '2', 'COUNT': '3'},
    );
    for (final rule in [
      'FREQ=MONTHLY;BYMONTHDAY=1,15',
      'FREQ=MONTHLY;BYMONTHDAY=+1,-1',
      'FREQ=MONTHLY;BYMONTHDAY=-2',
      'FREQ=MONTHLY;BYMONTHDAY=-1;BYDAY=MO',
      'FREQ=MONTHLY;BYMONTHDAY=30,-1;BYSETPOS=1',
      'FREQ=MONTHLY;BYDAY=-1FR',
      'FREQ=MONTHLY;BYDAY=MO,TU;BYSETPOS=1',
      'FREQ=MONTHLY;BYDAY=1MO,-1MO',
      'FREQ=MONTHLY;BYDAY=WE,MO;BYSETPOS=-1,1',
      'FREQ=MONTHLY;BYMONTHDAY=-1;BYMONTH=3',
      'FREQ=YEARLY;BYMONTHDAY=-1',
      'FREQ=DAILY;BYDAY=MO,WE,FR',
      'FREQ=WEEKLY;BYDAY=MO,1FR',
      'FREQ=WEEKLY;BYDAY=MO,MO',
      'FREQ=WEEKLY;BYDAY=MO,',
      'FREQ=WEEKLY;WKST=SU;INTERVAL=2',
      'FREQ=YEARLY;BYMONTH=12',
      'FREQ=HOURLY',
      'FREQ=DAILY;X-CUSTOM=keep',
      'FREQ=DAILY;COUNT=3;UNTIL=20261225',
      'FREQ=DAILY;UNTIL=20260229',
      'FREQ=DAILY;INTERVAL=0',
      'FREQ=DAILY;COUNT=2147483648',
      'FREQ=DAILY;freq=weekly',
      'FREQ=DAILY;COUNT=',
      'FREQ=DAILY;broken',
      'FREQ=DAILY;',
      'COUNT=2',
      '',
    ]) {
      expect(editableRepeatParts(rule), isNull, reason: rule);
    }
  });

  for (final (batch, rule) in [
    ('6P', 'FREQ=MONTHLY;BYMONTH=1,4,7,10'),
    ('6Q', 'FREQ=YEARLY;BYMONTH=1,7;BYDAY=1MO,-1FR'),
    ('6R', 'FREQ=YEARLY;BYYEARDAY=+1,60,-1;BYSETPOS=1,-1'),
    ('6S', 'FREQ=DAILY;BYMONTH=1,3'),
    ('6S', 'FREQ=DAILY;BYMONTHDAY=-1'),
    ('6T', 'FREQ=WEEKLY;BYMONTH=1,3;BYDAY=MO,FR'),
    ('6U', 'FREQ=WEEKLY;BYDAY=SU,MO,FR;BYSETPOS=1,-1'),
    ('6W', 'FREQ=DAILY;BYHOUR=9,17;BYMINUTE=30;BYSECOND=5'),
    ('6X', 'FREQ=YEARLY;BYWEEKNO=+1,-1;BYDAY=MO'),
  ]) {
    test('Batch $batch keeps $rule as a custom repeat', () {
      expect(editableRepeatParts(rule), isNull);
    });
  }

  test('weekly proposal crosses a year on the next selected weekday', () {
    final day = DateTime.utc(2026, 12, 31);
    expect(firstRepeatDay(day, {'MO', 'FR'}), DateTime.utc(2027, 1, 1));
    expect(firstRepeatDay(day, {'TH', 'FR'}), day);
  });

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

  test('the repeat end day uses the start’s embedded calendar zone', () {
    final base = withStart('DTSTART;TZID=Test/West:20261217T120000');
    final task = base.copyWith(
      sourceTodoIndex: base.sourceTodoIndex,
      sourceCalendarData: base.sourceCalendarData!.replaceFirst(
        'END:VCALENDAR',
        'BEGIN:VTIMEZONE\r\nTZID:Test/West\r\nBEGIN:STANDARD\r\n'
            'DTSTART:19700101T000000\r\nTZOFFSETFROM:-0330\r\n'
            'TZOFFSETTO:-0330\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\nEND:VCALENDAR',
      ),
    );
    expect(
      repeatEndDay('20261225T030000Z', task: task),
      DateTime.utc(2026, 12, 24),
    );
  });
}
