import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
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
