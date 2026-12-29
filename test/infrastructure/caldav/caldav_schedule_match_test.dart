import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

void main() {
  const start = 'DTSTART:20270101T080000Z';
  const due = 'DUE:20270101T090000Z';
  const day = 'DTSTART;VALUE=DATE:20270101';
  const deadline = 'DUE;VALUE=DATE:20270102';
  const rule = 'FREQ=DAILY';
  const perth = 'Australia/Perth';
  const attachment = 'ATTACH:https://example.test/plan.pdf';
  String generatedZone(String id) => buildVTimezoneLines(
    resolveCalendarZone(id)!,
    fromYear: 2025,
  ).join('\r\n');
  final now = DateTime.utc(2026, 12, 27);

  Task edit(String dates, {bool repeating = false, bool allDay = false}) =>
      Task(
        localId: 'one',
        accountId: 'account',
        collectionId: 'list',
        remoteCollectionId: 'list',
        remoteUri: Uri.parse('https://example.test/list/one.ics'),
        uid: 'one',
        etag: '"old"',
        title: 'Renamed',
        status: TaskStatus.needsAction,
        createdAt: now,
        updatedAt: now,
        dueAt: allDay ? DateTime.utc(2027, 1, 2) : DateTime.utc(2027, 1, 1, 9),
        dueIsDateOnly: allDay,
        recurrenceRule: repeating ? rule : null,
        syncStatus: TaskSyncStatus.pendingUpdate,
        sourceTodoIndex: 0,
        sourceCalendarData: [
          'BEGIN:VCALENDAR',
          'VERSION:2.0',
          'BEGIN:VTODO',
          'UID:one',
          'SUMMARY:Original',
          dates,
          if (repeating) 'RRULE:$rule',
          'END:VTODO',
          'END:VCALENDAR',
          '',
        ].join('\r\n'),
      );

  Task stored(Task draft, String from, String to) => draft.copyWith(
    syncStatus: TaskSyncStatus.synced,
    etag: '"new"',
    sourceCalendarData: draft.sourceCalendarData!
        .replaceFirst('SUMMARY:Original', 'SUMMARY:Renamed')
        .replaceFirst(from, to),
    sourceTodoIndex: 0,
  );

  group('Batch 6AO independent zone definitions on concurrent advance', () {
    const sydney = 'Australia/Sydney';
    const initial =
        'DTSTART;TZID=$perth:20270101T160000\r\n'
        'DUE;TZID=$sydney:20270101T200000';
    const advanced =
        'DTSTART;TZID=$perth:20270102T160000\r\n'
        'DUE;TZID=$sydney:20270102T200000';
    final draft = edit(initial, repeating: true).copyWith(
      pendingRepeatStart: DateTime.utc(2027, 1, 2, 8),
      dueAt: DateTime.utc(2027, 1, 2, 9),
    );
    final saved = stored(
      draft,
      initial,
      advanced,
    ).copyWith(clearPendingRepeatStart: true);

    for (final id in [perth, sydney, 'Asia/Singapore']) {
      test('only a generated zone used by an anchor may be omitted ($id)', () {
        final generated = generatedZone(id);
        for (final custom in [false, true]) {
          final zone = custom
              ? generated.replaceFirst(
                  'END:VTIMEZONE',
                  'X-KEEP:yes\r\nEND:VTIMEZONE',
                )
              : generated;
          final pending = draft.copyWith(
            sourceCalendarData: draft.sourceCalendarData!.replaceFirst(
              'BEGIN:VTODO',
              '$zone\r\nBEGIN:VTODO',
            ),
          );
          expect(
            serverHasTaskUpdate(saved, pending),
            !custom && (id == perth || id == sydney),
          );
          // A verification GET must still retain the submitted definition.
          final sent = stored(saved, 'BEGIN:VTODO', '$zone\r\nBEGIN:VTODO');
          expect(retainsCalendarExtras(sent, saved), isFalse);
        }
      });
    }
  });

  group('Batch 6AP mixed UTC and named times', () {
    const namedStart = 'DTSTART;TZID=$perth:20270101T160000';
    const namedDue = 'DUE;TZID=$perth:20270101T170000';
    for (final (first, last, changed) in [
      (start, namedDue, due),
      (namedStart, due, namedDue),
    ]) {
      final original = '$first\r\n$last';
      final draft = edit(original, repeating: true);
      test('a rename cannot switch $last to $changed', () {
        final saved = stored(draft, last, last);
        final rewritten = stored(draft, last, changed);
        expect(
          serverHasTaskUpdate(saved, draft, localTimeZoneId: perth),
          isTrue,
        );
        expect(
          serverHasTaskUpdate(rewritten, draft, localTimeZoneId: perth),
          isFalse,
        );
        expect(restoresDraftCalendar(rewritten, draft), isFalse);
      });

      test('a pending advance cannot switch $last to $changed', () {
        final pending = draft.copyWith(
          pendingRepeatStart: DateTime.utc(2027, 1, 2, 8),
          dueAt: DateTime.utc(2027, 1, 2, 9),
        );
        String next(String dates) => dates.replaceAll('20270101', '20270102');
        final saved = stored(
          pending,
          original,
          next(original),
        ).copyWith(clearPendingRepeatStart: true);
        final rewritten = stored(saved, next(last), next(changed));
        expect(serverHasTaskUpdate(saved, pending), isTrue);
        expect(serverHasTaskUpdate(rewritten, pending), isFalse);
        expect(sameUploadedSchedule(saved, saved), isTrue);
        expect(sameUploadedSchedule(saved, rewritten), isFalse);
      });
    }
  });

  group('Batch 6AI explicit starts with deadlines', () {
    for (final (first, last) in [(start, due), (day, deadline)]) {
      test('only a missing $first can be restored from the draft', () {
        final draft = edit('$first\r\n$last', allDay: first == day);
        final missing = stored(draft, '$first\r\n', '');
        expect(serverHasTaskUpdate(missing, draft), isFalse);
        expect(retainsCalendarExtras(draft, missing), isFalse);
        expect(restoresDraftCalendar(missing, draft), isTrue);
        for (final replacement in [
          first.replaceFirst('20270101', '20261231'),
          '$first\r\n$first',
          first == day
              ? 'DTSTART;VALUE=DATE-TIME:20270101'
              : 'DTSTART;TZID=Etc/UTC:20270101T080000Z',
        ]) {
          final changed = stored(draft, first, replacement);
          expect(serverHasTaskUpdate(changed, draft), isFalse);
          expect(retainsCalendarExtras(draft, changed), isFalse);
          expect(restoresDraftCalendar(changed, draft), isFalse);
        }
      });
    }

    test('allows equivalent date declarations and a new earlier deadline', () {
      final draft = edit('$day\r\n$deadline', allDay: true);
      expect(
        serverHasTaskUpdate(stored(draft, day, 'DTSTART:20270101'), draft),
        isTrue,
      );
      final earlier = draft.copyWith(
        dueAt: DateTime.utc(2027, 1, 1),
        dueIsDateOnly: true,
      );
      final saved = stored(
        earlier,
        '$day\r\n$deadline',
        'DTSTART;VALUE=DATE:20261231\r\nDUE;VALUE=DATE:20270101',
      );
      expect(serverHasTaskUpdate(saved, earlier), isTrue);
      expect(
        serverHasTaskUpdate(stored(saved, '20261231', '20270101'), earlier),
        isFalse,
      );
    });

    test('a change to a timed due uses the new start and zone', () {
      final timed = edit(
        '$day\r\n$deadline',
        allDay: true,
      ).copyWith(dueAt: DateTime.utc(2027, 1, 1, 9), dueIsDateOnly: false);
      final saved = stored(
        timed,
        '$day\r\n$deadline',
        'DTSTART;TZID=$perth:20270101T165959\r\nDUE;TZID=$perth:20270101T170000',
      );
      expect(serverHasTaskUpdate(saved, timed, localTimeZoneId: perth), isTrue);
    });

    test('an adjusted start still allows recovery of a lost attachment', () {
      final draft = edit(
        '$day\r\n$deadline\r\n$attachment',
        allDay: true,
      ).copyWith(dueAt: DateTime.utc(2027, 1, 1), dueIsDateOnly: true);
      final saved = stored(
        draft,
        '$day\r\n$deadline\r\n$attachment',
        'DTSTART;VALUE=DATE:20261231\r\nDUE;VALUE=DATE:20270101',
      );
      expect(serverHasTaskUpdate(saved, draft), isFalse);
      expect(restoresDraftCalendar(saved, draft), isTrue);
      for (final other in ['20261230', '20270101']) {
        final competing = stored(saved, '20261231', other);
        expect(restoresDraftCalendar(competing, draft), isFalse);
      }
    });

    test('a new server start prevents replacing the calendar', () {
      final draft = edit('$due\r\n$attachment');
      final saved = stored(draft, attachment, start);
      expect(serverHasTaskUpdate(saved, draft), isFalse);
      expect(restoresDraftCalendar(saved, draft), isFalse);
    });

    test('only the time zone the writer added can accompany a loss', () {
      final draft = edit(
        'DTSTART;TZID=$perth:20270101T160000\r\n'
        'DUE;TZID=$perth:20270101T170000\r\n$attachment',
      );
      final missing = stored(draft, '$attachment\r\n', '');
      final generated = generatedZone(perth);
      for (final (zones, recover) in [
        (generated, true),
        ('$generated\r\n$generated', false),
        (generated.replaceFirst('TZOFFSETTO:+0800', 'TZOFFSETTO:+0900'), false),
        ('$generated\r\n${generatedZone('Australia/Sydney')}', false),
      ]) {
        final saved = stored(missing, 'BEGIN:VTODO', '$zones\r\nBEGIN:VTODO');
        expect(serverHasTaskUpdate(saved, draft), isFalse);
        expect(restoresDraftCalendar(saved, draft), recover);
      }
    });
  });

  group('Batch 6AJ recurring time basis', () {
    test(
      'a queued advance verifies both anchors and a newly supplied zone',
      () {
        const id = 'Australia/Sydney';
        const original =
            'DTSTART;TZID=$id:20270101T190000\r\n'
            'DUE;TZID=$id:20270101T200000';
        const advanced =
            'DTSTART;TZID=$id:20270102T190000\r\n'
            'DUE;TZID=$id:20270102T200000';
        const changedZone =
            'BEGIN:VTIMEZONE\r\nTZID:$id\r\nBEGIN:STANDARD\r\n'
            'DTSTART:19700101T000000\r\nTZOFFSETFROM:+1100\r\n'
            'TZOFFSETTO:+1100\r\nEND:STANDARD\r\nEND:VTIMEZONE';
        final draft = edit(original, repeating: true).copyWith(
          dueAt: DateTime.utc(2027, 1, 2, 9),
          pendingRepeatStart: DateTime.utc(2027, 1, 2, 8),
        );
        final sent = stored(
          draft,
          original,
          advanced,
        ).copyWith(clearPendingRepeatStart: true);
        for (final (from, to, matches) in [
          ('BEGIN:VTODO', '${generatedZone(id)}\r\nBEGIN:VTODO', true),
          ('BEGIN:VTODO', '$changedZone\r\nBEGIN:VTODO', false),
          ('DTSTART;', 'DTSTART;TZID=$id;', false),
          ('DUE;', 'DUE;VALUE=DATE-TIME;VALUE=DATE;', false),
        ]) {
          final saved = stored(sent, from, to);
          expect(serverHasTaskUpdate(saved, draft), matches, reason: from);
          expect(sameUploadedSchedule(sent, saved), matches, reason: from);
        }
      },
    );

    for (final (first, last, changed) in [
      (start, due, 'DUE:20270101T090000'),
      ('DTSTART:20270101T080000', 'DUE:20270101T090000', due),
      (
        'DTSTART;TZID=$perth:20270101T160000',
        'DUE;TZID=$perth:20270101T170000',
        'DUE;TZID=Asia/Singapore:20270101T170000',
      ),
      (start, due, 'DUE;VALUE=DATE:20270101T090000Z'),
      (start, due, '$due\r\n$due'),
    ]) {
      test('a matching first instant cannot hide $last becoming $changed', () {
        final draft = edit('$first\r\n$last', repeating: true);
        final saved = stored(draft, last, changed);
        expect(
          serverHasTaskUpdate(saved, draft, localTimeZoneId: 'UTC'),
          isFalse,
        );
        expect(
          retainsCalendarExtras(draft, saved, localTimeZoneId: 'UTC'),
          isFalse,
        );
        expect(restoresDraftCalendar(saved, draft), isFalse);
      });
    }

    test('a deadline in a different zone must retain its own definition', () {
      const last = 'DUE;TZID=Australia/Sydney:20270101T200000';
      const zone =
          'BEGIN:VTIMEZONE\r\nTZID:Australia/Sydney\r\nBEGIN:STANDARD\r\n'
          'DTSTART:19700101T000000\r\nTZOFFSETFROM:+1100\r\n'
          'TZOFFSETTO:+1100\r\nEND:STANDARD\r\nEND:VTIMEZONE';
      for (final suffix in ['', '\r\nEXDATE;TZID=$perth:20270102T160000']) {
        final draft = edit(
          'DTSTART;TZID=$perth:20270101T160000\r\n$last$suffix',
          repeating: true,
        );
        final saved = stored(draft, 'BEGIN:VTODO', '$zone\r\nBEGIN:VTODO');
        expect(serverHasTaskUpdate(saved, draft), isFalse);
        expect(retainsCalendarExtras(draft, saved), isFalse);
      }
    });

    test(
      'allows a chosen deadline in the device zone, retaining the start',
      () {
        const oldDue = 'DUE;TZID=Australia/Sydney:20270101T200000';
        final draft = edit(
          'DTSTART;TZID=Australia/Sydney:20270101T190000\r\n$oldDue',
          repeating: true,
        ).copyWith(dueAt: DateTime.utc(2027, 1, 1, 10));
        final saved = stored(draft, oldDue, 'DUE;TZID=$perth:20270101T180000');
        expect(
          serverHasTaskUpdate(saved, draft, localTimeZoneId: perth),
          isTrue,
        );
      },
    );

    test('accepts explicit DATE-TIME and a safe one-second start repair', () {
      final draft = edit('DTSTART:20270101T085959Z\r\n$due', repeating: true);
      final saved = stored(
        draft,
        '085959Z\r\n$due',
        '090000Z\r\nDUE;VALUE=DATE-TIME:20270101T090000Z',
      );
      expect(serverHasTaskUpdate(saved, draft), isTrue);
      expect(retainsCalendarExtras(draft, saved), isTrue);
    });
  });
}
