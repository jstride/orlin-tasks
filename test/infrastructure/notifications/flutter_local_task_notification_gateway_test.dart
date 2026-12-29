import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_reminder.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/caldav/device_time_zone.dart';
import 'package:orlin_tasks/infrastructure/caldav/icalendar_rules.dart';
import 'package:orlin_tasks/infrastructure/notifications/flutter_local_task_notification_gateway.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    FlutterLocalNotificationsPlatform.instance =
        IOSFlutterLocalNotificationsPlugin();
  });
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');

  for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    group(platform.name, () {
      late FlutterLocalNotificationsPlatform previous;
      late FlutterLocalTaskNotificationGateway gateway;
      late List<MethodCall> calls;
      Object? initializationError;
      Object? permissionError;
      bool? granted;
      bool hangInitialization = false;
      Completer<bool>? pendingPermission;

      setUp(() {
        previous = FlutterLocalNotificationsPlatform.instance;
        debugDefaultTargetPlatformOverride = platform;
        FlutterLocalNotificationsPlatform.instance =
            platform == TargetPlatform.iOS
            ? IOSFlutterLocalNotificationsPlugin()
            : MacOSFlutterLocalNotificationsPlugin();
        gateway = FlutterLocalTaskNotificationGateway();
        calls = [];
        initializationError = null;
        permissionError = null;
        granted = true;
        hangInitialization = false;
        pendingPermission = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              switch (call.method) {
                case 'initialize':
                  if (initializationError != null) throw initializationError!;
                  if (hangInitialization) return Completer<bool>().future;
                  return false; // Native Apple result when permissions are deferred.
                case 'getNotificationAppLaunchDetails':
                  return {'notificationLaunchedApp': false};
                case 'requestPermissions':
                  if (permissionError != null) throw permissionError!;
                  if (pendingPermission != null) {
                    return pendingPermission!.future;
                  }
                  return granted;
                default:
                  return null;
              }
            });
      });

      tearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        FlutterLocalNotificationsPlatform.instance = previous;
        debugDefaultTargetPlatformOverride = null;
      });

      test('preparation accepts false without requesting permission', () async {
        expect(await gateway.prepareForReminders(), isA<Success<void>>());
        final arguments = calls.first.arguments as Map<Object?, Object?>;
        expect(arguments['requestAlertPermission'], false);
        expect(arguments['requestSoundPermission'], false);
        expect(arguments['requestBadgePermission'], false);
        expect(
          calls.where((call) => call.method == 'requestPermissions'),
          isEmpty,
        );
      });

      test('explicit request follows deferred initialization', () async {
        expect(await gateway.requestPermissionIfNeeded(), isA<Success<void>>());
        final request = calls.singleWhere(
          (call) => call.method == 'requestPermissions',
        );
        final arguments = request.arguments as Map<Object?, Object?>;
        expect(arguments['alert'], true);
        expect(arguments['sound'], true);
        expect(arguments['badge'], false);
      });

      test(
        'G06 keeps the lead and sends both UTC times to the plugin',
        () async {
          // The plugin checks the actual clock before dispatching a schedule.
          final now = DateTime.now().toUtc();
          final year = now.year + 1;
          for (final (key, expectedZone) in [
            (null, 'Etc/GMT-8'),
            ('W. Australia Standard Time', 'Australia/Perth'),
          ]) {
            final zone = inferTimeZoneId(
              now: now,
              zoneName: 'GMT+8',
              windowsKey: key,
              offsetAt: (_) => const Duration(hours: 8),
            );
            expect(zone, expectedZone);
            final source = SourceCalendarParts.parse('''
BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VTODO
UID:g06
SUMMARY:G06 renamed
DTSTART;TZID=$zone:${year}0115T085959
DUE;TZID=$zone:${year}0115T090000
RRULE:FREQ=DAILY
BEGIN:VALARM
ACTION:DISPLAY
DESCRIPTION:Reminder
TRIGGER;RELATED=END:-PT15M
END:VALARM
END:VTODO
END:VCALENDAR
''');
            final task = Task(
              localId: 'g06',
              accountId: 'test',
              collectionId: 'list',
              uid: 'g06',
              title: 'G06 renamed',
              status: TaskStatus.needsAction,
              syncStatus: TaskSyncStatus.synced,
              createdAt: now,
              updatedAt: now,
              dueAt: calDavDueFromSource(source),
              reminderAt: calDavReminderFromSource(source),
              recurrenceRule: 'FREQ=DAILY',
            );
            final lead = reminderLead(
              dueAt: task.dueAt,
              reminderAt: task.reminderAt,
            );
            expect(reminderLeadLabel(lead!), '15 minutes before');
            calls.clear();
            final requests = const TaskNotificationRules().requestsForTask(
              task: task,
              now: now,
            );
            for (final request in requests) {
              expect(await gateway.schedule(request), isA<Success<void>>());
            }
            final alarms = [
              for (final call in calls)
                if (call.method == 'zonedSchedule')
                  call.arguments as Map<Object?, Object?>,
            ];
            expect(
              alarms.map((a) => a['timeZoneName']),
              everyElement(anyOf('UTC', 'Etc/UTC')),
            );
            expect(alarms.map((a) => a['scheduledDateTime']), [
              '$year-01-15T00:45:00',
              '$year-01-15T01:00:00',
            ]);
            expect(alarms.map((a) => a['body']), ['Task reminder', 'Task due']);
          }
        },
      );

      test(
        'rechecks denial and recovers after system permission changes',
        () async {
          granted = false;
          expect(
            await gateway.requestPermissionIfNeeded(),
            isA<Failure<void>>(),
          );
          expect(
            await gateway.requestPermissionIfNeeded(),
            isA<Failure<void>>(),
          );
          granted = true;
          expect(
            await gateway.requestPermissionIfNeeded(),
            isA<Success<void>>(),
          );
          granted = false;
          expect(
            await gateway.requestPermissionIfNeeded(),
            isA<Failure<void>>(),
          );
          expect(
            calls.where((call) => call.method == 'initialize'),
            hasLength(1),
          );
          expect(
            calls.where((call) => call.method == 'requestPermissions'),
            hasLength(4),
          );
        },
      );

      test('null permission result fails', () async {
        granted = null;
        expect(await gateway.requestPermissionIfNeeded(), isA<Failure<void>>());
      });

      test('initialization exception fails and can be retried', () async {
        initializationError = PlatformException(code: 'unavailable');
        expect(await gateway.prepareForReminders(), isA<Failure<void>>());
        initializationError = null;
        expect(await gateway.prepareForReminders(), isA<Success<void>>());
      });

      test('missing native implementation fails and can be retried', () async {
        initializationError = MissingPluginException();
        expect(await gateway.prepareForReminders(), isA<Failure<void>>());
        initializationError = null;
        expect(await gateway.requestPermissionIfNeeded(), isA<Success<void>>());
      });

      test('missing platform implementation fails', () async {
        FlutterLocalNotificationsPlatform.instance =
            AndroidFlutterLocalNotificationsPlugin();
        expect(await gateway.prepareForReminders(), isA<Failure<void>>());
      });

      test('permission exception fails and can be retried', () async {
        permissionError = PlatformException(code: 'unavailable');
        expect(await gateway.requestPermissionIfNeeded(), isA<Failure<void>>());
        permissionError = null;
        expect(await gateway.requestPermissionIfNeeded(), isA<Success<void>>());
      });

      testWidgets('initialization timeout fails and can be retried', (
        tester,
      ) async {
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        hangInitialization = true;
        final result = gateway.prepareForReminders();
        await tester.pump();
        await tester.pump(const Duration(seconds: 6));
        expect(await result, isA<Failure<void>>());
        hangInitialization = false;
        expect(await gateway.prepareForReminders(), isA<Success<void>>());
      });

      for (final accepted in [true, false]) {
        testWidgets('waits for delayed permission response ($accepted)', (
          tester,
        ) async {
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          await gateway.prepareForReminders();
          pendingPermission = Completer<bool>();
          var completed = false;
          final result = gateway.requestPermissionIfNeeded();
          result.then((_) => completed = true);
          final concurrent = gateway.requestPermissionIfNeeded();
          expect(identical(result, concurrent), isTrue);
          await tester.pump();
          await tester.pump(const Duration(minutes: 2));
          expect(completed, isFalse);
          expect(
            calls.where((call) => call.method == 'requestPermissions'),
            hasLength(1),
          );
          pendingPermission!.complete(accepted);
          await tester.pump();
          expect(
            await result,
            accepted ? isA<Success<void>>() : isA<Failure<void>>(),
          );
          pendingPermission = null;
          expect(
            await gateway.requestPermissionIfNeeded(),
            isA<Success<void>>(),
          );
        });
      }
    });
  }
}
