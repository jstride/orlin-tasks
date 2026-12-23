import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';

/// Distinguish an absent STATUS from an unknown value when deciding whether
/// it is safe to project a recurring task. RFC 10051 §11.2 adds two states.
TaskStatus? calendarTaskStatus(String? value) => switch (value?.toUpperCase()) {
  null || 'NEEDS-ACTION' => TaskStatus.needsAction,
  'IN-PROCESS' => TaskStatus.inProcess,
  'COMPLETED' => TaskStatus.completed,
  'CANCELLED' => TaskStatus.cancelled,
  'PENDING' => TaskStatus.pending,
  'FAILED' => TaskStatus.failed,
  _ => null,
};

String calendarStatusValue(TaskStatus status) => switch (status) {
  TaskStatus.needsAction => 'NEEDS-ACTION',
  TaskStatus.inProcess => 'IN-PROCESS',
  TaskStatus.completed => 'COMPLETED',
  TaskStatus.cancelled => 'CANCELLED',
  TaskStatus.pending => 'PENDING',
  TaskStatus.failed => 'FAILED',
};

/// Older caches stored both RFC 10051 states as needsAction. Only recover
/// them from a unique STATUS on the exact VTODO that supplied the row.
TaskStatus? legacyCalendarStatus(String data, String uid, int? index) {
  try {
    final source = SourceCalendarParts.parse(data, todoIndex: index);
    if (index == null &&
        (source.todosBefore.isNotEmpty || source.todosAfter.isNotEmpty)) {
      return null;
    }
    final fields = source.properties
        .map(parseContentLine)
        .whereType<ICalContentLine>();
    String? unique(String name) =>
        fields.where((field) => field.name == name).singleOrNull?.value;
    if (unique('UID') != uid) return null;
    final status = calendarTaskStatus(unique('STATUS'));
    return status == TaskStatus.pending || status == TaskStatus.failed
        ? status
        : null;
  } on FormatException {
    return null;
  }
}
