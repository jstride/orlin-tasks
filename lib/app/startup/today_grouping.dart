import 'package:orlin_tasks/features/tasks/domain/task.dart';

/// The groups Today shows, in display order.
///
/// `later` only exists before the morning cut-off: until 12:00 the afternoon
/// and evening bands are one "Later" group (so the screen needs at most four
/// columns); from 12:00 they split into `afternoon` and `evening`.
enum TodayGroup {
  overdue,
  morning,
  later,
  afternoon,
  evening,
  anytime,
  completed,
}

/// The hour at which the morning band ends (and, from then on, Later splits
/// into Afternoon and Evening).
const int todayMorningCutoffHour = 12;
const int todayEveningStartHour = 18;

TodayGroup todayGroupForTask({
  required Task task,
  required DateTime now,
  required DateTime Function(DateTime value) displayDateTime,
  required bool Function(DateTime dueAt) isDateOnlyDue,
  required bool Function(DateTime dueAt, DateTime now) isOverdue,
}) {
  if (task.isCompleted) {
    return TodayGroup.completed;
  }

  final dueAt = task.dueAt;
  if (dueAt == null) {
    return TodayGroup.anytime;
  }
  if (isOverdue(dueAt, now)) {
    return TodayGroup.overdue;
  }
  if (isDateOnlyDue(dueAt)) {
    return TodayGroup.anytime;
  }

  final hour = displayDateTime(dueAt).hour;
  if (hour < todayMorningCutoffHour) {
    return TodayGroup.morning;
  }
  // Before the cut-off the rest of the day is one Later group.
  if (displayDateTime(now).hour < todayMorningCutoffHour) {
    return TodayGroup.later;
  }
  if (hour < todayEveningStartHour) {
    return TodayGroup.afternoon;
  }
  return TodayGroup.evening;
}

int compareTodayGroupTasks(
  Task left,
  Task right, {
  required TodayGroup group,
  required bool Function(DateTime dueAt) isDateOnlyDue,
}) {
  if (group == TodayGroup.anytime) {
    return _compareCreationOrder(left, right);
  }

  final leftDueAt = left.dueAt;
  final rightDueAt = right.dueAt;
  final leftHasTime = leftDueAt != null && !isDateOnlyDue(leftDueAt);
  final rightHasTime = rightDueAt != null && !isDateOnlyDue(rightDueAt);
  if (!leftHasTime && !rightHasTime) {
    return _compareCreationOrder(left, right);
  }
  if (!leftHasTime) {
    return 1;
  }
  if (!rightHasTime) {
    return -1;
  }

  final dueComparison = leftDueAt.compareTo(rightDueAt);
  if (dueComparison != 0) {
    return dueComparison;
  }
  final manualOrderComparison = _compareManualOrder(left, right);
  return manualOrderComparison != 0
      ? manualOrderComparison
      : _compareTitleThenCreationOrder(left, right);
}

int _compareManualOrder(Task left, Task right) {
  final leftOrder = left.manualOrder;
  final rightOrder = right.manualOrder;
  if (leftOrder == null && rightOrder == null) return 0;
  if (leftOrder == null) return 1;
  if (rightOrder == null) return -1;
  return leftOrder.compareTo(rightOrder);
}

int _compareTitleThenCreationOrder(Task left, Task right) {
  final titleComparison = left.title.toLowerCase().compareTo(
    right.title.toLowerCase(),
  );
  return titleComparison != 0
      ? titleComparison
      : _compareCreationOrder(left, right);
}

int _compareCreationOrder(Task left, Task right) {
  final createdComparison = left.createdAt.compareTo(right.createdAt);
  if (createdComparison != 0) {
    return createdComparison;
  }
  return left.localId.compareTo(right.localId);
}
