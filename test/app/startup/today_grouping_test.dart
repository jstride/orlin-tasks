import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/startup/today_grouping.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';

void main() {
  final now = DateTime(2026, 7, 16, 11, 30);

  test('alphabetical ignores case and breaks ties by creation and ID', () {
    final tasks = [
      createTask(id: 'a', title: 'Zulu', createdAt: DateTime(2025)),
      createTask(id: 'b', title: 'apple'),
      createTask(id: 'c', title: 'APPLE'),
      createTask(id: 'd', title: 'Apple', createdAt: DateTime(2026)),
    ]..sort(compareTasksAlphabetically);
    expect(tasks.map((task) => task.localId), ['d', 'b', 'c', 'a']);

    tasks.sort(compareTasksByDateCreated);
    expect(tasks.map((task) => task.localId), ['a', 'd', 'c', 'b']);
  });

  test('classifies Today tasks by status then due time', () {
    expect(
      groupFor(dueAt: now.subtract(const Duration(minutes: 1))),
      TodayGroup.overdue,
    );
    expect(groupFor(dueAt: DateTime(2026, 7, 16, 11, 59)), TodayGroup.morning);
    // Before the 12:00 cut-off the afternoon and evening bands are one group.
    expect(groupFor(dueAt: DateTime(2026, 7, 16, 12)), TodayGroup.later);
    expect(groupFor(dueAt: DateTime(2026, 7, 16, 17, 59)), TodayGroup.later);
    expect(groupFor(dueAt: DateTime(2026, 7, 16, 18)), TodayGroup.later);
    expect(groupFor(dueAt: DateTime(2026, 7, 16, 23, 30)), TodayGroup.later);
    expect(groupFor(), TodayGroup.anytime);
    expect(
      groupFor(dueAt: DateTime(2026, 7, 16), dateOnly: true),
      TodayGroup.anytime,
    );
    expect(
      groupFor(dueAt: DateTime(2026, 7, 15), dateOnly: true),
      TodayGroup.overdue,
    );
    expect(groupFor(completed: true), TodayGroup.completed);
  });

  test('the flag, not midnight, decides whether a due has a time', () {
    // A timed due at 00:00 (8am in Perth is midnight UTC) is a time of day.
    expect(groupFor(dueAt: DateTime(2026, 7, 17)), TodayGroup.morning);
    // The same clock value flagged as a date is Anytime.
    expect(
      groupFor(dueAt: DateTime(2026, 7, 17), dateOnly: true),
      TodayGroup.anytime,
    );
  });

  test(
    'Later splits into Afternoon and Evening once the cut-off has passed',
    () {
      // From 12:00 the morning band is over (anything left in it is overdue),
      // and the rest of the day is Afternoon (to 18:00) and Evening.
      final noon = DateTime(2026, 7, 16, 12);
      final afternoon = DateTime(2026, 7, 16, 14, 30);
      expect(
        classify(createTask(dueAt: DateTime(2026, 7, 16, 12, 30)), now: noon),
        TodayGroup.afternoon,
      );
      expect(
        classify(createTask(dueAt: DateTime(2026, 7, 16, 15)), now: afternoon),
        TodayGroup.afternoon,
      );
      expect(
        classify(
          createTask(dueAt: DateTime(2026, 7, 16, 17, 59)),
          now: afternoon,
        ),
        TodayGroup.afternoon,
      );
      expect(
        classify(createTask(dueAt: DateTime(2026, 7, 16, 18)), now: afternoon),
        TodayGroup.evening,
      );
      expect(
        classify(createTask(dueAt: DateTime(2026, 7, 16, 9)), now: afternoon),
        TodayGroup.overdue,
      );
      // One minute before the cut-off it is still Later; at 12:00 it splits.
      final task = createTask(dueAt: DateTime(2026, 7, 16, 19));
      expect(
        classify(task, now: DateTime(2026, 7, 16, 11, 59)),
        TodayGroup.later,
      );
      expect(classify(task, now: noon), TodayGroup.evening);
    },
  );

  test('moves a task from its time bucket to overdue when now passes due', () {
    final task = createTask(dueAt: DateTime(2026, 7, 16, 11, 31));

    expect(classify(task, now: now), TodayGroup.morning);
    expect(
      classify(task, now: DateTime(2026, 7, 16, 11, 32)),
      TodayGroup.overdue,
    );
  });

  test('sorts timed tasks by due time and Anytime by creation order', () {
    final laterCreated = createTask(
      id: 'later-created',
      dueAt: DateTime(2026, 7, 16, 9),
      createdAt: DateTime(2026, 7, 16, 9),
    );
    final earlierDue = createTask(
      id: 'earlier-due',
      dueAt: DateTime(2026, 7, 16, 8),
      createdAt: DateTime(2026, 7, 16, 10),
    );
    final timed = [laterCreated, earlierDue]
      ..sort(
        (left, right) =>
            compareTodayGroupTasks(left, right, group: TodayGroup.morning),
      );
    expect(timed.map((task) => task.localId), ['earlier-due', 'later-created']);

    final anytime = [earlierDue, laterCreated]
      ..sort(
        (left, right) =>
            compareTodayGroupTasks(left, right, group: TodayGroup.anytime),
      );
    expect(anytime.map((task) => task.localId), [
      'later-created',
      'earlier-due',
    ]);
  });

  test('sorts equal due times by manual order then title', () {
    final tasks =
        [
          createTask(
            id: 'alpha',
            title: 'Alpha',
            dueAt: DateTime(2026, 7, 16, 13),
            manualOrder: 2,
          ),
          createTask(
            id: 'beta',
            title: 'Beta',
            dueAt: DateTime(2026, 7, 16, 13),
            manualOrder: 1,
          ),
          createTask(
            id: 'charlie',
            title: 'Charlie',
            dueAt: DateTime(2026, 7, 16, 13),
          ),
        ]..sort(
          (left, right) =>
              compareTodayGroupTasks(left, right, group: TodayGroup.afternoon),
        );

    expect(tasks.map((task) => task.localId), ['beta', 'alpha', 'charlie']);
  });
}

TodayGroup groupFor({
  DateTime? dueAt,
  bool completed = false,
  bool dateOnly = false,
}) {
  return classify(
    createTask(dueAt: dueAt, completed: completed, dateOnly: dateOnly),
    now: DateTime(2026, 7, 16, 11, 30),
  );
}

TodayGroup classify(Task task, {required DateTime now}) {
  return todayGroupForTask(
    task: task,
    now: now,
    displayDateTime: (value) => value,
    isOverdue: (candidate, value) {
      final dueAt = candidate.dueAt!;
      return candidate.dueIsDateOnly
          ? DateTime(
              dueAt.year,
              dueAt.month,
              dueAt.day,
            ).isBefore(DateTime(value.year, value.month, value.day))
          : dueAt.isBefore(value);
    },
  );
}

Task createTask({
  String id = 'task',
  DateTime? dueAt,
  DateTime? createdAt,
  bool completed = false,
  bool dateOnly = false,
  String? title,
  int? manualOrder,
}) {
  final timestamp = createdAt ?? DateTime(2026, 7, 16, 8);
  return Task(
    localId: id,
    accountId: 'account',
    collectionId: 'collection',
    uid: '$id@example.com',
    title: title ?? id,
    status: completed ? TaskStatus.completed : TaskStatus.needsAction,
    dueAt: dueAt,
    dueIsDateOnly: dateOnly,
    createdAt: timestamp,
    updatedAt: timestamp,
    syncStatus: TaskSyncStatus.synced,
    manualOrder: manualOrder,
  );
}
