import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/time_zone_database.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  setUpAll(ensureTimeZonesInitialized);

  String normalize(String rule, String start) {
    final date = parseDateLine('DTSTART$start')!;
    return normalizeRuleUntil(
      rule,
      kind: date.kind,
      zone: date.tzid == null ? null : tz.getLocation(date.tzid!),
    );
  }

  const date = ';VALUE=DATE:20261217';
  const floating = ':20261217T090000';
  const utc = ':20261217T090000Z';
  const perth = ';TZID=Australia/Perth:20261217T090000';

  test('Batch 6C compares unordered rule parts without dropping details', () {
    const rule = 'FREQ=DAILY;COUNT=3;X-CLIENT=A=B';
    expect(sameRuleParts(rule, 'X-CLIENT=A=B;COUNT=3;FREQ=DAILY'), isTrue);
    expect(sameRuleParts(rule, 'X-CLIENT=A=b;COUNT=3;FREQ=DAILY'), isFalse);
    for (final extra in ['count=2', 'UNTIL=20261230', 'BROKEN']) {
      expect(sameRuleParts('$rule;$extra', '$extra;$rule'), isFalse);
    }
  });

  test('Batch 6N accepts only a permutation of monthly selector lists', () {
    const rule = 'FREQ=MONTHLY;BYDAY=MO,WE;BYSETPOS=1,-1;COUNT=4;X-KEEP=A,B';
    const other = 'COUNT=4;BYSETPOS=-1,1;FREQ=MONTHLY;X-KEEP=A,B;BYDAY=WE,MO';
    expect(sameRuleParts(rule, other), isTrue);
    expect(
      sameRuleParts(
        'FREQ=MONTHLY;BYDAY=1MO,-1FR',
        'FREQ=MONTHLY;BYDAY=-1FR,1MO',
      ),
      isTrue,
    );
    for (final change in [
      other.replaceFirst('WE,MO', 'WE,FR'),
      other.replaceFirst('WE,MO', 'WE,WE'),
      other.replaceFirst('-1,1', '-1,2'),
      other.replaceFirst('COUNT=4', 'COUNT=3'),
      other.replaceFirst('A,B', 'B,A'),
      other.replaceFirst('BYDAY', 'byday'),
    ]) {
      expect(sameRuleParts(rule, change), isFalse, reason: change);
    }
    for (final (before, after) in [
      ('MO,XX', 'XX,MO'),
      ('MO,', ',MO'),
      ('MO,0TU', '0TU,MO'),
      ('MO,MO,WE', 'WE,WE,MO'),
    ]) {
      expect(
        sameRuleParts(
          'FREQ=MONTHLY;BYDAY=$before',
          'FREQ=MONTHLY;BYDAY=$after',
        ),
        isFalse,
      );
    }
  });

  test('Batch 6O compares valid monthly day lists without losing signs', () {
    const original =
        'FREQ=MONTHLY;BYMONTHDAY=+1,15,-1;BYDAY=MO,WE;BYSETPOS=1,-1';
    const reordered =
        'BYDAY=WE,MO;FREQ=MONTHLY;BYSETPOS=-1,1;BYMONTHDAY=-1,+1,15';
    expect(sameRuleParts(original, reordered), isTrue);
    for (final (before, after) in [
      ('-1,+1,15', '+1,+1,15'),
      ('1,1,2', '2,1,2'),
      ('0,1', '1,0'),
      ('-32,1', '1,-32'),
      ('1,', ',1'),
      ('1,15;BYDAY=XX', '15,1;BYDAY=XX'),
      ('1,15;BYSETPOS=0', '15,1;BYSETPOS=0'),
    ]) {
      expect(
        sameRuleParts(
          'FREQ=MONTHLY;BYMONTHDAY=$before',
          'FREQ=MONTHLY;BYMONTHDAY=$after',
        ),
        isFalse,
        reason: before,
      );
    }
    expect(
      sameRuleParts('FREQ=WEEKLY;BYMONTHDAY=1,2', 'FREQ=WEEKLY;BYMONTHDAY=2,1'),
      isFalse,
    );
  });

  test('Batch 6P allows valid BYMONTH permutations in monthly rules', () {
    const prefix = 'FREQ=MONTHLY;BYMONTH=';
    expect(sameRuleParts('${prefix}1,12', '${prefix}12,1'), isTrue);
    expect(
      sameRuleParts('${prefix}1,4;BYDAY=MO,WE', '${prefix}4,1;BYDAY=WE,MO'),
      isTrue,
    );
    for (final (before, after) in [
      ('1,9', '1,8'),
      ('1,1,2', '2,1,2'),
      ('0,1', '1,0'),
      ('12,13', '13,12'),
      ('1,+2', '+2,1'),
      ('1,2;BYYEARDAY=3', '2,1;BYYEARDAY=3'),
      ('13;BYDAY=WE,MO', '13;BYDAY=MO,WE'),
    ]) {
      expect(
        sameRuleParts('$prefix$before', '$prefix$after'),
        isFalse,
        reason: before,
      );
    }
  });

  test('Batch 6Q compares yearly month and weekday selectors', () {
    expect(
      sameRuleParts('FREQ=YEARLY;BYMONTHDAY=1,2', 'FREQ=YEARLY;BYMONTHDAY=2,1'),
      isTrue,
    );
    const rule = 'FREQ=YEARLY;BYMONTH=1,7;BYDAY=1MO,-1FR;BYSETPOS=1,-1';
    const other = 'BYSETPOS=-1,1;BYDAY=-1FR,1MO;FREQ=YEARLY;BYMONTH=7,1';
    expect(sameRuleParts(rule, other), isTrue);
    for (final change in [
      other.replaceFirst('7,1', '8,1'),
      other.replaceFirst('-1FR', '+1FR'),
      other.replaceFirst('-1,1', '-2,1'),
    ]) {
      expect(sameRuleParts(rule, change), isFalse, reason: change);
    }
    for (final extra in ['BYWEEKNO=0', 'BYMONTHDAY=32', 'BYMONTH=0']) {
      expect(
        sameRuleParts(
          'FREQ=YEARLY;BYDAY=MO,WE;$extra',
          'FREQ=YEARLY;BYDAY=WE,MO;$extra',
        ),
        isFalse,
        reason: extra,
      );
    }
  });

  test('Batch 6R compares signed year days and optional positions', () {
    const prefix = 'FREQ=YEARLY;BYYEARDAY=';
    const rule = '$prefix+1,60,-366';
    const other = '$prefix-366,+1,60';
    expect(sameRuleParts(rule, other), isTrue);
    expect(
      sameRuleParts('$rule;BYSETPOS=1,-1', '$other;BYSETPOS=-1,1'),
      isTrue,
    );
    expect(sameRuleParts(rule, other.replaceFirst('+1', '-1')), isFalse);
    for (final invalid in ['0', '-367', '1,', '2;BYSETPOS=0']) {
      expect(
        sameRuleParts('${prefix}1,60,$invalid', '${prefix}60,1,$invalid'),
        isFalse,
        reason: invalid,
      );
    }
  });

  test('Batch 6S compares daily date filters without losing signs', () {
    const rule = 'FREQ=DAILY;BYMONTHDAY=+1,-1;BYMONTH=1,3;BYDAY=MO,WE';
    const other = 'FREQ=DAILY;BYMONTH=3,1;BYDAY=WE,MO;BYMONTHDAY=-1,+1';
    expect(sameRuleParts(rule, other), isTrue);
    expect(sameRuleParts(rule, other.replaceFirst('+1', '-1')), isFalse);
    for (final extra in ['BYYEARDAY=1', 'BYHOUR=24', 'BYSETPOS=0']) {
      expect(sameRuleParts('$rule;$extra', '$other;$extra'), isFalse);
    }
  });

  test('Batch 6T accepts only equivalent weekly weekday and month lists', () {
    expect(
      sameRuleParts('FREQ=WEEKLY;BYDAY=WE,MO', 'FREQ=WEEKLY;BYDAY=MO,WE'),
      isTrue,
    );
    const rule = 'FREQ=WEEKLY;BYDAY=MO,MO,FR;BYMONTH=1,3';
    const other = 'FREQ=WEEKLY;BYMONTH=3,1;BYDAY=MO,FR,MO';
    expect(sameRuleParts(rule, other), isTrue);
    expect(sameRuleParts(rule, other.replaceFirst('MO', 'FR')), isFalse);
    for (final extra in ['WKST=XX', 'BYWEEKNO=2', 'BYMONTHDAY=31']) {
      expect(sameRuleParts('$rule;$extra', '$other;$extra'), isFalse);
    }
  });

  test('Batch 6U compares weekly positions and keeps the week start', () {
    const rule = 'FREQ=WEEKLY;WKST=SU;BYDAY=SU,MO,FR;BYSETPOS=1,-1';
    const other = 'WKST=SU;BYSETPOS=-1,1;FREQ=WEEKLY;BYDAY=MO,FR,SU';
    expect(sameRuleParts(rule, other), isTrue);
    expect(sameRuleParts(rule, other.replaceFirst('SU', 'MO')), isFalse);
    expect(sameRuleParts(rule, other.replaceFirst('-1', '-2')), isFalse);
    for (final freq in ['DAILY', 'WEEKLY', 'HOURLY']) {
      expect(
        sameRuleParts('FREQ=$freq;BYDAY=1MO,FR', 'FREQ=$freq;BYDAY=FR,1MO'),
        isFalse,
      );
    }
  });

  test(
    'Batch 6W compares reordered time lists without ignoring changed times',
    () {
      const rule = 'FREQ=DAILY;BYHOUR=2,5;BYMINUTE=1,30;BYSECOND=0,10';
      const other = 'FREQ=DAILY;BYSECOND=10,0;BYMINUTE=30,1;BYHOUR=5,2';
      expect(sameRuleParts(rule, other), isTrue);
      expect(sameRuleParts(rule, other.replaceFirst('5,2', '5,3')), isFalse);
      expect(sameRuleParts('$rule;BYSETPOS=1', '$other;BYSETPOS=1'), isTrue);
      expect(sameRuleParts('$rule;BYSETPOS=1', '$other;BYSETPOS=2'), isFalse);
    },
  );

  test('Batch 6X compares signed week numbers and weekday lists', () {
    const rule = 'FREQ=YEARLY;BYWEEKNO=1,-2;WKST=SU;BYDAY=MO,TH';
    const other = 'WKST=SU;FREQ=YEARLY;BYDAY=TH,MO;BYWEEKNO=-2,1';
    expect(sameRuleParts(rule, other), isTrue);
    expect(sameRuleParts(rule, other.replaceFirst('-2', '+2')), isFalse);
    expect(sameRuleParts(rule, other.replaceFirst('SU', 'MO')), isFalse);
  });

  test('Batch 6AA preserves filters when comparing numbered weeks', () {
    const rule =
        'FREQ=YEARLY;BYWEEKNO=1,-1;BYDAY=FR;BYMONTH=1,12;'
        'BYMONTHDAY=1,-1;BYHOUR=1,7;BYSETPOS=1,-1';
    const other =
        'BYDAY=FR;BYWEEKNO=-1,1;FREQ=YEARLY;BYMONTH=12,1;'
        'BYMONTHDAY=-1,1;BYHOUR=7,1;BYSETPOS=-1,1';
    expect(sameRuleParts(rule, other), isTrue);
    expect(sameRuleParts(rule, other.replaceFirst('12,1;', '12;')), isFalse);
    expect(sameRuleParts(rule, other.replaceFirst('7,1;', '7;')), isFalse);
  });

  test('puts FREQ first and keeps unrelated parts in original order', () {
    const rule =
        r'X-CLIENT=MiX\,A=B;BYDAY=MO,TH;freq=weekly;INTERVAL=2;WKST=SU';
    final line = parseContentLine('RRULE:$rule')!;
    final normalized = normalize(line.rawValue, date);
    expect(
      normalized,
      r'FREQ=WEEKLY;X-CLIENT=MiX\,A=B;BYDAY=MO,TH;INTERVAL=2;WKST=SU',
    );
    expect(normalize(normalized, date), normalized);
  });

  test('ignores clock parts only for DATE, including rules without UNTIL', () {
    const rule =
        'BYHOUR=9,12;BYMINUTE=15;COUNT=8;FREQ=DAILY;bysecond=0,60;X-KEEP=9';
    expect(normalize(rule, date), 'FREQ=DAILY;COUNT=8;X-KEEP=9');
    for (final timed in [floating, utc, perth]) {
      expect(
        normalize(rule, timed),
        'FREQ=DAILY;BYHOUR=9,12;BYMINUTE=15;COUNT=8;bysecond=0,60;X-KEEP=9',
      );
    }
  });

  for (final (start, input, expected) in [
    (date, '20261231', '20261231'),
    (date, '20261231T235959Z', '20261231'),
    (floating, '20261231', '20261231T235959'),
    (floating, '20261231T120000', '20261231T120000'),
    (floating, '20261231T120000Z', '20261231T120000'),
    (utc, '20261231', '20261231T235959Z'),
    (utc, '20261231T120000', '20261231T120000Z'),
    (utc, '20261231T120000Z', '20261231T120000Z'),
    (perth, '20261231', '20261231T155959Z'),
    (perth, '20261231T030000', '20261230T190000Z'),
    (perth, '20261231T120000Z', '20261231T120000Z'),
  ]) {
    test('start-only DTSTART$start normalizes UNTIL=$input', () {
      final result = normalize('until=$input;FREQ=DAILY;X-NAME=Keep', start);
      expect(result, 'FREQ=DAILY;UNTIL=$expected;X-NAME=Keep');
      expect(normalize(result, start), result);
    });
  }

  test('uses the start zone offset on the last day of the series', () {
    const start = ';TZID=America/New_York:20261217T090000';
    expect(
      normalize('FREQ=DAILY;UNTIL=20270701', start),
      'FREQ=DAILY;UNTIL=20270702T035959Z',
    );
    expect(
      () => normalize('FREQ=DAILY;UNTIL=20270314T023000', start),
      throwsFormatException,
    );
  });

  test('uses the first occurrence of a repeated local hour', () {
    expect(
      normalize(
        'FREQ=DAILY;UNTIL=20270404T023000',
        ';TZID=Australia/Sydney:20270101T023000',
      ),
      'FREQ=DAILY;UNTIL=20270403T153000Z',
    );
  });

  test('never guesses the start zone from the device', () {
    String unknown(String rule) =>
        normalizeRuleUntil(rule, kind: ICalDateKind.zoned);
    expect(unknown('COUNT=2;FREQ=DAILY'), 'FREQ=DAILY;COUNT=2');
    expect(
      unknown('UNTIL=20270101T000000Z;FREQ=DAILY'),
      'FREQ=DAILY;UNTIL=20270101T000000Z',
    );
    expect(() => unknown('FREQ=DAILY;UNTIL=20270101'), throwsFormatException);
    expect(
      () => unknown('FREQ=DAILY;UNTIL=20270101T023000'),
      throwsFormatException,
    );
  });

  test('declines malformed and ambiguous rules before writing', () {
    for (final rule in [
      '',
      'INTERVAL=3',
      'FREQ=NEVER',
      'FREQ=DAILY;freq=WEEKLY',
      'FREQ=DAILY;BYDAY=MO;byday=FR',
      'FREQ=DAILY;;COUNT=1',
      'FREQ=DAILY;COUNT',
      'FREQ=DAILY;COUNT=0',
      'FREQ=DAILY;INTERVAL=-1',
      'FREQ=DAILY;COUNT=2;UNTIL=20270101',
      'FREQ=DAILY;X-BAD=text\r\nSUMMARY:bad',
      'FREQ=DAILY;UNTIL=',
      'FREQ=DAILY;UNTIL=20270229',
      'FREQ=DAILY;UNTIL=20270101T250000Z',
      'FREQ=DAILY;UNTIL=20270101T030000+0800',
      'FREQ=DAILY;UNTIL=20270101;until=20270102',
      'FREQ=DAILY;BYHOUR=24',
      'FREQ=DAILY;BYMINUTE=60',
      'FREQ=DAILY;BYSECOND=61',
    ]) {
      expect(() => normalize(rule, utc), throwsFormatException, reason: rule);
    }
    expect(
      () => normalize('FREQ=DAILY;BYHOUR=8;BYSETPOS=1', date),
      throwsFormatException,
    );
  });
}
