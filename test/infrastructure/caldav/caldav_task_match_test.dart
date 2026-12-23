import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/completed_occurrence_uid.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_task_match.dart';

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
}
