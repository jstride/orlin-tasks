import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_timezone.dart';
import 'package:orlin_tasks/infrastructure/time_zone_database.dart';
import 'package:timezone/timezone.dart' as tz;

/// RFC 5545 / RFC 4791 rules for the VTODO Orlin writes.
void main() {
  setUpAll(ensureTimeZonesInitialized);

  final created = DateTime.utc(2026, 6, 23, 10);

  Future<String> writtenBody(
    Task task, {
    String? localTimeZoneId = 'Australia/Perth',
  }) async {
    late http.Request captured;
    final service = HttpCalDavDiscoveryService(
      client: MockClient((request) async {
        captured = request;
        return http.Response('', 201, headers: {'etag': '"e"'});
      }),
      localTimeZoneId: localTimeZoneId,
    );
    await service.createTask(
      serverUrl: Uri.parse('https://example.com'),
      task: task,
      collection: TaskCollection(
        collectionId: 'c',
        accountId: 'a',
        displayName: 'Tasks',
        collectionUrl: Uri.parse('https://example.com/calendars/demo/tasks/'),
      ),
      username: 'demo',
      password: 'secret',
    );
    return captured.body;
  }

  Task task({
    DateTime? dueAt,
    bool dateOnly = false,
    String? rrule,
    DateTime? reminderAt,
  }) {
    return Task(
      localId: 'l',
      accountId: 'a',
      collectionId: 'c',
      uid: 'uid-1',
      title: 'Compliance',
      status: TaskStatus.needsAction,
      dueAt: dueAt,
      dueIsDateOnly: dateOnly,
      recurrenceRule: rrule,
      reminderAt: reminderAt,
      createdAt: created,
      updatedAt: created,
      syncStatus: TaskSyncStatus.pendingCreate,
    );
  }

  test('a timed due is written in the device zone with its VTIMEZONE', () async {
    // Apple Reminders labels a UTC time "GMT", so a zone is written even for a
    // task that does not repeat.
    final body = await writtenBody(task(dueAt: DateTime.utc(2026, 7, 3, 1)));

    expect(body, contains('DUE;TZID=Australia/Perth:20260703T090000'));
    expect(body, contains('TZID:Australia/Perth'));
    expect(body, contains('BEGIN:VTIMEZONE'));
    expect(body, isNot(contains('DUE:20260703T010000Z')));
  });

  test(
    'a timed due on a UTC device is a UTC instant with no VTIMEZONE',
    () async {
      final body = await writtenBody(
        task(dueAt: DateTime.utc(2026, 7, 3, 1)),
        localTimeZoneId: 'UTC',
      );

      expect(body, contains('DUE:20260703T010000Z'));
      expect(body, isNot(contains('TZID')));
      expect(body, isNot(contains('VTIMEZONE')));
    },
  );

  test('a timed due in a zone with daylight saving keeps local time', () async {
    // 1 July 03:00 UTC is 04:00 in London (BST) and 23:00 the day before in
    // New York (EDT).
    final due = DateTime.utc(2026, 7, 1, 3);
    final london = await writtenBody(
      task(dueAt: due),
      localTimeZoneId: 'Europe/London',
    );
    final newYork = await writtenBody(
      task(dueAt: due),
      localTimeZoneId: 'America/New_York',
    );

    expect(london, contains('DUE;TZID=Europe/London:20260701T040000'));
    expect(newYork, contains('DUE;TZID=America/New_York:20260630T230000'));
  });

  test('a long timed repeat keeps its final day in Sydney winter', () async {
    final body = await writtenBody(
      task(
        dueAt: DateTime.utc(2026, 6, 30, 23),
        rrule: 'FREQ=DAILY;UNTIL=20500731',
      ),
      localTimeZoneId: 'Australia/Sydney',
    );

    expect(body, contains('DUE;TZID=Australia/Sydney:20260701T090000'));
    expect(body, contains('RRULE:FREQ=DAILY;UNTIL=20500731T135959Z'));
    expect(body, contains('RRULE:FREQ=YEARLY;BYMONTH=4;BYDAY=1SU'));
    expect(body, contains('RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=1SU'));
    final zone = SourceCalendarParts.parse(body)
        .resolveZone('Australia/Sydney')!;
    expect(
      calendarInstant(zone, DateTime.utc(2050, 1, 5, 9)),
      DateTime.utc(2050, 1, 4, 22),
    );
    expect(
      calendarInstant(zone, DateTime.utc(2050, 7, 5, 9)),
      DateTime.utc(2050, 7, 4, 23),
    );
  });

  test('a new indefinite repeat after 2037 carries continuing rules', () async {
    final body = await writtenBody(
      task(
        dueAt: DateTime.utc(2040, 7, 1, 8),
        rrule: 'FREQ=DAILY',
        reminderAt: DateTime.utc(2040, 7, 1, 7, 45),
      ),
      localTimeZoneId: 'Europe/London',
    );

    expect(body, contains('DTSTART;TZID=Europe/London:20400701T085959'));
    expect(body, contains('DUE;TZID=Europe/London:20400701T090000'));
    expect(body, contains('RRULE:FREQ=DAILY\r\n'));
    expect(body, contains('TRIGGER;RELATED=END:-PT15M'));
    expect(body, contains('RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU\r\n'));
    expect(body, contains('RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU\r\n'));
    final zone = SourceCalendarParts.parse(body).resolveZone('Europe/London')!;
    expect(
      calendarInstant(zone, DateTime.utc(2100, 1, 1, 9)),
      DateTime.utc(2100, 1, 1, 9),
    );
    expect(
      calendarInstant(zone, DateTime.utc(2100, 7, 1, 9)),
      DateTime.utc(2100, 7, 1, 8),
    );
  });

  test('a date-only due is a DATE value', () async {
    final body = await writtenBody(
      task(dueAt: DateTime.utc(2026, 7, 3), dateOnly: true),
    );

    expect(body, contains('DUE;VALUE=DATE:20260703'));
    expect(body, isNot(contains('TZID')));
  });

  test('every TZID written has a VTIMEZONE in the same object', () async {
    final body = await writtenBody(
      task(dueAt: DateTime.utc(2026, 7, 3, 1), rrule: 'FREQ=DAILY'),
    );

    final zoneIds = RegExp(r'TZID=([^:;\r\n]+)')
        .allMatches(body)
        .map((match) => match.group(1))
        .toSet();
    expect(zoneIds, {'Australia/Perth'});
    for (final id in zoneIds) {
      expect(body, contains('TZID:$id'));
    }
    expect(body, contains('DUE;TZID=Australia/Perth:20260703T090000'));
  });

  test(
    'a repeating task with an unknown device zone falls back to UTC',
    () async {
      // The service cannot name a zone the database does not know, and a TZID
      // without a VTIMEZONE would be invalid, so it writes UTC.
      final body = await writtenBody(
        task(dueAt: DateTime.utc(2026, 7, 3, 1), rrule: 'FREQ=DAILY'),
        localTimeZoneId: 'Not/AZone',
      );

      expect(body, contains('DUE:20260703T010000Z'));
      expect(body, isNot(contains('TZID')));
      expect(body, isNot(contains('VTIMEZONE')));
    },
  );

  test('a repeating task on a UTC device is written in UTC', () async {
    final body = await writtenBody(
      task(dueAt: DateTime.utc(2026, 7, 3, 1), rrule: 'FREQ=DAILY'),
      localTimeZoneId: 'UTC',
    );

    expect(body, contains('DUE:20260703T010000Z'));
    expect(body, isNot(contains('VTIMEZONE')));
  });

  group('reminder triggers (RFC 5545 §3.8.6.3)', () {
    final due = DateTime.utc(2026, 7, 3, 1);

    Future<String> trigger(Task task) async {
      final body = await writtenBody(task);
      expect(body, isNot(contains('TRIGGER;TZID')));
      return RegExp(r'TRIGGER[^\r\n]*').firstMatch(body)!.group(0)!;
    }

    test('a reminder before a timed due is an offset from the due', () async {
      expect(
        await trigger(
          task(
            dueAt: due,
            reminderAt: due.subtract(const Duration(minutes: 30)),
          ),
        ),
        'TRIGGER;RELATED=END:-PT30M',
      );
    });

    test('a reminder at the due time is a zero offset', () async {
      expect(
        await trigger(task(dueAt: due, reminderAt: due)),
        'TRIGGER;RELATED=END:PT0S',
      );
    });

    test('a reminder after the due is a positive offset', () async {
      expect(
        await trigger(
          task(dueAt: due, reminderAt: due.add(const Duration(minutes: 15))),
        ),
        'TRIGGER;RELATED=END:PT15M',
      );
    });

    test('offsets use hours and minutes, never days', () async {
      // A day is a calendar unit; 24 hours is an exact instant, so the
      // reminder the user picked comes back the same across a clock change.
      expect(
        await trigger(
          task(
            dueAt: due,
            reminderAt: due.subtract(const Duration(minutes: 90)),
          ),
        ),
        'TRIGGER;RELATED=END:-PT1H30M',
      );
      expect(
        await trigger(
          task(dueAt: due, reminderAt: due.subtract(const Duration(days: 1))),
        ),
        'TRIGGER;RELATED=END:-PT24H',
      );
    });

    test('offsets with hours and seconds include zero minutes', () async {
      for (final (seconds, expected) in [
        (3605, 'PT1H0M5S'),
        (-3605, '-PT1H0M5S'),
        (5, 'PT5S'),
        (3600, 'PT1H'),
        (0, 'PT0S'),
      ]) {
        final reminder = due.add(Duration(seconds: seconds));
        final body = await writtenBody(task(dueAt: due, reminderAt: reminder));
        expect(body, contains('TRIGGER;RELATED=END:$expected\r\n'));
        expect(
          calDavReminderFromSource(SourceCalendarParts.parse(body)),
          reminder,
        );
      }
    });

    test('an offset can be read back to the same reminder', () async {
      final reminder = due.subtract(const Duration(minutes: 45));
      final body = await writtenBody(task(dueAt: due, reminderAt: reminder));

      expect(hasResolvableCalDavRelativeReminder(body), isTrue);
    });

    test('with no due the trigger is an absolute UTC time', () async {
      expect(
        await trigger(task(reminderAt: DateTime.utc(2026, 7, 3, 0, 30))),
        'TRIGGER;VALUE=DATE-TIME:20260703T003000Z',
      );
    });

    test('with a date-only due the trigger is an absolute UTC time', () async {
      // There is no time of day on the due to measure an offset from.
      expect(
        await trigger(
          task(
            dueAt: DateTime.utc(2026, 7, 3),
            dateOnly: true,
            reminderAt: DateTime.utc(2026, 7, 3, 1),
          ),
        ),
        'TRIGGER;VALUE=DATE-TIME:20260703T010000Z',
      );
    });

    test('a repeating task keeps an offset, in any device zone', () async {
      for (final zone in ['Australia/Perth', 'Europe/London', 'UTC']) {
        final body = await writtenBody(
          task(
            dueAt: due,
            reminderAt: due.subtract(const Duration(minutes: 30)),
            rrule: 'FREQ=DAILY',
          ),
          localTimeZoneId: zone,
        );

        expect(body, contains('TRIGGER;RELATED=END:-PT30M'));
        expect(body, isNot(contains('TRIGGER;TZID')));
      }
    });
  });

  group('updating a task from the server copy', () {
    // The server's copy of a task Orlin edits: another client's properties and
    // alarms must survive, and what Orlin changes must stay valid.
    String serverCopy({
      String properties = '',
      String alarms = '',
      String timezone = '',
    }) =>
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\n$timezone'
        'BEGIN:VTODO\r\nUID:uid-1\r\nSUMMARY:Compliance\r\n$properties'
        '$alarms'
        'END:VTODO\r\nEND:VCALENDAR\r\n';

    Future<String> updatedBody(
      Task task, {
      required String source,
      String? localTimeZoneId = 'Australia/Perth',
    }) async {
      late http.Request captured;
      final service = HttpCalDavDiscoveryService(
        client: MockClient((request) async {
          captured = request;
          return http.Response('', 204, headers: {'etag': '"e2"'});
        }),
        localTimeZoneId: localTimeZoneId,
      );
      await service.updateTask(
        serverUrl: Uri.parse('https://example.com'),
        task: task.copyWith(
          remoteUri: Uri.parse(
            'https://example.com/calendars/demo/t/uid-1.ics',
          ),
          etag: '"e1"',
          sourceCalendarData: source,
          syncStatus: TaskSyncStatus.pendingUpdate,
        ),
        username: 'demo',
        password: 'secret',
      );
      return captured.body;
    }

    List<String> unfolded(String body) =>
        body.replaceAll('\r\n ', '').split('\r\n');

    group('DTSTART beside DUE (RFC 5545 §3.8.2.3)', () {
      test(
        'an all-day start becomes a timed start before a timed due',
        () async {
          // Betterbird: Start = tomorrow, all day. Orlin then sets a timed due.
          final body = await updatedBody(
            task(dueAt: DateTime.utc(2026, 11, 21, 1)),
            source: serverCopy(properties: 'DTSTART;VALUE=DATE:20261121\r\n'),
          );

          expect(body, contains('DUE;TZID=Australia/Perth:20261121T090000'));
          expect(
            body,
            contains('DTSTART;TZID=Australia/Perth:20261121T085959'),
          );
          expect(body, isNot(contains('DTSTART;VALUE=DATE')));
        },
      );

      test('a start date is kept when there is no due date', () async {
        final body = await updatedBody(
          task(),
          source: serverCopy(properties: 'DTSTART;VALUE=DATE:20261121\r\n'),
        );

        expect(body, contains('DTSTART;VALUE=DATE:20261121'));
        expect(body, isNot(contains('DUE')));
      });

      test('an earlier start date of the same kind is kept', () async {
        final body = await updatedBody(
          task(dueAt: DateTime.utc(2026, 11, 25), dateOnly: true),
          source: serverCopy(properties: 'DTSTART;VALUE=DATE:20261121\r\n'),
        );

        expect(body, contains('DTSTART;VALUE=DATE:20261121'));
        expect(body, contains('DUE;VALUE=DATE:20261125'));
      });

      test('a reversed start moves before the new due', () async {
        final body = await updatedBody(
          task(dueAt: DateTime.utc(2026, 11, 19), dateOnly: true),
          source: serverCopy(properties: 'DTSTART;VALUE=DATE:20261121\r\n'),
        );

        expect(body, contains('DTSTART;VALUE=DATE:20261118'));
        expect(body, contains('DUE;VALUE=DATE:20261119'));
        expect(body, isNot(contains('DTSTART;VALUE=DATE:20261121')));
      });

      test('equal dates are separated across a leap day', () async {
        final body = await updatedBody(
          task(
            dueAt: DateTime.utc(2028, 3),
            dateOnly: true,
            rrule: 'FREQ=DAILY',
          ),
          source: serverCopy(properties: 'DTSTART;VALUE=DATE:20280301\r\n'),
        );
        expect(body, contains('DTSTART;VALUE=DATE:20280229\r\n'));
        expect(body, contains('DUE;VALUE=DATE:20280301\r\n'));
      });

      test('a bare start date is explicitly marked DATE on the wire', () async {
        final body = await updatedBody(
          task(dueAt: DateTime.utc(2026, 11, 25), dateOnly: true),
          source: serverCopy(properties: 'DTSTART;X-NOTE=ok:20261121\r\n'),
        );
        expect(body, contains('DTSTART;X-NOTE=ok;VALUE=DATE:20261121\r\n'));
        expect(body, contains('DUE;VALUE=DATE:20261125\r\n'));
      });

      test(
        'a second occurrence of a repeated hour keeps its UTC instant',
        () async {
          final body = await writtenBody(
            task(dueAt: DateTime.utc(2027, 4, 3, 16, 30), rrule: 'FREQ=DAILY'),
            localTimeZoneId: 'Australia/Sydney',
          );
          expect(body, contains('DTSTART:20270403T162959Z\r\n'));
          expect(body, contains('DUE:20270403T163000Z\r\n'));
        },
      );

      test('a valid UTC start keeps its parameters and a UTC due', () async {
        const start = 'DTSTART;X-ORIGINAL=keep:20261121T005959Z\r\n';
        final body = await updatedBody(
          task(dueAt: DateTime.utc(2026, 11, 21, 1), rrule: 'FREQ=DAILY'),
          source: serverCopy(properties: start),
        );
        expect(body, contains(start));
        expect(body, contains('DUE:20261121T010000Z\r\n'));
      });

      test(
        'floating times retain their wall clock and floating UNTIL',
        () async {
          final body = await updatedBody(
            task(
              dueAt: DateTime(2026, 11, 21, 9).toUtc(),
              rrule: 'UNTIL=20261231;FREQ=DAILY',
            ),
            source: serverCopy(
              properties: 'DTSTART:20261121T080000\r\nDUE:20261121T090000\r\n',
            ),
          );
          expect(body, contains('DTSTART:20261121T080000\r\n'));
          expect(body, contains('DUE:20261121T090000\r\n'));
          expect(body, contains('RRULE:FREQ=DAILY;UNTIL=20261231T235959\r\n'));
        },
      );

      test(
        'a later Tokyo clock can still be earlier than a Perth due',
        () async {
          const start = 'DTSTART;TZID=Asia/Tokyo:20261121T093000\r\n';
          final body = await updatedBody(
            task(
              dueAt: DateTime.utc(2026, 11, 21, 1),
              rrule: 'UNTIL=20261231;FREQ=DAILY',
            ),
            source: serverCopy(properties: start),
          );
          expect(body, contains(start));
          expect(body, contains('DUE;TZID=Australia/Perth:20261121T090000'));
          expect(body, contains('RRULE:FREQ=DAILY;UNTIL=20261231T145959Z'));
          expect(body, contains('TZID:Asia/Tokyo\r\n'));
        },
      );

      for (final time in ['010000', '013000']) {
        test('London $time is not strictly before 09:00 Perth', () async {
          final body = await updatedBody(
            task(dueAt: DateTime.utc(2026, 11, 21, 1, 0, 0, 900)),
            source: serverCopy(
              properties: 'DTSTART;TZID=Europe/London:20261121T$time\r\n',
            ),
          );
          expect(
            body,
            contains('DTSTART;TZID=Australia/Perth:20261121T085959'),
          );
          expect(body, contains('DUE;TZID=Australia/Perth:20261121T090000'));
        });
      }

      test('a generated start skips the spring clock gap', () async {
        final body = await writtenBody(
          task(dueAt: DateTime.utc(2026, 3, 29, 1), rrule: 'FREQ=DAILY'),
          localTimeZoneId: 'Europe/London',
        );
        expect(body, contains('DTSTART;TZID=Europe/London:20260329T005959'));
        expect(body, contains('DUE;TZID=Europe/London:20260329T020000'));
      });

      test('DURATION is dropped when a due is written (never both)', () async {
        final withDue = await updatedBody(
          task(dueAt: DateTime.utc(2026, 11, 21, 1)),
          source: serverCopy(
            properties: 'DTSTART:20261121T000000Z\r\nDURATION:PT1H\r\n',
          ),
        );
        final withoutDue = await updatedBody(
          task(),
          source: serverCopy(
            properties: 'DTSTART:20261121T000000Z\r\nDURATION:PT1H\r\n',
          ),
        );

        expect(withDue, isNot(contains('DURATION')));
        expect(withoutDue, contains('DURATION:PT1H'));
      });
    });

    group('repeating tasks (RFC 5545 §3.8.2.4, §3.3.10)', () {
      test(
        'saving Repeat repairs a legacy RRULE with no start or due',
        () async {
          final body = await updatedBody(
            task(rrule: 'FREQ=DAILY')
                .copyWith(repeatStartDate: DateTime.utc(2026, 12, 17)),
            source: serverCopy(properties: 'RRULE:FREQ=DAILY\r\n'),
          );
          expect(body, contains('DTSTART;VALUE=DATE:20261217'));
          expect('RRULE:FREQ=DAILY'.allMatches(body), hasLength(1));
          expect(body, isNot(contains('DUE')));
        },
      );

      for (final (start, until) in [
        (';VALUE=DATE:20261217', '20261231'),
        (':20261217T090000', '20261231T235959'),
        (';TZID=Australia/Perth:20261217T090000', '20261231T155959Z'),
      ]) {
        test('keeps start-only DTSTART$start with a compatible end', () async {
          final body = await updatedBody(
            task(rrule: 'FREQ=DAILY;UNTIL=20261231'),
            source: serverCopy(properties: 'DTSTART$start\r\n'),
            localTimeZoneId: 'UTC',
          );
          expect(body, contains('DTSTART$start\r\n'));
          expect(body, contains('RRULE:FREQ=DAILY;UNTIL=$until\r\n'));
          expect(body, isNot(contains('DUE')));
        });
      }

      test('get a DTSTART, which a repeating component requires', () async {
        final body = await updatedBody(
          task(dueAt: DateTime.utc(2026, 11, 21, 1), rrule: 'FREQ=DAILY'),
          source: serverCopy(),
          localTimeZoneId: 'UTC',
        );

        expect(body, contains('DTSTART:20261121T005959Z'));
        expect(body, contains('DUE:20261121T010000Z'));
        expect(body, contains('RRULE:FREQ=DAILY'));
      });

      test('a date-only repeat gets a DATE start and a DATE UNTIL', () async {
        final body = await updatedBody(
          task(
            dueAt: DateTime.utc(2026, 11, 21),
            dateOnly: true,
            // What the repeat picker writes for "ends on a date".
            rrule: 'FREQ=DAILY;UNTIL=20261231T235959Z',
          ),
          source: serverCopy(),
        );

        expect(body, contains('DTSTART;VALUE=DATE:20261120'));
        expect(body, contains('DUE;VALUE=DATE:20261121'));
        expect(body, contains('RRULE:FREQ=DAILY;UNTIL=20261231'));
        expect(body, isNot(contains('UNTIL=20261231T')));
      });

      test('a timed repeat keeps a UTC UNTIL', () async {
        final body = await updatedBody(
          task(
            dueAt: DateTime.utc(2026, 11, 21, 1),
            rrule: 'FREQ=WEEKLY;BYDAY=MO;UNTIL=20261231T235959Z',
          ),
          source: serverCopy(),
        );

        expect(body, contains('UNTIL=20261231T235959Z'));
      });

      test(
        'a bare-date UNTIL on a timed repeat ends that day in UTC',
        () async {
          final body = await updatedBody(
            task(
              dueAt: DateTime.utc(2026, 11, 21, 1),
              rrule: 'FREQ=DAILY;UNTIL=20261231',
            ),
            source: serverCopy(),
            localTimeZoneId: 'UTC',
          );

          expect(body, contains('UNTIL=20261231T235959Z'));
        },
      );

      test('the last day chosen is the last day in the task zone', () async {
        // Perth is UTC+8: the end of 25 Dec there is 15:59:59 UTC. Writing
        // 23:59:59Z showed the series ending on 26 Dec in other apps.
        final body = await updatedBody(
          task(
            dueAt: DateTime.utc(2026, 11, 26, 1, 40),
            rrule: 'FREQ=WEEKLY;BYDAY=TH;UNTIL=20261225',
          ),
          source: serverCopy(),
        );

        expect(body, contains('DTSTART;TZID=Australia/Perth:20261126T093959'));
        expect(body, contains('UNTIL=20261225T155959Z'));
      });

      test('a bare-date UNTIL on a date-only repeat stays a DATE', () async {
        final body = await updatedBody(
          task(
            dueAt: DateTime.utc(2026, 11, 26),
            dateOnly: true,
            rrule: 'FREQ=WEEKLY;BYDAY=TH;UNTIL=20261225',
          ),
          source: serverCopy(),
        );

        expect(body, contains('DTSTART;VALUE=DATE:20261119'));
        expect(body, contains('UNTIL=20261225'));
        expect(body, isNot(contains('UNTIL=20261225T')));
      });

      test('a DATE start filters clock parts even without UNTIL', () async {
        final body = await updatedBody(
          task(rrule: 'BYHOUR=9;INTERVAL=2;BYSECOND=1;FREQ=DAILY;BYMINUTE=30'),
          source: serverCopy(properties: 'DTSTART;VALUE=DATE:20261217\r\n'),
        );
        expect(body, contains('RRULE:FREQ=DAILY;INTERVAL=2\r\n'));
        expect(body, isNot(contains('BYHOUR')));
      });

      test(
        'a multi-day weekly repeat keeps its selected due weekday',
        () async {
          final body = await writtenBody(
            task(
              dueAt: DateTime.utc(2026, 12, 18),
              dateOnly: true,
              rrule: 'BYDAY=MO,FR;FREQ=WEEKLY;COUNT=4',
            ),
          );
          expect(body, contains('DTSTART;VALUE=DATE:20261211\r\n'));
          expect(body, contains('DUE;VALUE=DATE:20261218\r\n'));
          expect(body, contains('RRULE:FREQ=WEEKLY;BYDAY=MO,FR;COUNT=4\r\n'));
        },
      );

      test(
        'a start-only import stays without a deadline until one is set',
        () async {
          const rule = 'FREQ=WEEKLY;BYDAY=MO,FR';
          const start = 'DTSTART;VALUE=DATE:20261218';
          final source = serverCopy(properties: '$start\r\nRRULE:$rule\r\n');
          final day = DateTime.utc(2026, 12, 18);
          final imported = task(rrule: rule).copyWith(repeatStartDate: day);

          final unchanged = await updatedBody(imported, source: source);
          expect(unchanged, contains(start));
          expect(unchanged, isNot(contains('DUE')));

          final scheduled = await updatedBody(
            imported.copyWith(dueAt: day, dueIsDateOnly: true),
            source: source,
          );
          expect(scheduled, contains('DTSTART;VALUE=DATE:20261211\r\n'));
          expect(scheduled, contains('DUE;VALUE=DATE:20261218\r\n'));
          expect(scheduled, contains('RRULE:$rule\r\n'));
        },
      );

      test(
        'a later explicit deadline preserves a compatible imported start',
        () async {
          const start = 'DTSTART;VALUE=DATE;X-KEEP=yes:20261214';
          final body = await updatedBody(
            task(
              dueAt: DateTime.utc(2026, 12, 18),
              dateOnly: true,
              rrule: 'FREQ=WEEKLY;BYDAY=MO,FR',
            ),
            source: serverCopy(
              properties: '$start\r\nRRULE:FREQ=WEEKLY;BYDAY=MO\r\n',
            ),
          );
          expect(body, contains(start));
          expect(body, contains('DUE;VALUE=DATE:20261218\r\n'));
        },
      );

      test('edited weekdays replace an incompatible generated start', () async {
        final body = await updatedBody(
          task(
            dueAt: DateTime.utc(2026, 12, 18),
            dateOnly: true,
            rrule: 'FREQ=WEEKLY;BYDAY=MO,FR',
          ),
          source: serverCopy(
            properties:
                'DTSTART;VALUE=DATE:20261217\r\n'
                'DUE;VALUE=DATE:20261218\r\n'
                'RRULE:FREQ=WEEKLY;BYDAY=TH\r\n',
          ),
        );
        expect(body, contains('DTSTART;VALUE=DATE:20261211\r\n'));
        expect(body, contains('DUE;VALUE=DATE:20261218\r\n'));
        expect(body, contains('RRULE:FREQ=WEEKLY;BYDAY=MO,FR\r\n'));
      });

      test(
        'reordering weekdays alone leaves an imported start intact',
        () async {
          const start = 'DTSTART;VALUE=DATE:20261217';
          final body = await updatedBody(
            task(
              dueAt: DateTime.utc(2026, 12, 18),
              dateOnly: true,
              rrule: 'FREQ=WEEKLY;BYDAY=MO,FR',
            ),
            source: serverCopy(
              properties:
                  '$start\r\n'
                  'DUE;VALUE=DATE:20261218\r\n'
                  'RRULE:BYDAY=FR,MO;FREQ=WEEKLY\r\n',
            ),
          );
          expect(body, contains(start));
        },
      );

      test("the server's VTIMEZONE is kept and not duplicated", () async {
        const zone =
            'BEGIN:VTIMEZONE\r\nTZID:Australia/Perth\r\nBEGIN:STANDARD\r\n'
            'TZOFFSETFROM:+0800\r\nTZOFFSETTO:+0800\r\nTZNAME:GMT+8\r\n'
            'DTSTART:19700101T000000\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n';
        final body = await updatedBody(
          task(dueAt: DateTime.utc(2026, 11, 21, 2), rrule: 'FREQ=DAILY'),
          source: serverCopy(
            timezone: zone,
            properties: 'DTSTART;TZID=Australia/Perth:20261121T090000\r\n',
          ),
        );

        expect('BEGIN:VTIMEZONE'.allMatches(body), hasLength(1));
        expect(body, contains('DTSTART;TZID=Australia/Perth:20261121T090000'));
        expect(body, contains('DUE;TZID=Australia/Perth:20261121T100000'));
      });
    });

    group('alarms (RFC 5545 §3.6.6)', () {
      const relative =
          'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Other\r\n'
          'TRIGGER;RELATED=END:-PT30M\r\nEND:VALARM\r\n';
      const absolute =
          'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Mine\r\n'
          'TRIGGER;VALUE=DATE-TIME:20261120T090000Z\r\nEND:VALARM\r\n';

      test("another client's alarms survive an unrelated edit", () async {
        final body = await updatedBody(
          task(
            dueAt: DateTime.utc(2026, 11, 20, 10),
            reminderAt: DateTime.utc(2026, 11, 20, 9),
          ),
          source: serverCopy(
            properties: 'DUE:20261120T100000Z\r\n',
            alarms: '$relative$absolute',
          ),
        );

        expect(body, contains('TRIGGER;RELATED=END:-PT30M'));
        expect(body, contains('TRIGGER;VALUE=DATE-TIME:20261120T090000Z'));
        expect('BEGIN:VALARM'.allMatches(body), hasLength(2));
      });

      test('changing the reminder replaces only the one Orlin shows', () async {
        final body = await updatedBody(
          task(
            dueAt: DateTime.utc(2026, 11, 20, 10),
            reminderAt: DateTime.utc(2026, 11, 20, 8),
          ),
          source: serverCopy(
            properties: 'DUE:20261120T100000Z\r\n',
            alarms: '$relative$absolute',
          ),
        );

        expect(body, contains('TRIGGER;RELATED=END:-PT30M'));
        // Two hours before the 10:00 due; the old 09:00 alarm is gone.
        expect(body, contains('TRIGGER;RELATED=END:-PT2H'));
        expect(body, isNot(contains('20261120T090000Z')));
        expect('BEGIN:VALARM'.allMatches(body), hasLength(2));
      });

      test('clearing the reminder removes only that alarm', () async {
        final body = await updatedBody(
          task(dueAt: DateTime.utc(2026, 11, 20, 10)),
          source: serverCopy(
            properties: 'DUE:20261120T100000Z\r\n',
            alarms: '$relative$absolute',
          ),
        );

        expect(body, contains('TRIGGER;RELATED=END:-PT30M'));
        expect('BEGIN:VALARM'.allMatches(body), hasLength(1));
      });

      test(
        'an alarm trigger with a TZID written earlier is repaired to UTC',
        () async {
          const legacy =
              'BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Old\r\n'
              'TRIGGER;TZID=Australia/Perth;VALUE=DATE-TIME:20261120T170000\r\n'
              'END:VALARM\r\n';
          final body = await updatedBody(
            task(
              dueAt: DateTime.utc(2026, 11, 20, 10),
              reminderAt: DateTime.utc(2026, 11, 20, 9),
            ),
            source: serverCopy(
              properties: 'DUE:20261120T100000Z\r\n',
              alarms: legacy,
            ),
          );

          expect(body, contains('TRIGGER;VALUE=DATE-TIME:20261120T090000Z'));
          expect(body, isNot(contains('TRIGGER;TZID')));
        },
      );

      test('a new reminder is added beside existing alarms', () async {
        final body = await updatedBody(
          task(
            dueAt: DateTime.utc(2026, 11, 20, 10),
            reminderAt: DateTime.utc(2026, 11, 20, 9),
          ),
          source: serverCopy(
            properties: 'DUE:20261120T100000Z\r\n',
            alarms: 'BEGIN:VALARM\r\nACTION:AUDIO\r\nEND:VALARM\r\n',
          ),
        );

        expect('BEGIN:VALARM'.allMatches(body), hasLength(2));
        expect(body, contains('TRIGGER;RELATED=END:-PT1H'));
        expect(body, contains('ACTION:AUDIO'));
      });
    });

    test('a long title with emoji folds on whole characters', () async {
      final title = '🧴 Multi-vitamin ${'🙂' * 60} é' * 2;
      final body = await updatedBody(
        task().copyWith(title: title),
        source: serverCopy(),
      );

      for (final line in body.split('\r\n')) {
        expect(utf8.encode(line).length, lessThanOrEqualTo(75), reason: line);
      }
      expect(utf8.decode(utf8.encode(body)), body);
      expect(body.contains('�'), isFalse);
      final summary = unfolded(body)
          .firstWhere((l) => l.startsWith('SUMMARY:'));
      expect(summary, 'SUMMARY:$title');
    });
  });

  group('content-line folding', () {
    test('leaves a short line alone', () {
      expect(foldContentLine('SUMMARY:Short'), 'SUMMARY:Short');
    });

    test('never exceeds 75 octets and unfolds to the original', () {
      final line = 'SUMMARY:${'ábc🙂' * 40}';
      final folded = foldContentLine(line);

      for (final physical in folded.split('\r\n')) {
        expect(utf8.encode(physical).length, lessThanOrEqualTo(75));
      }
      expect(unfoldContentLines(folded).single, line);
    });
  });
  group('VTIMEZONE', () {
    test('a zone with no daylight saving is one fixed observance', () {
      final lines = buildVTimezoneLines(
        tz.getLocation('Australia/Perth'),
        fromYear: 2025,
      );

      expect(lines.first, 'BEGIN:VTIMEZONE');
      expect(lines[1], 'TZID:Australia/Perth');
      expect(lines.last, 'END:VTIMEZONE');
      expect(lines.where((l) => l == 'BEGIN:STANDARD'), hasLength(1));
      expect(lines.where((l) => l == 'BEGIN:DAYLIGHT'), isEmpty);
      expect(lines, contains('TZOFFSETFROM:+0800'));
      expect(lines, contains('TZOFFSETTO:+0800'));
    });

    test('a daylight-saving zone lists real transitions', () {
      final lines = buildVTimezoneLines(
        tz.getLocation('Europe/London'),
        fromYear: 2026,
        toYear: 2027,
      );

      // 2026 and 2027 each have a spring-forward and a fall-back.
      expect(lines.where((l) => l == 'BEGIN:DAYLIGHT'), hasLength(2));
      expect(lines.where((l) => l == 'BEGIN:STANDARD').length, greaterThan(2));
      // Spring forward 2026-03-29 01:00 UTC: wall clock 01:00 GMT -> 02:00 BST.
      final daylight = lines.indexOf('BEGIN:DAYLIGHT');
      expect(lines[daylight + 1], 'DTSTART:20260329T010000');
      expect(lines[daylight + 2], 'TZOFFSETFROM:+0000');
      expect(lines[daylight + 3], 'TZOFFSETTO:+0100');
    });

    test('every observance has the properties RFC 5545 requires', () {
      final lines = buildVTimezoneLines(
        tz.getLocation('America/New_York'),
        fromYear: 2026,
      );

      var open = 0;
      var properties = <String>{};
      for (final line in lines) {
        if (line == 'BEGIN:STANDARD' || line == 'BEGIN:DAYLIGHT') {
          open++;
          properties = {};
        } else if (line == 'END:STANDARD' || line == 'END:DAYLIGHT') {
          expect(
            properties,
            containsAll(['DTSTART', 'TZOFFSETFROM', 'TZOFFSETTO']),
          );
        } else if (open > 0) {
          properties.add(line.split(':').first);
        }
      }
      expect(open, greaterThan(0));
      expect(lines, contains('TZOFFSETTO:-0500'));
      expect(lines, contains('TZOFFSETTO:-0400'));
    });
  });
}
