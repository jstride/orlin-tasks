import 'package:orlin_tasks/app/settings/date_time_preferences.dart';
import 'package:orlin_tasks/features/tasks/domain/quick_add_parser.dart';

/// What the quick-add row hands over when Enter is pressed.
///
/// [dueIsDateOnly] says whether [dueAt] is a calendar day (no time of day)
/// rather than an instant; see `Task.dueIsDateOnly`.
typedef QuickAddSubmission = ({
  String title,
  DateTime? dueAt,
  bool dueIsDateOnly,
});

/// How a piece of quick-add text reads: the title and due date it would save.
final class QuickAddReading {
  const QuickAddReading({
    required this.title,
    this.dueAt,
    this.dueIsDateOnly = false,
    this.dueLabel,
  });

  final String title;

  /// The due date to save, as stored on a task.
  final DateTime? dueAt;

  /// Whether [dueAt] is a calendar day rather than an instant.
  final bool dueIsDateOnly;

  /// Set only when the due date was read from the typed text (never for the
  /// implicit "today" on the Today view). It is what the preview chip shows.
  final String? dueLabel;

  QuickAddSubmission get submission =>
      (title: title, dueAt: dueAt, dueIsDateOnly: dueIsDateOnly);
}

/// Reads quick-add text. Pass `readDue: false` to keep the text exactly as the
/// title (the person dismissed the preview).
typedef QuickAddInterpreter = QuickAddReading Function(
  String text, {
  bool readDue,
});

/// Builds the interpreter for the current view.
///
/// [defaultsToToday] is the Today view: with no date typed, the task is due
/// today (date-only), as it was before dates could be typed.
QuickAddInterpreter buildQuickAddInterpreter({
  required AppDateTimeFormatter formatter,
  required QuickAddTimes times,
  required bool defaultsToToday,
  DateTime Function() now = DateTime.now,
}) {
  return (text, {readDue = true}) {
    final displayNow = formatter.displayDateTime(now());
    if (readDue) {
      final parse = parseQuickAdd(text, now: displayNow, times: times);
      final due = parse.due;
      if (due != null) {
        final stored = due.toStored();
        final shown = formatter.dueInstant(stored, dateOnly: !due.hasTime);
        return QuickAddReading(
          title: parse.title,
          dueAt: stored,
          dueIsDateOnly: !due.hasTime,
          dueLabel: due.hasTime
              ? formatter.formatHumanDateTime(shown, relativeTo: displayNow)
              : formatter.formatHumanDate(shown, relativeTo: displayNow),
        );
      }
    }
    return QuickAddReading(
      title: text.trim(),
      dueAt: defaultsToToday
          ? DateTime.utc(displayNow.year, displayNow.month, displayNow.day)
          : null,
      dueIsDateOnly: defaultsToToday,
    );
  };
}
