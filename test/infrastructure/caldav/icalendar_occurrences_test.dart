import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_schedule.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

const _done = '''BEGIN:VTODO
UID:series
RECURRENCE-ID;VALUE=DATE:20261216
DUE;VALUE=DATE:20261217
STATUS:COMPLETED
COMPLETED:20261217T030000Z
END:VTODO''';

Task _series({
  bool timed = false,
  String rule = 'FREQ=DAILY;COUNT=4',
  String? extra,
  String before = '',
  String after = '',
  String? trigger,
  DateTime? reminder,
}) {
  final now = DateTime.utc(2026, 12, 17);
  final data = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    before,
    'BEGIN:VTODO',
    'UID:series',
    timed ? 'DTSTART:20261216T235941Z' : 'DTSTART;VALUE=DATE:20261216',
    timed ? 'DUE:20261217T001007Z' : 'DUE;VALUE=DATE:20261217',
    'RRULE:$rule',
    extra ?? (timed ? 'EXDATE:20261216T235941Z' : 'EXDATE;VALUE=DATE:20261216'),
    if (trigger != null) ...[
      'BEGIN:VALARM',
      'ACTION:DISPLAY',
      trigger,
      'END:VALARM',
    ],
    'END:VTODO',
    after,
    'END:VCALENDAR',
  ].where((line) => line.isNotEmpty).join('\n');
  return Task(
    localId: 'local',
    accountId: 'account',
    collectionId: 'list',
    uid: 'series',
    title: 'Daily',
    status: TaskStatus.needsAction,
    createdAt: now,
    updatedAt: now,
    dueAt: timed ? DateTime.utc(2026, 12, 17, 0, 10, 7) : now,
    dueIsDateOnly: !timed,
    recurrenceRule: rule,
    reminderAt: reminder,
    syncStatus: TaskSyncStatus.synced,
    sourceCalendarData: data,
    sourceTodoIndex: before.isEmpty ? 0 : 1,
  );
}

void main() {
  const sydney = ';TZID=Australia/Sydney';
  Task localSeries(
    String basis, {
    String rule = 'FREQ=DAILY;COUNT=4',
    String? extra,
    String? overrideId,
  }) {
    final task = _series(
      timed: true,
      rule: rule,
      extra: extra ?? 'EXDATE$basis:20261001T090000',
      before:
          '''BEGIN:VTODO
UID:series
${overrideId ?? 'RECURRENCE-ID$basis:20261002T090000'}
STATUS:COMPLETED
COMPLETED:20261001T231000Z
END:VTODO''',
      trigger: 'TRIGGER:-PT15M',
      reminder: DateTime.utc(2026, 9, 30, 22, 45),
    );
    return task.copyWith(
      dueAt: DateTime.utc(2026, 9, 30, 23, 30),
      sourceTodoIndex: task.sourceTodoIndex,
      sourceCalendarData: task.sourceCalendarData!
          .replaceFirst(
            'DTSTART:20261216T235941Z',
            'DTSTART$basis:20261001T090000',
          )
          .replaceFirst('DUE:20261217T001007Z', 'DUE$basis:20261001T093000'),
    );
  }

  Task withDates(Task series, String start, String due) {
    return series.copyWith(
      dueAt: parseCalendarFields(
        series.dueIsDateOnly ? due : '${due}T001007Z',
      )!,
      dueIsDateOnly: series.dueIsDateOnly,
      sourceTodoIndex: series.sourceTodoIndex,
      sourceCalendarData: series.sourceCalendarData!
          .replaceAll('20261216', start)
          .replaceAll('20261217', due),
    );
  }

  test('Batch 6S daily filters allow an extra date in a skipped month', () {
    final master = withDates(
      _series(
        rule: 'FREQ=DAILY;BYMONTH=1,3;BYMONTHDAY=1,-1;COUNT=4',
        before: _done,
        extra:
            'EXDATE;VALUE=DATE:20270301\n'
            'RDATE;VALUE=DATE:20270131,20270214',
      ),
      '20270101',
      '20270102',
    );
    // January 31 occurs once. February 14 does not use up COUNT.
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2027, 2, 1));
    final added = advanceExcludedOccurrence(current)!;
    expect(added.pendingRepeatStart, DateTime.utc(2027, 2, 14));
    expect(added.dueAt, DateTime.utc(2027, 2, 15));
    final last = advanceExcludedOccurrence(added)!;
    expect(last.pendingRepeatStart, DateTime.utc(2027, 3, 31));
    expect(last.dueAt, DateTime.utc(2027, 4, 1));
    expect(advanceExcludedOccurrence(last), isNull);

    final extra = <String>[];
    final wire = calendarMasterForWrite(last, extraProperties: extra);
    expect(extra, ['EXDATE;VALUE=DATE:20270131', 'EXDATE;VALUE=DATE:20270214']);
    expect(wire.pendingRepeatStart, isNull);
    expect(wire.dueAt, master.dueAt);
    expect(wire.recurrenceRule, master.recurrenceRule);
    expect(wire.sourceCalendarData, master.sourceCalendarData);
  });

  test('Batch 6T weekly month filters count excluded UTC starts', () {
    final master = withDates(
      _series(
        timed: true,
        rule: 'FREQ=WEEKLY;BYMONTH=1,3;BYDAY=MO,FR;COUNT=4',
        extra: 'EXDATE:20270125T235941Z,20270301T235941Z',
      ),
      '20270125',
      '20270126',
    );
    // Both Mondays use COUNT, leaving just the two Fridays.
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2027, 1, 30, 0, 10, 7));
    final last = advanceExcludedOccurrence(current)!;
    expect(last.pendingRepeatStart, DateTime.utc(2027, 3, 5, 23, 59, 41));
    expect(last.dueAt, DateTime.utc(2027, 3, 6, 0, 10, 7));
    expect(advanceExcludedOccurrence(last), isNull);

    final extra = <String>[];
    final wire = calendarMasterForWrite(last, extraProperties: extra);
    expect(extra, ['EXDATE:20270129T235941Z']);
    expect(wire.dueAt, master.dueAt);
    expect(wire.recurrenceRule, master.recurrenceRule);
    expect(wire.sourceCalendarData, master.sourceCalendarData);
  });

  test('Batch 6U weekly positions are selected before exclusions', () {
    final master = withDates(
      _series(
        rule: 'FREQ=WEEKLY;WKST=SU;BYDAY=SU,MO,FR;BYSETPOS=1,-1;COUNT=4',
        before: _done,
        extra: 'EXDATE;VALUE=DATE:20270207',
      ),
      '20270131',
      '20270201',
    );
    // Neither the completed Sunday nor the excluded Sunday promotes Monday.
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2027, 2, 6));
    final last = advanceExcludedOccurrence(current)!;
    expect(last.pendingRepeatStart, DateTime.utc(2027, 2, 12));
    expect(last.dueAt, DateTime.utc(2027, 2, 13));
    expect(advanceExcludedOccurrence(last), isNull);

    final extra = <String>[];
    final wire = calendarMasterForWrite(last, extraProperties: extra);
    expect(extra, ['EXDATE;VALUE=DATE:20270205']);
    expect(wire.dueAt, master.dueAt);
    expect(wire.recurrenceRule, master.recurrenceRule);
    expect(wire.sourceCalendarData, master.sourceCalendarData);
  });

  test('Batch 6W DATE exceptions ignore clock selectors but keep the rule', () {
    final master = _series(
      rule: 'FREQ=DAILY;BYHOUR=17,09;BYMINUTE=30;BYSECOND=05;COUNT=3',
      extra:
          'EXDATE;VALUE=DATE:20261216\n'
          'RDATE;VALUE=DATE:20261217,20261219',
    );
    // The duplicate December 17 occurs once. December 19 is beyond COUNT.
    final current = projectCalendarOccurrence(master);
    expect(current.dueIsDateOnly, isTrue);
    expect(current.dueAt, DateTime.utc(2026, 12, 18));
    final next = advanceExcludedOccurrence(current)!;
    expect(next.pendingRepeatStart, DateTime.utc(2026, 12, 18));
    final added = advanceExcludedOccurrence(next)!;
    expect(added.pendingRepeatStart, DateTime.utc(2026, 12, 19));
    expect(added.dueAt, DateTime.utc(2026, 12, 20));
    expect(advanceExcludedOccurrence(added), isNull);

    final extra = <String>[];
    final wire = calendarMasterForWrite(added, extraProperties: extra);
    expect(extra, ['EXDATE;VALUE=DATE:20261217', 'EXDATE;VALUE=DATE:20261218']);
    expect(wire.pendingRepeatStart, isNull);
    expect(wire.dueAt, master.dueAt);
    expect(wire.recurrenceRule, master.recurrenceRule);
    expect(wire.sourceCalendarData, master.sourceCalendarData);
  });

  test('Batch 6W UTC exclusions distinguish starts within the same minute', () {
    final master = _series(
      timed: true,
      rule: 'FREQ=DAILY;BYHOUR=23,8;BYMINUTE=59,0;BYSECOND=45,41;COUNT=6',
      extra: 'EXDATE:20261216T235941Z,20261216T235945Z,20261217T080045Z',
      trigger: 'TRIGGER;RELATED=END:-PT5M',
      reminder: DateTime.utc(2026, 12, 17, 0, 5, 7),
    );
    // Two starts on December 16 and four on December 17 consume COUNT.
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2026, 12, 17, 8, 11, 7));
    expect(current.reminderAt, DateTime.utc(2026, 12, 17, 8, 6, 7));
    final next = advanceExcludedOccurrence(current)!;
    expect(next.pendingRepeatStart, DateTime.utc(2026, 12, 17, 8, 59, 41));
    final last = advanceExcludedOccurrence(next)!;
    expect(last.pendingRepeatStart, DateTime.utc(2026, 12, 17, 8, 59, 45));
    expect(last.dueAt, DateTime.utc(2026, 12, 17, 9, 10, 11));
    expect(last.reminderAt, DateTime.utc(2026, 12, 17, 9, 5, 11));
    expect(advanceExcludedOccurrence(last), isNull);

    final extra = <String>[];
    final wire = calendarMasterForWrite(last, extraProperties: extra);
    expect(extra, ['EXDATE:20261217T080041Z', 'EXDATE:20261217T085941Z']);
    expect(wire.dueAt, master.dueAt);
    expect(wire.reminderAt, master.reminderAt);
    expect(wire.recurrenceRule, master.recurrenceRule);
    expect(wire.sourceCalendarData, master.sourceCalendarData);
  });

  test('Batch 6X yearly week numbers keep exceptions across New Year', () {
    final master = withDates(
      _series(
        rule: 'FREQ=YEARLY;BYWEEKNO=+1,-1;BYDAY=MO;COUNT=4',
        before: _done,
        extra:
            'EXDATE;VALUE=DATE:20261228\n'
            'RDATE;VALUE=DATE:20260701',
      ),
      '20251222',
      '20251223',
    );
    // Week 1 of 2026 starts in December 2025. Its week 53 is excluded.
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2025, 12, 30));
    final added = advanceExcludedOccurrence(current)!;
    expect(added.pendingRepeatStart, DateTime.utc(2026, 7, 1));
    final last = advanceExcludedOccurrence(added)!;
    expect(last.pendingRepeatStart, DateTime.utc(2027, 1, 4));
    expect(last.dueAt, DateTime.utc(2027, 1, 5));
    expect(advanceExcludedOccurrence(last), isNull);

    final extra = <String>[];
    final wire = calendarMasterForWrite(last, extraProperties: extra);
    expect(extra, ['EXDATE;VALUE=DATE:20251229', 'EXDATE;VALUE=DATE:20260701']);
    expect(wire.dueAt, master.dueAt);
    expect(wire.recurrenceRule, master.recurrenceRule);
    expect(wire.sourceCalendarData, master.sourceCalendarData);
  });

  test('Batch 6P month filters keep the monthly interval after exclusions', () {
    final master = _series(
      rule: 'FREQ=MONTHLY;INTERVAL=2;BYMONTH=1,2,6,12;COUNT=4',
      before: _done,
      extra: 'EXDATE;VALUE=DATE:20270216',
    );
    // January is off interval. December and February both use COUNT.
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2027, 6, 17));
    final last = advanceExcludedOccurrence(current)!;
    expect(last.pendingRepeatStart, DateTime.utc(2027, 12, 16));
    expect(advanceExcludedOccurrence(last), isNull);

    final extra = <String>[];
    final wire = calendarMasterForWrite(last, extraProperties: extra);
    expect(extra, ['EXDATE;VALUE=DATE:20270616']);
    expect(wire.dueAt, master.dueAt);
    expect(wire.recurrenceRule, master.recurrenceRule);
    expect(wire.sourceCalendarData, master.sourceCalendarData);
  });

  test('Batch 6Q UTC exclusions follow positions across the whole year', () {
    final master = _series(
      timed: true,
      rule: 'FREQ=YEARLY;BYMONTH=2,12;BYDAY=WE;BYSETPOS=1,-3;COUNT=3',
    );
    // Excluding December 16 leaves the first Wednesday of February
    // and the third-last Wednesday of December in the following year.
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2027, 2, 4, 0, 10, 7));
    final last = advanceExcludedOccurrence(current)!;
    expect(last.pendingRepeatStart, DateTime.utc(2027, 12, 15, 23, 59, 41));
    expect(last.dueAt, DateTime.utc(2027, 12, 16, 0, 10, 7));
    expect(advanceExcludedOccurrence(last), isNull);

    final extra = <String>[];
    final wire = calendarMasterForWrite(last, extraProperties: extra);
    expect(extra, ['EXDATE:20270203T235941Z']);
    expect(wire.dueAt, master.dueAt);
    expect(wire.recurrenceRule, master.recurrenceRule);
    expect(wire.sourceCalendarData, master.sourceCalendarData);
  });

  test('Batch 6R year days merge extra dates and count excluded starts', () {
    final master = _series(
      rule: 'FREQ=YEARLY;BYYEARDAY=60,-16;COUNT=4',
      before: _done,
      extra:
          'EXDATE;VALUE=DATE:20271216\n'
          'RDATE;VALUE=DATE:20270301,20270601',
    );
    // Day 60 is March 1 in 2027 and February 29 in 2028.
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2027, 3, 2));
    final added = advanceExcludedOccurrence(current)!;
    expect(added.pendingRepeatStart, DateTime.utc(2027, 6, 1));
    final last = advanceExcludedOccurrence(added)!;
    expect(last.pendingRepeatStart, DateTime.utc(2028, 2, 29));
    expect(last.dueAt, DateTime.utc(2028, 3, 1));
    expect(advanceExcludedOccurrence(last), isNull);

    final extra = <String>[];
    final wire = calendarMasterForWrite(last, extraProperties: extra);
    expect(extra, ['EXDATE;VALUE=DATE:20270301', 'EXDATE;VALUE=DATE:20270601']);
    expect(wire.pendingRepeatStart, isNull);
    expect(wire.dueAt, master.dueAt);
    expect(wire.recurrenceRule, master.recurrenceRule);
    expect(wire.sourceCalendarData, master.sourceCalendarData);
  });

  group('Batch 6O monthly date exceptions', () {
    test('month ends count once across exclusions and extra dates', () {
      final master = _series(
        rule: 'FREQ=MONTHLY;INTERVAL=2;BYMONTHDAY=16,31,-1;COUNT=5',
        before: _done,
        extra:
            'EXDATE;VALUE=DATE:20270216\n'
            'RDATE;VALUE=DATE:20270120,20270228',
      );
      // The completed and excluded 16ths use two starts. December's
      // 31 and -1 coincide, and the extra February date also overlaps.
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2027, 1, 1));
      final added = advanceExcludedOccurrence(current)!;
      expect(added.pendingRepeatStart, DateTime.utc(2027, 1, 20));
      final february = advanceExcludedOccurrence(added)!;
      expect(february.dueAt, DateTime.utc(2027, 3, 1));
      final last = advanceExcludedOccurrence(february)!;
      expect(last.pendingRepeatStart, DateTime.utc(2027, 4, 16));
      expect(advanceExcludedOccurrence(last), isNull);

      final extra = <String>[];
      final wire = calendarMasterForWrite(last, extraProperties: extra);
      expect(extra, [
        'EXDATE;VALUE=DATE:20261231',
        'EXDATE;VALUE=DATE:20270120',
        'EXDATE;VALUE=DATE:20270228',
      ]);
      expect(wire.pendingRepeatStart, isNull);
      expect(wire.dueAt, master.dueAt);
      expect(wire.recurrenceRule, master.recurrenceRule);
      expect(wire.sourceCalendarData, master.sourceCalendarData);
    });

    test('UTC exclusions apply after weekday and position filters', () {
      final master = _series(
        timed: true,
        rule:
            'FREQ=MONTHLY;BYMONTHDAY=16,17,18,-1;BYDAY=MO,WE,TH;'
            'BYSETPOS=1,-1;COUNT=4',
        extra: 'EXDATE:20261216T235941Z,20261231T235941Z',
      );
      // December 17 is not promoted. January 18 is both first and last.
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2027, 1, 19, 0, 10, 7));
      final last = advanceExcludedOccurrence(current)!;
      expect(last.pendingRepeatStart, DateTime.utc(2027, 2, 17, 23, 59, 41));
      expect(last.dueAt, DateTime.utc(2027, 2, 18, 0, 10, 7));
      expect(advanceExcludedOccurrence(last), isNull);

      final extra = <String>[];
      final wire = calendarMasterForWrite(last, extraProperties: extra);
      expect(extra, ['EXDATE:20270118T235941Z']);
      expect(wire.dueAt, master.dueAt);
      expect(wire.recurrenceRule, master.recurrenceRule);
    });
  });

  group('Batch 6N monthly weekday exceptions', () {
    for (final selector in ['BYDAY=-1WE,3WE', 'BYDAY=WE;BYSETPOS=-1,3']) {
      test('an extra January start preserves the interval with $selector', () {
        final master = _series(
          rule: 'FREQ=MONTHLY;INTERVAL=2;$selector;COUNT=4',
          before: _done,
          extra:
              'EXDATE;VALUE=DATE:20270217\n'
              'RDATE;VALUE=DATE:20261230,20270113',
        );
        // The completed 16th and excluded 17th count. The extra January
        // date leaves the interval intact and 30 December occurs only once.
        final current = projectCalendarOccurrence(master);
        expect(current.dueAt, DateTime.utc(2026, 12, 31));
        final added = advanceExcludedOccurrence(current)!;
        expect(added.pendingRepeatStart, DateTime.utc(2027, 1, 13));
        final last = advanceExcludedOccurrence(added)!;
        expect(last.pendingRepeatStart, DateTime.utc(2027, 2, 24));
        expect(last.dueAt, DateTime.utc(2027, 2, 25));
        expect(advanceExcludedOccurrence(last), isNull);

        final extra = <String>[];
        final wire = calendarMasterForWrite(last, extraProperties: extra);
        expect(extra, [
          'EXDATE;VALUE=DATE:20261230',
          'EXDATE;VALUE=DATE:20270113',
        ]);
        expect(wire.recurrenceRule, master.recurrenceRule);
        expect(wire.dueAt, master.dueAt);
        expect(wire.sourceCalendarData, master.sourceCalendarData);
      });
    }
  });

  group('Batch 6M monthly weekday exceptions', () {
    test('a completed and an excluded third Wednesday both use COUNT', () {
      final master = _series(
        rule: 'FREQ=MONTHLY;BYDAY=3WE;COUNT=4',
        before: _done,
        extra: 'EXDATE;VALUE=DATE:20270120',
      );
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2027, 2, 18));
      expect(current.isCompleted, isFalse);
      final last = advanceExcludedOccurrence(current)!;
      expect(last.pendingRepeatStart, DateTime.utc(2027, 3, 17));
      expect(last.dueAt, DateTime.utc(2027, 3, 18));
      expect(advanceExcludedOccurrence(last), isNull);

      final extra = <String>[];
      final wire = calendarMasterForWrite(last, extraProperties: extra);
      expect(extra, ['EXDATE;VALUE=DATE:20270217']);
      expect(wire.dueAt, master.dueAt);
      expect(wire.recurrenceRule, master.recurrenceRule);
      expect(wire.sourceCalendarData, master.sourceCalendarData);
    });

    test('an extra UTC start does not shift BYSETPOS or use COUNT', () {
      final master = _series(
        timed: true,
        rule: 'FREQ=MONTHLY;BYDAY=MO,WE;BYSETPOS=-5;COUNT=3',
        extra:
            'EXDATE:20261216T235941Z\n'
            'RDATE:20270119T235941Z',
      );
      // Count back five places across all Mondays and Wednesdays together.
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2027, 1, 14, 0, 10, 7));
      final added = advanceExcludedOccurrence(current)!;
      expect(added.pendingRepeatStart, DateTime.utc(2027, 1, 19, 23, 59, 41));
      final last = advanceExcludedOccurrence(added)!;
      expect(last.pendingRepeatStart, DateTime.utc(2027, 2, 10, 23, 59, 41));
      expect(last.dueAt, DateTime.utc(2027, 2, 11, 0, 10, 7));
      expect(advanceExcludedOccurrence(last), isNull);

      final extra = <String>[];
      calendarMasterForWrite(last, extraProperties: extra);
      expect(extra, ['EXDATE:20270113T235941Z', 'EXDATE:20270119T235941Z']);
    });
  });

  group('Batch 6L additional occurrence dates', () {
    test('a floating gap after travel cannot replace the master due', () {
      final master =
          localSeries(
            '',
            extra: 'EXDATE:20261001T090000\nRDATE:20261004T023000',
          ).copyWith(
            dueAt: DateTime.utc(2026, 10, 1, 1, 30),
            reminderAt: DateTime.utc(2026, 10, 1, 0, 45),
          );
      final updated = projectCalendarOccurrence(
        master,
        localTimeZoneId: 'Australia/Perth',
      ).copyWith(title: 'Renamed');
      expect(updated.dueAt, DateTime.utc(2026, 10, 3, 1, 30));
      final source = SourceCalendarParts.parse(
        updated.sourceCalendarData,
        todoIndex: updated.sourceTodoIndex,
      );
      CalendarSchedule schedule(String zone) => CalendarSchedule.forTask(
        calendarMasterForWrite(updated, localTimeZoneId: zone),
        source,
        deviceZone: resolveCalendarZone(zone),
      );
      expect(schedule('Australia/Perth').due, 'DUE:20261001T093000');
      expect(() => schedule('Australia/Sydney'), throwsFormatException);
    });

    test('a zone observance does not block a plain pending repeat', () {
      final task =
          _series(
            extra: '',
            before: '''BEGIN:VTIMEZONE
TZID:Example
BEGIN:STANDARD
DTSTART:20260405T030000
TZOFFSETFROM:+1100
TZOFFSETTO:+1000
RDATE:20270404T030000
END:STANDARD
END:VTIMEZONE''',
          ).copyWith(
            sourceTodoIndex: 0,
            pendingRepeatStart: DateTime.utc(2026, 12, 17),
            dueAt: DateTime.utc(2026, 12, 18),
            dueIsDateOnly: true,
            recurrenceRule: 'FREQ=DAILY;COUNT=3',
          );
      expect(calendarMasterForWrite(task), same(task));
    });

    test('merges unordered dates once without shifting the weekly rule', () {
      final master = _series(
        rule: 'FREQ=WEEKLY;COUNT=3',
        extra:
            'RDATE;VALUE=DATE:20261231,20261223,20261220,20261216\n'
            'RDATE;VALUE=DATE:20261226,20261220,20261221\n'
            'EXDATE;VALUE=DATE:20261216,20261221',
        after: _done
            .replaceAll('20261216', '20261226')
            .replaceAll('20261217', '20261227'),
      );
      var current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2026, 12, 21));
      // The 23rd overlaps the rule. Only the 31st is beyond COUNT.
      for (final day in [23, 30, 31]) {
        current = advanceExcludedOccurrence(current)!;
        expect(current.pendingRepeatStart, DateTime.utc(2026, 12, day));
        expect(current.dueAt, DateTime.utc(2026, 12, day + 1));
      }
      expect(advanceExcludedOccurrence(current), isNull);
      final extra = <String>[];
      final wire = calendarMasterForWrite(current, extraProperties: extra);
      expect(extra, [
        'EXDATE;VALUE=DATE:20261220',
        'EXDATE;VALUE=DATE:20261223',
        'EXDATE;VALUE=DATE:20261230',
      ]);
      expect(wire.sourceCalendarData, master.sourceCalendarData);
      expect(wire.recurrenceRule, master.recurrenceRule);
      expect(wire.dueAt, master.dueAt);
    });

    test('UTC additions keep duration and END alarm beyond UNTIL', () {
      final master = _series(
        timed: true,
        rule: 'FREQ=DAILY;UNTIL=20261217T235941Z',
        extra: 'RDATE;VALUE=DATE-TIME:20261217T120005Z,20261219T020030Z',
        trigger: 'TRIGGER;RELATED=END:-PT5M',
        reminder: DateTime.utc(2026, 12, 17, 0, 5, 7),
      );
      final added = advanceExcludedOccurrence(master)!;
      expect(added.pendingRepeatStart, DateTime.utc(2026, 12, 17, 12, 0, 5));
      expect(added.dueAt, DateTime.utc(2026, 12, 17, 12, 10, 31));
      expect(added.reminderAt, DateTime.utc(2026, 12, 17, 12, 5, 31));
      final regular = advanceExcludedOccurrence(added)!;
      expect(
        regular.pendingRepeatStart,
        DateTime.utc(2026, 12, 17, 23, 59, 41),
      );
      final extra = <String>[];
      calendarMasterForWrite(regular, extraProperties: extra);
      expect(extra, ['EXDATE:20261216T235941Z', 'EXDATE:20261217T120005Z']);
      final last = advanceExcludedOccurrence(regular)!;
      expect(last.reminderAt, DateTime.utc(2026, 12, 19, 2, 5, 56));
      expect(advanceExcludedOccurrence(last), isNull);
    });

    for (final (label, basis, device) in const [
      ('floating', '', 'Australia/Sydney'),
      ('named zone', sydney, 'Australia/Perth'),
    ]) {
      test('$label additions keep their time basis after Sydney DST', () {
        final master = localSeries(
          basis,
          rule: 'FREQ=DAILY;COUNT=2',
          extra:
              'EXDATE$basis:20261001T090000\n'
              'RDATE$basis:20261004T104500,20261005T104500',
        );
        final current = projectCalendarOccurrence(
          master,
          localTimeZoneId: device,
        );
        expect(current.dueAt, DateTime.utc(2026, 10, 4, 0, 15));
        expect(current.reminderAt, DateTime.utc(2026, 10, 3, 23, 30));
        final last = advanceExcludedOccurrence(
          current,
          localTimeZoneId: device,
        )!;
        expect(last.pendingRepeatStart, DateTime.utc(2026, 10, 4, 23, 45));
        final extra = <String>[];
        calendarMasterForWrite(
          last,
          localTimeZoneId: device,
          extraProperties: extra,
        );
        expect(extra, ['EXDATE$basis:20261004T104500']);
      });
    }

    test('unsafe additions leave the master intact and block advance', () {
      for (final task in [
        _series(extra: 'RDATE;VALUE=DATE:20261218,'),
        _series(extra: 'RDATE;VALUE=DATE:20261232'),
        _series(extra: 'RDATE;VALUE=DATE:20261218,20261219T090000Z'),
        _series(extra: 'RDATE;VALUE=DATE:20261215'),
        _series(timed: true, extra: 'RDATE;VALUE=PERIOD:20261217T235941Z/PT1H'),
        _series(timed: true, extra: 'RDATE:20261216T235940Z'),
        localSeries(
          sydney,
          extra: 'RDATE;TZID=Australia/Brisbane:20261002T110000',
        ),
        localSeries(sydney, extra: 'RDATE$sydney:20261004T023000'),
      ]) {
        expect(
          projectCalendarOccurrence(task),
          same(task),
          reason: task.sourceCalendarData,
        );
        expect(
          () => advanceExcludedOccurrence(task),
          throwsFormatException,
          reason: task.sourceCalendarData,
        );
      }
    });
  });

  group('Batch 6AQ separate start and deadline clocks with exclusions', () {
    const perthStart = ';TZID=Australia/Perth:20261003T160000';
    const sydneyDue = '$sydney:20261003T190000';
    Task series(
      String start,
      String due, {
      bool end = true,
      String? extra,
      String after = '',
    }) {
      final task = _series(
        timed: true,
        rule: 'FREQ=DAILY;COUNT=3',
        extra: extra ?? 'EXDATE$start',
        after: after,
        trigger: end ? 'TRIGGER;RELATED=END:-P1D' : 'TRIGGER:-P1D',
        reminder: DateTime.utc(2026, 10, 2, end ? 9 : 8),
      );
      return task.copyWith(
        dueAt: DateTime.utc(2026, 10, 3, 9),
        sourceTodoIndex: task.sourceTodoIndex,
        sourceCalendarData: task.sourceCalendarData!
            .replaceFirst('DTSTART:20261216T235941Z', 'DTSTART$start')
            .replaceFirst('DUE:20261217T001007Z', 'DUE$due'),
      );
    }

    for (final (start, due, dueHour, reminderHour) in const [
      (perthStart, sydneyDue, 9, 10),
      (':20261003T080000Z', sydneyDue, 9, 10),
      ('$sydney:20261003T180000', ':20261003T090000Z', 8, 8),
    ]) {
      test('DTSTART$start with DUE$due keeps the END calendar day', () {
        final master = series(start, due);
        final current = projectCalendarOccurrence(master);
        // On 4 October Sydney jumps ahead. Only a Sydney start changes
        // the deadline instant, and only a Sydney DUE gives a 23-hour day.
        expect(current.dueAt, DateTime.utc(2026, 10, 4, dueHour));
        expect(current.reminderAt, DateTime.utc(2026, 10, 3, reminderHour));
        final next = advanceExcludedOccurrence(current)!;
        expect(next.pendingRepeatStart, DateTime.utc(2026, 10, 5, dueHour - 1));
        expect(next.dueAt, DateTime.utc(2026, 10, 5, dueHour));
        expect(next.reminderAt, DateTime.utc(2026, 10, 4, dueHour));
        expect(advanceExcludedOccurrence(next), isNull);

        final extra = <String>[];
        final wire = calendarMasterForWrite(next, extraProperties: extra);
        expect(extra, ['EXDATE$start'.replaceFirst('20261003', '20261004')]);
        expect(wire.pendingRepeatStart, isNull);
        expect(wire.dueAt, master.dueAt);
        expect(wire.reminderAt, master.reminderAt);
        expect(wire.recurrenceRule, master.recurrenceRule);
        expect(wire.sourceCalendarData, master.sourceCalendarData);
      });
    }

    test('a START alarm follows the Perth start through Sydney DST', () {
      final master = series(perthStart, sydneyDue, end: false);
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2026, 10, 4, 9));
      expect(current.reminderAt, DateTime.utc(2026, 10, 3, 8));
    });

    test('the deadline zone cannot identify an exception', () {
      const sameStart = '$sydney:20261003T180000';
      for (final master in [
        series(perthStart, sydneyDue, extra: 'EXDATE$sameStart'),
        series(
          perthStart,
          sydneyDue,
          extra: 'EXDATE$perthStart\nRDATE$sameStart',
        ),
        series(
          perthStart,
          sydneyDue,
          after:
              'BEGIN:VTODO\nUID:series\nRECURRENCE-ID$sameStart\nSTATUS:COMPLETED\nEND:VTODO',
        ),
        series(perthStart, ':20261003T190000'),
        series(perthStart, ';TZID=Unknown/Zone:20261003T190000'),
      ]) {
        expect(projectCalendarOccurrence(master), same(master));
        expect(() => advanceExcludedOccurrence(master), throwsFormatException);
      }
    });
  });

  group('Batch 6K floating and named-zone exceptions', () {
    for (final (label, basis, device, until) in const [
      ('floating', '', 'Australia/Sydney', '20261004T090000'),
      ('named zone', sydney, 'Australia/Perth', '20261003T220000Z'),
    ]) {
      test('$label keeps 09:00 across Sydney DST through inclusive UNTIL', () {
        final master = localSeries(basis, rule: 'FREQ=DAILY;UNTIL=$until');
        final current = projectCalendarOccurrence(
          master,
          localTimeZoneId: device,
        );
        // The exclusion and completed override leave 3 October open.
        expect(current.dueAt, DateTime.utc(2026, 10, 2, 23, 30));
        expect(current.dueIsDateOnly, isFalse);
        expect(current.reminderAt, DateTime.utc(2026, 10, 2, 22, 45));
        expect(current.isCompleted, isFalse);
        expect(current.sourceTodoIndex, 1);

        final last = advanceExcludedOccurrence(
          current,
          localTimeZoneId: device,
        )!;
        expect(last.pendingRepeatStart, DateTime.utc(2026, 10, 3, 22));
        expect(last.dueAt, DateTime.utc(2026, 10, 3, 22, 30));
        expect(last.reminderAt, DateTime.utc(2026, 10, 3, 21, 45));
        expect(
          advanceExcludedOccurrence(last, localTimeZoneId: device),
          isNull,
        );

        final extra = <String>[];
        final wire = calendarMasterForWrite(
          last,
          localTimeZoneId: device,
          extraProperties: extra,
        );
        expect(extra, ['EXDATE$basis:20261003T090000']);
        expect(wire.pendingRepeatStart, isNull);
        expect(wire.dueAt, master.dueAt);
        expect(wire.reminderAt, master.reminderAt);
        expect(wire.recurrenceRule, master.recurrenceRule);
        expect(wire.sourceCalendarData, master.sourceCalendarData);
      });
    }

    test('a nonexistent generated start does not consume COUNT', () {
      final series = localSeries(sydney);
      final master = series.copyWith(
        sourceCalendarData: series.sourceCalendarData!
            .replaceAll('T090000', 'T023000')
            .replaceFirst('T093000', 'T030000'),
        dueAt: DateTime.utc(2026, 9, 30, 17),
        reminderAt: DateTime.utc(2026, 9, 30, 16, 15),
      );
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2026, 10, 2, 17));
      // Sydney skips 02:30 on 4 October. The final start is 5 October.
      final last = advanceExcludedOccurrence(current)!;
      expect(last.pendingRepeatStart, DateTime.utc(2026, 10, 4, 15, 30));
      expect(last.dueAt, DateTime.utc(2026, 10, 4, 16));
      expect(last.reminderAt, DateTime.utc(2026, 10, 4, 15, 15));
      expect(advanceExcludedOccurrence(last), isNull);
      final extra = <String>[];
      calendarMasterForWrite(last, extraProperties: extra);
      expect(extra, ['EXDATE$sydney:20261003T023000']);
    });

    test('a repeated local hour uses the first start exactly once', () {
      final series = localSeries(sydney, rule: 'FREQ=DAILY;COUNT=5');
      final master = series.copyWith(
        sourceCalendarData: series.sourceCalendarData!
            .replaceAll('20261002T090000', '20260403T023000')
            .replaceAll('20261001T090000', '20260402T023000')
            .replaceFirst('20261001T093000', '20260402T024500')
            .replaceFirst('20261001T231000Z', '20260402T154000Z'),
        dueAt: DateTime.utc(2026, 4, 1, 15, 45),
        reminderAt: DateTime.utc(2026, 4, 1, 15, 15),
      );
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2026, 4, 3, 15, 45));
      // On 5 April, 02:30 occurs first at UTC+11 and then at UTC+10.
      final repeated = advanceExcludedOccurrence(current)!;
      expect(repeated.pendingRepeatStart, DateTime.utc(2026, 4, 4, 15, 30));
      final last = advanceExcludedOccurrence(repeated)!;
      expect(last.pendingRepeatStart, DateTime.utc(2026, 4, 5, 16, 30));
      expect(advanceExcludedOccurrence(last), isNull);
      final extra = <String>[];
      calendarMasterForWrite(last, extraProperties: extra);
      expect(extra, [
        'EXDATE$sydney:20260404T023000',
        'EXDATE$sydney:20260405T023000',
      ]);
    });

    test('mixed or unsupported exception time bases cannot advance', () {
      const device = 'Australia/Sydney';
      for (final task in [
        localSeries('', extra: 'EXDATE$sydney:20261001T090000'),
        localSeries('', overrideId: 'RECURRENCE-ID:20261001T230000Z'),
        localSeries('', extra: 'EXDATE:20261001T090000,20261001T230000Z'),
        localSeries(sydney, extra: 'EXDATE:20261001T090000'),
        localSeries(sydney, overrideId: 'RECURRENCE-ID:20261002T090000'),
        localSeries(
          sydney,
          extra: 'EXDATE;TZID=Australia/Brisbane:20261001T090000',
        ),
        localSeries(
          sydney,
          overrideId: 'RECURRENCE-ID;TZID=Unknown/Zone:20261002T090000',
        ),
        localSeries(';TZID=Unknown/Zone'),
      ]) {
        expect(
          projectCalendarOccurrence(task, localTimeZoneId: device),
          same(task),
          reason: task.sourceCalendarData,
        );
        expect(
          () => advanceExcludedOccurrence(task, localTimeZoneId: device),
          throwsFormatException,
          reason: task.sourceCalendarData,
        );
      }
    });
  });

  group('Batch 6J UTC timed exceptions', () {
    const done = '''BEGIN:VTODO
UID:series
RECURRENCE-ID:20261216T235941Z
DUE:20261217T001007Z
STATUS:COMPLETED
COMPLETED:20261217T030000Z
END:VTODO''';

    test('a completed override alone skips its exact UTC start', () {
      final master = _series(timed: true, extra: '', after: done);
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2026, 12, 18, 0, 10, 7));
      expect(current.dueIsDateOnly, isFalse);
      expect(current.isCompleted, isFalse);
      expect(current.sourceCalendarData, master.sourceCalendarData);
      expect(calendarMasterForWrite(current).dueAt, master.dueAt);
    });

    test('combined exclusions preserve duration, END alarm and COUNT', () {
      final master = _series(
        timed: true,
        rule: 'FREQ=DAILY;COUNT=5',
        before: done,
        extra:
            'EXDATE:20261216T235941Z,20261217T235941Z\n'
            'EXDATE;VALUE=DATE-TIME:20261219T235941Z',
        trigger: 'TRIGGER;RELATED=END:-PT5M',
        reminder: DateTime.utc(2026, 12, 17, 0, 5, 7),
      );
      final current = projectCalendarOccurrence(
        master,
        localTimeZoneId: 'Australia/Perth',
      );
      expect(current.sourceTodoIndex, 1);
      expect(current.dueAt, DateTime.utc(2026, 12, 19, 0, 10, 7));
      expect(current.reminderAt, DateTime.utc(2026, 12, 19, 0, 5, 7));
      expect(projectCalendarOccurrence(current), same(current));

      final last = advanceExcludedOccurrence(current)!;
      expect(last.pendingRepeatStart, DateTime.utc(2026, 12, 20, 23, 59, 41));
      expect(last.dueAt, DateTime.utc(2026, 12, 21, 0, 10, 7));
      expect(last.dueIsDateOnly, isFalse);
      expect(last.reminderAt, DateTime.utc(2026, 12, 21, 0, 5, 7));
      expect(advanceExcludedOccurrence(last), isNull);
      final extra = <String>[];
      final wire = calendarMasterForWrite(last, extraProperties: extra);
      expect(extra, ['EXDATE:20261218T235941Z']);
      expect(wire.pendingRepeatStart, isNull);
      expect(wire.dueAt, master.dueAt);
      expect(wire.reminderAt, master.reminderAt);
      expect(wire.recurrenceRule, master.recurrenceRule);
      expect(wire.sourceCalendarData, master.sourceCalendarData);
    });

    test('UNTIL includes a start at the exact second, even if due later', () {
      final last = projectCalendarOccurrence(
        _series(timed: true, rule: 'FREQ=DAILY;UNTIL=20261217T235941Z'),
      );
      expect(last.isCompleted, isFalse);
      expect(last.dueAt, DateTime.utc(2026, 12, 18, 0, 10, 7));
      expect(advanceExcludedOccurrence(last), isNull);

      final exhausted = projectCalendarOccurrence(
        _series(timed: true, rule: 'FREQ=DAILY;UNTIL=20261217T235940Z'),
      );
      expect(exhausted.isCompleted, isTrue);
      expect(exhausted.dueAt, DateTime.utc(2026, 12, 17, 0, 10, 7));
      expect(calendarMasterForWrite(exhausted).isCompleted, isFalse);
    });

    test('a one-second change cannot create a new exclusion', () {
      final current = projectCalendarOccurrence(_series(timed: true));
      final next = advanceExcludedOccurrence(current)!;
      for (final task in [
        current.copyWith(dueAt: DateTime.utc(2026, 12, 18, 0, 10, 8)),
        next.copyWith(
          pendingRepeatStart: DateTime.utc(2026, 12, 18, 23, 59, 42),
        ),
      ]) {
        final extra = <String>[];
        expect(() => advanceExcludedOccurrence(task), throwsFormatException);
        expect(
          () => calendarMasterForWrite(task, extraProperties: extra),
          throwsFormatException,
        );
        expect(extra, isEmpty);
      }
    });

    test('a rename after final completion accepts calendar precision', () {
      final original = _series(timed: true, rule: 'FREQ=DAILY;COUNT=2');
      final cached = original.copyWith(
        sourceCalendarData: original.sourceCalendarData!.replaceFirst(
          'RRULE:',
          'STATUS:COMPLETED\nCOMPLETED:20261218T011501Z\nRRULE:',
        ),
        status: TaskStatus.completed,
        completedAt: DateTime.utc(2026, 12, 18, 1, 15, 1, 951),
        dueAt: DateTime.utc(2026, 12, 18, 0, 10, 7),
        title: 'Renamed',
      );
      final master = calendarMasterForWrite(cached);
      expect(master.title, 'Renamed');
      expect(master.dueAt, original.dueAt);
      expect(master.isCompleted, isTrue);
    });

    test('an older all-day absolute alarm keeps the original master', () {
      final original = _series(
        trigger: 'TRIGGER:20261216T180000Z',
        reminder: DateTime.utc(2026, 12, 16, 18),
      );
      final cached = original.copyWith(
        dueAt: DateTime.utc(2026, 12, 18),
        dueIsDateOnly: true,
        title: 'Renamed',
      );
      expect(calendarMasterForWrite(cached).dueAt, original.dueAt);
    });

    test('mixed, malformed and unsupported exceptions cannot advance', () {
      final master = _series(timed: true);
      Task replace(String from, String to) => master.copyWith(
        sourceCalendarData: master.sourceCalendarData!.replaceFirst(from, to),
      );
      for (final task in [
        replace('DTSTART:20261216T235941Z', 'DTSTART;VALUE=DATE:20261216'),
        replace('DTSTART:20261216T235941Z', 'DTSTART:20261216T235941'),
        replace('DTSTART:', 'DTSTART;TZID=Australia/Perth:'),
        replace('DTSTART:20261216T235941Z', 'DTSTART:20261217T001007Z'),
        replace('DTSTART:20261216T235941Z', 'DTSTART:20261217T001008Z'),
        replace('DUE:20261217T001007Z', 'DUE:20261217T001007'),
        replace('DUE:', 'DUE;VALUE=DATE:'),
        replace('EXDATE:', 'EXDATE;TZID=UTC:'),
        replace('EXDATE:', 'EXDATE;VALUE=DATE:'),
        _series(timed: true, extra: 'EXDATE:20261216T235941Z,20261217'),
        _series(timed: true, extra: 'EXDATE:20261216T235941Z,20261217T235941'),
        _series(timed: true, extra: 'EXDATE:20261216T235941Z,20261217T246001Z'),
        _series(
          timed: true,
          extra: 'EXDATE:20261216T235941Z\nRDATE:20261217T235941',
        ),
        _series(timed: true, after: _done),
        _series(timed: true, after: done.replaceFirst('235941Z', '235941')),
        _series(timed: true, before: done, after: done),
        _series(
          timed: true,
          after: done.replaceFirst('UID:series', 'UID:other'),
        ),
        _series(
          timed: true,
          after: done.replaceFirst('STATUS:COMPLETED', 'STATUS:NEEDS-ACTION'),
        ),
        _series(
          timed: true,
          after: done.replaceFirst(
            'RECURRENCE-ID:',
            'RECURRENCE-ID;RANGE=THISANDFUTURE:',
          ),
        ),
        _series(timed: true, rule: 'FREQ=DAILY;BYHOUR=22'),
        _series(timed: true, rule: 'FREQ=DAILY;BYHOUR=24'),
        _series(timed: true, rule: 'FREQ=DAILY;UNTIL=20261217'),
        _series(timed: true, rule: 'FREQ=DAILY;UNTIL=20261217T235941'),
      ]) {
        final reason = task.sourceCalendarData;
        expect(projectCalendarOccurrence(task), same(task), reason: reason);
        expect(
          () => advanceExcludedOccurrence(task),
          throwsFormatException,
          reason: reason,
        );
      }
    });
  });

  group('Batch 6E all-day repair safeguards', () {
    const earlier = 'EXDATE;VALUE=DATE:20261215';
    Task equalDays({
      String rule = 'FREQ=DAILY;COUNT=2',
      String extra = earlier,
      String? trigger,
      String after = '',
    }) {
      final task = _series(
        rule: rule,
        extra: extra,
        trigger: trigger,
        after: after,
      );
      return task.copyWith(
        sourceCalendarData: task.sourceCalendarData!.replaceFirst(
          'DTSTART;VALUE=DATE:20261216',
          'DTSTART;VALUE=DATE:20261217',
        ),
      );
    }

    CalendarSchedule schedule(Task task) => CalendarSchedule.forTask(
      task,
      SourceCalendarParts.parse(task.sourceCalendarData),
      deviceZone: null,
    );

    test('earlier exclusions and reordered COUNT keep the same deadlines', () {
      final task = equalDays(
        extra: 'EXDATE;VALUE=DATE:20261214,20261215',
        rule: 'COUNT=2;INTERVAL=1;FREQ=DAILY',
      );
      expect(projectCalendarOccurrence(task), same(task));
      expect(schedule(task).start, 'DTSTART;VALUE=DATE:20261216');
      expect(schedule(task).due, 'DUE;VALUE=DATE:20261217');
      final next = advanceExcludedOccurrence(task)!;
      expect(next.dueAt, DateTime.utc(2026, 12, 18));
      expect(next.sourceCalendarData, task.sourceCalendarData);
      expect(advanceExcludedOccurrence(next), isNull);
    });

    test('a repair cannot rebase exceptions, alarms or selectors', () {
      for (final task in [
        equalDays(extra: 'EXDATE;VALUE=DATE:20261216'),
        equalDays(extra: 'EXDATE;VALUE=DATE:20261215,20261218'),
        equalDays(extra: '$earlier\nEXDATE;VALUE=DATE:20261217'),
        equalDays(extra: 'EXDATE;VALUE=DATE:20260230'),
        equalDays(extra: 'EXDATE;VALUE=DATE;VALUE=DATE:20261215'),
        equalDays(extra: 'EXDATE:20261215T090000Z'),
        equalDays(extra: '$earlier\nRDATE;VALUE=DATE:20261219'),
        equalDays(extra: '$earlier\nDURATION:P1D'),
        equalDays(after: _done),
        equalDays(trigger: 'TRIGGER:-PT15M'),
        equalDays(rule: 'FREQ=DAILY;UNTIL=20261218'),
        equalDays(rule: 'FREQ=DAILY;COUNT=0'),
        equalDays(rule: 'FREQ=DAILY;COUNT=2;COUNT=3'),
        equalDays(rule: 'FREQ=DAILY;COUNT=2;BYDAY=WE,TH'),
        equalDays(rule: 'FREQ=WEEKLY;COUNT=2'),
      ]) {
        expect(projectCalendarOccurrence(task), same(task));
        expect(() => advanceExcludedOccurrence(task), throwsFormatException);
        expect(() => schedule(task), throwsFormatException);
      }
    });

    test('changing or removing the schedule cannot bypass repair checks', () {
      for (final task in [
        equalDays(),
        equalDays(extra: 'EXDATE;VALUE=DATE:20261216'),
      ]) {
        for (final edit in [
          task.copyWith(dueAt: DateTime.utc(2026, 12, 19), dueIsDateOnly: true),
          task.copyWith(clearDueAt: true),
          task.copyWith(recurrenceRule: 'FREQ=DAILY;COUNT=3'),
          task.copyWith(clearRecurrenceRule: true),
          task.copyWith(pendingRepeatStart: DateTime.utc(2026, 12, 16)),
        ]) {
          expect(() => schedule(edit), throwsFormatException);
        }
      }
    });
  });

  test('Betterbird exclusion and completed override skip one start only', () {
    final master = _series(
      before: _done,
      trigger: 'TRIGGER;RELATED=END:-PT30M',
      reminder: DateTime.utc(2026, 12, 16, 23, 30),
    );
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2026, 12, 18));
    expect(current.reminderAt, DateTime.utc(2026, 12, 17, 23, 30));
    expect(current.status, TaskStatus.needsAction);
    expect(current.recurrenceRule, master.recurrenceRule);
    expect(current.sourceCalendarData, master.sourceCalendarData);
    expect(current.sourceTodoIndex, 1);
    expect(projectCalendarOccurrence(current), same(current));

    final write = calendarMasterForWrite(current.copyWith(title: 'Renamed'));
    expect(write.title, 'Renamed');
    expect(write.dueAt, master.dueAt);
    expect(write.reminderAt, master.reminderAt);
    expect(write.sourceCalendarData, master.sourceCalendarData);
  });

  test('a completed override alone skips its original start', () {
    final master = _series(extra: '', after: _done);
    expect(projectCalendarOccurrence(master).dueAt, DateTime.utc(2026, 12, 18));
  });

  test('recognises lowercase and folded exception names', () {
    for (final name in ['exdate', 'exd\r\n ate']) {
      final master = _series(extra: '$name;VALUE=DATE:20261216');
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2026, 12, 18));
      expect(calendarMasterForWrite(current).dueAt, master.dueAt);
    }
  });

  test(
    'weekly exclusions use the start, keep duration and skip no open day',
    () {
      final master = _series(
        rule: 'FREQ=WEEKLY;BYDAY=MO,WE,FR',
        extra:
            'EXDATE;VALUE=DATE:20261216,20261218\n'
            'EXDATE;VALUE=DATE:20261223',
        trigger: 'TRIGGER:PT2H',
        reminder: DateTime.utc(2026, 12, 16, 2),
      );
      final current = projectCalendarOccurrence(master);
      expect(current.dueAt, DateTime.utc(2026, 12, 22));
      expect(current.reminderAt, DateTime.utc(2026, 12, 21, 2));
    },
  );

  test('absolute alarms remain one-shot', () {
    final master = _series(
      trigger: 'TRIGGER;VALUE=DATE-TIME:20261216T180000Z',
      reminder: DateTime.utc(2026, 12, 16, 18),
    );
    final current = projectCalendarOccurrence(master);
    expect(current.dueAt, DateTime.utc(2026, 12, 18));
    expect(current.reminderAt, master.reminderAt);
  });

  test('Batch 6AX a completed override permits a rename but no reopen', () {
    final master = _series(rule: 'FREQ=DAILY;COUNT=1', extra: '', after: _done);
    final displayed = projectCalendarOccurrence(master);
    expect(displayed.isCompleted, isTrue);
    expect(displayed.completedAt, DateTime.utc(2026, 12, 17, 3));

    final renamed = calendarMasterForWrite(displayed.copyWith(title: 'Read'));
    expect(renamed.title, 'Read');
    expect(renamed.status, master.status);
    expect(renamed.sourceCalendarData, master.sourceCalendarData);
    expect(
      () => calendarMasterForWrite(
        displayed.copyWith(
          status: TaskStatus.needsAction,
          clearCompletedAt: true,
        ),
      ),
      throwsFormatException,
    );
  });

  for (final end in ['COUNT=2', 'UNTIL=20261217']) {
    test('an exhausted $end is complete only in the read view', () {
      final master = _series(
        rule: 'FREQ=DAILY;$end',
        extra: 'EXDATE;VALUE=DATE:20261216,20261217',
        trigger: 'TRIGGER;RELATED=END:PT0S',
        reminder: DateTime.utc(2026, 12, 17),
      );
      final current = projectCalendarOccurrence(master);
      expect(current.isCompleted, isTrue);
      expect(current.dueAt, DateTime.utc(2026, 12, 18));
      expect(current.reminderAt, isNull);
      expect(projectCalendarOccurrence(current), same(current));
      final write = calendarMasterForWrite(current);
      expect(write.status, master.status);
      expect(write.dueAt, master.dueAt);
      expect(write.reminderAt, master.reminderAt);
      expect(write.completedAt, isNull);
    });
  }

  test('a projected edit cannot accidentally rewrite the series', () {
    final current = projectCalendarOccurrence(_series());
    for (final changed in [
      current.copyWith(dueAt: DateTime.utc(2026, 12, 25), dueIsDateOnly: true),
      current.copyWith(clearDueAt: true),
      current.copyWith(clearRecurrenceRule: true),
      current.copyWith(status: TaskStatus.completed),
      current.copyWith(reminderAt: DateTime.utc(2026, 12, 18, 6)),
    ]) {
      expect(projectCalendarOccurrence(changed), same(changed));
      expect(() => calendarMasterForWrite(changed), throwsFormatException);
    }
  });

  group('completing an occurrence with existing exceptions', () {
    test('skips a future exclusion and only adds the displayed start', () {
      final master = _series(
        before: _done,
        extra: 'EXDATE;VALUE=DATE:20261216,20261218',
        trigger: 'TRIGGER;RELATED=END:-PT30M',
        reminder: DateTime.utc(2026, 12, 16, 23, 30),
      );
      final current = projectCalendarOccurrence(master);
      final next = advanceExcludedOccurrence(current)!;
      expect(next.pendingRepeatStart, DateTime.utc(2026, 12, 19));
      expect(next.dueAt, DateTime.utc(2026, 12, 20));
      expect(next.reminderAt, DateTime.utc(2026, 12, 19, 23, 30));
      expect(next.recurrenceRule, master.recurrenceRule);
      expect(next.sourceCalendarData, master.sourceCalendarData);
      expect(projectCalendarOccurrence(next), same(next));
      expect(advanceExcludedOccurrence(next), isNull);

      final extra = <String>[];
      for (var attempt = 0; attempt < 2; attempt++) {
        final wire = calendarMasterForWrite(next, extraProperties: extra);
        expect(wire.dueAt, master.dueAt);
        expect(wire.reminderAt, master.reminderAt);
        expect(wire.pendingRepeatStart, isNull);
        expect(wire.sourceCalendarData, master.sourceCalendarData);
        expect(wire.recurrenceRule, master.recurrenceRule);
        expect(extra, ['EXDATE;VALUE=DATE:20261217']);
      }
      final saved = master.copyWith(
        sourceCalendarData: master.sourceCalendarData!.replaceFirst(
          'RRULE:',
          '${extra.single}\nRRULE:',
        ),
        sourceTodoIndex: master.sourceTodoIndex,
      );
      expect(projectCalendarOccurrence(saved).dueAt, next.dueAt);
      final retry = <String>[];
      calendarMasterForWrite(
        next.copyWith(
          sourceCalendarData: saved.sourceCalendarData,
          sourceTodoIndex: saved.sourceTodoIndex,
        ),
        extraProperties: retry,
      );
      expect(retry, isEmpty);
    });

    test('multiple offline taps preserve COUNT and complete the last in place', () {
      final master = _series(after: _done, extra: '');
      final current = projectCalendarOccurrence(master);
      final second = advanceExcludedOccurrence(current)!;
      final last = advanceExcludedOccurrence(second)!;
      expect(advanceExcludedOccurrence(last), isNull);
      final stamp = DateTime.utc(2026, 12, 20, 3);
      final finished = last.copyWith(
        status: TaskStatus.completed,
        completedAt: stamp,
      );
      final extra = <String>[];
      final wire = calendarMasterForWrite(finished, extraProperties: extra);
      expect(extra, [
        'EXDATE;VALUE=DATE:20261217',
        'EXDATE;VALUE=DATE:20261218',
      ]);
      expect(wire.dueAt, master.dueAt);
      expect(wire.recurrenceRule, 'FREQ=DAILY;COUNT=4');
      expect(wire.isCompleted, isTrue);
      expect(wire.completedAt, stamp);
      expect(wire.pendingRepeatStart, isNull);

      final saved = wire.copyWith(
        sourceCalendarData: wire.sourceCalendarData!.replaceFirst(
          'RRULE:',
          '${extra.join('\n')}\nSTATUS:COMPLETED\nCOMPLETED:20261220T030000Z\nRRULE:',
        ),
      );
      final display = projectCalendarOccurrence(saved);
      expect(display.isCompleted, isTrue);
      expect(display.completedAt, stamp);
      expect(display.dueAt, last.dueAt);
      expect(calendarMasterForWrite(display).dueAt, master.dueAt);
      final reopened = calendarMasterForWrite(
        display.copyWith(
          status: TaskStatus.needsAction,
          clearCompletedAt: true,
        ),
      );
      expect(reopened.dueAt, master.dueAt);
      expect(reopened.isCompleted, isFalse);
      expect(reopened.completedAt, isNull);
    });

    test('a future-only exclusion skips the next weekly occurrence', () {
      final master = _series(
        rule: 'FREQ=WEEKLY;BYDAY=MO,WE;COUNT=3',
        extra: 'EXDATE;VALUE=DATE:20261221',
      );
      final next = advanceExcludedOccurrence(master)!;
      expect(next.dueAt, DateTime.utc(2026, 12, 24));
      final extra = <String>[];
      calendarMasterForWrite(next, extraProperties: extra);
      expect(extra, ['EXDATE;VALUE=DATE:20261216']);
      expect(advanceExcludedOccurrence(next), isNull);
    });

    test('rejects invalid pending starts or unsafe schedule edits', () {
      final current = projectCalendarOccurrence(_series());
      final next = advanceExcludedOccurrence(current)!;
      expect(() => calendarMasterForWrite(next), throwsFormatException);
      for (final task in [
        current.copyWith(
          status: TaskStatus.completed,
          completedAt: DateTime.utc(2026),
        ),
        next.copyWith(pendingRepeatStart: DateTime.utc(2026, 12, 16)),
        next.copyWith(pendingRepeatStart: DateTime.utc(2026, 12, 21)),
        next.copyWith(recurrenceRule: 'FREQ=WEEKLY'),
        next.copyWith(
          sourceCalendarData: next.sourceCalendarData!.replaceFirst(
            'EXDATE;VALUE=DATE:20261216',
            'EXDATE;VALUE=DATE:20260230',
          ),
        ),
      ]) {
        final extra = <String>[];
        expect(() => advanceExcludedOccurrence(task), throwsFormatException);
        expect(
          () => calendarMasterForWrite(task, extraProperties: extra),
          throwsFormatException,
        );
        expect(extra, isEmpty);
      }
    });
  });

  test(
    'unrelated, ambiguous or unsupported masters and exceptions stay intact',
    () {
      for (final task in [
        _series(extra: 'EXDATE;VALUE=DATE:20261217'),
        _series(extra: 'EXDATE;VALUE=DATE:20260230'),
        _series(extra: 'EXDATE:20261216T100000Z'),
        _series(extra: 'EXDATE;VALUE=DATE:20261216\nRDATE:20261217'),
        _series(rule: 'FREQ=YEARLY;BYWEEKNO=0;BYDAY=WE'),
        _series(after: _done.replaceFirst('UID:series', 'UID:other')),
        _series(
          after: _done.replaceFirst('STATUS:COMPLETED', 'STATUS:NEEDS-ACTION'),
        ),
        _series(
          after: _done.replaceFirst(';VALUE', ';RANGE=THISANDFUTURE;VALUE'),
        ),
        _series(before: _done).copyWith(sourceTodoIndex: 0),
        _series().copyWith(sourceTodoIndex: 8),
        _series().copyWith(clearSourceCalendarData: true),
      ]) {
        expect(projectCalendarOccurrence(task), same(task));
        expect(calendarMasterForWrite(task), same(task));
      }
    },
  );
}
