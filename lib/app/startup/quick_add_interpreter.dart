import 'package:orlin_tasks/app/settings/date_time_preferences.dart';
import 'package:orlin_tasks/features/tasks/domain/quick_add_parser.dart';

/// What the quick-add row hands over when Enter is pressed.
typedef QuickAddSubmission = ({String title, DateTime? dueAt});

/// How a piece of quick-add text reads: the title and due date it would save.
final class QuickAddReading {
  const QuickAddReading({required this.title, this.dueAt, this.dueLabel});

  final String title;

  /// The due date to save, as stored on a task.
  final DateTime? dueAt;

  /// Set only when the due date was read from the typed text (never for the
  /// implicit "today" on the Today view). It is what the preview chip shows.
  final String? dueLabel;

  QuickAddSubmission get submission => (title: title, dueAt: dueAt);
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
  required QuickAddTime tonight,
  required bool defaultsToToday,
  DateTime Function() now = DateTime.now,
}) {
  return (text, {readDue = true}) {
    final displayNow = formatter.displayDateTime(now());
    if (readDue) {
      final parse = parseQuickAdd(text, now: displayNow, tonight: tonight);
      final due = parse.due;
      if (due != null) {
        final stored = due.toStored();
        return QuickAddReading(
          title: parse.title,
          dueAt: stored,
          dueLabel: due.hasTime
              ? formatter.formatHumanDateTime(stored, relativeTo: displayNow)
              : formatter.formatHumanDate(stored, relativeTo: displayNow),
        );
      }
    }
    return QuickAddReading(
      title: text.trim(),
      dueAt: defaultsToToday
          ? DateTime.utc(displayNow.year, displayNow.month, displayNow.day)
          : null,
    );
  };
}
