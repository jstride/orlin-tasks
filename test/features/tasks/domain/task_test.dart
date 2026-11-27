import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';

void main() {
  test('completed task reports completion state', () {
    final now = DateTime.utc(2026, 1, 1);
    final task = Task(
      localId: 'local-1',
      accountId: 'account-1',
      collectionId: 'collection-1',
      uid: 'uid-1',
      title: 'Review sync model',
      status: TaskStatus.completed,
      completedAt: now,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );

    expect(task.isCompleted, isTrue);
  });

  test('copyWith keeps remote identity and updates sync status', () {
    final now = DateTime.utc(2026, 1, 1);
    final task = Task(
      localId: 'local-1',
      accountId: 'account-1',
      collectionId: 'collection-1',
      remoteUri: Uri.parse('https://example.com/tasks/uid-1.ics'),
      uid: 'uid-1',
      etag: '"abc"',
      title: 'Review sync model',
      status: TaskStatus.needsAction,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );

    final updated = task.copyWith(
      title: 'Review sync queue model',
      syncStatus: TaskSyncStatus.pendingUpdate,
    );

    expect(updated.title, 'Review sync queue model');
    expect(updated.remoteUri, task.remoteUri);
    expect(updated.etag, task.etag);
    expect(updated.syncStatus, TaskSyncStatus.pendingUpdate);
  });

  group('due date-only flag', () {
    final now = DateTime.utc(2026, 1, 1);
    Task base({DateTime? dueAt, bool dateOnly = false}) => Task(
      localId: 'local-1',
      accountId: 'account-1',
      collectionId: 'collection-1',
      uid: 'uid-1',
      title: 'Pay rent',
      status: TaskStatus.needsAction,
      dueAt: dueAt,
      dueIsDateOnly: dateOnly,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.synced,
    );

    test('is timed by default', () {
      expect(base(dueAt: DateTime.utc(2026, 7, 3)).dueIsDateOnly, isFalse);
    });

    test('is kept when other fields change', () {
      final task = base(dueAt: DateTime.utc(2026, 7, 3), dateOnly: true);
      expect(task.copyWith(title: 'Pay rent today').dueIsDateOnly, isTrue);
    });

    test('a new due value is timed unless the caller says it is a date', () {
      final task = base(dueAt: DateTime.utc(2026, 7, 3), dateOnly: true);
      final moved = task.copyWith(dueAt: DateTime.utc(2026, 7, 4, 9));
      expect(moved.dueIsDateOnly, isFalse);
      final movedDay = task.copyWith(
        dueAt: DateTime.utc(2026, 7, 4),
        dueIsDateOnly: true,
      );
      expect(movedDay.dueIsDateOnly, isTrue);
    });

    test('clearing the due date clears the flag', () {
      final task = base(dueAt: DateTime.utc(2026, 7, 3), dateOnly: true);
      final cleared = task.copyWith(clearDueAt: true);
      expect(cleared.dueAt, isNull);
      expect(cleared.dueIsDateOnly, isFalse);
    });
  });
}
