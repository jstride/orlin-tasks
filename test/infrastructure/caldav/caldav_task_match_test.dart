import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/completed_occurrence_uid.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';

void main() {
  final now = DateTime.utc(2026, 12, 17);
  const data =
      'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
      'UID:one\r\nSUMMARY:Example\r\nEND:VTODO\r\nEND:VCALENDAR\r\n';
  final server = Task(
    accountId: 'account',
    collectionId: 'list',
    remoteCollectionId: 'list',
    localId: 'task',
    remoteUri: Uri.parse('https://example.test/list/one.ics'),
    uid: 'one',
    etag: '"new"',
    title: 'Example',
    status: TaskStatus.completed,
    createdAt: now,
    updatedAt: now,
    completedAt: now,
    syncStatus: TaskSyncStatus.synced,
    sourceCalendarData: data,
    sourceTodoIndex: 0,
  );
  final draft = server.copyWith(
    etag: '"old"',
    description: '',
    updatedAt: now.add(const Duration(seconds: 28)),
    completedAt: now.add(const Duration(seconds: 28, milliseconds: 58)),
    syncStatus: TaskSyncStatus.pendingUpdate,
  );

  test(
    'generated times, version tags and empty notes do not require review',
    () {
      expect(serverHasTaskUpdate(server, draft), isTrue);
      final reopened = server.copyWith(
        status: TaskStatus.needsAction,
        clearCompletedAt: true,
      );
      expect(
        serverHasTaskUpdate(
          reopened,
          draft.copyWith(
            status: TaskStatus.needsAction,
            clearCompletedAt: true,
          ),
        ),
        isTrue,
      );
    },
  );

  test('a missing extension blocks automatic resolution without hiding server edits', () {
    Task extra(Task task, String line) => task.copyWith(
      sourceCalendarData: data.replaceFirst('END:VTODO', '$line\r\nEND:VTODO'),
      sourceTodoIndex: 0,
    );
    final original = extra(draft, 'X-CLIENT:keep');
    expect(serverHasTaskUpdate(server, original), isFalse);
    expect(serverDroppedCalendarDetails(server, original), isTrue);
    expect(
      serverDroppedCalendarDetails(extra(server, 'X-NEW:added'), original),
      isFalse,
    );
    expect(
      serverDroppedCalendarDetails(server.copyWith(title: 'Changed'), original),
      isFalse,
    );
    expect(
      serverHasTaskUpdate(extra(server, 'X-CLIENT:keep'), original),
      isTrue,
    );
  });

  group('Batch 6AF retained series alarms', () {
    const relative = 'TRIGGER;RELATED=END:-PT15M';
    const fixed = 'TRIGGER;VALUE=DATE-TIME:20270101T234500Z';
    for (final (label, dates, due) in [
      (
        'all-day',
        'DTSTART;VALUE=DATE:20270101\r\nDUE;VALUE=DATE:20270102',
        DateTime.utc(2027, 1, 2),
      ),
      ('duration', 'DTSTART:20270101T230000Z\r\nDURATION:PT1H', null),
    ]) {
      test('$label alarm still has to repeat after a rename', () {
        Task series(Task task, String trigger) => task.copyWith(
          status: TaskStatus.needsAction,
          clearCompletedAt: true,
          dueAt: due,
          dueIsDateOnly: due != null,
          reminderAt: DateTime.utc(2027, 1, 1, 23, 45),
          recurrenceRule: 'FREQ=DAILY',
          sourceCalendarData: data.replaceFirst(
            'END:VTODO',
            '$dates\r\nRRULE:FREQ=DAILY\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\n'
                '$trigger\r\nEND:VALARM\r\nEND:VTODO',
          ),
        );
        final pending = series(draft, relative);
        final saved = series(server, fixed);
        expect(
          serverHasTaskUpdate(saved, pending, localTimeZoneId: 'UTC'),
          isFalse,
        );
        expect(
          retainsCalendarExtras(pending, saved, localTimeZoneId: 'UTC'),
          isFalse,
        );
        // Without a timed deadline a replacement picked by the user is UTC.
        final replacement = DateTime.utc(2027, 1, 1, 23, 30);
        expect(
          serverHasTaskUpdate(
            series(
              server,
              fixed.replaceFirst('234500', '233000'),
            ).copyWith(reminderAt: replacement),
            pending.copyWith(reminderAt: replacement),
            localTimeZoneId: 'UTC',
          ),
          isTrue,
        );
      });
    }
  });

  group('Batch 6AG standard task metadata', () {
    Task withDetails(Task task, List<String> lines) => task.copyWith(
      sourceCalendarData: data.replaceFirst(
        'END:VTODO',
        [...lines, 'END:VTODO'].join('\r\n'),
      ),
    );

    const fields = [
      r'CATEGORIES:Work,Travel\, family,Work',
      'URL:https://example.test/plan',
      'LOCATION;LANGUAGE=en:Meeting room',
      'RELATED-TO:parent',
      'RELATED-TO;RELTYPE=CHILD:child',
    ];
    final pending = withDetails(draft, fields);

    test('reordering, refolding, regrouping and additions are safe', () {
      final saved = withDetails(server, [
        'related-to;reltype=child:child',
        'RELATED-TO;RELTYPE=PARENT:parent',
        'LOCATION;VALUE=TEXT;LANGUAGE=EN:Meeting\r\n  room',
        'URL;VALUE=URI:https://example.test/plan',
        r'CATEGORIES:Work,Work,Added',
        r'CATEGORIES;VALUE=TEXT:Travel\, family',
        'COMMENT:New',
      ]);
      expect(serverHasTaskUpdate(saved, pending), isTrue);
      expect(retainsCalendarExtras(pending, saved), isTrue);
      expect(restoresDraftCalendar(saved, pending), isFalse);
    });

    test('a missing detail is recoverable only without competing edits', () {
      for (final line in [
        ...fields,
        'CLASS:PRIVATE',
        'COMMENT:Keep',
        'CONTACT:Pat',
        'RESOURCES:Desk,Telephone',
        'GEO:-31.95;115.86',
        'ATTENDEE:mailto:pat@example.test',
        'ORGANIZER:mailto:sam@example.test',
      ]) {
        final local = withDetails(draft, [line]);
        expect(serverHasTaskUpdate(server, local), isFalse, reason: line);
        expect(retainsCalendarExtras(local, server), isFalse, reason: line);
        expect(restoresDraftCalendar(server, local), isTrue, reason: line);
        final changed = withDetails(server, ['COMMENT:Server addition']);
        expect(restoresDraftCalendar(changed, local), isFalse, reason: line);
      }
    });

    test('list metadata cannot replace a missing task property', () {
      final listUrl = server.copyWith(
        sourceCalendarData: data.replaceFirst(
          'BEGIN:VTODO',
          '${fields[1]}\r\nBEGIN:VTODO',
        ),
      );
      final pending = withDetails(draft, [fields[1]]);
      expect(serverHasTaskUpdate(listUrl, pending), isFalse);
      expect(restoresDraftCalendar(listUrl, pending), isTrue);
    });

    test('the values, parameters and multiplicity must survive', () {
      for (final (index, replacement, lossOnly) in [
        (0, r'CATEGORIES:Work,Travel\, family', true),
        (0, 'CATEGORIES:Work,Travel, family,Work', false),
        (1, 'URL:https://example.test/Plan', false),
        (2, 'LOCATION;LANGUAGE=fr:Meeting room', false),
        (3, 'RELATED-TO;RELTYPE=SIBLING:parent', false),
        (4, 'RELATED-TO;RELTYPE=CHILD:other', false),
      ]) {
        final saved = withDetails(server, [...fields]..[index] = replacement);
        expect(
          serverHasTaskUpdate(saved, pending),
          isFalse,
          reason: replacement,
        );
        expect(
          retainsCalendarExtras(pending, saved),
          isFalse,
          reason: replacement,
        );
        expect(restoresDraftCalendar(saved, pending), lossOnly);
      }
    });
  });

  test('D02 restoring a missing exclusion cannot discard new exceptions', () {
    Task series(Task task, String exceptions) => task.copyWith(
      dueIsDateOnly: true,
      dueAt: DateTime.utc(2026, 12, 18),
      recurrenceRule: 'FREQ=DAILY;COUNT=4',
      sourceCalendarData: data.replaceFirst(
        'END:VTODO',
        'DTSTART;VALUE=DATE:20261217\r\nDUE;VALUE=DATE:20261218\r\n'
            'RRULE:FREQ=DAILY;COUNT=4\r\n${exceptions}END:VTODO',
      ),
    );
    final local = series(draft, 'EXDATE;VALUE=DATE:20261219\r\n');
    final stripped = series(server, '');
    expect(serverHasTaskUpdate(stripped, local), isFalse);
    expect(restoresDraftCalendar(stripped, local), isTrue);
    for (final extra in [
      'EXDATE;VALUE=DATE:20261220',
      'RDATE;VALUE=DATE:20261225',
      'EXRULE:FREQ=WEEKLY',
    ]) {
      final changed = series(server, '$extra\r\n');
      expect(serverHasTaskUpdate(changed, local), isFalse);
      expect(restoresDraftCalendar(changed, local), isFalse);
    }
  });

  group('Batch 6L RDATE matching', () {
    Task series(
      Task task,
      String dates, {
      String basis = '',
      String clock = 'T090000Z',
    }) => task.copyWith(
      status: TaskStatus.needsAction,
      clearCompletedAt: true,
      dueAt: DateTime.utc(2026, 12, 18, clock.isEmpty ? 0 : 9),
      dueIsDateOnly: clock.isEmpty,
      recurrenceRule: 'FREQ=WEEKLY;COUNT=2',
      sourceCalendarData: data.replaceFirst(
        'END:VTODO',
        'DTSTART$basis:20261217$clock\r\nDUE$basis:20261218$clock\r\n'
            'RRULE:FREQ=WEEKLY;COUNT=2\r\n$dates\r\nEND:VTODO',
      ),
    );

    for (final (label, basis, clock) in const [
      ('date', ';VALUE=DATE', ''),
      ('UTC', '', 'T090000Z'),
      ('floating', '', 'T090000'),
      ('named zone', ';TZID=Etc/UTC', 'T090000'),
    ]) {
      test('$label dates can regroup without changing multiplicity', () {
        final first = '20261220$clock';
        final last = '20261226$clock';
        final original = series(
          draft,
          'RDATE$basis:$first,$last\r\nRDATE$basis:$first',
          basis: basis,
          clock: clock,
        );
        final type = clock.isEmpty ? '' : ';VALUE=DATE-TIME';
        final prefix = 'RDATE$type$basis';
        for (final (dates, matches) in [
          ('$prefix:$last,$first,$first', true),
          ('$prefix:$last,$first', false),
          ('$prefix:$last,$first,$first,$first', false),
          ('$prefix:$last,$first\r\nEXDATE$basis:$first', false),
          ('$prefix:20261227$clock,$first,$first', false),
          ('$prefix:$first,$first', false),
          if (basis.startsWith(';TZID='))
            ('RDATE;TZID=Etc/GMT:$last,$first,$first', false),
        ]) {
          final saved = series(server, dates, basis: basis, clock: clock);
          expect(serverHasTaskUpdate(saved, original), matches, reason: dates);
          expect(
            retainsCalendarExtras(original, saved),
            matches,
            reason: dates,
          );
        }
      });
    }

    test(
      'an advance must keep every future addition and the new exclusion',
      () {
        const first = '20261220T090000Z';
        const last = '20261226T090000Z';
        const split = 'RDATE:$first\r\nRDATE:$last';
        const skipped = 'EXDATE:20261217T090000Z';
        final due = DateTime.utc(2026, 12, 21, 9);
        final pending = series(draft, split).copyWith(
          pendingRepeatStart: DateTime.utc(2026, 12, 20, 9),
          dueAt: due,
        );
        Task stored(String dates) => series(server, dates).copyWith(dueAt: due);
        final sent = stored('$split\r\n$skipped');
        for (final (dates, matches) in [
          ('RDATE;VALUE=DATE-TIME:$last,$first\r\n$skipped', true),
          ('RDATE:$first\r\n$skipped', false),
          ('RDATE:$first,20261227T090000Z\r\n$skipped', false),
          (split, false),
        ]) {
          final saved = stored(dates);
          expect(serverHasTaskUpdate(saved, pending), matches, reason: dates);
          expect(retainsCalendarExtras(sent, saved), matches, reason: dates);
          expect(sameUploadedSchedule(sent, saved), matches, reason: dates);
        }
      },
    );

    test('a fixed alarm cannot replace a repeating all-day reminder', () {
      const relative = 'TRIGGER;RELATED=END:-PT15M';
      const fixed = 'TRIGGER;VALUE=DATE-TIME:20261220T234500Z';
      Task withAlarm(Task task, String trigger, {bool pending = false}) {
        final exclusion = pending ? '' : 'EXDATE;VALUE=DATE:20261217\r\n';
        return series(
          task,
          'RDATE;VALUE=DATE:20261220\r\n${exclusion}BEGIN:VALARM\r\n'
          'ACTION:DISPLAY\r\nDESCRIPTION:Alert\r\n$trigger\r\nEND:VALARM',
          basis: ';VALUE=DATE',
          clock: '',
        ).copyWith(
          dueAt: DateTime.utc(2026, 12, 21),
          dueIsDateOnly: true,
          reminderAt: DateTime.utc(2026, 12, 20, 23, 45),
          pendingRepeatStart: pending ? DateTime.utc(2026, 12, 20) : null,
        );
      }

      final pending = withAlarm(draft, relative, pending: true);
      final sent = withAlarm(draft, relative);
      for (final trigger in [relative, fixed]) {
        final saved = withAlarm(server, trigger);
        final matches = trigger == relative;
        expect(
          serverHasTaskUpdate(saved, pending, localTimeZoneId: 'UTC'),
          matches,
        );
        expect(
          sameUploadedSchedule(sent, saved, localTimeZoneId: 'UTC'),
          matches,
        );
        expect(retainsCalendarExtras(sent, saved), matches);
      }
    });

    test('periods, extensions and mixed lists require an exact match', () {
      for (final (prefix, first, last) in const [
        (
          'RDATE;VALUE=PERIOD',
          '20261220T090000Z/PT1H',
          '20261226T090000Z/PT1H',
        ),
        ('RDATE;X-KEEP=1', '20261220T090000Z', '20261226T090000Z'),
        (
          'RDATE;VALUE=DATE-TIME;VALUE=DATE-TIME',
          '20261220T090000Z',
          '20261226T090000Z',
        ),
        ('RDATE', '20261220T090000Z', '20261226T090000'),
        ('RDATE', '20261220T090000Z', '20260230T090000Z'),
      ]) {
        final grouped = '$prefix:$first,$last';
        final original = series(draft, grouped);
        final split = series(server, '$prefix:$first\r\n$prefix:$last');
        expect(serverHasTaskUpdate(series(server, grouped), original), isTrue);
        expect(serverHasTaskUpdate(split, original), isFalse, reason: grouped);
        expect(
          retainsCalendarExtras(original, split),
          isFalse,
          reason: grouped,
        );
      }
    });
  });

  test('Batch 6E and Batch 6F verify the H10 start after a rename', () {
    const exclusion = 'EXDATE;VALUE=DATE:20270119\r\n';
    Task series(
      Task task,
      int start, {
      String exceptions = exclusion,
      int count = 2,
    }) {
      final rule = 'FREQ=DAILY;COUNT=$count';
      final summary = task.syncStatus == TaskSyncStatus.synced
          ? 'H10 Renamed'
          : 'H10';
      return task.copyWith(
        title: 'H10 Renamed',
        status: TaskStatus.needsAction,
        clearCompletedAt: true,
        dueAt: DateTime.utc(2027, 1, 21),
        dueIsDateOnly: true,
        recurrenceRule: rule,
        sourceCalendarData: data.replaceFirst(
          'SUMMARY:Example\r\n',
          'SUMMARY:$summary\r\nDTSTART;VALUE=DATE:202701$start\r\n'
              'DUE;VALUE=DATE:20270121\r\nRRULE:$rule\r\n$exceptions',
        ),
      );
    }

    final pending = series(draft, 21);
    final repaired = series(server, 20);
    final reverted = series(server, 21);
    expect(serverHasTaskUpdate(repaired, pending), isTrue);
    expect(serverHasTaskUpdate(reverted, pending), isFalse);
    expect(serverHasTaskUpdate(reverted, series(draft, 20)), isFalse);
    expect(restoresDraftCalendar(reverted, pending), isFalse);
    DateTime? proposedStart(Task remote) => conflictRepeatStart(
      remote.copyWith(
        syncStatus: TaskSyncStatus.syncConflict,
        conflictDraft: pending,
      ),
    );
    expect(proposedStart(reverted), DateTime.utc(2027, 1, 20));
    expect(proposedStart(reverted.copyWith(title: 'Other')), isNull);
    expect(proposedStart(repaired), isNull);
    expect(proposedStart(series(server, 21, count: 3)), isNull);
    expect(
      proposedStart(series(server, 21, exceptions: 'EXDATE;VALUE=DATE:20270120\r\n')),
      isNull,
    );

    // Keeping the draft can restore lost files, but must not overwrite
    // server additions. Only the actual upload must have the repaired date.
    const file = 'ATTACH:https://example.invalid/file\r\n';
    final withFile = series(draft, 21, exceptions: exclusion + file);
    for (final start in [20, 21]) {
      expect(restoresDraftCalendar(series(server, start), withFile), isTrue);
      expect(
        restoresDraftCalendar(series(server, start, exceptions: ''), pending),
        isTrue,
      );
      final modified = series(
        server,
        start,
        exceptions: '${exclusion}X-SERVER:extra\r\n',
      );
      expect(restoresDraftCalendar(modified, withFile), isFalse);
    }
    final typed = series(draft, 20);
    final legacy = typed.copyWith(
      sourceCalendarData: typed.sourceCalendarData!
          .replaceFirst('DTSTART;VALUE=DATE:', 'DTSTART:')
          .replaceFirst('DUE;VALUE=DATE:', 'DUE:'),
    );
    expect(serverHasTaskUpdate(repaired, legacy), isTrue);
    for (final changed in [
      series(server, 18),
      series(server, 20, exceptions: ''),
      series(
        server,
        20,
        exceptions: '${exclusion}EXDATE;VALUE=DATE:20270121\r\n',
      ),
      series(server, 20, exceptions: '${exclusion}DURATION:P1D\r\n'),
      series(server, 20, exceptions: '${exclusion}RRULE:FREQ=DAILY;COUNT=2\r\n'),
      series(server, 20, count: 3),
      repaired.copyWith(
        sourceCalendarData: repaired.sourceCalendarData!.replaceFirst(
          'DTSTART;VALUE=DATE:',
          'DTSTART;VALUE=DATE-TIME:',
        ),
      ),
      repaired.copyWith(
        sourceCalendarData: repaired.sourceCalendarData!.replaceFirst(
          'DUE;VALUE=DATE:',
          'DUE;VALUE=DATE-TIME:',
        ),
      ),
    ]) {
      expect(serverHasTaskUpdate(changed, pending), isFalse);
      expect(retainsCalendarExtras(repaired, changed), isFalse);
    }
  });

  test('a missing start can be recovered but a competing start needs review', () {
    Task starts(Task task, String date) => task.copyWith(
      sourceCalendarData: data.replaceFirst(
        'END:VTODO',
        'DTSTART;VALUE=DATE:$date\r\nEND:VTODO',
      ),
    );
    final pending = starts(draft, '20261224');
    expect(serverHasTaskUpdate(starts(server, '20261224'), pending), isTrue);
    expect(serverHasTaskUpdate(server, pending), isFalse);
    expect(restoresDraftCalendar(server, pending), isTrue);
    final competing = starts(server, '20261225');
    expect(serverHasTaskUpdate(competing, pending), isFalse);
    expect(restoresDraftCalendar(competing, pending), isFalse);
  });

  test('matches refolded files but detects changed or missing copies', () {
    const a = 'ATTACH:https://files.example.test/first\r\n';
    const b = 'ATTACH;VALUE=BINARY;ENCODING=BASE64:AAEC\r\n';
    Task withFiles(Task task, String lines) => task.copyWith(
      sourceCalendarData: data.replaceFirst('END:VTODO', '${lines}END:VTODO'),
    );
    final pending = withFiles(draft, '$a$b$a');
    final refolded = b.replaceFirst('AAEC', 'AA\r\n EC');
    expect(
      serverHasTaskUpdate(withFiles(server, '$refolded$a$a'), pending),
      isTrue,
    );
    final stripped = withFiles(server, '$b$a');
    expect(serverHasTaskUpdate(stripped, pending), isFalse);
    expect(restoresDraftCalendar(stripped, pending), isTrue);
    final changed = withFiles(server, '$a$b${a.replaceFirst('first', 'new')}');
    expect(serverHasTaskUpdate(changed, pending), isFalse);
    expect(restoresDraftCalendar(changed, pending), isFalse);
  });

  test('requires the same resource, operation and all editable fields', () {
    for (final (reason, edit) in [
      ('create', draft.copyWith(syncStatus: TaskSyncStatus.pendingCreate)),
      ('delete', draft.copyWith(syncStatus: TaskSyncStatus.pendingDelete)),
      ('account', draft.copyWith(accountId: 'other')),
      ('move', draft.copyWith(collectionId: 'elsewhere')),
      ('source list', draft.copyWith(remoteCollectionId: 'elsewhere')),
      ('URL', draft.copyWith(remoteUri: server.remoteUri!.resolve('two.ics'))),
      ('UID', draft.copyWith(uid: 'two')),
      ('title', draft.copyWith(title: 'Another')),
      ('notes', draft.copyWith(description: 'A note')),
      ('spacing', draft.copyWith(description: ' ')),
      ('status', draft.copyWith(status: TaskStatus.needsAction)),
      ('due', draft.copyWith(dueAt: now)),
      ('reminder', draft.copyWith(reminderAt: now)),
      ('rule', draft.copyWith(recurrenceRule: 'FREQ=DAILY')),
      ('start', draft.copyWith(repeatStartDate: now)),
      ('priority', draft.copyWith(priority: 1)),
      ('missing source', draft.copyWith(clearSourceCalendarData: true)),
    ]) {
      expect(serverHasTaskUpdate(server, edit), isFalse, reason: reason);
    }
    expect(
      serverHasTaskUpdate(
        server.copyWith(dueAt: now, dueIsDateOnly: true),
        draft.copyWith(dueAt: now),
      ),
      isFalse,
    );
  });

  test('only matching standalone occurrence creates can differ in time', () {
    final due = DateTime.utc(2026, 12, 18, 1);
    final later = now.add(const Duration(seconds: 25));
    final series = server.copyWith(uid: 'series/📚');
    final identity = completedOccurrenceIdentity(series, due);
    final uid = identity.uid;
    Task pending(String id) => Task(
      localId: id.startsWith('orlin-done-')
          ? 'local-account-list-$id'
          : identity.localId,
      uid: id,
      accountId: 'account',
      collectionId: 'list',
      title: 'Example',
      status: TaskStatus.completed,
      createdAt: later,
      updatedAt: later,
      completedAt: later,
      dueAt: due,
      syncStatus: TaskSyncStatus.pendingCreate,
    );
    Task copy(String id) => server.copyWith(
      uid: id,
      remoteUri: server.remoteUri!.resolve(calDavCreateFileName(pending(id))),
      dueAt: due,
      sourceCalendarData: data.replaceFirst(
        'UID:one',
        'UID:$id\r\nCREATED:20261217T000000Z\r\nCOMPLETED:20261217T000000Z\r\n'
            'STATUS:COMPLETED\r\nDUE:20261218T010000Z',
      ),
    );
    final saved = copy(uid);
    final local = pending(uid);
    expect(serverHasTaskUpdate(saved, local), isTrue);
    final legacy = legacyCompletedOccurrenceUid(series.uid, due)!;
    expect(serverHasTaskUpdate(copy(legacy), pending(legacy)), isTrue);
    for (final other in [
      copy(completedOccurrenceIdentity(server, due).uid),
      saved.copyWith(remoteUri: server.remoteUri),
      saved.copyWith(description: 'Edited'),
      saved.copyWith(status: TaskStatus.needsAction, clearCompletedAt: true),
      saved.copyWith(completedAt: later),
      saved.copyWith(clearSourceCalendarData: true),
      for (final extra in [
        'RECURRENCE-ID:20261218T010000Z',
        'STATUS:NEEDS-ACTION',
        'DUE:20261218T020000Z',
        'SUMMARY:Other',
        'END:VTODO\r\nBEGIN:VTODO\r\nUID:$uid',
        'BEGIN:VALARM\r\nTRIGGER:-PT5M\r\nEND:VALARM',
        'RDATE:20261219T010000Z',
      ])
        saved.copyWith(
          sourceCalendarData: saved.sourceCalendarData!.replaceFirst(
            'END:VTODO',
            '$extra\r\nEND:VTODO',
          ),
        ),
    ]) {
      expect(serverHasTaskUpdate(other, local), isFalse);
    }
    for (final invalid in [
      'orlin-done-unrelated@local',
      'orlin-done-${due.microsecondsSinceEpoch}-!@local',
      legacyCompletedOccurrenceUid(series.uid, now)!,
      completedOccurrenceIdentity(series, now).uid,
    ]) {
      expect(serverHasTaskUpdate(copy(invalid), pending(invalid)), isFalse);
    }
  });

  test('a matching deadline does not prove the same series advance', () {
    Task daily(Task task, String day, {String due = '18', String extra = ''}) =>
        task.copyWith(
          status: TaskStatus.needsAction,
          clearCompletedAt: true,
          recurrenceRule: 'FREQ=DAILY',
          dueAt: DateTime.utc(2026, 12, 18),
          dueIsDateOnly: true,
          sourceCalendarData: data.replaceFirst(
            'END:VTODO',
            'DTSTART;VALUE=DATE:202612$day\r\n'
                'DUE;VALUE=DATE:202612$due\r\n'
                'RRULE:FREQ=DAILY\r\n${extra}END:VTODO',
          ),
        );
    final advancing = daily(
      draft,
      '16',
      due: '17',
    ).copyWith(pendingRepeatStart: now);
    expect(serverHasTaskUpdate(daily(server, '17'), advancing), isTrue);
    expect(serverHasTaskUpdate(daily(server, '16'), advancing), isFalse);
    expect(
      serverHasTaskUpdate(
        daily(server, '17', extra: 'EXDATE;VALUE=DATE:20261220\r\n'),
        advancing,
      ),
      isFalse,
    );
  });

  test('master and overrides of the same UID stay distinct', () {
    Task override(Task task, String id) => task.copyWith(
      sourceCalendarData: data.replaceFirst(
        'SUMMARY:',
        'RECURRENCE-ID:$id\r\nSUMMARY:',
      ),
      sourceTodoIndex: 0,
    );
    final first = override(draft, '20261217T100000Z');
    expect(serverHasTaskUpdate(server, first), isFalse);
    expect(
      serverHasTaskUpdate(override(server, '20261218T100000Z'), first),
      isFalse,
    );
    expect(
      serverHasTaskUpdate(override(server, '20261217T100000Z'), first),
      isTrue,
    );
    expect(
      serverHasTaskUpdate(
        server,
        draft.copyWith(sourceCalendarData: 'BEGIN:VTODO'),
      ),
      isFalse,
    );
  });

  test('a matching advance cannot discard a redefined IANA zone', () {
    const zone =
        'BEGIN:VTIMEZONE\r\nTZID:Australia/Sydney\r\nBEGIN:STANDARD\r\n'
        'DTSTART:19700101T000000\r\nTZOFFSETFROM:+1100\r\n'
        'TZOFFSETTO:+1100\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n';
    Task daily(Task task, int day) => task.copyWith(
      status: TaskStatus.needsAction,
      clearCompletedAt: true,
      recurrenceRule: 'FREQ=DAILY',
      dueAt: DateTime.utc(2026, 12, 17, 22),
      sourceCalendarData: data.replaceFirst(
        'END:VTODO',
        'DTSTART;TZID=Australia/Sydney:202612${day}T085900\r\n'
            'DUE;TZID=Australia/Sydney:202612${day}T090000\r\n'
            'RRULE:FREQ=DAILY\r\nEND:VTODO',
      ),
    );
    final previous = daily(draft, 17);
    final advancing = previous.copyWith(
      pendingRepeatStart: DateTime.utc(2026, 12, 17, 21, 59),
      sourceCalendarData: previous.sourceCalendarData!.replaceFirst(
        'BEGIN:VTODO',
        '${zone}BEGIN:VTODO',
      ),
    );
    expect(serverHasTaskUpdate(daily(server, 18), advancing), isFalse);
    final generated = buildVTimezoneLines(
      resolveCalendarZone('Australia/Sydney')!,
      fromYear: 2025,
    ).join('\r\n');
    final named = advancing.copyWith(
      sourceCalendarData: advancing.sourceCalendarData!.replaceFirst(
        zone,
        '$generated\r\n',
      ),
    );
    expect(serverHasTaskUpdate(daily(server, 18), named), isTrue);
  });

  test('H02 only accepts a fixed replacement covering the entire advance', () {
    final generated = buildVTimezoneLines(
      resolveCalendarZone('Australia/Perth')!,
      fromYear: 2025,
    ).join('\r\n');
    const replacement =
        'BEGIN:VTIMEZONE\r\nTZID:Australia/Perth\r\nBEGIN:STANDARD\r\n'
        'DTSTART:20090329T030000\r\nTZNAME:AWST\r\nTZOFFSETFROM:+0900\r\n'
        'TZOFFSETTO:+0800\r\nEND:STANDARD\r\nEND:VTIMEZONE';
    final due = DateTime.utc(2026, 12, 27, 1);
    Task series(Task task, String zone, int day) => task.copyWith(
      status: TaskStatus.needsAction,
      clearCompletedAt: true,
      recurrenceRule: 'FREQ=DAILY',
      dueAt: due,
      reminderAt: due.subtract(const Duration(minutes: 15)),
      sourceCalendarData: data
          .replaceFirst('BEGIN:VTODO', '$zone\r\nBEGIN:VTODO')
          .replaceFirst(
            'END:VTODO',
            'DTSTART;TZID=Australia/Perth:202612${day}T085959\r\n'
                'DUE;TZID=Australia/Perth:202612${day}T090000\r\n'
                'RRULE:FREQ=DAILY\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\n'
                'TRIGGER;RELATED=END:-PT15M\r\nEND:VALARM\r\nEND:VTODO',
          ),
    );
    final advancing = series(
      draft,
      generated,
      26,
    ).copyWith(pendingRepeatStart: due.subtract(const Duration(seconds: 1)));
    final saved = series(server, replacement, 27);
    expect(serverHasTaskUpdate(saved, advancing), isTrue);
    expect(serverHasTaskUpdate(saved, series(draft, generated, 27)), isFalse);
    expect(
      serverHasTaskUpdate(
        saved,
        advancing.copyWith(
          sourceCalendarData: advancing.sourceCalendarData!.replaceFirst(
            'END:STANDARD',
            'X-CUSTOM:keep\r\nEND:STANDARD',
          ),
        ),
      ),
      isFalse,
    );
    for (final zone in [
      replacement.replaceFirst('TO:+0800', 'TO:+0700'),
      replacement.replaceFirst('20090329T030000', '20300101T030000'),
      // This change falls between the alarm and the start.
      replacement.replaceFirst('20090329T030000', '20261227T095000'),
      '$replacement\r\n$replacement',
      replacement.replaceFirst(
        'END:VTIMEZONE',
        'BEGIN:DAYLIGHT\r\nDTSTART:20301006T020000\r\n'
            'TZOFFSETFROM:+0800\r\nTZOFFSETTO:+0900\r\nEND:DAYLIGHT\r\nEND:VTIMEZONE',
      ),
      for (final extra in [
        'RRULE:FREQ=YEARLY',
        'RDATE:20300101T030000',
        'TZOFFSETTO:+0800',
      ])
        replacement.replaceFirst('END:STANDARD', '$extra\r\nEND:STANDARD'),
    ]) {
      expect(
        serverHasTaskUpdate(series(server, zone, 27), advancing),
        isFalse,
        reason: zone,
      );
    }
  });

  test('a nominal day and 24 hours only coincide outside a clock change', () {
    Task series(String offset) => server.copyWith(
      status: TaskStatus.needsAction,
      clearCompletedAt: true,
      recurrenceRule: 'FREQ=DAILY',
      dueAt: DateTime.utc(2026, 12, 17, 22),
      reminderAt: DateTime.utc(2026, 12, 16, 22),
      sourceCalendarData: data.replaceFirst(
        'END:VTODO',
        'DTSTART;TZID=Australia/Sydney:20261218T085900\r\n'
            'DUE;TZID=Australia/Sydney:20261218T090000\r\n'
            'RRULE:FREQ=DAILY\r\nBEGIN:VALARM\r\nACTION:DISPLAY\r\n'
            'TRIGGER;RELATED=END:$offset\r\nEND:VALARM\r\nEND:VTODO',
      ),
    );
    expect(sameUploadedSchedule(series('-P1D'), series('-P1D')), isTrue);
    expect(sameUploadedSchedule(series('-P1D'), series('-PT24H')), isFalse);
    final renamed = series('-P1D')
        .copyWith(syncStatus: TaskSyncStatus.pendingUpdate);
    expect(serverHasTaskUpdate(series('-PT24H'), renamed), isFalse);
    expect(retainsCalendarExtras(renamed, series('-PT24H')), isFalse);
  });
}
