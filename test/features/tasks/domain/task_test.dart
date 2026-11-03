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
}
