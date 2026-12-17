import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

const _zone = '''BEGIN:VTIMEZONE
TZID:Example/Local
BEGIN:STANDARD
DTSTART:19700101T000000
TZOFFSETFROM:+0800
TZOFFSETTO:+0800
END:STANDARD
END:VTIMEZONE''';

const _override = '''BEGIN:VTODO
UID:task
RECURRENCE-ID;TZID=Example/Local:20270111T090000
DTSTAMP:20261201T100000Z
SUMMARY:Later occurrence
END:VTODO''';

const _task = '''BEGIN:VTODO
UID:task
DTSTAMP:20261201T100000Z
LAST-MODIFIED:20261201T110000Z
CREATED:20261201T090000Z
SEQUENCE:2
DTSTART;TZID=Example/Local:20270104T090000
RRULE:FREQ=WEEKLY
SUMMARY:Heading
DESCRIPTION;ALTREP="data:text/html;charset=UTF-8,Text":Text
URL:https://example.test/detail
X-EXTRA:Keep
BEGIN:VALARM
ACTION:DISPLAY
TRIGGER:-PT15M
DESCRIPTION:Reminder
END:VALARM
BEGIN:X-CHILD
UID:child
LAST-MODIFIED:20261201T110000Z
END:X-CHILD
END:VTODO''';

const _source = '''BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//Example//Tasks//EN
UID:source
NAME:Source
X-IMPORTANT:Keep
$_zone
$_task
$_override
END:VCALENDAR''';

void main() {
  bool matches(String other) => equivalentMoveData(_source, other, uid: 'task');

  test('allows list metadata and direct task timestamp rewrites', () {
    final destination = _source
        .replaceFirst('UID:source\nNAME:Source', '''UID:destination
NAME:Destination
DESCRIPTION:List label
URL:https://example.test/target/
SOURCE:https://example.test/calendar
COLOR:blue
X-WR-CALNAME:Archive
X-APPLE-CALENDAR-COLOR:#0000FF''')
        .replaceFirst('-//Example//Tasks//EN', '-//Server//CalDAV//EN')
        .replaceAll('DTSTAMP:20261201T100000Z', 'DTSTAMP:20261202T120000Z')
        .replaceFirst('20261201T110000Z', '20261202T120000Z')
        .replaceFirst('SUMMARY:Heading', 'SUMMARY:Head\n ing')
        .replaceAll('\n', '\r\n');
    expect(matches('$destination\r\n'), isTrue);
    expect(equivalentMoveData(destination, _source, uid: 'task'), isTrue);
  });

  test('requires all task data, exceptions, time zones and children', () {
    for (final (old, change) in [
      ('X-IMPORTANT:Keep', 'X-IMPORTANT:Lost'),
      ('TZOFFSETTO:+0800', 'TZOFFSETTO:+0700'),
      ('CREATED:20261201T090000Z', 'CREATED:20261202T090000Z'),
      ('SEQUENCE:2', 'SEQUENCE:3'),
      ('X-EXTRA:Keep', 'X-EXTRA:Changed'),
      ('DTSTAMP:', 'DTSTAMP;X-PARAM=new:'),
      ('LAST-MODIFIED:20261201T110000Z\n', ''),
      ('DESCRIPTION;ALTREP', 'DESCRIPTION;LANGUAGE=en;ALTREP'),
      ('Text":Text', 'Other":Text'),
      ('SUMMARY:Heading', 'SUMMARY:Heading '),
      ('example.test/detail', 'example.test/other'),
      ('FREQ=WEEKLY', 'FREQ=DAILY'),
      ('TRIGGER:-PT15M', 'TRIGGER:-PT30M'),
      ('DESCRIPTION:Reminder', 'DESCRIPTION:Changed'),
      ('UID:child', 'UID:other'),
      ('20261201T110000Z\nEND:X-CHILD', '20261202T110000Z\nEND:X-CHILD'),
      ('SUMMARY:Later occurrence', 'SUMMARY:Changed'),
      (_override, ''),
      (_zone, ''),
    ]) {
      expect(matches(_source.replaceFirst(old, change)), isFalse, reason: old);
    }
  });

  test('rejects scheduling and invalid resources even when identical', () {
    for (final invalid in [
      '',
      _task,
      _source + _source,
      ' bad-fold\n$_source',
      'X-JUNK:before\n$_source',
      '$_source\nX-JUNK:after',
      _source.replaceFirst('VERSION:2.0', 'VERSION:1.0'),
      _source.replaceFirst('END:VCALENDAR', ''),
      _source.replaceFirst('END:VALARM', 'END:VTODO'),
      _source.replaceFirst('UID:task', 'UID:other'),
      _source.replaceFirst('UID:task', 'UID:task\nUID:task'),
      _source.replaceFirst(
        'UID:task\nRECURRENCE-ID',
        'UID:other\nRECURRENCE-ID',
      ),
      _source.replaceFirst('UID:task\nRECURRENCE-ID', 'RECURRENCE-ID'),
      _source.replaceFirst(_override, _task),
      _source.replaceFirst(_override, '$_override\n$_override'),
      _source.replaceFirst(_task, '').replaceFirst(_override, ''),
      _source.replaceFirst(_override, 'BEGIN:VEVENT\nUID:task\nEND:VEVENT'),
      _source.replaceFirst('SUMMARY:Heading', 'BAD-LINE'),
      _source.replaceFirst('SUMMARY:Heading', 'SUMMARY:Bad\u0000control'),
      _source.replaceFirst('SUMMARY:Heading', 'SUMMARY;BROKEN:Heading'),
      _source.replaceFirst('Text":Text', 'Text"unquoted:Text'),
      _source.replaceFirst('Text":Text', 'Text:Text'),
      _source.replaceFirst('DTSTAMP:20261201T100000Z', 'DTSTAMP:invalid'),
      _source.replaceFirst('20261201T110000Z', '20261301T110000Z'),
      _source.replaceFirst('NAME:Source', 'METHOD:REQUEST'),
      _source.replaceFirst(
        'SUMMARY:Heading',
        'Organizer:mailto:a@example.test',
      ),
      _source.replaceFirst(
        'SUMMARY:Later occurrence',
        'ATTENDEE;CN=B:mailto:b@example.test',
      ),
    ]) {
      expect(equivalentMoveData(invalid, invalid, uid: 'task'), isFalse);
    }
    expect(equivalentMoveData(_source, _source, uid: 'other'), isFalse);
  });
}
