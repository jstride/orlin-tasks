import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/features/tasks/domain/task_reminder.dart';

void main() {
  DateTime display(DateTime value) => value; // tests run in one zone
  bool dateOnly(DateTime value) =>
      value.hour == 0 && value.minute == 0 && value.second == 0;

  DateTime? follow({DateTime? reminder, DateTime? oldDue, DateTime? newDue}) =>
      reminderAfterDueChange(
        reminderAt: reminder,
        oldDueAt: oldDue,
        newDueAt: newDue,
        toDisplay: display,
        oldDueIsDateOnly: oldDue != null && dateOnly(oldDue),
        newDueIsDateOnly: newDue != null && dateOnly(newDue),
      );

  group('reminderLead', () {
    test('is the gap before the due time', () {
      expect(
        reminderLead(
          reminderAt: DateTime(2026, 10, 20, 12, 45),
          dueAt: DateTime(2026, 10, 20, 13),
        ),
        const Duration(minutes: 15),
      );
      expect(
        reminderLead(
          reminderAt: DateTime(2026, 10, 20, 13),
          dueAt: DateTime(2026, 10, 20, 13),
        ),
        Duration.zero,
      );
    });

    test('is null with no reminder, no due date, or a reminder after it', () {
      final due = DateTime(2026, 10, 20, 13);
      expect(reminderLead(reminderAt: null, dueAt: due), isNull);
      expect(reminderLead(reminderAt: due, dueAt: null), isNull);
      expect(
        reminderLead(
          reminderAt: due.add(const Duration(minutes: 1)),
          dueAt: due,
        ),
        isNull,
      );
    });
  });

  group('reminderLeadLabel', () {
    test('words every preset', () {
      expect(reminderLeadPresets.map(reminderLeadLabel), [
        'At due time',
        '5 minutes before',
        '15 minutes before',
        '30 minutes before',
        '1 hour before',
        '2 hours before',
        '12 hours before',
        '1 day before',
        '2 days before',
        '1 week before',
      ]);
    });

    test('has no label for an untidy gap, so callers show the real time', () {
      expect(reminderLeadLabel(const Duration(minutes: 90)), isNull);
      expect(reminderLeadLabel(const Duration(hours: 123)), isNull);
      expect(reminderLeadLabel(const Duration(seconds: 30)), isNull);
      expect(reminderLeadLabel(const Duration(milliseconds: 500)), isNull);
      expect(reminderLeadLabel(const Duration(hours: 1, seconds: 30)), isNull);
      expect(reminderLeadLabel(const Duration(days: 7, seconds: 1)), isNull);
      expect(reminderLeadLabel(const Duration(minutes: -5)), isNull);
    });

    test('words longer gaps in days and weeks', () {
      expect(reminderLeadLabel(const Duration(days: 3)), '3 days before');
      expect(reminderLeadLabel(const Duration(days: 14)), '2 weeks before');
    });
  });

  group('reminderAfterDueChange', () {
    final oldDue = DateTime(2026, 10, 15, 13);
    final newDue = DateTime(2026, 10, 20, 13);

    test(
      'moves a "before due" reminder with the due date, keeping its lead',
      () {
        expect(
          follow(
            reminder: DateTime(2026, 10, 15, 12, 45),
            oldDue: oldDue,
            newDue: newDue,
          ),
          DateTime(2026, 10, 20, 12, 45),
        );
      },
    );

    test('keeps the lead when the due time of day changes too', () {
      expect(
        follow(
          reminder: DateTime(2026, 10, 15, 12), // 1 hour before
          oldDue: oldDue,
          newDue: DateTime(2026, 10, 15, 17),
        ),
        DateTime(2026, 10, 15, 16),
      );
    });

    test('moves an at-due-time reminder with the due time', () {
      expect(follow(reminder: oldDue, oldDue: oldDue, newDue: newDue), newDue);
    });

    test('leaves a reminder that was after the due time alone', () {
      final after = DateTime(2026, 10, 16, 9);
      expect(follow(reminder: after, oldDue: oldDue, newDue: newDue), after);
    });

    test('leaves everything alone with no reminder or no due date', () {
      expect(follow(reminder: null, oldDue: oldDue, newDue: newDue), isNull);
      final reminder = DateTime(2026, 10, 15, 12);
      expect(
        follow(reminder: reminder, oldDue: null, newDue: newDue),
        reminder,
      );
      expect(
        follow(reminder: reminder, oldDue: oldDue, newDue: null),
        reminder,
      );
      expect(
        follow(reminder: reminder, oldDue: oldDue, newDue: oldDue),
        reminder,
      );
    });

    test(
      'follows the due day, keeping the time of day, for a date-only due',
      () {
        final dateOnlyOld = DateTime(2026, 10, 15); // no time of day
        expect(
          follow(
            reminder: DateTime(2026, 10, 15, 9, 30),
            oldDue: dateOnlyOld,
            newDue: DateTime(2026, 10, 20),
          ),
          DateTime(2026, 10, 20, 9, 30),
        );
        // A reminder the day before moves by the same number of days.
        expect(
          follow(
            reminder: DateTime(2026, 10, 14, 18),
            oldDue: dateOnlyOld,
            newDue: DateTime(2026, 10, 20),
          ),
          DateTime(2026, 10, 19, 18),
        );
      },
    );

    test('follows the day when a timed due becomes date-only, and back', () {
      expect(
        follow(
          reminder: DateTime(2026, 10, 15, 12, 45),
          oldDue: oldDue,
          newDue: DateTime(2026, 10, 20),
        ),
        DateTime(2026, 10, 20, 12, 45),
      );
      expect(
        follow(
          reminder: DateTime(2026, 10, 15, 9),
          oldDue: DateTime(2026, 10, 15),
          newDue: newDue,
        ),
        DateTime(2026, 10, 20, 9),
      );
    });

    test('does not move a date-only reminder set after the due day', () {
      final after = DateTime(2026, 10, 17, 9);
      expect(
        follow(
          reminder: after,
          oldDue: DateTime(2026, 10, 15),
          newDue: DateTime(2026, 10, 20),
        ),
        after,
      );
    });
  });
}
