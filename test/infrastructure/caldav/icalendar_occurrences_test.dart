import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_occurrences.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_schedule.dart';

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
          extra: 'EXDATE:20261216T235941Z\nRDATE:20261217T235941Z',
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
        _series(timed: true, rule: 'FREQ=DAILY;BYHOUR=23'),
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
        _series(extra: 'EXDATE;VALUE=DATE:20261216\nRDATE;VALUE=DATE:20261217'),
        _series(rule: 'FREQ=DAILY;BYHOUR=9'),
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
