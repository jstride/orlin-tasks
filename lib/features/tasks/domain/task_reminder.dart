/// Reminder rules that depend only on times — no UI, no storage.
///
/// A task's reminder is stored as one absolute instant (an iCalendar VALARM
/// with an absolute TRIGGER), but people think of it as "15 minutes before it's
/// due". The helpers here translate between the two, and keep the reminder in
/// step when the due date moves.
library;

/// The lead times offered when choosing a reminder relative to the due time.
const List<Duration> reminderLeadPresets = [
  Duration.zero,
  Duration(minutes: 5),
  Duration(minutes: 15),
  Duration(minutes: 30),
  Duration(hours: 1),
  Duration(hours: 2),
  Duration(hours: 12),
  Duration(days: 1),
  Duration(days: 2),
  Duration(days: 7),
];

/// How long before [dueAt] the reminder fires, or null when it is not "before
/// the due time" (no reminder, no due date, or the reminder is after it).
Duration? reminderLead({
  required DateTime? reminderAt,
  required DateTime? dueAt,
}) {
  if (reminderAt == null || dueAt == null || reminderAt.isAfter(dueAt)) {
    return null;
  }
  return dueAt.difference(reminderAt);
}

/// A plain-language label for [lead] ("At due time", "15 minutes before",
/// "1 week before"), or null when it is not a tidy amount — callers then show
/// the reminder's own date and time instead.
String? reminderLeadLabel(Duration lead) {
  if (lead.isNegative ||
      lead.inMicroseconds % Duration.microsecondsPerMinute != 0) {
    return null;
  }
  if (lead == Duration.zero) {
    return 'At due time';
  }
  String plural(int count, String unit) =>
      '$count $unit${count == 1 ? '' : 's'} before';
  if (lead < const Duration(hours: 1)) {
    return plural(lead.inMinutes, 'minute');
  }
  if (lead < const Duration(days: 1)) {
    return lead.inMinutes % 60 == 0 ? plural(lead.inHours, 'hour') : null;
  }
  if (lead.inMinutes % Duration.minutesPerDay != 0) {
    return null;
  }
  final days = lead.inDays;
  if (days % 7 == 0) {
    return plural(days ~/ 7, 'week');
  }
  return plural(days, 'day');
}

/// Where a reminder should be after the due date moves from [oldDueAt] to
/// [newDueAt].
///
/// A reminder at or before the old due time is read as "N before it" and keeps
/// its lead: it moves by the same amount as the due date. A reminder *after* the
/// due time (or any reminder when there is no old / new due date) is a time the
/// person picked on its own, so it stays put.
///
/// When either due date has no time of day (a date-only due), the lead has no
/// meaning, so the reminder follows the due **day** instead and keeps its own
/// time of day.
///
/// [toDisplay] converts an instant to the zone the person sees. [oldDueIsDateOnly]
/// and [newDueIsDateOnly] say whether each due value is a calendar day without a
/// time; a date-only value is passed as midnight of its day in that zone.
DateTime? reminderAfterDueChange({
  required DateTime? reminderAt,
  required DateTime? oldDueAt,
  required DateTime? newDueAt,
  required DateTime Function(DateTime value) toDisplay,
  required bool oldDueIsDateOnly,
  required bool newDueIsDateOnly,
}) {
  if (reminderAt == null ||
      oldDueAt == null ||
      newDueAt == null ||
      oldDueAt == newDueAt) {
    return reminderAt;
  }

  if (!oldDueIsDateOnly && !newDueIsDateOnly) {
    if (reminderAt.isAfter(oldDueAt)) {
      return reminderAt;
    }
    return reminderAt.add(newDueAt.difference(oldDueAt));
  }

  final reminderDisplay = toDisplay(reminderAt);
  final reminderDay = _dayOf(reminderDisplay);
  final oldDay = _dayOf(toDisplay(oldDueAt));
  if (reminderDay.isAfter(oldDay)) {
    return reminderAt;
  }
  final newDay = _dayOf(toDisplay(newDueAt));
  final dayShift = newDay.difference(oldDay).inDays;
  final movedDay = DateTime.utc(
    reminderDay.year,
    reminderDay.month,
    reminderDay.day + dayShift,
  );
  final moved = reminderDisplay.isUtc
      ? DateTime.utc(
          movedDay.year,
          movedDay.month,
          movedDay.day,
          reminderDisplay.hour,
          reminderDisplay.minute,
        )
      : DateTime(
          movedDay.year,
          movedDay.month,
          movedDay.day,
          reminderDisplay.hour,
          reminderDisplay.minute,
        );
  // Hand back the same kind of value (UTC or local) that came in.
  return reminderAt.isUtc ? moved.toUtc() : moved;
}

/// Midnight of [value]'s calendar day, as a UTC value so day differences are
/// whole days regardless of daylight-saving changes.
DateTime _dayOf(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);
