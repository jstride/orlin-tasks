import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/core/result/result.dart';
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
