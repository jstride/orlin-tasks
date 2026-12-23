import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/completed_occurrence_uid.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_identity.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_resource_id.dart';

void main() {
  final day = DateTime.utc(2026, 12, 18);
  final draft = Task(
    accountId: 'private-account',
    collectionId: 'one',
    localId: newTaskLocalId(),
    uid: newTaskUid(),
    title: 'Personal notes',
    status: TaskStatus.needsAction,
    createdAt: day,
    updatedAt: day,
    syncStatus: TaskSyncStatus.pendingCreate,
  );

  test('the create filename depends only on the independent draft key', () {
    final name = calDavCreateFileName(draft);
    expect(name, matches(RegExp(r'^[0-9a-f]{64}\.ics$')));
    expect(name, isNot(contains(draft.uid.replaceAll('-', ''))));
    expect(draft.localId, isNot(contains(draft.uid)));
    expect(
      calDavCreateFileName(
        draft.copyWith(
          title: 'Changed',
          collectionId: 'two',
          uid: '📚/name@example.test?x#y',
        ),
      ),
      name,
    );
    expect(
      calDavCreateFileName(draft.copyWith(localId: newTaskLocalId())),
      isNot(name),
    );
  });

  test('upgrades must keep existing retry addresses and history UIDs', () {
    final queued = draft.copyWith(
      localId: 'draft-b0c87cba-d401-4752-8189-a8ce44fa96cc',
      uid: 'sample-series',
    );
    expect(
      calDavCreateFileName(queued),
      '841d3df731d65d1a215f90b1745083171b77844ae604ec481be58610f1e55f81.ics',
    );
    final id = completedOccurrenceIdentity(queued, day);
    expect(
      id.uid,
      '7db50584452c10bf9b6ac71bfe6096730203cb49a7a6793c482ea9a6abf7ef32',
    );
    expect(
      calDavCreateFileName(queued.copyWith(localId: id.localId, uid: id.uid)),
      'aec7b23d54207f84f24202c834663657f357e077342e164c0a315a52a19640c0.ics',
    );
  });

  test('old queued creates retry the original escaped address', () {
    final old = draft.copyWith(
      localId: 'local-private-account-1234567890',
      uid: 'old/name@example.test',
    );
    expect(calDavCreateFileName(old), 'old%2Fname%40example.test.ics');
    final legacy = legacyCompletedOccurrenceUid(old.uid, day)!;
    final history = old.copyWith(
      uid: legacy,
      localId: 'local-private-account-one-$legacy',
      collectionId: 'two',
    );
    expect(calDavCreateFileName(history), '${Uri.encodeComponent(legacy)}.ics');
  });

  test('history agrees across devices without embedding the series UID', () {
    final series = draft.copyWith(uid: 'private/${'📚' * 200}@example.test');
    final other = series.copyWith(accountId: 'other', collectionId: 'two');
    Task history(Task task, DateTime due) {
      final id = completedOccurrenceIdentity(task, due);
      return task.copyWith(localId: id.localId, uid: id.uid, dueAt: due);
    }

    final first = history(series, day);
    final second = history(other, day);
    final next = history(series, day.add(const Duration(days: 1)));
    final name = calDavCreateFileName(first);
    expect(first.uid, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(name, matches(RegExp(r'^[0-9a-f]{64}\.ics$')));
    expect(name, isNot(contains(first.uid)));
    expect(first.localId, isNot(second.localId));
    expect(first.uid, second.uid);
    expect(name, calDavCreateFileName(second));
    expect(next.uid, isNot(first.uid));
    expect(calDavCreateFileName(next), isNot(name));
    expect(isHistoryDraft(first), isTrue);
    expect(isHistoryDraft(first.copyWith(dueAt: next.dueAt)), isFalse);
    expect(legacyCompletedOccurrenceUid(series.uid, day), isNull);
  });
}
