import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:orlin_tasks/app/brand/orlin_brand.dart';
import 'package:orlin_tasks/app/orlin_app.dart';
import 'package:orlin_tasks/app/settings/calendar_color_preferences.dart';
import 'package:orlin_tasks/app/settings/date_time_preferences.dart';
import 'package:orlin_tasks/app/settings/notification_preferences.dart';
import 'package:orlin_tasks/app/settings/task_creation_preferences.dart';
import 'package:orlin_tasks/app/settings/today_view_preferences.dart';
import 'package:orlin_tasks/app/startup/quick_add_due_chip.dart';
import 'package:orlin_tasks/app/startup/startup_content.dart';
import 'package:orlin_tasks/app/startup/startup_screen.dart';
import 'package:orlin_tasks/app/theme/app_theme.dart';
import 'package:orlin_tasks/app/theme/theme_mode_controller.dart';
import 'package:orlin_tasks/core/app_info/app_version.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/core/time/clock.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_controller.dart';
import 'package:orlin_tasks/features/account_setup/data/sqlite_account_repository.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/data/sqlite_task_repository.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/caldav_identity_repair.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';
import 'package:logging/logging.dart';

final _taskUuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

void main() {
  test('segmented buttons keep the Material 3 outline in every state', () {
    final colorScheme = OrlinTheme.dark.colorScheme;
    final segmentedButtonStyle = OrlinTheme.dark.segmentedButtonTheme.style!;

    expect(
      segmentedButtonStyle.side?.resolve({}),
      BorderSide(color: colorScheme.outline),
    );
    expect(
      segmentedButtonStyle.side?.resolve({WidgetState.selected}),
      BorderSide(color: colorScheme.outline),
    );
  });

  test('switches use Material 3 defaults for geometry and off outline', () {
    for (final theme in [OrlinTheme.light, OrlinTheme.dark]) {
      expect(theme.switchTheme.thumbColor, isNull);
      expect(theme.switchTheme.trackColor, isNull);
      expect(theme.switchTheme.trackOutlineColor, isNull);
      expect(theme.switchTheme.thumbIcon, isNull);
    }
  });

  testWidgets('startup loading frame uses the dark launch surface', (
    tester,
  ) async {
    final accountsCompleter = Completer<Result<List<CalDavAccount>>>();
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configuredAccountsProvider.overrideWith((ref) {
            return accountsCompleter.future;
          }),
        ],
        child: const OrlinApp(),
      ),
    );

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));

    expect(scaffold.backgroundColor, OrlinTheme.dark.colorScheme.surface);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('an unsafe cache merge does not prompt for a new account', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            throw const CalDavCacheConflict();
          }),
        ],
        child: const OrlinApp(),
      ),
    );
    await tester.pump();

    expect(find.textContaining('Both copies are still'), findsOneWidget);
    expect(find.byType(OnboardingScreen), findsNothing);
  });

  testWidgets('app preserves the system regional locale', (tester) async {
    final accountsCompleter = Completer<Result<List<CalDavAccount>>>();
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'AU')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configuredAccountsProvider.overrideWith((ref) {
            return accountsCompleter.future;
          }),
        ],
        child: const OrlinApp(),
      ),
    );

    final context = tester.element(find.byType(Scaffold));
    expect(Localizations.localeOf(context), const Locale('en', 'AU'));
    expect(MaterialLocalizations.of(context).firstDayOfWeekIndex, 1);
  });

  testWidgets('renders onboarding and opens account setup', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          configuredAccountsProvider.overrideWith((ref) async {
            return const Success([]);
          }),
        ],
        child: const OrlinApp(),
      ),
    );

    await tester.pump();

    final wordmarkFinder = find.byKey(const Key('onboarding-wordmark'));
    expect(wordmarkFinder, findsOneWidget);
    // Painted from the brand geometry: no bitmap and no font.
    expect(
      find.descendant(of: wordmarkFinder, matching: find.byType(Image)),
      findsNothing,
    );
    expect(
      tester
          .widget<CustomPaint>(
            find.descendant(
              of: wordmarkFinder,
              matching: find.byType(CustomPaint),
            ),
          )
          .painter,
      isA<OrlinWordmarkPainter>().having(
        (painter) => painter.alignContentStart,
        'ring starts on the text column edge',
        isTrue,
      ),
    );
    final wordmarkBounds = tester.getSize(wordmarkFinder);
    expect(wordmarkBounds.width, 230);
    expect(wordmarkBounds.height, closeTo(61.33, 0.01));

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(wordmarkFinder, findsOneWidget);
    expect(find.text('Connect your account'), findsOneWidget);
    expect(
      find.text('Your tasks, synced. Open standards, privacy first.'),
      findsOneWidget,
    );
    expect(
      find.text('Works with Fastmail, Nextcloud, iCloud and more.'),
      findsOneWidget,
    );

    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('orlin-wordmark')));
    expect(pubspec, isNot(contains('- assets/fonts/\n')));
    expect(pubspec, contains('family: OrlinRoboto'));
    expect(pubspec, contains('asset: assets/fonts/Roboto-Regular.ttf'));
    expect(pubspec, contains('asset: assets/fonts/Roboto-Medium.ttf'));
    expect(pubspec, contains('family: OrlinRobotoFlex'));
    expect(pubspec, contains('asset: assets/fonts/RobotoFlex-Regular.ttf'));
    expect(pubspec, isNot(contains('RobotoFlex-Variable.ttf')));
    // The wordmark bitmaps are retired; the SVG outline is the source.
    for (final retired in [
      'assets/branding/orlin-wordmark-light.png',
      'assets/branding/orlin-wordmark.png',
      'assets/branding/2.0x/orlin-wordmark.png',
      'assets/branding/3.0x/orlin-wordmark.png',
    ]) {
      expect(File(retired).existsSync(), isFalse, reason: retired);
    }
    expect(File('assets/branding/orlin-wordmark.svg').existsSync(), isTrue);

    final buttonContext = tester.element(find.byType(FilledButton));
    final filledButtonStyle = Theme.of(buttonContext).filledButtonTheme.style;
    expect(
      filledButtonStyle?.backgroundColor?.resolve({}),
      Theme.of(buttonContext).colorScheme.primary,
    );
    expect(
      filledButtonStyle?.foregroundColor?.resolve({}),
      Theme.of(buttonContext).colorScheme.onPrimary,
    );

    await tester.ensureVisible(find.text('Connect your account'));
    await tester.tap(find.text('Connect your account'));
    await tester.pumpAndSettle();

    expect(find.text('Add a CalDAV server'), findsOneWidget);
    expect(find.text('Server URL'), findsOneWidget);
    expect(find.text('Email or username'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
  });

  testWidgets('onboarding wordmark is visible in dark system mode', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          configuredAccountsProvider.overrideWith((ref) async {
            return const Success([]);
          }),
        ],
        child: const OrlinApp(),
      ),
    );

    await tester.pumpAndSettle();

    final wordmarkFinder = find.byKey(const Key('onboarding-wordmark'));
    expect(wordmarkFinder, findsOneWidget);

    // Dark mode keeps the two-tone ring (the old bitmap was flattened to one
    // colour); the letters are onSurface.
    final wordmarkPainter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: wordmarkFinder,
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as OrlinWordmarkPainter;
    expect(wordmarkPainter.textColor, OrlinTheme.dark.colorScheme.onSurface);
    expect(
      wordmarkPainter.outerRingColor,
      OrlinTheme.dark.colorScheme.secondaryContainer,
    );
    expect(wordmarkPainter.innerRingColor, OrlinTheme.dark.colorScheme.primary);
  });

  testWidgets('renders onboarding on compact widths without hiding content', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          configuredAccountsProvider.overrideWith((ref) async {
            return const Success([]);
          }),
        ],
        child: const OrlinApp(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.byKey(const Key('onboarding-wordmark')), findsOneWidget);
    expect(find.text('Connect your account'), findsOneWidget);
    expect(find.text('Two-way sync with any CalDAV server'), findsOneWidget);
    expect(find.byKey(const Key('onboarding-illustration-card')), findsNothing);

    final wordmarkTop = tester
        .getTopLeft(find.byKey(const Key('onboarding-wordmark')))
        .dy;
    expect(wordmarkTop, greaterThanOrEqualTo(48));
    expect(wordmarkTop, lessThan(140));
  });

  testWidgets('renders onboarding as two-pane at the medium breakpoint', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          configuredAccountsProvider.overrideWith((ref) async {
            return const Success([]);
          }),
        ],
        child: const OrlinApp(),
      ),
    );

    await tester.pumpAndSettle();

    final illustrationCard = find.byKey(
      const Key('onboarding-illustration-card'),
    );
    final illustrationBounds = tester.getRect(illustrationCard);
    expect(illustrationBounds.left, greaterThanOrEqualTo(0));
    expect(illustrationBounds.right, lessThanOrEqualTo(900));

    final cardDecoration =
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: illustrationCard,
                        matching: find.byType(DecoratedBox),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;
    expect(cardDecoration.borderRadius, BorderRadius.circular(OrlinRadii.xl));
    // Cards carry no border (DESIGN.md); the fill alone separates the card.
    expect(cardDecoration.border, isNull);
  });

  testWidgets('renders onboarding balanced on tall desktop windows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1695, 1323);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          configuredAccountsProvider.overrideWith((ref) async {
            return const Success([]);
          }),
        ],
        child: const OrlinApp(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.byKey(const Key('onboarding-wordmark')), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == 'SvgPicture',
      ),
      findsNothing,
    );

    final wordmarkTop = tester
        .getTopLeft(find.byKey(const Key('onboarding-wordmark')))
        .dy;
    expect(wordmarkTop, greaterThan(300));

    final illustrationBounds = tester.getRect(
      find.byKey(const Key('onboarding-illustration-card')),
    );
    expect(illustrationBounds.left, greaterThanOrEqualTo(0));
    expect(illustrationBounds.right, lessThanOrEqualTo(1695));

    final contentCenterY = tester
        .getRect(find.text('Connect your account'))
        .center
        .dy;
    expect(
      (contentCenterY - illustrationBounds.center.dy).abs(),
      lessThan(220),
    );
  });

  testWidgets('startup opens cached home when account metadata exists', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final accounts = [account];
    final notificationGateway = _RecordingNotificationGateway();
    final syncService = _SuccessfulTaskSyncService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          configuredAccountsProvider.overrideWith((ref) async {
            return Success(accounts);
          }),
          cachedAccountsHomeDataProvider(accounts).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-1',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-1@example.com',
                  title: 'Loaded from cache',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(2026, 6, 23, 9),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
          taskNotificationServiceProvider.overrideWithValue(
            TaskNotificationService(
              gateway: notificationGateway,
              rules: const TaskNotificationRules(),
              clock: _FixedClock(now),
            ),
          ),
          taskSyncServiceProvider.overrideWith((ref) async => syncService),
        ],
        child: const OrlinApp(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Connect your account'), findsNothing);
    expect(find.text('Today'), findsWidgets);
    expect(find.text('Loaded from cache'), findsWidgets);
    expect(notificationGateway.prepareRequests, 0);
    expect(notificationGateway.permissionRequests, 0);
    expect(notificationGateway.overdueSummaryNotifications, isEmpty);
    expect(notificationGateway.scheduledRequests, isEmpty);
    expect(notificationGateway.cancelAllPendingRequests, 1);
    expect(
      notificationGateway.cancelledIds,
      contains(stableNotificationId('today:overdue-summary')),
    );
    expect(notificationGateway.testNotifications, 0);
    expect(syncService.syncCount, 1);
    expect(find.byIcon(Symbols.cloud_done), findsWidgets);
  });

  testWidgets(
    'Today updates when startup sync outlasts notification settings',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final now = DateTime.now();
      final account = CalDavAccount(
        accountId: 'account-1',
        displayName: 'CalDAV',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      await SqliteAccountRepository(database: database).saveAccount(account);
      final collection = TaskCollection(
        collectionId: 'collection-1',
        accountId: account.accountId,
        displayName: 'Tasks',
        collectionUrl: account.serverUrl.resolve('/tasks/'),
      );
      final gateway = _RecordingNotificationGateway();
      final sync = _StartupSnapshotSyncService(collection, now);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskNotificationServiceProvider.overrideWith((ref) {
              ref.watch(notificationPreferencesControllerProvider);
              return TaskNotificationService(
                gateway: gateway,
                rules: const TaskNotificationRules(),
                clock: _FixedClock(now),
              );
            }),
            taskSyncServiceProvider.overrideWith((ref) async {
              sync.repository = await ref.watch(taskRepositoryProvider.future);
              return sync;
            }),
          ],
          child: const OrlinApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(sync.started, isTrue);
      expect(find.textContaining('No tasks. Add one'), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(OrlinApp)),
      );
      await container
          .read(notificationPreferencesControllerProvider.notifier)
          .setDueDateReminderTiming(DueDateReminderTiming.oneHourBefore);
      expect(
        await container.read(taskRepositoryProvider.future),
        isNot(same(sync.repository)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      sync.finish.complete();
      await tester.pumpAndSettle();

      expect(find.text('Fetched during startup'), findsOneWidget);
      expect(find.byIcon(Symbols.cloud_done), findsWidgets);
    },
  );

  testWidgets('startup does not bulk schedule cached task reminders', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final notificationGateway = _RecordingNotificationGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-future',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-future@example.com',
                  title: 'Future reminder',
                  status: TaskStatus.needsAction,
                  dueAt: now.add(const Duration(hours: 2)),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
          taskNotificationServiceProvider.overrideWithValue(
            TaskNotificationService(
              gateway: notificationGateway,
              rules: const TaskNotificationRules(),
              clock: _FixedClock(now),
            ),
          ),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    expect(notificationGateway.prepareRequests, 0);
    expect(notificationGateway.permissionRequests, 0);
    expect(notificationGateway.overdueSummaryNotifications, isEmpty);
    expect(
      notificationGateway.cancelledIds,
      contains(stableNotificationId('today:overdue-summary')),
    );
    expect(notificationGateway.scheduledRequests, isEmpty);
    expect(notificationGateway.scheduleVerifyPending, isEmpty);
    expect(notificationGateway.testNotifications, 0);
  });

  testWidgets('startup cancels stale reminders when reminders are disabled', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final notificationGateway = _RecordingNotificationGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            await NotificationPreferencesRepository(database: database)
                .savePreferences(
                  const NotificationPreferences(remindersEnabled: false),
                );
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-disabled',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-disabled@example.com',
                  title: 'Disabled reminder',
                  status: TaskStatus.needsAction,
                  dueAt: now.add(const Duration(hours: 2)),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
          taskNotificationServiceProvider.overrideWithValue(
            TaskNotificationService(
              gateway: notificationGateway,
              rules: const TaskNotificationRules(remindersEnabled: false),
              clock: _FixedClock(now),
            ),
          ),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    expect(notificationGateway.prepareRequests, 0);
    expect(notificationGateway.permissionRequests, 0);
    expect(notificationGateway.overdueSummaryNotifications, isEmpty);
    expect(notificationGateway.scheduledRequests, isEmpty);
    expect(
      notificationGateway.cancelledIds,
      contains(stableNotificationId('today:overdue-summary')),
    );
    expect(notificationGateway.testNotifications, 0);
  });

  testWidgets('overdue summary notification opens Today', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return const CachedHomeData(collections: [], tasks: []);
          }),
          taskNotificationServiceProvider.overrideWithValue(
            TaskNotificationService(
              gateway: _RecordingNotificationGateway(),
              rules: const TaskNotificationRules(),
              clock: _FixedClock(now),
            ),
          ),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('today-column-layout')), findsNothing);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    );
    container
        .read(taskNotificationActivationPayloadProvider.notifier)
        .activate(todayOverdueNotificationPayload);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('today-column-layout')), findsOneWidget);
  });

  testWidgets('multi-account home keeps accounts out of the task views', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final personal = CalDavAccount(
      accountId: 'personal-account',
      displayName: 'Personal',
      serverUrl: Uri.parse('https://personal.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final work = CalDavAccount(
      accountId: 'work-account',
      displayName: 'Work',
      serverUrl: Uri.parse('https://work.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final accounts = [personal, work];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedAccountsHomeDataProvider(accounts).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'personal-list',
                  accountId: personal.accountId,
                  displayName: 'Personal tasks',
                  collectionUrl: Uri.parse(
                    'https://personal.example.com/tasks/',
                  ),
                ),
                TaskCollection(
                  collectionId: 'work-list',
                  accountId: work.accountId,
                  displayName: 'Work tasks',
                  collectionUrl: Uri.parse('https://work.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'personal-task',
                  accountId: personal.accountId,
                  collectionId: 'personal-list',
                  uid: 'personal-task@example.com',
                  title: 'Personal errand',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'work-task',
                  accountId: work.accountId,
                  collectionId: 'work-list',
                  uid: 'work-task@example.com',
                  title: 'Work follow-up',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(accounts: accounts)),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Personal errand'), findsWidgets);
    expect(find.text('Work follow-up'), findsOneWidget);

    await tester.tap(find.text('Personal errand').first);
    await tester.pumpAndSettle();

    expect(find.text('List'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('today-detail-drawer-close')));
    await tester.pumpAndSettle();

    // Accounts are a Settings concern: no account filter chips and no account
    // names in task metadata, even with more than one account.
    expect(find.text('All accounts'), findsNothing);
    expect(find.text('Personal'), findsNothing);
    expect(find.text('Work'), findsNothing);
    expect(find.text('Personal errand'), findsWidgets);
    expect(find.text('Work follow-up'), findsWidgets);

    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();

    expect(find.text('Personal'), findsWidgets);
    expect(find.text('Work'), findsWidgets);
    expect(find.text('personal.example.com'), findsOneWidget);
    expect(find.text('work.example.com'), findsOneWidget);
    expect(find.text('Connection'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('settings-account-sync-personal-account')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connection'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('settings-account-header-personal-account')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connection'), findsOneWidget);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('settings-connection-copy')))
          .width,
      lessThanOrEqualTo(560),
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-account-header-work-account')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('settings-account-header-work-account')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Connection'), findsOneWidget);
  });

  testWidgets('settings use index and section pages at medium width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(732, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 7, 24, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return const CachedHomeData(collections: [], tasks: []);
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    final todayTitle = find.descendant(
      of: find.byKey(const ValueKey('today-list-pane')),
      matching: find.text('Today'),
    );
    final todayOptions = find.byKey(
      const ValueKey('today-view-options-button'),
    );
    expect(todayTitle, findsOneWidget);
    expect(todayOptions, findsOneWidget);
    // Medium width has no detail pane: the title and options share the
    // pinned row.
    final todayBar = find.byKey(const ValueKey('today-app-bar'));
    expect(find.descendant(of: todayBar, matching: todayTitle), findsOneWidget);
    expect(
      find.descendant(of: todayBar, matching: todayOptions),
      findsOneWidget,
    );
    expect(
      (tester.getCenter(todayTitle).dy - tester.getCenter(todayOptions).dy)
          .abs(),
      lessThan(32),
    );

    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('settings-section-index')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('settings-list-pane')), findsNothing);
    expect(find.text('Periodic refresh'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('settings-nav-accounts')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('settings-section-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-section-back')), findsOneWidget);
    expect(find.text('Periodic refresh'), findsOneWidget);
    final settingsBackGlyph = find.descendant(
      of: find.byKey(const ValueKey('settings-section-back')),
      matching: find.byIcon(Symbols.arrow_back),
    );
    expect(
      tester.getRect(settingsBackGlyph).left,
      closeTo(
        tester
            .getRect(find.byKey(const ValueKey('settings-detail-content')))
            .left,
        0.1,
      ),
    );
    expect(
      tester
              .getTopLeft(find.byKey(const ValueKey('settings-section-back')))
              .dy -
          tester
              .getTopLeft(find.byKey(const ValueKey('settings-section-page')))
              .dy,
      lessThan(80),
    );

    await tester.tap(find.byKey(const ValueKey('settings-section-back')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('settings-section-index')),
      findsOneWidget,
    );
    expect(find.text('Periodic refresh'), findsNothing);

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('settings-list-pane')), findsOneWidget);
    expect(find.text('Periodic refresh'), findsOneWidget);
  });

  testWidgets('user lists can be hidden locally and unhidden in settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 7, 31, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final hiddenCandidate = TaskCollection(
      collectionId: 'hidden-candidate',
      accountId: accountId,
      displayName: 'Hidden candidate',
      collectionUrl: Uri.parse('https://caldav.example.com/hidden/'),
    );
    final remainingCollection = TaskCollection(
      collectionId: 'remaining-list',
      accountId: accountId,
      displayName: 'Remaining list',
      collectionUrl: Uri.parse('https://caldav.example.com/remaining/'),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [hiddenCandidate, remainingCollection],
              tasks: [
                Task(
                  localId: 'hidden-task',
                  accountId: accountId,
                  collectionId: hiddenCandidate.collectionId,
                  uid: 'hidden-task@example.com',
                  title: 'Task from hidden list',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();

    expect(find.text('Hidden candidate'), findsOneWidget);
    expect(find.text('Remaining list'), findsOneWidget);

    await tester.tap(find.text('Hidden candidate'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('List actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide list'));
    await tester.pumpAndSettle();

    expect(find.text('Hidden candidate'), findsNothing);
    expect(find.text('Remaining list'), findsOneWidget);

    await tester.tap(find.text('Today').first);
    await tester.pumpAndSettle();
    expect(find.text('Task from hidden list'), findsNothing);

    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-nav-accounts')));
    await tester.pumpAndSettle();

    expect(find.text('Hidden lists'), findsOneWidget);
    expect(find.text('Hidden candidate'), findsOneWidget);
    final hiddenListRow = find.byKey(
      const ValueKey('settings-hidden-list-hidden-candidate'),
    );
    expect(
      find.descendant(
        of: hiddenListRow,
        matching: find.byIcon(Symbols.visibility_off),
      ),
      findsNothing,
    );
    expect(
      tester
          .widgetList<SizedBox>(
            find.descendant(of: hiddenListRow, matching: find.byType(SizedBox)),
          )
          .any((box) => box.width == 9 && box.height == 9),
      isTrue,
    );
    expect(find.byTooltip('Unhide Hidden candidate'), findsOneWidget);
    expect(
      find.descendant(of: hiddenListRow, matching: find.byType(TextButton)),
      findsNothing,
    );
    expect(tester.widget<ListTile>(hiddenListRow).onTap, isNotNull);

    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-unhide-list-hidden-candidate')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('settings-unhide-list-hidden-candidate')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Hidden lists'), findsNothing);
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    expect(find.text('Hidden candidate'), findsOneWidget);
  });

  testWidgets('settings rail button opens account settings', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final syncedAt = DateTime(2000, 6, 23, 10);
    const syncTime = '23 Jun 2000, 10:00 AM';
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: syncedAt,
      updatedAt: syncedAt,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-1',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-1@example.com',
                  title: 'Check the settings link',
                  status: TaskStatus.needsAction,
                  dueAt: syncedAt,
                  lastSyncedAt: syncedAt,
                  createdAt: syncedAt,
                  updatedAt: syncedAt,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Today'), findsWidgets);
    expect(find.text('Check the settings link'), findsWidgets);

    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();

    expect(find.text('Fastmail'), findsWidgets);
    expect(find.text('caldav.example.com'), findsOneWidget);
    expect(find.text('Enabled'), findsNothing);
    expect(find.text('Periodic refresh'), findsOneWidget);
    expect(find.textContaining('Synced · $syncTime'), findsOneWidget);
    expect(find.textContaining('Last sync:'), findsNothing);
    expect(find.byTooltip('Last synced $syncTime'), findsOneWidget);
    expect(find.text('Connection'), findsOneWidget);
    expect(find.byIcon(Symbols.account_circle), findsWidgets);
    final selectedAccountsIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('settings-nav-accounts')),
        matching: find.byIcon(Symbols.account_circle),
      ),
    );
    expect(selectedAccountsIcon.fill, 1);
    final nameFieldLeft = tester.getTopLeft(find.text('Name')).dx;
    expect(
      tester.getTopLeft(find.text('Server URL')).dx,
      closeTo(nameFieldLeft, 0.1),
    );
    expect(
      tester.getTopLeft(find.text('Password')).dx,
      closeTo(nameFieldLeft, 0.1),
    );

    final thirtyMinuteLabels = tester
        .widgetList<Text>(find.text('30 min'))
        .where((text) => text.data == '30 min')
        .toList(growable: false);
    expect(thirtyMinuteLabels, isNotEmpty);
    expect(thirtyMinuteLabels.first.maxLines, 1);
    expect(thirtyMinuteLabels.first.softWrap, isFalse);
    final refreshSegments = find.byKey(
      const ValueKey('periodic-refresh-segments'),
    );
    final refreshCard = find
        .ancestor(
          of: find.text('Periodic refresh'),
          matching: find.byType(Card),
        )
        .first;
    expect(
      tester.getSize(refreshSegments).width,
      lessThan(tester.getSize(refreshCard).width),
    );

    final removeButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Remove account'),
    );
    final removeButtonStyle = removeButton.style!;
    expect(
      removeButtonStyle.foregroundColor?.resolve({}),
      OrlinTheme.dark.colorScheme.error,
    );

    await tester.ensureVisible(
      find.widgetWithText(TextButton, 'Remove account'),
    );
    await tester.tap(find.widgetWithText(TextButton, 'Remove account'));
    await tester.pumpAndSettle();

    expect(find.text('Remove this account?'), findsOneWidget);
    final removeDialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(removeDialog.actionsAlignment, MainAxisAlignment.center);
    expect(removeDialog.actionsOverflowAlignment, OverflowBarAlignment.center);
    final removeDialogContent = removeDialog.content! as ConstrainedBox;
    expect(removeDialogContent.constraints.maxWidth, 380);
    final removeDialogBody = removeDialogContent.child! as Text;
    expect(removeDialogBody.textAlign, TextAlign.center);
    expect(find.byIcon(Symbols.delete), findsWidgets);
    expect(
      find.text(
        'Tasks synced from it will be removed from this device. '
        "Your tasks on the server aren't affected.",
      ),
      findsOneWidget,
    );
    final confirmRemoveButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Remove account'),
    );
    final confirmRemoveStyle = confirmRemoveButton.style!;
    expect(
      confirmRemoveStyle.backgroundColor?.resolve({}),
      OrlinTheme.dark.colorScheme.error,
    );
    expect(
      confirmRemoveStyle.foregroundColor?.resolve({}),
      OrlinTheme.dark.colorScheme.onError,
    );
  });

  testWidgets('reconnect validates credentials saves them and syncs account', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final credentials = _MemoryCredentialStore();
    final calDavService = _ReconnectCalDavService();
    final syncService = _SuccessfulTaskSyncService();
    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Friendly account name',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://old.example.com/principal/'),
      homeSetUrl: Uri.parse('https://old.example.com/home/'),
      isEnabled: false,
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: const [],
    );
    await credentials.write(
      accountId: accountId,
      kind: CredentialKind.username,
      value: 'real-user@example.com',
    );
    await credentials.write(
      accountId: accountId,
      kind: CredentialKind.password,
      value: 'old-password',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          secureCredentialStoreProvider.overrideWithValue(credentials),
          calDavDiscoveryServiceProvider.overrideWithValue(calDavService),
          taskSyncServiceProvider.overrideWith((ref) async => syncService),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(TextFormField, 'Password'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'new-password',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(OutlinedButton, 'Reconnect'),
    );
    await tester.pumpAndSettle();
    final reconnectButtonTheme = Theme.of(
      tester.element(find.widgetWithText(OutlinedButton, 'Reconnect')),
    ).outlinedButtonTheme.style!;
    final reconnectColorScheme = Theme.of(
      tester.element(find.byType(HomeScreen)),
    ).colorScheme;
    expect(
      reconnectButtonTheme.foregroundColor?.resolve({}),
      reconnectColorScheme.primary,
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Reconnect'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('settings-saved-snackbar')),
      findsOneWidget,
    );
    expect(find.text('Saved.'), findsOneWidget);
    expect(calDavService.validations, hasLength(1));
    expect(calDavService.validations.single.serverUrl, account.serverUrl);
    expect(calDavService.validations.single.username, 'real-user@example.com');
    expect(calDavService.validations.single.password, 'new-password');
    expect(
      credentials.values['$accountId:${CredentialKind.username.name}'],
      'real-user@example.com',
    );
    expect(
      credentials.values['$accountId:${CredentialKind.password.name}'],
      'new-password',
    );
    expect(syncService.syncCount, 1);

    final storedAccount =
        (await accountRepository.loadAccounts() as Success<List<CalDavAccount>>)
            .value
            .single;
    expect(storedAccount.isEnabled, true);
    expect(
      storedAccount.principalUrl,
      Uri.parse('https://caldav.example.com/principal/'),
    );
    expect(
      storedAccount.homeSetUrl,
      Uri.parse('https://caldav.example.com/home/'),
    );
  });

  testWidgets('account name can be edited without changing credentials', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final credentials = _MemoryCredentialStore();
    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: const [],
    );
    await credentials.write(
      accountId: accountId,
      kind: CredentialKind.username,
      value: 'real-user@example.com',
    );
    await credentials.write(
      accountId: accountId,
      kind: CredentialKind.password,
      value: 'old-password',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          secureCredentialStoreProvider.overrideWithValue(credentials),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Save name'), findsNothing);
    await tester.ensureVisible(find.widgetWithText(TextFormField, 'Name'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Name'),
      'Family',
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Save name'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Save name'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('settings-saved-snackbar')),
      findsOneWidget,
    );
    expect(find.text('Saved.'), findsOneWidget);
    final storedAccount =
        (await accountRepository.loadAccounts() as Success<List<CalDavAccount>>)
            .value
            .single;
    expect(storedAccount.displayName, 'Family');
    expect(
      credentials.values['$accountId:${CredentialKind.username.name}'],
      'real-user@example.com',
    );
    expect(
      credentials.values['$accountId:${CredentialKind.password.name}'],
      'old-password',
    );
  });

  Future<void> expectReconnectFailure(
    WidgetTester tester,
    CalDavDiscoveryService calDavService,
    String expectedError,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final credentials = _MemoryCredentialStore();
    final syncService = _SuccessfulTaskSyncService();
    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      principalUrl: Uri.parse('https://old.example.com/principal/'),
      homeSetUrl: Uri.parse('https://old.example.com/home/'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: const [],
    );
    await credentials.write(
      accountId: accountId,
      kind: CredentialKind.username,
      value: 'demo',
    );
    await credentials.write(
      accountId: accountId,
      kind: CredentialKind.password,
      value: 'old-password',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          secureCredentialStoreProvider.overrideWithValue(credentials),
          calDavDiscoveryServiceProvider.overrideWithValue(calDavService),
          taskSyncServiceProvider.overrideWith((ref) async => syncService),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(TextFormField, 'Password'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'wrong-password',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(OutlinedButton, 'Reconnect'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Reconnect'));
    await tester.pumpAndSettle();

    expect(
      credentials.values['$accountId:${CredentialKind.username.name}'],
      'demo',
    );
    expect(
      credentials.values['$accountId:${CredentialKind.password.name}'],
      'old-password',
    );
    expect(syncService.syncCount, 0);
    final storedAccount =
        (await accountRepository.loadAccounts() as Success<List<CalDavAccount>>)
            .value
            .single;
    expect(storedAccount.principalUrl, account.principalUrl);
    expect(storedAccount.homeSetUrl, account.homeSetUrl);
    expect(find.text(expectedError), findsOneWidget);
  }

  testWidgets('reconnect validation failure leaves credentials unchanged', (
    tester,
  ) async {
    const error = AppError(
      code: AppErrorCode.authenticationFailed,
      message: 'Check your CalDAV username or password.',
    );
    final service = _ReconnectCalDavService(
      validationResult: const Failure(error),
    );
    await expectReconnectFailure(tester, service, error.message);
    expect(service.validations, hasLength(1));
    expect(service.validations.single.username, 'demo');
    expect(service.validations.single.password, 'wrong-password');
  });

  testWidgets('reconnect rejects a DAV unauthenticated principal', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response('''
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/</d:href>
    <d:propstat>
      <d:prop>
        <d:current-user-principal><d:unauthenticated/></d:current-user-principal>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>''', 207);
    });
    addTearDown(client.close);
    await expectReconnectFailure(
      tester,
      HttpCalDavDiscoveryService(client: client),
      'The CalDAV username or password was not accepted.',
    );
    expect(requests.single.method, 'PROPFIND');
    expect(requests.single.url, Uri.parse('https://caldav.example.com'));
  });

  testWidgets('appearance settings can set dark mode', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return const CachedHomeData(collections: [], tasks: []);
          }),
          taskNotificationServiceProvider.overrideWithValue(
            TaskNotificationService(
              gateway: const NoopTaskNotificationGateway(),
              rules: const TaskNotificationRules(
                remindersEnabled: true,
                dueDateFallbackOffset: Duration(hours: 1),
              ),
              clock: const SystemClock(),
            ),
          ),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    expect(find.text('Theme'), findsOneWidget);
    expect(
      find.text('Theme, date and time, and list colours.'),
      findsOneWidget,
    );
    expect(find.text('Mute list colours to theme'), findsOneWidget);
    expect(
      find.textContaining('Your saved colours never change either way.'),
      findsOneWidget,
    );
    expect(
      tester
          .getSize(find.byKey(const ValueKey('settings-list-colours-copy')))
          .width,
      lessThanOrEqualTo(560),
    );
    expect(
      find.byKey(const ValueKey('list-colour-mode-preview-swatch')),
      findsOneWidget,
    );
    expect(
      find.text('Your saved colour, softened to match your theme'),
      findsOneWidget,
    );
    expect(find.text('Sample list'), findsOneWidget);
    expect(find.text('Garden Club'), findsNothing);
    expect(find.text('Your colour'), findsNothing);
    expect(find.text('Softened to match your theme'), findsNothing);
    expect(find.textContaining('Current setting:'), findsNothing);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    );
    expect(
      container.read(themeModeControllerProvider).requireValue,
      ThemeMode.dark,
    );
    expect(
      container
          .read(calendarColorPreferencesControllerProvider)
          .requireValue
          .muteToTheme,
      isTrue,
    );
    expect(find.textContaining('Current setting:'), findsNothing);
  });

  testWidgets('notification settings expose preferences and guidance', (
    tester,
  ) async {
    // Wide enough for the reminder segments in the test font (every glyph a
    // full em square); narrower windows get the menu, covered separately.
    tester.view.physicalSize = const Size(1800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final notificationGateway = _RecordingNotificationGateway();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return const CachedHomeData(collections: [], tasks: []);
          }),
          taskNotificationServiceProvider.overrideWith(
            (ref) => TaskNotificationService(
              gateway: notificationGateway,
              onFailure: (message) => ref
                  .read(taskNotificationFeedbackProvider.notifier)
                  .show(message),
              rules: const TaskNotificationRules(
                remindersEnabled: true,
                dueDateFallbackOffset: Duration(hours: 1),
              ),
              clock: const SystemClock(),
            ),
          ),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notifications').first);
    await tester.pumpAndSettle();

    expect(find.text('Task reminders'), findsOneWidget);
    expect(find.text('Default reminder time'), findsOneWidget);
    expect(find.text('Send test notification'), findsOneWidget);
    expect(find.textContaining('Get a notification when a task is due'), findsWidgets);
    expect(
      find.textContaining("your system's notification settings"),
      findsOneWidget,
    );
    expect(notificationGateway.testNotifications, 0);
    expect(
      tester
          .getSize(
            find.byKey(const ValueKey('notification-platform-behaviour-copy')),
          )
          .width,
      lessThanOrEqualTo(560),
    );
    var remindersSwitch = tester.widget<SwitchListTile>(
      find
          .ancestor(
            of: find.text('Task reminders'),
            matching: find.byType(SwitchListTile),
          )
          .first,
    );
    expect(remindersSwitch.value, isFalse);
    final colorScheme = Theme.of(tester.element(find.byType(HomeScreen)))
        .colorScheme;
    final sendTestTheme = Theme.of(
      tester.element(
        find.widgetWithText(OutlinedButton, 'Send test notification'),
      ),
    ).outlinedButtonTheme.style!;
    expect(sendTestTheme.foregroundColor?.resolve({}), colorScheme.primary);
    for (final title in [
      'Task reminders',
      'Default reminder time',
      'About notifications',
    ]) {
      expect(
        tester.widget<Text>(find.text(title)).style,
        Theme.of(tester.element(find.text(title))).textTheme.titleLarge,
      );
      final card = tester.widget<Card>(
        find.ancestor(of: find.text(title), matching: find.byType(Card)).first,
      );
      final shape = card.shape as RoundedRectangleBorder;
      expect(card.color, colorScheme.surfaceContainer);
      expect(shape.side, BorderSide.none);
    }
    final notificationTitleLefts = [
      for (final title in [
        'Task reminders',
        'Default reminder time',
        'About notifications',
      ])
        tester.getTopLeft(find.text(title)).dx,
    ];
    for (final left in notificationTitleLefts.skip(1)) {
      expect(left, closeTo(notificationTitleLefts.first, 0.1));
    }
    final supportingLines = [
      find.text(
        'Get a notification when a task is due.',
      ),
      find.text(
        'For tasks with a due time and no reminder of their own.',
      ),
      find.text(
        "orlin tasks may not appear in your system's notification settings "
        'until its first notification arrives. Send a test to check that '
        'reminders reach you.',
      ),
    ];
    final supportingStyles = [
      for (final line in supportingLines) tester.widget<Text>(line).style,
    ];
    for (final style in supportingStyles) {
      expect(
        style?.fontSize,
        Theme.of(tester.element(find.byType(HomeScreen)))
            .textTheme
            .bodySmall
            ?.fontSize,
      );
      expect(
        style?.fontWeight,
        Theme.of(tester.element(find.byType(HomeScreen)))
            .textTheme
            .bodySmall
            ?.fontWeight,
      );
    }
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byKey(
                    const ValueKey('notification-default-reminder-segments'),
                  ),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      0.38,
    );
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.text('Send test notification'),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      0.38,
    );
    // The card header is never dimmed — only the controls below it.
    for (final title in [
      'Default reminder time',
      'About notifications',
    ]) {
      expect(
        find.ancestor(
          of: find.text(title),
          matching: find.byType(AnimatedOpacity),
        ),
        findsNothing,
      );
    }
    var reminderSegments = tester
        .widget<SegmentedButton<DueDateReminderTiming>>(
          find.byKey(const ValueKey('notification-default-reminder-segments')),
        );
    expect(reminderSegments.multiSelectionEnabled, isFalse);
    expect(reminderSegments.emptySelectionAllowed, isFalse);
    expect(reminderSegments.selected, {DueDateReminderTiming.atDueTime});
    expect(
      reminderSegments.segments.map((segment) => segment.value),
      DueDateReminderTiming.values,
    );

    await tester.tap(find.text('Task reminders'));
    await tester.pumpAndSettle();
    expect(notificationGateway.permissionRequests, greaterThanOrEqualTo(1));
    remindersSwitch = tester.widget<SwitchListTile>(
      find
          .ancestor(
            of: find.text('Task reminders'),
            matching: find.byType(SwitchListTile),
          )
          .first,
    );
    expect(remindersSwitch.value, isTrue);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byKey(
                    const ValueKey('notification-default-reminder-segments'),
                  ),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      1,
    );
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.text('Send test notification'),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      1,
    );
    reminderSegments = tester.widget<SegmentedButton<DueDateReminderTiming>>(
      find.byKey(const ValueKey('notification-default-reminder-segments')),
    );
    expect(reminderSegments.selected, {DueDateReminderTiming.atDueTime});

    await tester.tap(find.text('Send test notification'));
    await tester.pumpAndSettle();

    expect(notificationGateway.testNotifications, 1);

    final cancelAllRequestsBeforeDisable =
        notificationGateway.cancelAllPendingRequests;
    await tester.tap(find.text('Task reminders'));
    await tester.pumpAndSettle();
    remindersSwitch = tester.widget<SwitchListTile>(
      find
          .ancestor(
            of: find.text('Task reminders'),
            matching: find.byType(SwitchListTile),
          )
          .first,
    );
    expect(remindersSwitch.value, isFalse);
    expect(
      notificationGateway.cancelAllPendingRequests,
      cancelAllRequestsBeforeDisable + 1,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    );
    expect(
      container
          .read(notificationPreferencesControllerProvider)
          .requireValue
          .remindersEnabled,
      isFalse,
    );

    await tester.tap(find.text('1 hour before'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(
      container
          .read(notificationPreferencesControllerProvider)
          .requireValue
          .dueDateReminderTiming,
      DueDateReminderTiming.atDueTime,
    );
    await tester.tap(find.text('Send test notification'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(notificationGateway.testNotifications, 1);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byKey(
                    const ValueKey('notification-default-reminder-segments'),
                  ),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      0.38,
    );
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.text('Send test notification'),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      0.38,
    );

    notificationGateway.permissionGranted = false;
    await tester.tap(find.text('Task reminders'));
    await tester.pumpAndSettle();
    expect(
      container
          .read(notificationPreferencesControllerProvider)
          .requireValue
          .remindersEnabled,
      isFalse,
    );
    expect(
      find.textContaining('Enable access in system settings.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Task reminders'),
          )
          .value,
      isFalse,
    );

    notificationGateway.permissionGranted = true;
    await tester.tap(find.text('Task reminders'));
    await tester.pumpAndSettle();
    expect(notificationGateway.permissionRequests, greaterThanOrEqualTo(2));
    expect(notificationGateway.testNotifications, 1);
    await tester.tap(find.text('15 min before'));
    await tester.pumpAndSettle();
    reminderSegments = tester.widget<SegmentedButton<DueDateReminderTiming>>(
      find.byKey(const ValueKey('notification-default-reminder-segments')),
    );
    expect(reminderSegments.selected, {
      DueDateReminderTiming.fifteenMinutesBefore,
    });

    expect(
      container
          .read(notificationPreferencesControllerProvider)
          .requireValue
          .dueDateReminderTiming,
      DueDateReminderTiming.fifteenMinutesBefore,
    );
  });

  testWidgets('about settings can view app logs', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final logStore = AppLogStore(printToConsole: false);
    addTearDown(logStore.dispose);
    logStore.addRecord(
      LogRecord(
        Level.WARNING,
        'REPORT status=408 duration=1000ms',
        'caldav',
      ),
    );

    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appLogStoreProvider.overrideWithValue(logStore),
          // About shows the installed build's version, not a hard-coded one.
          appVersionSourceProvider.overrideWithValue(
            const _FixedAppVersionSource('0.3.0+42'),
          ),
          appLoggingInitializerProvider.overrideWith((ref) async {}),
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-pending',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-pending@example.com',
                  title: 'Pending sync task',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.syncError,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    final colorScheme = Theme.of(tester.element(find.byType(HomeScreen)))
        .colorScheme;
    expect(find.text('orlin tasks'), findsOneWidget);
    expect(find.text('Version 0.3.0+42'), findsOneWidget);
    expect(
      find.text('Logs stay on this device unless you copy them.'),
      findsOneWidget,
    );
    expect(find.text('Legal'), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);
    expect(find.text('Source code'), findsOneWidget);
    expect(find.text('github.com/jstride/orlin-tasks'), findsOneWidget);
    expect(find.text('Open-source licences'), findsOneWidget);
    expect(find.bySemanticsLabel('orlin mark'), findsOneWidget);
    // The selected Settings cog trims its weight with GRAD -25 (same size).
    final settingsCog = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('rail-destination-Settings-pill')),
        matching: find.byIcon(Symbols.settings),
      ),
    );
    expect(settingsCog.fill, 1);
    expect(settingsCog.grade, -25);
    expect(settingsCog.size, 24);
    expect(find.widgetWithText(FilledButton, 'View logs'), findsOneWidget);
    final copyLogsTheme = Theme.of(
      tester.element(find.widgetWithText(OutlinedButton, 'Copy logs')),
    ).outlinedButtonTheme.style!;
    expect(copyLogsTheme.foregroundColor?.resolve({}), colorScheme.primary);
    final clearLogsButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Clear logs'),
    );
    expect(
      clearLogsButton.style?.foregroundColor?.resolve({}),
      colorScheme.error,
    );
    // Clearing asks first (DESIGN.md §destructive confirm dialog); Cancel keeps
    // the logs.
    await tester.tap(find.widgetWithText(OutlinedButton, 'Clear logs'));
    await tester.pumpAndSettle();
    expect(find.text('Clear logs?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Clear logs?'), findsNothing);
    expect(find.text('Logs cleared.'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'View logs'), findsOneWidget);
    await tester.tap(find.textContaining('View logs'));
    await tester.pumpAndSettle();

    expect(find.text('App logs'), findsOneWidget);
    expect(find.textContaining('REPORT status=408'), findsOneWidget);
    expect(find.textContaining('status=408'), findsOneWidget);
    expect(find.textContaining('duration=1000ms'), findsOneWidget);

    // Confirming clears them.
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Clear logs'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear logs'));
    await tester.pumpAndSettle();
    expect(find.text('Logs cleared.'), findsOneWidget);
  });

  testWidgets('sync success snackbar uses Material 3 success tone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-pending',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-pending@example.com',
                  title: 'Pending sync task',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.syncError,
                ),
              ],
            );
          }),
          taskSyncServiceProvider.overrideWith((ref) async {
            return _SuccessfulTaskSyncService();
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Pending sync task').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry sync'));
    await tester.pumpAndSettle();

    expect(find.text('Synced.'), findsOneWidget);
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.action, isNull);
  });

  testWidgets('sync glance click opens popover actions', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final syncService = _SuccessfulTaskSyncService();
    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: const [],
            );
          }),
          taskSyncServiceProvider.overrideWith((ref) async => syncService),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    final syncGlanceIcon = tester.widget<Icon>(
      find.byIcon(Symbols.cloud_queue).first,
    );
    final syncGlanceColorScheme = Theme.of(
      tester.element(find.byIcon(Symbols.cloud_queue).first),
    ).colorScheme;
    expect(syncGlanceIcon.size, 20);
    expect(syncGlanceIcon.weight, 400);
    expect(syncGlanceIcon.opticalSize, 24);
    expect(syncGlanceIcon.color, syncGlanceColorScheme.onSurfaceVariant);
    final syncGlanceButton = find.byKey(const ValueKey('sync-glance-button'));
    expect(tester.getSize(syncGlanceButton), const Size(48, 48));
    // M3: the state layer is 40dp inside the 48dp target.
    expect(
      tester.getSize(
        find
            .descendant(of: syncGlanceButton, matching: find.byType(Material))
            .first,
      ),
      const Size(40, 40),
    );

    final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await hover.addPointer(location: Offset.zero);
    await hover.moveTo(tester.getCenter(syncGlanceButton));
    await tester.pump();

    final syncTooltip = find.byKey(const ValueKey('sync-glance-tooltip'));
    expect(syncTooltip, findsOneWidget);
    final syncTooltipDecoration =
        tester.widget<DecoratedBox>(syncTooltip).decoration as BoxDecoration;
    expect(syncTooltipDecoration.color, syncGlanceColorScheme.inverseSurface);
    final syncTooltipText = tester.widget<Text>(
      find.descendant(of: syncTooltip, matching: find.text('Not synced yet')),
    );
    expect(
      syncTooltipText.style?.color,
      syncGlanceColorScheme.onInverseSurface,
    );
    expect(syncTooltipText.style?.fontSize, 12);
    expect(
      tester.getTopLeft(syncTooltip).dx,
      greaterThan(tester.getTopRight(syncGlanceButton).dx),
    );
    expect(
      tester.getCenter(syncTooltip).dy,
      moreOrLessEquals(tester.getCenter(syncGlanceButton).dy, epsilon: 1),
    );
    expect(
      find.byKey(const ValueKey('sync-glance-side-tooltip')),
      findsNothing,
    );
    await hover.removePointer();
    await tester.pump();
    expect(syncTooltip, findsNothing);

    await tester.tap(find.byIcon(Symbols.cloud_queue).first);
    await tester.pumpAndSettle();

    expect(find.text('Today'), findsWidgets);
    expect(find.text('Not synced yet'), findsOneWidget);
    expect(find.text('Sync now'), findsOneWidget);
    expect(find.text('Open sync settings'), findsOneWidget);
    final statusHeader = find.byKey(
      const ValueKey('sync-popover-status-header'),
    );
    expect(statusHeader, findsOneWidget);
    expect(
      find.descendant(of: statusHeader, matching: find.byType(InkWell)),
      findsNothing,
    );
    expect(
      tester
          .widgetList<Semantics>(
            find.ancestor(of: statusHeader, matching: find.byType(Semantics)),
          )
          .any((semantics) => semantics.properties.header == true),
      isTrue,
    );
    expect(tester.getSize(statusHeader).height, 36);
    // The status readout matches the action labels' 14 size (regular weight —
    // it is a readout, not an action) and wraps rather than truncating a
    // warning after a few words.
    final statusLabel = tester.widget<Text>(
      find.byKey(const ValueKey('sync-popover-status-label')),
    );
    final actionLabel = tester.widget<Text>(find.text('Sync now'));
    final actionStyle = DefaultTextStyle.of(
      tester.element(find.text('Sync now')),
    ).style.merge(actionLabel.style);
    expect(statusLabel.style?.fontSize, 14);
    expect(statusLabel.style?.fontSize, actionStyle.fontSize);
    expect(statusLabel.style?.fontWeight, FontWeight.w400);
    expect(statusLabel.maxLines, 3);
    final popoverSurface = find.byKey(
      const ValueKey('sync-glance-popover-surface'),
    );
    // The popover is the shared AppMenu shell: surfaceContainer, M3 level 2
    // elevation and the extra-small (4) menu radius — not a forked surface.
    final popoverMaterial = tester.widget<Material>(
      find
          .descendant(of: popoverSurface, matching: find.byType(Material))
          .first,
    );
    expect(popoverMaterial.color, syncGlanceColorScheme.surfaceContainer);
    expect(popoverMaterial.elevation, 3);
    expect(popoverMaterial.borderRadius, BorderRadius.circular(OrlinRadii.xs));
    // It sits beside the rail glyph that opened it, edge-aligned to it — not at
    // a guessed offset — and never hard against the window edge.
    final railPopover = tester.getRect(popoverSurface);
    final railGlance = tester.getRect(syncGlanceButton.first);
    expect(railPopover.left, greaterThan(railGlance.right));
    expect(
      tester.view.physicalSize.height - railPopover.bottom,
      greaterThanOrEqualTo(16),
    );
    expect(
      (railPopover.top - railGlance.top).abs() < 8 ||
          (railPopover.bottom - railGlance.bottom).abs() < 8,
      isTrue,
      reason: 'popover top or bottom edge lines up with the trigger',
    );
    // Rows are the standard 48dp menu rows with a labelLarge label.
    expect(
      tester
          .getSize(find.byKey(const ValueKey('app-menu-row-sync-now')))
          .height,
      48,
    );
    final syncNowLabel = tester.widget<Text>(find.text('Sync now'));
    expect(syncNowLabel.style?.fontSize, 14);
    expect(syncNowLabel.style?.fontWeight, FontWeight.w500);
    expect(
      tester
          .getRect(
            find.descendant(
              of: statusHeader,
              matching: find.byIcon(Symbols.cloud_queue),
            ),
          )
          .left,
      closeTo(
        tester
            .getRect(
              find.descendant(
                of: find.byKey(const ValueKey('app-menu-row-sync-now')),
                matching: find.byIcon(Symbols.sync),
              ),
            )
            .left,
        0.1,
      ),
    );

    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();

    expect(syncService.syncCount, 1);
    expect(find.text('Synced.'), findsOneWidget);
  });

  testWidgets('sync warning snackbar includes task title and Material 3 tone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-pending',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-pending@example.com',
                  title: 'Pending sync task',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.syncError,
                ),
              ],
            );
          }),
          taskSyncServiceProvider.overrideWith((ref) async {
            return _WarningTaskSyncService();
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Pending sync task').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry sync'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Symbols.sync_problem), findsWidgets);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('sync failure snackbar uses Material 3 error tone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-pending',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-pending@example.com',
                  title: 'Pending sync task',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.syncError,
                ),
              ],
            );
          }),
          taskSyncServiceProvider.overrideWith((ref) async {
            return _FailureTaskSyncService();
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Pending sync task').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry sync'));
    await tester.pumpAndSettle();

    expect(
      find.text('Sync failed. Check your server connection.'),
      findsOneWidget,
    );
    expect(
      tester.widget<Icon>(find.byIcon(Symbols.sync_problem)).color,
      OrlinTheme.light.colorScheme.error,
    );
    final failedTask = find.descendant(
      of: find.byKey(const ValueKey('task-row-card-task-pending')),
      matching: find.byIcon(Symbols.error),
    );
    expect(
      tester.widget<Icon>(failedTask).color,
      OrlinTheme.light.colorScheme.error,
    );
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.action?.label, 'Retry');
    expect(snackBar.duration, const Duration(seconds: 4));
    expect(snackBar.persist, isFalse);
  });

  testWidgets('queued edits and moves use amber upload icons', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final syncService = _SuccessfulTaskSyncService();
    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-1',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-1@example.com',
                  title: 'Queued edit',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.pendingUpdate,
                ),
                Task(
                  localId: 'task-2',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  remoteCollectionId: 'original',
                  uid: 'task-2@example.com',
                  title: 'Queued move',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.pendingUpdate,
                ),
              ],
            );
          }),
          taskSyncServiceProvider.overrideWith((ref) async => syncService),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Queued edit'), findsWidgets);
    final uploads = find.byIcon(Symbols.cloud_upload);
    expect(uploads, findsNWidgets(2));
    final warning = OrlinTheme.light.extension<OrlinColors>()!.warning;
    for (final icon in tester.widgetList<Icon>(uploads)) {
      expect(icon.color, warning);
    }
    expect(tester.widget<Icon>(find.byIcon(Symbols.cloud_off)).color, warning);
    await tester.tap(find.byKey(const ValueKey('sync-glance-button')));
    await tester.pumpAndSettle();
    final popover = find.byKey(const ValueKey('sync-popover-status-header'));
    final statusIcon = find.descendant(
      of: popover,
      matching: find.byIcon(Symbols.cloud_off),
    );
    expect(tester.widget<Icon>(statusIcon).color, warning);
    expect(find.text('Offline · 2 changes queued'), findsOneWidget);
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Waiting to sync'), findsOneWidget);
    expect(find.byTooltip('Move waiting to sync'), findsOneWidget);
    expect(find.byIcon(Symbols.loop), findsNothing);
    expect(find.text('Pending update'), findsNothing);
    expect(find.byKey(const ValueKey('today-detail-drawer')), findsNothing);
    expect(find.text('Retry sync'), findsNothing);

    await tester.tap(find.byTooltip('Move waiting to sync'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('task-detail-card-grid')), findsOneWidget);
    expect(find.text('Weekly'), findsNothing);
    expect(find.text('Retry sync'), findsNothing);
    expect(syncService.syncCount, 0);
  });

  testWidgets('compare versions keeps the draft until the user chooses', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now();
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = SqliteTaskRepository(database: database);
    final account = CalDavAccount(
      accountId: 'a',
      displayName: 'Personal',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'list',
      accountId: account.accountId,
      displayName: 'Tasks',
      collectionUrl: account.serverUrl.resolve('/tasks/'),
    );
    await SqliteAccountRepository(database: database).saveAccount(account);
    await repository.saveTaskCollection(collection);
    final draft = Task(
      localId: 'local',
      accountId: account.accountId,
      collectionId: collection.collectionId,
      uid: 'one',
      title: 'Offline draft',
      description: 'My notes',
      status: TaskStatus.needsAction,
      dueAt: now,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.pendingUpdate,
    );
    await repository.updateTask(draft);
    await repository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        draft.copyWith(
          title: 'Changed elsewhere',
          description: 'Their notes',
          etag: '"new"',
          conflictDraft: draft,
          syncStatus: TaskSyncStatus.syncConflict,
        ),
      ],
    );
    Future<void> openHome() async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskRepositoryProvider.overrideWith((ref) async => repository),
            taskSyncServiceProvider.overrideWith(
              (ref) async => _SuccessfulTaskSyncService(),
            ),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await openHome();
    final badge = find.byKey(const ValueKey('sync-review-count'));
    final cloud = find.byKey(const ValueKey('sync-glance-button'));
    expect(badge, findsOneWidget);
    expect(find.text('Needs review'), findsOneWidget);
    await tester.tap(find.text('Changed elsewhere').first);
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(FilledButton, 'Compare versions'),
      findsOneWidget,
    );
    await tester.tap(find.text('Compare versions'));
    await tester.pumpAndSettle();
    expect(find.text('Offline draft'), findsOneWidget);
    expect(find.text('My notes'), findsOneWidget);
    expect(find.text('Their notes'), findsWidgets);
    await tester.tap(find.text('Decide later'));
    await tester.pumpAndSettle();
    expect(find.text('Needs review'), findsWidgets);
    expect(badge, findsOneWidget);

    // A fresh provider scope gets the saved draft from SQLite. A subsequent
    // successful refresh does not mean the two versions have been reconciled.
    await openHome();
    await tester.tap(cloud);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync now'));
    await tester.pumpAndSettle();
    expect(badge, findsOneWidget);
    expect(find.text('Synced.'), findsNothing);
    await tester.tap(cloud);
    await tester.pumpAndSettle();
    expect(find.text('1 task needs review'), findsWidgets);
    await tester.tap(find.text('Review task'));
    await tester.pumpAndSettle();
    expect(find.text('My notes'), findsOneWidget);
    await tester.tap(find.text('Keep server copy'));
    await tester.pumpAndSettle();
    expect(find.text('Needs review'), findsNothing);
    expect(badge, findsNothing);
    final saved = (await repository.loadTasks() as Success<List<Task>>).value;
    expect(saved.single.title, 'Changed elsewhere');
    expect(saved.single.conflictDraft, isNull);
  });

  Future<({
    AppDatabase database,
    CalDavAccount account,
    List<TaskCollection> lists,
  })> twoListCache() async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final repository = SqliteTaskRepository(database: database);
    final now = DateTime.now();
    final account = CalDavAccount(
      accountId: 'personal',
      displayName: 'Personal',
      serverUrl: Uri.parse('https://example.test'),
      createdAt: now,
      updatedAt: now,
    );
    await SqliteAccountRepository(database: database).saveAccount(account);
    final lists = [
      for (final name in ['Inbox', 'Errands'])
        TaskCollection(
          collectionId: name,
          accountId: account.accountId,
          displayName: name,
          collectionUrl: account.serverUrl.resolve('/$name/'),
        ),
    ];
    for (final list in lists) {
      await repository.saveTaskCollection(list);
    }
    return (database: database, account: account, lists: lists);
  }

  Future<_BlockedWriteSyncService> pumpBlockedTask(
    WidgetTester tester, {
    required bool deleted,
    bool deletePaused = false,
    WriteRejection? rejection,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final home = await twoListCache();
    final now = DateTime.now();
    final storageBlocked = !deletePaused && rejection == null;
    await SqliteTaskRepository(database: home.database).createTask(
      Task(
        localId: 'draft',
        accountId: home.account.accountId,
        collectionId: 'Inbox',
        uid: 'draft',
        title: 'Blocked task',
        status: TaskStatus.needsAction,
        dueAt: now,
        createdAt: now,
        updatedAt: now,
        syncStatus: deleted
            ? TaskSyncStatus.pendingDelete
            : TaskSyncStatus.pendingUpdate,
        storageBlocked: storageBlocked,
        deletePaused: deletePaused,
        writeRejection: rejection,
      ),
    );
    final sync = _BlockedWriteSyncService(storageBlocked: storageBlocked);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => home.database),
          taskSyncServiceProvider.overrideWith((ref) async => sync),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          home: HomeScreen(account: home.account, syncOnStartup: deleted),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return sync;
  }

  testWidgets('storage warning for a hidden delete offers a manual retry', (
    tester,
  ) async {
    final sync = await pumpBlockedTask(tester, deleted: true);
    expect(find.text('Blocked task'), findsNothing);
    expect(sync.requests, [false]);
    await tester.pump(const Duration(minutes: 30));
    await tester.pumpAndSettle();
    expect(sync.requests, [false, false]);
    await tester.tap(find.byKey(const ValueKey('sync-glance-button')));
    await tester.pumpAndSettle();
    expect(find.text(TaskSyncSummary.storageWarning), findsOneWidget);
    expect(find.text('Reconnect account'), findsNothing);
    sync.delay = Completer<void>();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump(const Duration(minutes: 30));
    expect(sync.requests, [false, false, true]);
    // The periodic refresh queued during Retry must remain automatic.
    sync.delay!.complete();
    await tester.pumpAndSettle();
    expect(sync.requests, [false, false, true, false]);
    expect(find.text('Synced.'), findsNothing);
  });

  testWidgets('a hidden delete still offers Retry after a successful refresh', (
    tester,
  ) async {
    final sync = await pumpBlockedTask(
      tester,
      deleted: true,
      deletePaused: true,
    );
    expect(find.text('Blocked task'), findsNothing);
    expect(sync.requests, [false]);
    await tester.tap(find.byKey(const ValueKey('sync-glance-button')));
    await tester.pumpAndSettle();
    expect(find.text(TaskSyncSummary.deleteWarning), findsOneWidget);
    expect(find.text(TaskSyncSummary.storageWarning), findsNothing);
    expect(find.text('Reconnect account'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(sync.requests, [false, true]);
    expect(find.text('Synced.'), findsNothing);
  });

  testWidgets('a denied edit explains the refusal and offers Retry sync', (
    tester,
  ) async {
    const reason = WriteRejection.permission;
    final sync = await pumpBlockedTask(
      tester,
      deleted: false,
      rejection: reason,
    );
    expect(find.byTooltip(reason.message), findsOneWidget);
    await tester.tap(find.text('Blocked task'));
    await tester.pumpAndSettle();
    expect(find.text(reason.message), findsOneWidget);
    await tester.tap(find.text('Retry sync'));
    await tester.pumpAndSettle();
    expect(sync.requests, [true]);
    // An otherwise successful refresh cannot dismiss an unresolved refusal.
    expect(find.text('Synced.'), findsNothing);
  });

  testWidgets('storage warning on a cached task offers Retry sync', (
    tester,
  ) async {
    final sync = await pumpBlockedTask(tester, deleted: false);
    expect(sync.requests, isEmpty);
    expect(find.byTooltip(TaskSyncSummary.storageWarning), findsOneWidget);
    await tester.tap(find.text('Blocked task'));
    await tester.pumpAndSettle();
    expect(find.text(TaskSyncSummary.storageWarning), findsOneWidget);
    await tester.tap(find.text('Retry sync'));
    await tester.pumpAndSettle();
    expect(sync.requests, [true]);
    expect(find.text('Synced.'), findsNothing);

    // The retry action stays disabled during an automatic refresh.
    sync.delay = Completer<void>();
    await tester.pump(const Duration(minutes: 30));
    await tester.pump();
    expect(sync.requests, [true, false]);
    final button = find.ancestor(
      of: find.text('Retry sync'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    );
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    sync.delay!.complete();
    await tester.pumpAndSettle();
    expect(sync.requests, [true, false]);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(sync.requests, [true, false, true]);
  });

  testWidgets('moving a rejected new task retries its creation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final home = await twoListCache();
    final repository = SqliteTaskRepository(database: home.database);
    final now = DateTime.now();
    final draft = Task(
      localId: 'draft',
      accountId: home.account.accountId,
      collectionId: 'Inbox',
      uid: 'draft',
      title: 'Offline task',
      status: TaskStatus.needsAction,
      dueAt: now,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.syncError,
    );
    await repository.createTask(draft);
    final sync = _SuccessfulTaskSyncService();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => home.database),
          taskSyncServiceProvider.overrideWith((ref) async => sync),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          home: HomeScreen(account: home.account),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Offline task'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(of: find.text('List'), matching: find.byType(InkWell)).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Errands').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    final tasks = (await repository.loadTasks() as Success<List<Task>>).value;
    expect(tasks.single.collectionId, 'Errands');
    expect(tasks.single.syncStatus, TaskSyncStatus.pendingCreate);
    expect(tasks.single.recurrenceRule, isNull);
    expect(find.byKey(const ValueKey('repeat-dialog-content')), findsNothing);
    expect(sync.pushCount, 1);
  });

  testWidgets('Batch 6F Compare versions explains a reverted start repair', (
    tester,
  ) async {
    final (:database, :account, :lists) = await twoListCache();
    final now = DateTime.now();
    const rule = 'FREQ=DAILY;COUNT=2';
    String calendar(String summary) =>
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
        'UID:H10\r\nSUMMARY:$summary\r\n'
        'DTSTART;VALUE=DATE:20270121\r\nDUE;VALUE=DATE:20270121\r\n'
        'RRULE:$rule\r\nEXDATE;VALUE=DATE:20270119\r\n'
        'END:VTODO\r\nEND:VCALENDAR\r\n';
    final draft = Task(
      localId: 'h10',
      accountId: account.accountId,
      collectionId: lists.first.collectionId,
      remoteCollectionId: lists.first.collectionId,
      remoteUri: lists.first.collectionUrl.resolve('h10.ics'),
      uid: 'H10',
      etag: '"old"',
      title: 'H10 Renamed',
      status: TaskStatus.needsAction,
      dueAt: DateTime.utc(2027, 1, 21),
      dueIsDateOnly: true,
      recurrenceRule: rule,
      createdAt: now,
      updatedAt: now,
      sourceCalendarData: calendar('H10'),
      sourceTodoIndex: 0,
      syncStatus: TaskSyncStatus.pendingUpdate,
    );
    final server = draft.copyWith(
      etag: '"new"',
      sourceCalendarData: calendar(draft.title),
      syncStatus: TaskSyncStatus.syncConflict,
      conflictDraft: draft,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          cachedHomeDataProvider(account.accountId).overrideWith(
            (ref) async => CachedHomeData(collections: lists, tasks: [server]),
          ),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sync-glance-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review task'));
    await tester.pumpAndSettle();

    expect(find.text('Compare versions'), findsOneWidget);
    final explanation = find.textContaining(
      'The server has the same start and due date.',
    );
    expect(explanation, findsOneWidget);
    final start = AppDateTimeFormatter(
      const AppDateTimePreferences(),
      systemDateFormatter: MaterialLocalizations.of(
        tester.element(find.byType(HomeScreen)),
      ).formatShortDate,
    ).formatRepeatDate(DateTime.utc(2027, 1, 20));
    expect(tester.widget<Text>(explanation).data, contains(start));
    expect(
      find.text('Your changes will replace the server copy on the next sync.'),
      findsNothing,
    );
  });

  Future<void> openTaskReview(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('sync-glance-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review task'));
    await tester.pumpAndSettle();
  }

  Future<({
    SqliteTaskRepository repository,
    List<TaskCollection> lists,
    Task draft,
    Task server,
  })> showBlockedRepeatReview(
    WidgetTester tester, {
    bool editDetails = false,
  }) async {
    final (:database, :account, :lists) = await twoListCache();
    final repository = SqliteTaskRepository(database: database);
    final now = DateTime.now();
    const rule = 'FREQ=DAILY;COUNT=3';
    const originalTitle = 'H07 Exclusion only';
    final serverTitle = editDetails ? 'Server title' : originalTitle;
    String calendar(int start, String title) =>
        'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VTODO\r\n'
        'UID:H07\r\nSUMMARY:$title\r\n'
        'DTSTART;VALUE=DATE:202701$start\r\nDUE;VALUE=DATE:20270120\r\n'
        'RRULE:$rule\r\nEXDATE;VALUE=DATE:20270119\r\n'
        'END:VTODO\r\nEND:VCALENDAR\r\n';
    final draft = Task(
      localId: 'h07',
      accountId: account.accountId,
      collectionId: lists.first.collectionId,
      remoteCollectionId: lists.first.collectionId,
      remoteUri: lists.first.collectionUrl.resolve('h07.ics'),
      uid: 'H07',
      etag: '"old"',
      title: editDetails ? originalTitle : 'H07 Renamed',
      description: editDetails ? 'Offline notes' : null,
      priority: editDetails ? 1 : null,
      status: TaskStatus.needsAction,
      dueAt: DateTime.utc(2027, 1, 20),
      dueIsDateOnly: true,
      recurrenceRule: rule,
      createdAt: now,
      updatedAt: now,
      sourceCalendarData: calendar(20, originalTitle),
      sourceTodoIndex: 0,
      syncStatus: TaskSyncStatus.syncError,
    );
    await repository.updateTask(draft);
    final server = draft.copyWith(
      etag: '"new"',
      title: serverTitle,
      clearDescription: true,
      clearPriority: true,
      dueAt: DateTime.utc(2027, 1, 21),
      dueIsDateOnly: true,
      sourceCalendarData: calendar(19, serverTitle),
      syncStatus: TaskSyncStatus.synced,
    );
    await repository.saveRemoteSnapshot(collections: lists, tasks: [server]);
    final stored = (await repository.loadTasks() as Success<List<Task>>).value;
    expect(stored.single.syncStatus, TaskSyncStatus.syncConflict);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskRepositoryProvider.overrideWith((ref) async => repository),
          taskSyncServiceProvider.overrideWith(
            (ref) async => _SuccessfulTaskSyncService(),
          ),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openTaskReview(tester);
    return (repository: repository, lists: lists, draft: draft, server: server);
  }

  testWidgets('Batch 6G Compare versions keeps only the blocked title', (
    tester,
  ) async {
    final (:repository, :draft, :server, lists: _) =
        await showBlockedRepeatReview(tester);
    expect(find.textContaining('The repeat dates changed'), findsOneWidget);
    expect(find.text(draft.title), findsOneWidget);
    expect(find.text('Keep my changes'), findsNothing);
    expect(find.text('Keep server copy'), findsOneWidget);
    expect(find.text('Decide later'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Keep my title'));
    await tester.pumpAndSettle();
    final saved = (await repository.loadTasks() as Success<List<Task>>).value;
    expect(saved.single.title, draft.title);
    expect(saved.single.dueAt, server.dueAt);
    expect(saved.single.etag, server.etag);
    expect(saved.single.conflictDraft, isNull);
  });

  testWidgets('Batch 6H previews and keeps blocked notes and priority', (
    tester,
  ) async {
    final (:repository, :draft, :server, lists: _) =
        await showBlockedRepeatReview(tester, editDetails: true);
    Finder inDialog(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(text),
    );
    const formatter = AppDateTimeFormatter(AppDateTimePreferences());
    final due = formatter.dueInstant(server.dueAt!, dateOnly: true);
    expect(inDialog('Your changes'), findsOneWidget);
    expect(inDialog(server.title), findsNWidgets(2));
    expect(inDialog('Due ${formatter.formatHumanDate(due)}'), findsNWidgets(2));
    expect(inDialog(draft.description!), findsOneWidget);
    expect(inDialog('Priority High'), findsOneWidget);
    expect(inDialog('Keep my title'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Keep my changes'));
    await tester.pumpAndSettle();
    final saved = (await repository.loadTasks() as Success<List<Task>>).value;
    expect(saved.single.title, server.title);
    expect(saved.single.description, draft.description);
    expect(saved.single.priority, draft.priority);
    expect(saved.single.dueAt, server.dueAt);
    expect(saved.single.etag, server.etag);
    expect(saved.single.conflictDraft, isNull);
  });

  testWidgets('Batch 6H deferring review rechecks the corrected dates', (
    tester,
  ) async {
    final (:repository, :lists, :draft, :server) =
        await showBlockedRepeatReview(tester, editDetails: true);
    expect(find.widgetWithText(FilledButton, 'Keep my changes'), findsOneWidget);
    await tester.tap(find.text('Decide later'));
    await tester.pumpAndSettle();

    final revoked = server.copyWith(
      etag: '"revoked"',
      title: draft.title,
      dueAt: draft.dueAt,
      dueIsDateOnly: true,
      sourceCalendarData: draft.sourceCalendarData,
      sourceTodoIndex: draft.sourceTodoIndex,
    );
    await repository.saveRemoteSnapshot(collections: lists, tasks: [revoked]);
    ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
      listen: false,
    ).invalidate(cachedHomeDataProvider(server.accountId));
    await tester.pumpAndSettle();
    await openTaskReview(tester);
    expect(find.text('Keep server copy'), findsOneWidget);
    expect(find.text('Decide later'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Keep my changes'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Keep my title'), findsNothing);
    final stored = (await repository.loadTasks() as Success<List<Task>>).value;
    expect(stored.single.etag, revoked.etag);
    expect(stored.single.conflictDraft?.description, draft.description);
  });

  testWidgets('review tasks outside Today and compare both lists for a move', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (:database, :account, :lists) = await twoListCache();
    final now = DateTime.now();
    final startDate = DateTime.utc(now.year, now.month, now.day + 14);
    final draft = Task(
      localId: 'move',
      accountId: account.accountId,
      collectionId: 'Errands',
      remoteCollectionId: 'Inbox',
      uid: 'move',
      title: 'My change',
      status: TaskStatus.pending,
      recurrenceRule: 'FREQ=WEEKLY',
      repeatStartDate: startDate,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.pendingUpdate,
    );
    final server = draft.copyWith(
      collectionId: 'Inbox',
      title: 'Move pending',
      sourceCalendarData: 'BEGIN:VCALENDAR\nBEGIN:VTODO\nUID:move\n'
          'ATTACH:https://files.example.test/private\nEND:VTODO\nEND:VCALENDAR',
      status: TaskStatus.failed,
      clearRecurrenceRule: true,
      syncStatus: TaskSyncStatus.syncConflict,
      conflictDraft: draft,
    );
    final other = draft.copyWith(localId: 'other', uid: 'other');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          cachedHomeDataProvider(account.accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: lists,
              tasks: [
                server,
                other.copyWith(
                  title: 'Already done',
                  status: TaskStatus.completed,
                  syncStatus: TaskSyncStatus.syncConflict,
                  conflictDraft: other,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Move pending'), findsNothing);
    expect(find.text('Already done'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('sync-glance-button')));
    await tester.pumpAndSettle();
    expect(find.text('2 tasks need review'), findsOneWidget);
    await tester.tap(find.text('Review tasks'));
    await tester.pumpAndSettle();
    expect(find.text('Already done'), findsOneWidget);
    await tester.tap(find.text('Move pending'));
    await tester.pumpAndSettle();
    expect(find.text('List · Inbox'), findsOneWidget);
    expect(find.text('List · Errands'), findsOneWidget);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.text('Failed'), findsOneWidget);
    final start = MaterialLocalizations.of(
      tester.element(find.byType(HomeScreen)),
    ).formatShortDate(startDate);
    expect(find.text('Starts $start'), findsOneWidget);
    expect(find.text('Keep my changes'), findsOneWidget);
    expect(find.text('No attachments'), findsOneWidget);
    expect(
      find.text('Keeping your changes uses the server’s attachments.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Attachments · 1 file'));
    await tester.pumpAndSettle();
    expect(find.text('Linked file · files.example.test'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
    expect(find.text('Decide later'), findsOneWidget);
  });

  testWidgets('task rows and detail show conflict review state', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-1',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-1@example.com',
                  title: 'Server changed task',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.syncConflict,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Server changed task'), findsWidgets);
    expect(find.text('Needs review'), findsOneWidget);
    // A legacy server-only marker has no draft to compare.
    expect(find.byKey(const ValueKey('sync-review-count')), findsNothing);
    expect(find.byKey(const ValueKey('today-detail-drawer')), findsNothing);
    expect(find.textContaining('orlin loaded the server copy'), findsNothing);

    await tester.tap(find.text('Server changed task').first);
    await tester.pumpAndSettle();

    expect(find.text('Needs review'), findsWidgets);
    expect(find.textContaining('orlin loaded the server copy'), findsOneWidget);
    expect(find.text('Retry sync'), findsNothing);
  });

  testWidgets('wide shell exposes Today Lists Settings and shared detail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-1',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-1@example.com',
                  title: 'First task',
                  description: 'first detail note',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-2',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-2@example.com',
                  title: 'Second task',
                  description: 'second detail note',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    final colorScheme = Theme.of(tester.element(find.byType(HomeScreen)))
        .colorScheme;
    expect(find.text('Today'), findsWidgets);
    final railFinder = find.byKey(const ValueKey('home-navigation-rail'));
    expect(railFinder, findsOneWidget);
    final railMaterial = tester.widget<Material>(railFinder);
    expect(railMaterial.color, colorScheme.surface);
    expect(
      find.descendant(of: railFinder, matching: find.byType(NavigationRail)),
      findsNothing,
    );
    expect(tester.getSize(railFinder).width, 80);
    expect(find.byKey(const ValueKey('today-column-layout')), findsOneWidget);
    expect(find.byKey(const ValueKey('today-task-columns')), findsOneWidget);
    expect(find.byKey(const ValueKey('today-column-overdue')), findsOneWidget);
    for (final group in ['morning', 'afternoon', 'evening']) {
      expect(find.byKey(ValueKey('today-column-$group')), findsNothing);
    }
    expect(find.text('OVERDUE · 2'), findsOneWidget);
    expect(find.textContaining(' · 0'), findsNothing);
    expect(find.text('Nothing scheduled'), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('today-column-overdue'))).width,
      closeTo(
        tester.getSize(find.byKey(const ValueKey('today-task-columns'))).width,
        0.1,
      ),
    );
    expect(find.byKey(const ValueKey('today-list-pane')), findsNothing);
    expect(find.byKey(const ValueKey('today-detail-pane')), findsNothing);
    expect(find.byKey(const ValueKey('today-detail-drawer')), findsNothing);
    expect(find.byKey(const ValueKey('today-quick-add')), findsNothing);
    expect(
      find.byKey(const ValueKey('today-collection-chip-trailing-fade')),
      findsNothing,
    );

    final railToday = find.byKey(const ValueKey('rail-destination-today'));
    final railLists = find.byKey(const ValueKey('rail-destination-lists'));
    final railTodayPill = find.byKey(
      const ValueKey('rail-destination-Today-pill'),
    );
    final railListsPill = find.byKey(
      const ValueKey('rail-destination-Lists-pill'),
    );
    expect(railToday, findsOneWidget);
    expect(railLists, findsOneWidget);
    expect(railTodayPill, findsOneWidget);
    expect(railListsPill, findsOneWidget);
    final railTodayText = find.descendant(
      of: railToday,
      matching: find.text('Today'),
    );
    final railListsText = find.descendant(
      of: railLists,
      matching: find.text('Lists'),
    );
    final railSettingsText = find.descendant(
      of: railFinder,
      matching: find.text('Settings'),
    );
    final railFooterSettings = find.byKey(
      const ValueKey('rail-footer-settings'),
    );
    final railSettingsPill = find.byKey(
      const ValueKey('rail-destination-Settings-pill'),
    );
    expect(railFooterSettings, findsOneWidget);
    expect(railSettingsPill, findsOneWidget);
    for (final pill in [railTodayPill, railListsPill, railSettingsPill]) {
      expect(tester.getSize(pill), const Size(56, 32));
      expect(
        tester.getCenter(pill).dx,
        moreOrLessEquals(tester.getCenter(railFinder).dx, epsilon: 1),
      );
      final pillMaterial = tester.widget<Material>(pill);
      expect(pillMaterial.shape, const StadiumBorder());
      final pillInk = tester.widget<InkWell>(
        find.descendant(of: pill, matching: find.byType(InkWell)),
      );
      expect(pillInk.customBorder, const StadiumBorder());
    }
    expect(
      tester.getTopLeft(railSettingsText).dy,
      greaterThan(tester.getBottomLeft(railListsText).dy),
    );
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: railLists,
              matching: find.byIcon(Symbols.list_alt),
            ),
          )
          .dy,
      greaterThan(tester.getBottomLeft(railTodayText).dy + 12),
    );
    final syncButton = find
        .descendant(of: railFinder, matching: find.byType(IconButton))
        .first;
    expect(
      tester.getBottomLeft(syncButton).dy,
      lessThan(tester.getTopLeft(railFooterSettings).dy),
    );

    final todayIcon = tester.widget<Icon>(
      find.descendant(of: railToday, matching: find.byIcon(Symbols.today)),
    );
    final listsIcon = tester.widget<Icon>(
      find.descendant(of: railLists, matching: find.byIcon(Symbols.list_alt)),
    );
    expect(todayIcon.icon, Symbols.today);
    expect(todayIcon.fill, 1);
    expect(listsIcon.icon, Symbols.list_alt);
    expect(listsIcon.fill, 0);
    for (final icon in [todayIcon, listsIcon]) {
      expect(icon.size, 24);
      expect(icon.weight, 400);
      expect(icon.opticalSize, 24);
    }
    final settingsIcon = tester.widget<Icon>(
      find.descendant(
        of: railFooterSettings,
        matching: find.byIcon(Symbols.settings),
      ),
    );
    expect(settingsIcon.size, 24);
    expect(settingsIcon.fill, 0);
    expect(settingsIcon.weight, 400);
    expect(settingsIcon.opticalSize, 24);
    expect(find.textContaining('Nothing selected'), findsNothing);
    expect(find.text('first detail note'), findsNothing);
    expect(find.text('Account'), findsNothing);
    expect(find.text('Fastmail'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Material && widget.color == colorScheme.surface,
      ),
      findsWidgets,
    );
    final selectedTaskCard = tester.widget<Material>(
      find.byKey(const ValueKey('task-row-card-task-1')),
    );
    final selectedTaskCardShape =
        selectedTaskCard.shape as RoundedRectangleBorder;
    expect(selectedTaskCard.color, Colors.transparent);
    expect(
      selectedTaskCardShape.borderRadius,
      BorderRadius.circular(OrlinRadii.md),
    );
    expect(selectedTaskCardShape.side, BorderSide.none);

    await tester.tap(find.text('First task').first);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('today-detail-drawer')), findsOneWidget);
    // A standard (coplanar) side sheet: no scrim over the list or the rail.
    expect(
      find.byKey(const ValueKey('today-detail-drawer-barrier')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('task-detail-navigation-scrim')),
      findsNothing,
    );
    expect(find.text('first detail note'), findsOneWidget);
    final tappedTaskCard = tester.widget<Material>(
      find.byKey(const ValueKey('task-row-card-task-1')),
    );
    final tappedTaskCardShape = tappedTaskCard.shape as RoundedRectangleBorder;
    expect(tappedTaskCard.color, colorScheme.secondaryContainer);
    expect(
      tappedTaskCardShape.borderRadius,
      BorderRadius.circular(OrlinRadii.md),
    );
    expect(tappedTaskCardShape.side, BorderSide.none);

    // The list stays live beside the sheet: choosing another row swaps the
    // sheet's task without closing it first.
    await tester.tap(find.text('Second task').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-detail-drawer')), findsOneWidget);
    expect(find.text('second detail note'), findsOneWidget);
    expect(find.text('first detail note'), findsNothing);

    // Esc dismisses it...
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-detail-drawer')), findsNothing);

    // ...and so does the close button.
    await tester.tap(find.text('Second task').first);
    await tester.pumpAndSettle();
    expect(find.text('second detail note'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('today-detail-drawer-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-detail-drawer')), findsNothing);

    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('lists-card-grid-overview')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('smart-list-detail-content')),
      findsOneWidget,
    );
    expect(find.textContaining('Select a list'), findsNothing);
    expect(find.text('Tasks in Tasks'), findsNothing);
    expect(find.byTooltip('Back'), findsOneWidget);

    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();

    expect(find.text('Accounts'), findsWidgets);
    final settingsPane = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('settings-list-pane')),
    );
    final settingsPaneDecoration = settingsPane.decoration as BoxDecoration;
    expect(settingsPaneDecoration.color, colorScheme.surface);
    expect(
      settingsPaneDecoration.border,
      Border(right: BorderSide(color: colorScheme.outlineVariant)),
    );
    final settingsDetailTop = tester
        .getTopLeft(find.byKey(const ValueKey('settings-detail-content')))
        .dy;
    expect(settingsDetailTop, closeTo(0, 0.1));
    final settingsListTitle = find.descendant(
      of: find.byKey(const ValueKey('settings-list-pane')),
      matching: find.text('Settings'),
    );
    final settingsDetailTitle = find
        .descendant(
          of: find.byKey(const ValueKey('settings-detail-content')),
          matching: find.text('Accounts'),
        )
        .first;
    expect(
      tester.getTopLeft(settingsDetailTitle).dy,
      closeTo(tester.getTopLeft(settingsListTitle).dy, 0.1),
    );
    final selectedAccountsRow = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('settings-nav-accounts')),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(selectedAccountsRow.color, colorScheme.secondaryContainer);
    final accountsNavLabel = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('settings-nav-accounts')),
        matching: find.text('Accounts'),
      ),
    );
    expect(accountsNavLabel.style?.fontSize, 14);
    expect(accountsNavLabel.style?.fontWeight, FontWeight.w500);
    final unselectedAppearanceRow = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('settings-nav-appearance')),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(unselectedAppearanceRow.color, Colors.transparent);
    final appearanceIcon = tester.widget<Icon>(
      find
          .descendant(
            of: find.byKey(const ValueKey('settings-nav-appearance')),
            matching: find.byIcon(Symbols.palette),
          )
          .first,
    );
    // M3 navigation-drawer icon size, the same as the Lists rows.
    expect(appearanceIcon.size, 24);
    expect(appearanceIcon.weight, 400);
    expect(appearanceIcon.opticalSize, 24);
    expect(appearanceIcon.color, colorScheme.onSurfaceVariant);
    expect(appearanceIcon.fill, 0);

    await tester.tap(find.byKey(const ValueKey('settings-nav-appearance')));
    await tester.pumpAndSettle();

    final selectedAppearanceIcon = tester.widget<Icon>(
      find
          .descendant(
            of: find.byKey(const ValueKey('settings-nav-appearance')),
            matching: find.byIcon(Symbols.palette),
          )
          .first,
    );
    expect(selectedAppearanceIcon.color, colorScheme.onSecondaryContainer);
    expect(selectedAppearanceIcon.fill, 1);
  });

  testWidgets('today column headers stay pinned while their tasks scroll', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-sticky';
    const collectionId = 'collection-sticky';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                for (var index = 0; index < 21; index += 1)
                  Task(
                    localId: 'sticky-task-$index',
                    accountId: accountId,
                    collectionId: collectionId,
                    uid: 'sticky-task-$index@example.com',
                    title: switch (index) {
                      0 => 'Organise an exhibit about Rocks',
                      1 => 'Organise an exhibit about Ferns',
                      _ => 'Overdue task $index',
                    },
                    status: TaskStatus.needsAction,
                    dueAt: now.subtract(const Duration(days: 1)),
                    createdAt: now,
                    updatedAt: now,
                    syncStatus: TaskSyncStatus.synced,
                  ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final header = find.byKey(const ValueKey('today-column-header-overdue'));
    final headerSurface = find.byKey(
      const ValueKey('today-column-header-surface-overdue'),
    );
    final scroll = find.byKey(
      const PageStorageKey<String>('today-column-v2-overdue-scroll'),
    );
    expect(
      find.byKey(const PageStorageKey<String>('today-overdue-scroll')),
      findsNothing,
    );
    expect(header, findsOneWidget);
    expect(headerSurface, findsOneWidget);
    expect(scroll, findsOneWidget);
    expect(find.descendant(of: scroll, matching: header), findsNothing);
    expect(tester.getSize(headerSurface).height, 32);
    expect(
      tester.widget<ColoredBox>(headerSurface).color,
      Theme.of(tester.element(headerSurface)).colorScheme.surface,
    );
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('task-row-card-sticky-task-0')))
          .dy,
      greaterThanOrEqualTo(tester.getBottomLeft(headerSurface).dy),
    );
    final initialHeaderTop = tester.getTopLeft(header).dy;
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: scroll, matching: find.byType(Scrollable)).first,
    );
    expect(scrollable.position.pixels, 0);
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    scrollable.position.jumpTo(
      math.min(300, scrollable.position.maxScrollExtent),
    );
    await tester.pump();

    expect(tester.getTopLeft(header).dy, closeTo(initialHeaderTop, 0.1));
    expect(scrollable.position.pixels, greaterThan(0));

    scrollable.position.jumpTo(0);
    await tester.pump();

    final firstRow = find.byKey(const ValueKey('task-row-card-sticky-task-1'));
    final firstTitle = find.descendant(
      of: firstRow,
      matching: find.text('Organise an exhibit about Ferns'),
    );
    expect(scrollable.position.pixels, 0);
    expect(
      tester.getTopLeft(firstRow).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(headerSurface).dy),
    );
    expect(
      tester.getTopLeft(firstTitle).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(headerSurface).dy),
    );

    scrollable.position.jumpTo(24);
    await tester.pump();
    expect(
      tester.getTopLeft(firstTitle).dy,
      lessThan(tester.getBottomLeft(headerSurface).dy),
    );

    await tester.tap(firstTitle);
    await tester.pumpAndSettle();

    final drawer = find.byKey(const ValueKey('today-detail-drawer'));
    final pageFrame = find.byKey(const ValueKey('today-column-layout'));
    final stackedGroups = find.byKey(
      const ValueKey('today-stacked-task-groups'),
    );
    expect(drawer, findsOneWidget);
    expect(find.byKey(const ValueKey('today-task-columns')), findsNothing);
    expect(stackedGroups, findsOneWidget);
    final drawerRect = tester.getRect(drawer);
    expect(
      tester.getTopLeft(drawer).dy,
      closeTo(tester.getTopLeft(pageFrame).dy, 0.1),
    );
    expect(
      tester.getBottomLeft(drawer).dy,
      closeTo(tester.getBottomLeft(pageFrame).dy, 0.1),
    );
    final drawerSurface = find.byKey(
      const ValueKey('today-detail-drawer-surface'),
    );
    expect(tester.getRect(drawerSurface), tester.getRect(drawer));
    final headerActions = find.byKey(
      const ValueKey('task-detail-header-actions'),
    );
    final moreActions = find.descendant(
      of: drawer,
      matching: find.byTooltip('More actions'),
    );
    final closeAction = find.byKey(const ValueKey('today-detail-drawer-close'));
    final closeButton = tester.widget<IconButton>(closeAction);
    final detailCheckbox = find.byKey(
      const ValueKey('task-detail-checkbox-sticky-task-1'),
    );
    final detailCheckboxInkWell = tester.widget<InkResponse>(
      find.descendant(of: detailCheckbox, matching: find.byType(InkResponse)),
    );
    expect(tester.getSize(headerActions), const Size.square(40));
    expect(
      tester.getCenter(moreActions).dy,
      closeTo(tester.getCenter(closeAction).dy, 0.1),
    );
    expect(
      tester.getRect(moreActions).right,
      closeTo(
        tester.getRect(pageFrame).right - kAppHorizontalContentMargin,
        0.1,
      ),
    );
    expect(
      tester.getCenter(moreActions).dx,
      greaterThan(tester.getCenter(closeAction).dx),
    );
    final drawerTitle = find.descendant(
      of: drawer,
      matching: find.byKey(const ValueKey('task-detail-title-text')),
    );
    final firstLineRegion = find.byKey(
      const ValueKey('task-detail-title-first-line-region'),
    );
    final continuationRegion = find.byKey(
      const ValueKey('task-detail-title-continuation-region'),
    );
    final drawerTitleStyle = tester.widget<AnimatedDefaultTextStyle>(
      find
          .ancestor(
            of: drawerTitle,
            matching: find.byType(AnimatedDefaultTextStyle),
          )
          .first,
    );
    final drawerTitleControl = tester.widget<InkWell>(
      find.byKey(const ValueKey('task-detail-title-control')),
    );
    expect(drawerTitleStyle.style.fontSize, 28);
    expect(tester.getSize(drawerTitle).height, greaterThan(48));
    expect(
      tester.getRect(firstLineRegion).right,
      closeTo(tester.getRect(continuationRegion).right - 40, 0.1),
    );
    final wrappedControl = tester.getRect(
      find.byKey(const ValueKey('task-detail-title-control')),
    );
    expect(
      tester.getRect(continuationRegion).right,
      closeTo(wrappedControl.right - 8, 0.1),
    );
    expect(
      wrappedControl.right,
      closeTo(
        tester
            .getRect(find.byKey(const ValueKey('task-detail-card-grid')))
            .right,
        0.1,
      ),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: moreActions,
      rowBox: find.byKey(const ValueKey('task-detail-card-grid')),
    );
    final firstLineText = find.descendant(
      of: firstLineRegion,
      matching: find.byType(Text),
    );
    final firstLineOpticalCenter =
        tester.getTopLeft(firstLineText).dy +
        tester.getSize(firstLineText).height / 2;
    for (final control in [closeAction, moreActions, detailCheckbox]) {
      expect(tester.getCenter(control).dy, closeTo(firstLineOpticalCenter, 2));
    }
    expect(
      closeButton.style?.overlayColor?.resolve({WidgetState.hovered}),
      Theme.of(tester.element(closeAction)).colorScheme.onSurface
          .withValues(alpha: 0.08),
    );
    expect(
      detailCheckboxInkWell.overlayColor?.resolve({WidgetState.hovered}),
      Theme.of(tester.element(detailCheckbox)).colorScheme.primary
          .withValues(alpha: 0.08),
    );
    expect(
      drawerTitleControl.overlayColor?.resolve({WidgetState.hovered})?.a,
      closeTo(0.08, 0.001),
    );
    expect(tester.getRect(closeAction).left, greaterThan(drawerRect.left));
    expect(tester.getRect(closeAction).right, lessThan(drawerRect.right));
    expect(
      tester.getTopLeft(headerActions).dy,
      closeTo(tester.getTopLeft(drawerTitle).dy - 2, 0.1),
    );
    expect(
      tester.getTopLeft(drawerTitle).dy,
      lessThan(tester.getBottomLeft(headerActions).dy),
    );
    // M3 modal side sheet: surfaceContainerLow, 16dp leading radius, no
    // divider and no shadow.
    final drawerSurfaceMaterial = tester.widget<Material>(drawerSurface);
    expect(
      drawerSurfaceMaterial.color,
      Theme.of(tester.element(drawer)).colorScheme.surfaceContainerLow,
    );
    expect(drawerSurfaceMaterial.elevation, 0);
    expect(
      drawerSurfaceMaterial.shape,
      const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(
          left: Radius.circular(OrlinRadii.lg),
        ),
      ),
    );
    expect(tester.getRect(firstRow).right, lessThan(drawerRect.left));
    // The list pane draws no straight vertical line against the sheet's
    // rounded leading corners.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('today-list-pane')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).border is Border &&
              !(widget.decoration as BoxDecoration).border!.isUniform &&
              ((widget.decoration as BoxDecoration).border! as Border).right !=
                  BorderSide.none,
        ),
      ),
      findsNothing,
    );

    final firstDivider = find.byKey(
      const ValueKey('task-row-divider-sticky-task-0'),
    );
    final secondDivider = find.byKey(
      const ValueKey('task-row-divider-sticky-task-1'),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: find.byKey(const ValueKey('today-view-options-button')),
      rowBox: firstDivider,
    );
    expect(
      tester.widget<Divider>(firstDivider).color,
      Theme.of(tester.element(firstDivider)).colorScheme.outlineVariant,
    );

    await tester.tap(find.byKey(const ValueKey('today-detail-drawer-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-task-columns')), findsOneWidget);
    expect(stackedGroups, findsNothing);
    expect(
      tester.widget<Divider>(firstDivider).color,
      Theme.of(tester.element(firstDivider)).colorScheme.outlineVariant,
    );
    expect(
      tester.widget<Divider>(secondDivider).color,
      Theme.of(tester.element(secondDivider)).colorScheme.outlineVariant,
    );

    final secondRow = find.byKey(const ValueKey('task-row-card-sticky-task-1'));
    final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await hover.addPointer(location: Offset.zero);
    await hover.moveTo(tester.getCenter(secondRow));
    await tester.pump();
    expect(
      tester.widget<Divider>(firstDivider).color,
      Theme.of(tester.element(firstDivider)).colorScheme.outlineVariant,
    );
    expect(
      tester.widget<Divider>(secondDivider).color,
      Theme.of(tester.element(secondDivider)).colorScheme.outlineVariant,
    );
    await hover.removePointer();
    await tester.pump();
  });

  testWidgets('medium Today uses one trailing edge and keeps group counts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(825, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'medium-overdue',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'medium-overdue@example.com',
                  title: 'Medium overdue task',
                  status: TaskStatus.needsAction,
                  dueAt: now.subtract(const Duration(days: 1)),
                  createdAt: now,
                  updatedAt: now,
                  lastSyncedAt: now.toUtc(),
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    final options = find.byKey(const ValueKey('today-view-options-button'));
    final chipRow = find.byKey(const ValueKey('today-collection-chip-row'));
    final groups = find.byKey(const ValueKey('today-stacked-task-groups'));
    final divider = find.byKey(
      const ValueKey('task-row-divider-medium-overdue'),
    );
    final identityDot = find.byKey(
      const ValueKey('task-row-identity-dot-medium-overdue'),
    );
    final overdueHeader = find.text('OVERDUE · 1');
    final todayTitle = find.descendant(
      of: find.byKey(const ValueKey('today-list-pane')),
      matching: find.text('Today'),
    );

    expect(find.byKey(const ValueKey('today-list-pane')), findsOneWidget);
    expect(overdueHeader, findsOneWidget);
    expect(
      825 - tester.getRect(options).right,
      closeTo(kAppHorizontalContentMargin - _headerTargetOverhang(), 0.1),
    );
    expect(
      tester.getRect(chipRow).right,
      closeTo(tester.getRect(options).right - _headerTargetOverhang(), 0.1),
    );
    // Rows (and their groups) reach 16dp past the margin on both sides; the
    // section header sits back on the title's keyline.
    expect(
      tester.getRect(groups).right,
      closeTo(
        tester.getRect(options).right -
            _headerTargetOverhang() +
            kSinglePaneTaskRowBleed,
        0.1,
      ),
    );
    expect(
      tester.getRect(divider).right,
      closeTo(
        tester.getRect(options).right -
            _headerTargetOverhang() +
            kSinglePaneTaskRowBleed,
        0.1,
      ),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: options,
      rowBox: divider,
      rowBleed: kSinglePaneTaskRowBleed,
    );
    expect(
      tester.getRect(identityDot).right,
      closeTo(
        tester.getRect(divider).right -
            kTaskRowHorizontalPadding -
            kSinglePaneTaskRowBleed,
        0.1,
      ),
    );
    expect(
      tester.getTopLeft(overdueHeader).dx,
      closeTo(tester.getTopLeft(todayTitle).dx, 0.1),
    );
    expect(
      tester.getRect(divider).left,
      closeTo(tester.getTopLeft(todayTitle).dx - kSinglePaneTaskRowBleed, 0.1),
    );
    expect(
      tester.getRect(chipRow).left,
      closeTo(tester.getTopLeft(todayTitle).dx, 0.1),
    );

    tester.view.physicalSize = const Size(500, 800);
    await tester.pumpAndSettle();
    final compactSync = find.byKey(
      const ValueKey('compact-header-sync-glance'),
    );
    expect(compactSync, findsOneWidget);
    final compactSyncButton = find.descendant(
      of: compactSync,
      matching: find.byKey(const ValueKey('sync-glance-button')),
    );
    expect(compactSyncButton, findsOneWidget);
    expect(tester.getSize(compactSyncButton), const Size.square(48));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('today-list-pane')),
        matching: compactSync,
      ),
      findsOneWidget,
    );
    expect(
      tester.getRect(divider).right,
      closeTo(
        tester.getRect(options).right -
            _headerTargetOverhang() +
            kSinglePaneTaskRowBleed,
        0.1,
      ),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: options,
      rowBox: divider,
      rowBleed: kSinglePaneTaskRowBleed,
    );

    final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await hover.addPointer(location: Offset.zero);
    await hover.moveTo(tester.getCenter(compactSyncButton));
    await tester.pump();
    final compactSyncTooltip = find.byKey(
      const ValueKey('sync-glance-tooltip'),
    );
    expect(compactSyncTooltip, findsOneWidget);
    expect(
      tester.getRect(compactSyncTooltip).top -
          tester.getRect(compactSyncButton).bottom,
      closeTo(8, 0.1),
    );

    await hover.moveTo(tester.getCenter(options));
    await tester.pump(const Duration(seconds: 1));
    expect(compactSyncTooltip, findsNothing);
    final optionsTooltip = find.byKey(const ValueKey('view-options-tooltip'));
    expect(optionsTooltip, findsOneWidget);
    expect(
      tester.getRect(optionsTooltip).top - tester.getRect(options).bottom,
      closeTo(8, 0.1),
    );
    expect(
      tester.getRect(optionsTooltip).right,
      closeTo(tester.getRect(options).right, 0.1),
    );
    final optionsTooltipDecoration =
        tester.widget<DecoratedBox>(optionsTooltip).decoration as BoxDecoration;
    expect(
      optionsTooltipDecoration.color,
      Theme.of(tester.element(options)).colorScheme.inverseSurface,
    );
    await hover.removePointer();
    await tester.pump();
    await tester.tap(compactSyncButton);
    await tester.pumpAndSettle();
    final compactSyncPopover = find.byKey(
      const ValueKey('sync-glance-popover-surface'),
    );
    expect(compactSyncPopover, findsOneWidget);
    expect(
      tester.getRect(compactSyncPopover).top -
          tester.getRect(compactSyncButton).bottom,
      closeTo(8, 0.1),
    );
    expect(
      tester.getRect(compactSyncPopover).right,
      closeTo(tester.getRect(compactSyncButton).right, 0.1),
    );
    expect(
      tester.view.physicalSize.width - tester.getRect(compactSyncPopover).right,
      greaterThanOrEqualTo(16),
    );
  });

  testWidgets('content columns fill large and freeze at extra large', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime(2026, 6, 23, 10);
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-1',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-1@example.com',
                  title: 'Width check task',
                  description: 'detail content',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    final todayOptionsButton = find.byKey(
      const ValueKey('today-view-options-button'),
    );
    final todayChipRow = find.byKey(
      const ValueKey('today-collection-chip-row'),
    );
    final todayColumns = find.byKey(const ValueKey('today-task-columns'));
    final todayTitle = find.descendant(
      of: find.byKey(const ValueKey('today-column-layout')),
      matching: find.text('Today'),
    );
    expect(
      1400 - tester.getRect(todayOptionsButton).right,
      closeTo(kAppHorizontalContentMargin - _headerTargetOverhang(), 0.1),
    );
    expect(
      tester.getRect(todayColumns).right,
      closeTo(
        tester.getRect(todayOptionsButton).right - _headerTargetOverhang(),
        0.1,
      ),
    );
    expect(
      tester.getRect(todayColumns).left,
      closeTo(tester.getTopLeft(todayTitle).dx, 0.1),
    );
    expect(
      tester.getRect(todayChipRow).left,
      closeTo(tester.getTopLeft(todayTitle).dx, 0.1),
    );
    final todaySectionLabel = find.descendant(
      of: find.byKey(const ValueKey('today-column-header-overdue')),
      matching: find.text('OVERDUE · 1'),
    );
    final todayTaskDivider = find.byKey(
      const ValueKey('task-row-divider-task-1'),
    );
    expect(
      tester.getRect(todayTaskDivider).left,
      closeTo(tester.getRect(todayColumns).left, 0.1),
    );
    expect(
      tester.getTopLeft(todaySectionLabel).dx -
          tester.getRect(todayTaskDivider).left,
      closeTo(kTaskRowHorizontalPadding, 0.1),
    );
    expect(
      tester.getRect(todayTaskDivider).right,
      closeTo(
        tester.getRect(todayOptionsButton).right - _headerTargetOverhang(),
        0.1,
      ),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: todayOptionsButton,
      rowBox: todayTaskDivider,
    );

    for (final width in [1000.0, 1800.0]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(todayTaskDivider).right,
        closeTo(
          tester.getRect(todayOptionsButton).right - _headerTargetOverhang(),
          0.1,
        ),
      );
      _expectTrailingGlyphAligned(
        tester,
        action: todayOptionsButton,
        rowBox: todayTaskDivider,
      );
    }

    await tester.tap(
      find.descendant(
        of: todayColumns,
        matching: find.text('Width check task'),
      ),
    );
    await tester.pumpAndSettle();
    final wideTodayDrawer = find.byKey(const ValueKey('today-detail-drawer'));
    final wideTodayDrawerRect = tester.getRect(wideTodayDrawer);
    expect(todayColumns, findsOneWidget);
    expect(
      find.byKey(const ValueKey('today-stacked-task-groups')),
      findsNothing,
    );
    expect(
      tester.getRect(todayColumns).right,
      closeTo(wideTodayDrawerRect.left - kAppHorizontalContentMargin, 0.1),
    );
    expect(
      tester.getRect(todayOptionsButton).right,
      closeTo(
        wideTodayDrawerRect.left -
            kAppHorizontalContentMargin +
            _headerTargetOverhang(),
        0.1,
      ),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: todayOptionsButton,
      rowBox: todayTaskDivider,
    );
    await tester.tap(find.byKey(const ValueKey('today-detail-drawer-close')));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(1400, 800);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    final listActionsButton = find.byKey(const ValueKey('list-actions-button'));
    final currentListDetail = find.byKey(
      const ValueKey('smart-list-detail-content'),
    );
    final listTaskDivider = find.descendant(
      of: currentListDetail,
      matching: find.byKey(const ValueKey('task-row-divider-task-1')),
    );
    final activeSectionLabel = find.descendant(
      of: currentListDetail,
      matching: find.text('ACTIVE · 1'),
    );
    expect(
      1400 - tester.getRect(listActionsButton).right,
      closeTo(kAppHorizontalContentMargin - _headerTargetOverhang(), 0.1),
    );
    expect(
      tester.getRect(listTaskDivider).right,
      closeTo(
        tester.getRect(listActionsButton).right - _headerTargetOverhang(),
        0.1,
      ),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: listActionsButton,
      rowBox: listTaskDivider,
    );
    expect(
      tester.getTopLeft(activeSectionLabel).dx -
          tester.getRect(listTaskDivider).left,
      closeTo(kTaskRowHorizontalPadding, 0.1),
    );

    for (final width in [1000.0, 1800.0]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpAndSettle();
      expect(
        width - tester.getRect(listActionsButton).right,
        closeTo(kAppHorizontalContentMargin - _headerTargetOverhang(), 0.1),
      );
      expect(
        tester.getRect(listTaskDivider).right,
        closeTo(
          tester.getRect(listActionsButton).right - _headerTargetOverhang(),
          0.1,
        ),
      );
      _expectTrailingGlyphAligned(
        tester,
        action: listActionsButton,
        rowBox: listTaskDivider,
      );
    }

    await tester.tap(
      find.descendant(
        of: currentListDetail,
        matching: find.text('Width check task'),
      ),
    );
    await tester.pumpAndSettle();
    final wideListsDrawerRect = tester.getRect(
      find.byKey(const ValueKey('today-detail-drawer')),
    );
    expect(
      tester.getRect(currentListDetail).right,
      closeTo(wideListsDrawerRect.left - kAppHorizontalContentMargin, 0.1),
    );
    expect(
      tester.getRect(listActionsButton).right,
      closeTo(
        wideListsDrawerRect.left -
            kAppHorizontalContentMargin +
            _headerTargetOverhang(),
        0.1,
      ),
    );
    expect(
      tester.getRect(listTaskDivider).right,
      lessThan(wideListsDrawerRect.left),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: listActionsButton,
      rowBox: listTaskDivider,
    );
    expect(
      1800 - tester.getRect(find.byTooltip('More actions')).right,
      closeTo(kAppHorizontalContentMargin, 0.1),
    );
    await tester.tap(find.byKey(const ValueKey('today-detail-drawer-close')));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(1400, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();

    final settingsDividerX = tester
        .getTopRight(find.byKey(const ValueKey('settings-list-pane')))
        .dx;
    final largeSettingsRect = tester.getRect(
      find.byKey(const ValueKey('settings-detail-content')),
    );
    expect(
      largeSettingsRect.left - settingsDividerX,
      closeTo(kAppHorizontalContentMargin, 0.1),
    );
    expect(
      1400 - largeSettingsRect.right,
      closeTo(kAppHorizontalContentMargin, 0.1),
    );
    expect(largeSettingsRect.width, lessThan(kMaxContentWidth));

    tester.view.physicalSize = const Size(2200, 800);
    await tester.pumpAndSettle();

    final extraLargeSettingsRect = tester.getRect(
      find.byKey(const ValueKey('settings-detail-content')),
    );
    expect(
      extraLargeSettingsRect.left - settingsDividerX,
      closeTo(kAppHorizontalContentMargin, 0.1),
    );
    expect(extraLargeSettingsRect.width, kMaxContentWidth);
    expect(
      2200 - extraLargeSettingsRect.right,
      greaterThan(kAppHorizontalContentMargin),
    );
    expect(
      tester
          .getSize(
            find.byKey(const ValueKey('settings-account-card-account-1')),
          )
          .width,
      kMaxContentWidth,
    );
  });

  testWidgets('today collection chips filter tasks and detail pane', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'work',
                  accountId: accountId,
                  displayName: 'Work',
                  collectionUrl: Uri.parse('https://caldav.example.com/work/'),
                ),
                TaskCollection(
                  collectionId: 'home',
                  accountId: accountId,
                  displayName: 'Home',
                  collectionUrl: Uri.parse('https://caldav.example.com/home/'),
                ),
                TaskCollection(
                  collectionId: 'later',
                  accountId: accountId,
                  displayName: 'Later',
                  collectionUrl: Uri.parse('https://caldav.example.com/later/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-work',
                  accountId: accountId,
                  collectionId: 'work',
                  uid: 'task-work@example.com',
                  title: 'Work task',
                  description: 'work detail note',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(now.year, now.month, now.day - 1),
                  dueIsDateOnly: true,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-home',
                  accountId: accountId,
                  collectionId: 'home',
                  uid: 'task-home@example.com',
                  title: 'Home task',
                  description: 'home detail note',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(now.year, now.month, now.day),
                  dueIsDateOnly: true,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-later',
                  accountId: accountId,
                  collectionId: 'later',
                  uid: 'task-later@example.com',
                  title: 'Later task',
                  status: TaskStatus.needsAction,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Work task'), findsWidgets);
    expect(find.text('Home task'), findsWidgets);
    expect(find.text('OVERDUE · 1'), findsOneWidget);
    expect(find.text('ANYTIME · 1'), findsOneWidget);
    expect(find.textContaining(' · 0'), findsNothing);
    expect(find.text('Nothing scheduled'), findsNothing);
    final workChip = find.byKey(const ValueKey('filter-chip-Work'));
    expect(workChip, findsOneWidget);
    expect(find.byKey(const ValueKey('filter-chip-Home')), findsOneWidget);
    expect(find.byKey(const ValueKey('filter-chip-Later')), findsNothing);
    final colorScheme = Theme.of(tester.element(find.byType(HomeScreen)))
        .colorScheme;
    final workChipMaterial = tester.widget<Material>(workChip);
    final workChipShape = workChipMaterial.shape! as RoundedRectangleBorder;
    final workChipLabelStyle = tester.widget<DefaultTextStyle>(
      find
          .ancestor(
            of: find.descendant(of: workChip, matching: find.text('Work')),
            matching: find.byType(DefaultTextStyle),
          )
          .first,
    );
    expect(workChipMaterial.color, Colors.transparent);
    expect(workChipShape.side, BorderSide(color: colorScheme.outline));
    expect(workChipLabelStyle.style.color, colorScheme.onSurfaceVariant);

    await tester.tap(find.byKey(const ValueKey('filter-chip-Home')));
    await tester.pumpAndSettle();

    expect(find.text('Work task'), findsNothing);
    expect(find.text('Home task'), findsWidgets);
    expect(find.textContaining('OVERDUE'), findsNothing);
    expect(find.text('ANYTIME · 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('today-column-anytime')), findsOneWidget);
    expect(find.textContaining(' · 0'), findsNothing);
    expect(find.text('Nothing scheduled'), findsNothing);
    expect(find.byKey(const ValueKey('today-detail-drawer')), findsNothing);
    expect(find.text('home detail note'), findsNothing);
    final filteredHomeRow = find.byKey(
      const ValueKey('task-row-card-task-home'),
    );
    expect(
      find.descendant(of: filteredHomeRow, matching: find.text('Home')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('task-row-identity-dot-task-home')),
      findsNothing,
    );

    await tester.tap(find.text('Home task').first);
    await tester.pumpAndSettle();

    expect(find.text('home detail note'), findsOneWidget);
    final anytimeAnchor = find.byKey(
      const ValueKey('today-stacked-group-header-anytime'),
    );
    final stackedList = find.byKey(
      const PageStorageKey<String>('today-task-list-scroll'),
    );
    expect(anytimeAnchor, findsOneWidget);
    expect(
      tester.getTopLeft(anytimeAnchor).dy,
      closeTo(tester.getTopLeft(stackedList).dy, 0.1),
    );
    expect(find.text('Work task'), findsNothing);
    expect(find.text('Home task'), findsWidgets);
  });

  testWidgets(
    'today drag and overdue complete work with reminders and the drawer open',
    (tester) async {
      tester.view.physicalSize = const Size(1900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now();
      if (now.hour >= 22) {
        return;
      }
      final (targetGroup, targetHour) = switch (now.hour) {
        < 11 => ('morning', 11),
        < 12 => ('later', 17),
        // Keep the target in the future through the 21:00 hour.
        _ => ('evening', 22),
      };

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accountRepository = SqliteAccountRepository(database: database);
      final taskRepository = SqliteTaskRepository(database: database);
      const accountId = 'account-1';
      const collectionId = 'personal';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now.toUtc(),
        updatedAt: now.toUtc(),
      );
      final collection = TaskCollection(
        collectionId: collectionId,
        accountId: accountId,
        displayName: 'Personal',
        collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
      );
      final targetDue = DateTime(
        now.year,
        now.month,
        now.day,
        targetHour,
        0,
      ).toUtc();
      final overdueDue = DateTime(now.year, now.month, now.day - 3, 13).toUtc();
      await accountRepository.saveAccount(account);
      await TaskCreationPreferencesRepository(database: database)
          .savePreferences(
            TaskCreationPreferences(
              morningTime: TimeOfDay(
                hour: targetGroup == 'morning' ? targetHour : 9,
                minute: 0,
              ),
              afternoonTime: TimeOfDay(
                hour: targetGroup == 'later' ? targetHour : 13,
                minute: 0,
              ),
              eveningTime: TimeOfDay(
                hour: targetGroup == 'evening' ? targetHour : 18,
                minute: 0,
              ),
            ),
          );
      await taskRepository.saveRemoteSnapshot(
        collections: [collection],
        tasks: [
          Task(
            localId: 'overdue-a',
            accountId: accountId,
            collectionId: collectionId,
            uid: 'overdue-a@example.com',
            title: 'Overdue A',
            status: TaskStatus.needsAction,
            dueAt: overdueDue,
            reminderAt: overdueDue.subtract(const Duration(minutes: 15)),
            createdAt: now.toUtc(),
            updatedAt: now.toUtc(),
            syncStatus: TaskSyncStatus.synced,
          ),
          Task(
            localId: 'overdue-b',
            accountId: accountId,
            collectionId: collectionId,
            uid: 'overdue-b@example.com',
            title: 'Overdue B',
            status: TaskStatus.needsAction,
            dueAt: overdueDue,
            createdAt: now.toUtc(),
            updatedAt: now.toUtc(),
            syncStatus: TaskSyncStatus.synced,
          ),
          Task(
            localId: 'target',
            accountId: accountId,
            collectionId: collectionId,
            uid: 'target@example.com',
            title: 'Target task',
            status: TaskStatus.needsAction,
            dueAt: targetDue,
            createdAt: now.toUtc(),
            updatedAt: now.toUtc(),
            syncStatus: TaskSyncStatus.synced,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith(
              (ref) async => _SuccessfulTaskSyncService(),
            ),
          ],
          child: MaterialApp(home: HomeScreen(account: account)),
        ),
      );
      await tester.pumpAndSettle();

      // Open the drawer on an unrelated task, as in normal use.
      await tester.tap(find.text('Target task').first);
      await tester.pumpAndSettle();
      final overdueColumn = find.byKey(const ValueKey('today-column-overdue'));
      final targetColumn = find.byKey(ValueKey('today-column-$targetGroup'));
      expect(overdueColumn, findsOneWidget);
      expect(targetColumn, findsOneWidget);

      await tester.dragFrom(
        tester.getCenter(find.text('Overdue A').first),
        tester.getCenter(targetColumn) -
            tester.getCenter(find.text('Overdue A').first),
        touchSlopY: 0,
      );
      await tester.pumpAndSettle();
      if (targetGroup == 'later') {
        // A drop into Later asks which time; take the Afternoon one.
        await tester.tap(find.text('Afternoon'));
        await tester.pumpAndSettle();
      }

      var tasks =
          (await taskRepository.loadTasks() as Success<List<Task>>).value;
      final dragged = tasks.firstWhere((task) => task.localId == 'overdue-a');
      expect(dragged.dueAt!.toLocal().hour, targetHour);
      expect(
        dragged.reminderAt,
        dragged.dueAt!.subtract(const Duration(minutes: 15)),
      );
      // Complete the other overdue task from the overdue column.
      await tester.tap(
        find.byKey(const ValueKey('task-row-checkbox-overdue-b')),
      );
      await tester.pumpAndSettle();
      tasks = (await taskRepository.loadTasks() as Success<List<Task>>).value;
      expect(
        tasks.firstWhere((task) => task.localId == 'overdue-b').status,
        TaskStatus.completed,
      );
    },
  );

  testWidgets('dropping into Later asks which time to use', (tester) async {
    tester.view.physicalSize = const Size(1900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Later (Afternoon + Evening folded together) only exists before noon.
    final now = DateTime.now();
    if (now.hour >= 12) {
      return;
    }

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    const accountId = 'account-1';
    const collectionId = 'personal';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now.toUtc(),
      updatedAt: now.toUtc(),
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
    );
    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        Task(
          localId: 'overdue',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'overdue@example.com',
          title: 'Overdue task',
          status: TaskStatus.needsAction,
          dueAt: DateTime(now.year, now.month, now.day - 2, 10).toUtc(),
          createdAt: now.toUtc(),
          updatedAt: now.toUtc(),
          syncStatus: TaskSyncStatus.synced,
        ),
        Task(
          localId: 'already-later',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'already-later@example.com',
          title: 'Already later task',
          status: TaskStatus.needsAction,
          dueAt: DateTime(now.year, now.month, now.day, 15).toUtc(),
          createdAt: now.toUtc(),
          updatedAt: now.toUtc(),
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith(
            (ref) async => _SuccessfulTaskSyncService(),
          ),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );
    await tester.pumpAndSettle();

    final laterColumn = find.byKey(const ValueKey('today-column-later'));
    expect(laterColumn, findsOneWidget);

    /// Drops the overdue task at the centre of Later and returns that point.
    Future<Offset> dropOverdueIntoLater({bool settle = true}) async {
      final source = find.text('Overdue task').first;
      final dropPoint = tester.getCenter(laterColumn);
      final drag = await tester.startGesture(
        tester.getCenter(source),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(0, 10));
      await tester.pump();
      await drag.moveTo(dropPoint);
      await tester.pump();
      // The area is the drop target: rows under the pointer must not also
      // light up with hover.
      expect(
        tester
            .widgetList<IgnorePointer>(
              find.descendant(
                of: laterColumn,
                matching: find.byType(IgnorePointer),
              ),
            )
            .any((region) => region.ignoring),
        isTrue,
      );
      await drag.up();
      if (settle) {
        await tester.pumpAndSettle();
      }
      return dropPoint;
    }

    Future<DateTime> overdueDue() async {
      final tasks =
          (await taskRepository.loadTasks() as Success<List<Task>>).value;
      return tasks.firstWhere((task) => task.localId == 'overdue').dueAt!;
    }

    final originalDue = await overdueDue();

    // The drop asks instead of guessing; dismissing it changes nothing.
    final dropPoint = await dropOverdueIntoLater(settle: false);
    final menu = find.byKey(const ValueKey('later-time-menu'));
    // It fades in (the shared menu reveal) rather than snapping on.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final revealOpacity = tester
        .widget<Opacity>(
          find.descendant(of: menu, matching: find.byType(Opacity)).first,
        )
        .opacity;
    expect(revealOpacity, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
    // It hangs from the column header, left-aligned with its label — the same
    // place wherever in the column the row was dropped.
    final headerLabel = find.descendant(
      of: find.byKey(const ValueKey('today-column-header-later')),
      matching: find.byType(Text),
    );
    final headerSurface = find.byKey(
      const ValueKey('today-column-header-surface-later'),
    );
    expect(
      tester.getTopLeft(menu).dx,
      closeTo(tester.getTopLeft(headerLabel).dx, 1),
    );
    expect(
      tester.getTopLeft(menu).dy,
      closeTo(tester.getBottomLeft(headerSurface).dy, 1),
    );
    expect(dropPoint, isNot(tester.getTopLeft(menu)));
    // The times fit on one line beside their labels.
    for (final time
        in find
            .descendant(of: menu, matching: find.textContaining(':00'))
            .evaluate()) {
      expect(tester.getSize(find.byWidget(time.widget)).height, lessThan(24));
    }
    expect(find.byKey(const ValueKey('later-time-menu')), findsOneWidget);
    expect(find.text('Set time'.toUpperCase()), findsOneWidget);
    expect(find.text('Afternoon'), findsOneWidget);
    expect(find.text('Evening'), findsOneWidget);
    // Each choice shows the quick-set time it will use.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('later-time-menu')),
        matching: find.textContaining(':00'),
      ),
      findsNWidgets(2),
    );
    // Clicking away dismisses it.
    await tester.tapAt(const Offset(1400, 880));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('later-time-menu')), findsNothing);
    expect(await overdueDue(), originalDue);

    // Choosing a time applies it, today.
    await dropOverdueIntoLater();
    await tester.tap(find.text('Evening'));
    await tester.pumpAndSettle();
    final moved = (await overdueDue()).toLocal();
    expect(DateUtils.dateOnly(moved), DateUtils.dateOnly(now));
    expect(moved.hour, 18);
    expect(moved.minute, 0);

    // Reordering inside Later (already there) never asks.
    await tester.drag(
      find.text('Already later task').first,
      const Offset(0, 40),
      touchSlopY: 0,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('later-time-menu')), findsNothing);
  });

  testWidgets('today columns drag an overdue task into a future time bucket', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final (targetGroup, targetHour) = switch (now.hour) {
      < 11 => ('morning', 11),
      < 12 => ('later', 17),
      < 17 => ('afternoon', 17),
      < 23 => ('evening', 23),
      _ => ('evening', 23),
    };
    if (now.hour == 23 && now.minute >= 45) {
      return;
    }

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    const accountId = 'account-1';
    const collectionId = 'personal';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now.toUtc(),
      updatedAt: now.toUtc(),
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
    );
    final targetDue = DateTime(
      now.year,
      now.month,
      now.day,
      targetHour,
      0,
    ).toUtc();
    await accountRepository.saveAccount(account);
    await TaskCreationPreferencesRepository(database: database).savePreferences(
      TaskCreationPreferences(
        morningTime: TimeOfDay(
          hour: targetGroup == 'morning' ? targetHour : 9,
          minute: 0,
        ),
        // A drop into Later (before the cut-off) takes the Afternoon time.
        afternoonTime: TimeOfDay(
          hour: targetGroup == 'afternoon' || targetGroup == 'later'
              ? targetHour
              : 13,
          minute: 0,
        ),
        eveningTime: TimeOfDay(
          hour: targetGroup == 'evening' ? targetHour : 18,
          minute: 0,
        ),
      ),
    );
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        Task(
          localId: 'task-overdue-drag-second',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'task-overdue-drag-second@example.com',
          title: 'Second overdue drag task',
          status: TaskStatus.needsAction,
          dueAt: now.subtract(const Duration(days: 2)).toUtc(),
          createdAt: now.toUtc(),
          updatedAt: now.toUtc(),
          syncStatus: TaskSyncStatus.synced,
        ),
        Task(
          localId: 'task-overdue-drag',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'task-overdue-drag@example.com',
          title: 'Overdue drag task',
          status: TaskStatus.needsAction,
          dueAt: now.subtract(const Duration(days: 1)).toUtc(),
          createdAt: now.toUtc(),
          updatedAt: now.toUtc(),
          syncStatus: TaskSyncStatus.synced,
        ),
        Task(
          localId: 'task-target-column',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'task-target-column@example.com',
          title: 'Target column task',
          status: TaskStatus.needsAction,
          dueAt: targetDue,
          createdAt: now.toUtc(),
          updatedAt: now.toUtc(),
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith(
            (ref) async => _SuccessfulTaskSyncService(),
          ),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );
    await tester.pumpAndSettle();

    final source = find.text('Overdue drag task').first;
    final targetColumn = find.byKey(ValueKey('today-column-$targetGroup'));
    final overdueColumn = find.byKey(const ValueKey('today-column-overdue'));
    expect(source, findsOneWidget);
    expect(targetColumn, findsOneWidget);

    final invalidDrag = await tester.startGesture(
      tester.getCenter(find.text('Target column task').first),
    );
    await invalidDrag.moveTo(tester.getCenter(overdueColumn));
    await tester.pump();
    final invalidDropSurface = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('today-column-drop-surface-overdue')),
    );
    expect(
      (invalidDropSurface.decoration as BoxDecoration).border,
      Border.all(
        color: Theme.of(tester.element(overdueColumn)).colorScheme.error,
        width: 2,
      ),
    );
    // The column also says why, and the pointer shows a not-allowed cursor.
    expect(
      find.descendant(
        of: overdueColumn,
        matching: find.byKey(
          const ValueKey('today-column-drop-notice-overdue'),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Overdue is set by the due time'),
      findsOneWidget,
    );
    // It is the snackbar's recipe (read from the theme), not a custom alert.
    final dropNotice = find.byKey(
      const ValueKey('today-column-drop-notice-overdue'),
    );
    final noticeTheme = Theme.of(tester.element(dropNotice));
    // It sits on the row inset grid: its left edge is the section label's, and
    // it stops 14dp inside the column gutter on the right — not flush with the
    // column edge or its error outline.
    final noticeRect = tester.getRect(dropNotice);
    expect(
      noticeRect.left,
      closeTo(
        tester
            .getTopLeft(
              find.descendant(
                of: find.byKey(const ValueKey('today-column-header-overdue')),
                matching: find.byType(Text),
              ),
            )
            .dx,
        0.1,
      ),
    );
    expect(
      tester.getRect(overdueColumn).right - noticeRect.right,
      kTodayColumnGutter + kTaskRowHorizontalPadding,
    );
    final noticeMaterial = tester.widget<Material>(
      find.descendant(of: dropNotice, matching: find.byType(Material)).first,
    );
    expect(noticeMaterial.color, noticeTheme.colorScheme.inverseSurface);
    expect(
      noticeMaterial.shape,
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(OrlinRadii.xs),
      ),
    );
    expect(noticeMaterial.elevation, 6);
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: dropNotice,
              matching: find.textContaining('Overdue is set by the due time'),
            ),
          )
          .style
          ?.color,
      noticeTheme.colorScheme.onInverseSurface,
    );
    expect(
      tester
          .widgetList<MouseRegion>(
            find.descendant(
              of: overdueColumn,
              matching: find.byType(MouseRegion),
            ),
          )
          .any((region) => region.cursor == SystemMouseCursors.forbidden),
      isTrue,
    );
    await invalidDrag.up();
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('today-column-drop-notice-overdue')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: targetColumn,
        matching: find.text('Target column task'),
      ),
      findsOneWidget,
    );

    await tester.dragFrom(
      tester.getCenter(source),
      tester.getCenter(targetColumn) - tester.getCenter(source),
      touchSlopY: 0,
    );
    await tester.pumpAndSettle();
    if (targetGroup == 'later') {
      // A drop into Later asks which time; take the Afternoon one.
      await tester.tap(find.text('Afternoon'));
      await tester.pumpAndSettle();
    }

    expect(
      find.descendant(
        of: targetColumn,
        matching: find.text('Overdue drag task'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('today-column-overdue')),
        matching: find.text('Overdue drag task'),
      ),
      findsNothing,
    );
    expect(find.text('Second overdue drag task'), findsOneWidget);

    // The second drag uses a mouse pointer (Windows / macOS), not a touch.
    final secondSource = find.text('Second overdue drag task').first;
    final mouseDrag = await tester.startGesture(
      tester.getCenter(secondSource),
      kind: PointerDeviceKind.mouse,
    );
    await mouseDrag.moveBy(const Offset(0, 10));
    await tester.pump();
    await mouseDrag.moveTo(tester.getCenter(targetColumn));
    await tester.pump();
    // The hairline belongs to the list, not the row: only the one in the list
    // exists while the row is being dragged (the feedback has none).
    expect(
      find.byKey(const ValueKey('task-row-divider-task-overdue-drag-second')),
      findsOneWidget,
    );
    await mouseDrag.up();
    await tester.pumpAndSettle();
    if (targetGroup == 'later') {
      // A drop into Later asks which time; take the Afternoon one.
      await tester.tap(find.text('Afternoon'));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const ValueKey('today-column-overdue')), findsNothing);

    final reloadedTasks =
        (await taskRepository.loadTasks() as Success<List<Task>>).value;
    final draggedTasks = reloadedTasks
        .where((task) => task.localId.startsWith('task-overdue-drag'))
        .toList(growable: false);
    expect(draggedTasks, hasLength(2));
    for (final task in draggedTasks) {
      final displayDue = task.dueAt!.toLocal();
      expect(displayDue.hour, targetHour);
      expect(displayDue.minute, 0);
      expect(task.manualOrder, isNotNull);
    }
    expect(draggedTasks.map((task) => task.manualOrder).toSet(), hasLength(2));

    await tester.longPress(
      find.byKey(const ValueKey('task-row-card-task-overdue-drag')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bulk-selection-bar')), findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey('task-row-selection-checkbox-task-overdue-drag'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('today collection chips pin All and scroll horizontally', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                for (final name in [
                  'Family',
                  'Garden Club',
                  'Kids',
                  'Personal',
                  'Shopping',
                  'Work',
                  'Health',
                  'Errands',
                  'Admin',
                  'Bills',
                  'Garden',
                  'Future',
                ])
                  TaskCollection(
                    collectionId: name.toLowerCase().replaceAll(' ', '-'),
                    accountId: accountId,
                    displayName: name,
                    collectionUrl: Uri.parse(
                      'https://caldav.example.com/${name.toLowerCase().replaceAll(' ', '-')}/',
                    ),
                    calendarColorHex: name == 'Garden Club' ? '#FF0000' : null,
                  ),
              ],
              tasks: [
                for (final name in [
                  'Family',
                  'Garden Club',
                  'Kids',
                  'Personal',
                  'Shopping',
                  'Work',
                  'Health',
                  'Errands',
                  'Admin',
                  'Bills',
                  'Garden',
                ])
                  Task(
                    localId: 'task-${name.toLowerCase().replaceAll(' ', '-')}',
                    accountId: accountId,
                    collectionId: name.toLowerCase().replaceAll(' ', '-'),
                    uid:
                        'task-${name.toLowerCase().replaceAll(' ', '-')}@example.com',
                    title: '$name task',
                    status: TaskStatus.needsAction,
                    dueAt: now,
                    createdAt: now,
                    updatedAt: now,
                    syncStatus: TaskSyncStatus.synced,
                  ),
                Task(
                  localId: 'task-future',
                  accountId: accountId,
                  collectionId: 'future',
                  uid: 'task-future@example.com',
                  title: 'Future task',
                  status: TaskStatus.needsAction,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    final colorScheme = Theme.of(tester.element(find.byType(HomeScreen)))
        .colorScheme;
    final allChip = tester.widget<Material>(
      find.byKey(const ValueKey('filter-chip-All')),
    );
    final allChipShape = allChip.shape as RoundedRectangleBorder;
    final allChipInkWell = tester.widget<InkWell>(
      find.descendant(
        of: find.byKey(const ValueKey('filter-chip-All')),
        matching: find.byType(InkWell),
      ),
    );
    expect(allChip.color, colorScheme.secondaryContainer);
    expect(allChipShape.side, BorderSide.none);
    expect(
      allChipInkWell.overlayColor?.resolve({WidgetState.hovered}),
      colorScheme.onSecondaryContainer.withValues(alpha: 0.08),
    );
    expect(
      allChipInkWell.overlayColor?.resolve({WidgetState.pressed}),
      colorScheme.onSecondaryContainer.withValues(alpha: 0.10),
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('filter-chip-All')),
        matching: find.byKey(const ValueKey('filter-chip-All-check')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('filter-chip-All')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DefaultTextStyle &&
              widget.style.color == colorScheme.onSecondaryContainer,
        ),
      ),
      findsOneWidget,
    );

    for (final label in [
      'Garden Club',
      'Kids',
      'Work',
      'Health',
      'Errands',
      'Admin',
      'Bills',
      'Garden',
    ]) {
      expect(find.byKey(ValueKey('filter-chip-$label')), findsOneWidget);
    }
    for (final label in ['Family', 'Garden Club']) {
      expect(
        find.byKey(ValueKey('filter-chip-$label')).hitTestable(),
        findsOneWidget,
      );
    }
    for (final label in ['Family', 'Personal', 'Shopping']) {
      expect(find.byKey(ValueKey('filter-chip-$label')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('filter-chip-Future')), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('today-collection-chip-row'))),
      const Size(382, 40),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('filter-chip-All'))).dy,
      tester.getTopLeft(find.byKey(const ValueKey('filter-chip-Garden Club'))).dy,
    );
    expect(
      find.byKey(const ValueKey('today-collection-chip-trailing-fade')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('today-collection-chip-leading-fade')),
      findsNothing,
    );
    expect(find.byType(Switch), findsNothing);

    final chipScrollable = find.descendant(
      of: find.byKey(const ValueKey('today-collection-chip-scroll')),
      matching: find.byType(Scrollable),
    );
    final chipScrollState = tester.state<ScrollableState>(chipScrollable);
    expect(chipScrollState.position.pixels, 0);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(
          find.byKey(const ValueKey('today-collection-chip-scroll')),
        ),
        scrollDelta: const Offset(0, 80),
      ),
    );
    await tester.pump();

    expect(chipScrollState.position.pixels, greaterThan(0));
    expect(
      ScrollConfiguration.of(
        tester.element(
          find.byKey(const ValueKey('today-collection-chip-scroll')),
        ),
      ).dragDevices,
      contains(PointerDeviceKind.mouse),
    );

    expect(find.byType(AnimatedSize), findsWidgets);
    expect(find.byType(AnimatedSwitcher), findsWidgets);

    final kidsChip = find.byKey(const ValueKey('filter-chip-Kids'));
    final kidsMaterial = tester.widget<Material>(kidsChip);
    final kidsShape = kidsMaterial.shape as RoundedRectangleBorder;
    final kidsInkWell = tester.widget<InkWell>(
      find.descendant(of: kidsChip, matching: find.byType(InkWell)),
    );
    expect(kidsMaterial.color, Colors.transparent);
    expect(kidsShape.side, BorderSide(color: colorScheme.outline));
    expect(
      kidsInkWell.overlayColor?.resolve({WidgetState.hovered}),
      colorScheme.onSurface.withValues(alpha: 0.08),
    );
    expect(
      kidsInkWell.overlayColor?.resolve({WidgetState.focused}),
      colorScheme.onSurface.withValues(alpha: 0.10),
    );
    expect(
      find.descendant(
        of: kidsChip,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DefaultTextStyle &&
              widget.style.color == colorScheme.onSurfaceVariant,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: kidsChip,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color != Colors.transparent,
        ),
      ),
      findsOneWidget,
    );

    final gardenClubChip = find.byKey(const ValueKey('filter-chip-Garden Club'));
    final gardenClubDot = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: gardenClubChip,
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((widget) => widget.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.color)
        .whereType<Color>()
        .firstWhere((color) => color != Colors.transparent);
    expect(gardenClubDot.r, greaterThan(gardenClubDot.g));
    expect(gardenClubDot.r, greaterThan(gardenClubDot.b));
    expect(gardenClubDot.r - gardenClubDot.g, greaterThan(0.20));

    tester.view.physicalSize = const Size(740, 800);
    await tester.pumpAndSettle();

    final mediumFade = find.byKey(
      const ValueKey('today-collection-chip-trailing-fade'),
    );
    expect(mediumFade, findsOneWidget);
    expect(
      tester.getRect(mediumFade).right,
      closeTo(
        tester
            .getRect(find.byKey(const ValueKey('today-collection-chip-row')))
            .right,
        0.1,
      ),
    );
    final mediumFadeBox = tester.widget<DecoratedBox>(
      find.descendant(of: mediumFade, matching: find.byType(DecoratedBox)),
    );
    final mediumFadeGradient =
        (mediumFadeBox.decoration as BoxDecoration).gradient! as LinearGradient;
    expect(tester.getSize(find.byWidget(mediumFadeBox)).width, 56);
    // One even fade across the whole 56dp: no solid band that would hide the
    // chips short of the content margin.
    expect(mediumFadeGradient.colors, [
      Colors.transparent,
      colorScheme.surface,
    ]);
    expect(mediumFadeGradient.stops, isNull);
  });

  testWidgets('today normalizes a persisted all-list filter to All', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final preferencesRepository = TodayViewPreferencesRepository(
      database: database,
    );
    await preferencesRepository.savePreferences(
      const TodayViewPreferences(
        listFilter: {
          'archive',
          'family',
          'kids',
          'personal',
          'shopping',
          'work',
        },
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                for (final name in [
                  'Archive',
                  'Work',
                  'Kids',
                  'Shopping',
                  'Personal',
                  'Family',
                ])
                  TaskCollection(
                    collectionId: name.toLowerCase(),
                    accountId: accountId,
                    displayName: name,
                    collectionUrl: Uri.parse(
                      'https://caldav.example.com/${name.toLowerCase()}/',
                    ),
                  ),
              ],
              tasks: [
                for (final name in [
                  'Work',
                  'Kids',
                  'Shopping',
                  'Personal',
                  'Family',
                ])
                  Task(
                    localId: 'task-${name.toLowerCase()}',
                    accountId: accountId,
                    collectionId: name.toLowerCase(),
                    uid: 'task-${name.toLowerCase()}@example.com',
                    title: '$name task',
                    status: TaskStatus.needsAction,
                    dueAt: now,
                    createdAt: now,
                    updatedAt: now,
                    syncStatus: TaskSyncStatus.synced,
                  ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    final colorScheme = Theme.of(tester.element(find.byType(HomeScreen)))
        .colorScheme;
    Material chipMaterial(String label) {
      return tester.widget<Material>(
        find.byKey(ValueKey('filter-chip-$label')),
      );
    }

    expect(chipMaterial('All').color, colorScheme.secondaryContainer);
    for (final label in ['Family', 'Kids', 'Personal', 'Shopping', 'Work']) {
      expect(chipMaterial(label).color, Colors.transparent);
      expect(
        find.byKey(ValueKey('filter-chip-$label-dashed-border')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey('filter-chip-$label-count-badge')),
        findsNothing,
      );
    }
    expect(find.byKey(const ValueKey('filter-chip-Archive')), findsNothing);
    expect(find.text('Family task'), findsWidgets);
    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsWidgets);
    expect(find.text('Shopping task'), findsWidgets);
    expect(find.text('Work task'), findsWidgets);
    expect(
      find.byKey(const ValueKey('today-view-options-active-dot')),
      findsNothing,
    );
    expect((await preferencesRepository.loadPreferences()).listFilter, isEmpty);

    await tester.tap(find.byKey(const ValueKey('today-view-options-button')));
    await tester.pumpAndSettle();

    final menuTops = [
      for (final label in ['Family', 'Kids', 'Personal', 'Shopping', 'Work'])
        tester
            .getTopLeft(
              find.byKey(ValueKey('app-menu-row-${label.toLowerCase()}')),
            )
            .dy,
    ];
    expect(menuTops, orderedEquals([...menuTops]..sort()));
    expect(find.byKey(const ValueKey('app-menu-row-archive')), findsNothing);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Clear'))
          .onPressed,
      isNull,
    );
    for (final label in ['Family', 'Kids', 'Personal', 'Shopping', 'Work']) {
      expect(
        tester
            .widgetList<Semantics>(
              find.ancestor(
                of: find.byKey(ValueKey('app-menu-row-${label.toLowerCase()}')),
                matching: find.byType(Semantics),
              ),
            )
            .any((widget) => widget.properties.checked == true),
        isTrue,
      );
    }
  });

  testWidgets('today saved list filter peeks all without clearing preference', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final preferencesRepository = TodayViewPreferencesRepository(
      database: database,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                for (final name in [
                  'Work',
                  'Kids',
                  'Shopping',
                  'Personal',
                  'Errands',
                ])
                  TaskCollection(
                    collectionId: name.toLowerCase(),
                    accountId: accountId,
                    displayName: name,
                    collectionUrl: Uri.parse(
                      'https://caldav.example.com/${name.toLowerCase()}/',
                    ),
                  ),
              ],
              tasks: [
                for (final name in [
                  'Work',
                  'Kids',
                  'Shopping',
                  'Personal',
                  'Errands',
                ])
                  Task(
                    localId: 'task-${name.toLowerCase()}',
                    accountId: accountId,
                    collectionId: name.toLowerCase(),
                    uid: 'task-${name.toLowerCase()}@example.com',
                    title: '$name task',
                    status: TaskStatus.needsAction,
                    dueAt: now,
                    createdAt: now,
                    updatedAt: now,
                    syncStatus: TaskSyncStatus.synced,
                  ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    final colorScheme = Theme.of(tester.element(find.byType(HomeScreen)))
        .colorScheme;
    Material chipMaterial(String label) {
      return tester.widget<Material>(
        find.byKey(ValueKey('filter-chip-$label')),
      );
    }

    Future<void> tapChip(String label) async {
      final chip = find.byKey(ValueKey('filter-chip-$label'));
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }

    List<double> menuItemTops() {
      return [
        for (final label in ['Errands', 'Kids', 'Personal', 'Shopping', 'Work'])
          tester
              .getTopLeft(
                find.byKey(ValueKey('app-menu-row-${label.toLowerCase()}')),
              )
              .dy,
      ];
    }

    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsWidgets);
    expect(find.text('Work task'), findsWidgets);
    expect(find.text('Shopping task'), findsWidgets);
    expect(find.text('Errands task'), findsWidgets);
    expect(chipMaterial('Kids').color, Colors.transparent);

    await tester.tap(find.byKey(const ValueKey('today-view-options-button')));
    await tester.pumpAndSettle();
    final initialMenuTops = menuItemTops();
    expect(initialMenuTops, orderedEquals([...initialMenuTops]..sort()));
    await tester.tap(find.byKey(const ValueKey('app-menu-row-personal')));
    await tester.pumpAndSettle();
    expect(menuItemTops(), orderedEquals(initialMenuTops));
    final uncheckedPersonalCheckbox = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('app-menu-checkbox-Personal-visual')),
    );
    final uncheckedPersonalDecoration =
        uncheckedPersonalCheckbox.decoration as BoxDecoration;
    expect(uncheckedPersonalDecoration.color, Colors.transparent);
    expect(
      uncheckedPersonalDecoration.border,
      Border.all(color: colorScheme.onSurfaceVariant, width: 2),
    );
    expect(
      find.byKey(const ValueKey('app-menu-checkbox-Personal-check')),
      findsNothing,
    );
    final checkedShoppingCheckbox = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('app-menu-checkbox-Shopping-visual')),
    );
    final checkedShoppingDecoration =
        checkedShoppingCheckbox.decoration as BoxDecoration;
    expect(checkedShoppingDecoration.color, colorScheme.primary);
    expect(
      checkedShoppingDecoration.border,
      Border.all(color: colorScheme.primary, width: 2),
    );
    final checkedShoppingIcon = tester.widget<Icon>(
      find.byKey(const ValueKey('app-menu-checkbox-Shopping-check')),
    );
    expect(checkedShoppingIcon.icon, Symbols.check);
    expect(checkedShoppingIcon.color, colorScheme.onPrimary);
    await tester.tap(find.byKey(const ValueKey('app-menu-row-personal')));
    await tester.pumpAndSettle();
    expect(menuItemTops(), orderedEquals(initialMenuTops));
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();

    await tapChip('Kids');
    await tapChip('Personal');

    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsWidgets);
    expect(find.text('Work task'), findsNothing);
    expect(find.text('Shopping task'), findsNothing);
    expect(find.text('Errands task'), findsNothing);
    expect(chipMaterial('Kids').color, colorScheme.secondaryContainer);
    expect(chipMaterial('Personal').color, colorScheme.secondaryContainer);
    expect((await preferencesRepository.loadPreferences()).listFilter, {
      'kids',
      'personal',
    });

    await tapChip('All');

    expect(find.textContaining('Viewing all lists'), findsOneWidget);
    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsWidgets);
    expect(find.text('Work task'), findsWidgets);
    expect(find.text('Shopping task'), findsWidgets);
    expect(find.text('Errands task'), findsWidgets);
    expect(chipMaterial('Kids').color, Colors.transparent);
    expect(chipMaterial('Personal').color, Colors.transparent);
    expect((await preferencesRepository.loadPreferences()).listFilter, {
      'kids',
      'personal',
    });

    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('Viewing all lists'), findsNothing);
    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsWidgets);
    expect(find.text('Work task'), findsNothing);
    expect(find.text('Shopping task'), findsNothing);
    expect(find.text('Errands task'), findsNothing);
    expect(chipMaterial('Kids').color, colorScheme.secondaryContainer);
    expect(chipMaterial('Personal').color, colorScheme.secondaryContainer);

    await tapChip('All');
    await tapChip('Kids');

    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsNothing);
    expect(find.text('Work task'), findsNothing);
    expect(find.text('Shopping task'), findsNothing);
    expect(find.text('Errands task'), findsNothing);
    expect((await preferencesRepository.loadPreferences()).listFilter, {
      'kids',
    });

    await tapChip('Kids');

    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsWidgets);
    expect(find.text('Work task'), findsWidgets);
    expect(find.text('Shopping task'), findsWidgets);
    expect(find.text('Errands task'), findsWidgets);
    expect((await preferencesRepository.loadPreferences()).listFilter, isEmpty);

    await tapChip('Kids');
    await tapChip('Personal');
    await tapChip('Work');
    await tapChip('Shopping');
    await tapChip('Errands');

    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsWidgets);
    expect(find.text('Work task'), findsWidgets);
    expect(find.text('Shopping task'), findsWidgets);
    expect(find.text('Errands task'), findsWidgets);
    expect((await preferencesRepository.loadPreferences()).listFilter, isEmpty);

    await tester.tap(find.byKey(const ValueKey('today-view-options-button')));
    await tester.pumpAndSettle();
    for (final label in ['Errands', 'Kids', 'Personal', 'Shopping', 'Work']) {
      await tester.tap(
        find.byKey(ValueKey('app-menu-row-${label.toLowerCase()}')),
      );
      await tester.pumpAndSettle();
      expect(menuItemTops(), orderedEquals(initialMenuTops));
    }
    expect((await preferencesRepository.loadPreferences()).listFilter, isEmpty);
    expect(chipMaterial('All').color, colorScheme.secondaryContainer);
    for (final label in ['Errands', 'Kids', 'Personal', 'Shopping', 'Work']) {
      expect(chipMaterial(label).color, Colors.transparent);
    }
    expect(
      find.byKey(const ValueKey('today-view-options-active-dot')),
      findsNothing,
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Clear'))
          .onPressed,
      isNull,
    );
    for (final label in ['Errands', 'Kids', 'Personal', 'Shopping', 'Work']) {
      expect(
        tester
            .widgetList<Semantics>(
              find.ancestor(
                of: find.byKey(ValueKey('app-menu-row-${label.toLowerCase()}')),
                matching: find.byType(Semantics),
              ),
            )
            .any((widget) => widget.properties.checked == true),
        isTrue,
      );
    }
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();

    await tapChip('Kids');
    await tapChip('Personal');
    await tapChip('All');

    expect(find.textContaining('Viewing all lists'), findsOneWidget);
    expect((await preferencesRepository.loadPreferences()).listFilter, {
      'kids',
      'personal',
    });

    await tapChip('All');

    expect(find.textContaining('Viewing all lists'), findsNothing);
    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsWidgets);
    expect(find.text('Work task'), findsNothing);
    expect(find.text('Shopping task'), findsNothing);
    expect(find.text('Errands task'), findsNothing);
    expect(chipMaterial('Kids').color, colorScheme.secondaryContainer);
    expect(chipMaterial('Personal').color, colorScheme.secondaryContainer);

    await tapChip('All');

    await tester.tap(find.byKey(const ValueKey('today-view-options-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();

    expect((await preferencesRepository.loadPreferences()).listFilter, isEmpty);
    expect(find.textContaining('Viewing all lists'), findsNothing);
  });

  testWidgets('today keeps a selected empty list chip and clears explicitly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            await TodayViewPreferencesRepository(
              database: database,
            ).savePreferences(const TodayViewPreferences(listFilter: {'work'}));
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                for (final name in [
                  'Work',
                  'Kids',
                  'Personal',
                  'Family',
                  'Shopping',
                  'Move',
                ])
                  TaskCollection(
                    collectionId: name.toLowerCase(),
                    accountId: accountId,
                    displayName: name,
                    collectionUrl: Uri.parse(
                      'https://caldav.example.com/${name.toLowerCase()}/',
                    ),
                  ),
              ],
              tasks: [
                Task(
                  localId: 'task-work-completed',
                  accountId: accountId,
                  collectionId: 'work',
                  uid: 'task-work-completed@example.com',
                  title: 'Completed Work task',
                  status: TaskStatus.completed,
                  completedAt: now,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-move-pending-delete',
                  accountId: accountId,
                  collectionId: 'move',
                  uid: 'task-move-pending-delete@example.com',
                  title: 'Deleted Move task',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.pendingDelete,
                ),
                for (final name in ['Kids', 'Personal', 'Family', 'Shopping'])
                  Task(
                    localId: 'task-${name.toLowerCase()}',
                    accountId: accountId,
                    collectionId: name.toLowerCase(),
                    uid: 'task-${name.toLowerCase()}@example.com',
                    title: '$name task',
                    status: TaskStatus.needsAction,
                    dueAt: now,
                    createdAt: now,
                    updatedAt: now,
                    syncStatus: TaskSyncStatus.synced,
                  ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    final colorScheme = Theme.of(tester.element(find.byType(HomeScreen)))
        .colorScheme;
    double chipLeft(String label) {
      return tester.getTopLeft(find.byKey(ValueKey('filter-chip-$label'))).dx;
    }

    final workChip = find.byKey(const ValueKey('filter-chip-Work'));
    expect(workChip, findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('filter-chip-All'))).height,
      32,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('filter-chip-All')),
        matching: find.byKey(const ValueKey('filter-chip-All-check')),
      ),
      findsNothing,
    );
    expect(tester.getSize(workChip).height, 32);
    expect(
      tester.getSize(find.byKey(const ValueKey('filter-chip-Kids'))).height,
      32,
    );
    expect(chipLeft('Kids'), lessThan(chipLeft('Personal')));
    // Chips sit 8dp apart (the 4dp grid), not 9.
    expect(
      chipLeft('Personal') -
          tester.getTopRight(find.byKey(const ValueKey('filter-chip-Kids'))).dx,
      closeTo(8, 0.1),
    );
    expect(chipLeft('Personal'), lessThan(chipLeft('Family')));
    expect(chipLeft('Family'), lessThan(chipLeft('Shopping')));
    expect(chipLeft('Shopping'), lessThan(chipLeft('Work')));
    expect(find.textContaining('0 tasks'), findsOneWidget);
    final filteredEmptyTitle = tester.widget<Text>(
      find.text('No Work tasks due today.'),
    );
    expect(filteredEmptyTitle.style?.fontSize, 16);
    // One bodyLarge onSurfaceVariant line, like every empty state (DESIGN.md).
    expect(
      filteredEmptyTitle.style?.color,
      Theme.of(tester.element(find.text('No Work tasks due today.')))
          .colorScheme
          .onSurfaceVariant,
    );
    expect(find.textContaining('This filter is still on'), findsNothing);
    expect(find.text('Clear filter'), findsOneWidget);
    final moveChip = find.byKey(const ValueKey('filter-chip-Move'));
    expect(moveChip, findsNothing);
    final emptyFilterIcon = tester.widget<Icon>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Icon &&
            widget.icon == Symbols.filter_alt_off &&
            widget.size == 32,
      ),
    );
    expect(emptyFilterIcon.fill, 0);
    expect(emptyFilterIcon.weight, 400);
    expect(emptyFilterIcon.grade, 0);
    expect(emptyFilterIcon.opticalSize, 24);
    final workCountBadge = find.byKey(
      const ValueKey('filter-chip-Work-count-badge'),
    );
    expect(workCountBadge, findsOneWidget);
    expect(find.text('Kids task'), findsNothing);

    final workMaterial = tester.widget<Material>(workChip);
    final workShape = workMaterial.shape as RoundedRectangleBorder;
    expect(workMaterial.color, Colors.transparent);
    expect(workShape.side, BorderSide.none);
    expect(
      find.byKey(const ValueKey('filter-chip-Work-dashed-border')),
      findsOneWidget,
    );
    final dashedBorderPaint = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('filter-chip-Work-dashed-border')),
    );
    final chipColors = Theme.of(tester.element(workChip)).colorScheme;
    expect(
      (dashedBorderPaint.painter as dynamic).color,
      chipColors.outline.withValues(alpha: 0.62),
    );
    final dimmedDot = tester
        .widgetList<Opacity>(
          find.descendant(of: workChip, matching: find.byType(Opacity)),
        )
        .singleWhere((widget) => widget.opacity == 0.4);
    expect(dimmedDot.opacity, 0.4);
    final badgeContainer = tester.widget<Container>(workCountBadge);
    final badgeDecoration = badgeContainer.decoration! as BoxDecoration;
    expect(badgeContainer.constraints, isNull);
    expect(badgeContainer.alignment, isNull);
    expect(
      badgeContainer.padding,
      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    );
    expect(tester.getSize(workCountBadge).height, lessThan(20));
    expect(badgeDecoration.color, chipColors.surfaceContainerHigh);
    expect(badgeDecoration.borderRadius, BorderRadius.circular(8));
    final badgeText = tester.widget<Text>(
      find.descendant(of: workCountBadge, matching: find.text('0')),
    );
    expect(badgeText.style?.color, chipColors.onSurfaceVariant);
    expect(badgeText.style?.fontSize, isNull);
    expect(badgeText.style?.fontWeight, FontWeight.w600);

    await tester.tap(find.byKey(const ValueKey('today-view-options-button')));
    await tester.pumpAndSettle();

    expect(find.text('FILTER BY LIST'), findsOneWidget);
    expect(find.byKey(const ValueKey('app-menu-row-work')), findsOneWidget);

    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(12, 12));
    await tester.pumpAndSettle();

    expect(find.text('No Work tasks due today.'), findsNothing);
    expect(find.textContaining('4 tasks'), findsOneWidget);
    expect(find.text('Kids task'), findsWidgets);
    expect(find.byKey(const ValueKey('filter-chip-Move')), findsNothing);
    expect(workChip, findsOneWidget);
    final clearedWorkMaterial = tester.widget<Material>(workChip);
    final clearedWorkShape =
        clearedWorkMaterial.shape as RoundedRectangleBorder;
    expect(clearedWorkMaterial.color, Colors.transparent);
    expect(clearedWorkShape.side, BorderSide(color: colorScheme.outline));
    expect(
      find.byKey(const ValueKey('filter-chip-Work-dashed-border')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('filter-chip-Work-count-badge')),
      findsNothing,
    );
    expect(chipLeft('Work'), lessThan(chipLeft('Kids')));
    expect(chipLeft('Kids'), lessThan(chipLeft('Personal')));
    expect(chipLeft('Personal'), lessThan(chipLeft('Family')));
    expect(chipLeft('Family'), lessThan(chipLeft('Shopping')));

    await tester.tap(find.byKey(const ValueKey('filter-chip-Kids')));
    await tester.pumpAndSettle();
    final personalChip = find.byKey(const ValueKey('filter-chip-Personal'));
    await tester.ensureVisible(personalChip);
    await tester.pumpAndSettle();
    await tester.tap(personalChip);
    await tester.pumpAndSettle();

    expect(find.textContaining('2 tasks'), findsOneWidget);
    final selectedKidsChip = find.byKey(const ValueKey('filter-chip-Kids'));
    final selectedKidsMaterial = tester.widget<Material>(selectedKidsChip);
    final selectedKidsShape =
        selectedKidsMaterial.shape as RoundedRectangleBorder;
    expect(tester.getSize(selectedKidsChip).height, 32);
    expect(selectedKidsMaterial.color, colorScheme.secondaryContainer);
    expect(selectedKidsShape.side, BorderSide.none);
    expect(
      find.byKey(const ValueKey('filter-chip-Kids-dashed-border')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('filter-chip-Kids-count-badge')),
      findsNothing,
    );
    expect(chipLeft('Kids'), lessThan(chipLeft('Personal')));
    expect(chipLeft('Personal'), lessThan(chipLeft('Work')));
    expect(chipLeft('Work'), lessThan(chipLeft('Family')));
    expect(chipLeft('Family'), lessThan(chipLeft('Shopping')));
    expect(find.text('Kids task'), findsWidgets);
    expect(find.text('Personal task'), findsWidgets);
    expect(find.text('Family task'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('filter-chip-All')));
    await tester.pumpAndSettle();

    expect(find.textContaining('4 tasks'), findsOneWidget);
    expect(find.text('Family task'), findsWidgets);

    await tester.ensureVisible(personalChip);
    await tester.tap(personalChip);
    await tester.pumpAndSettle();

    final personalRow = find.byKey(
      const ValueKey('task-row-card-task-personal'),
    );
    expect(personalRow, findsOneWidget);
    expect(
      find.descendant(of: personalRow, matching: find.text('Personal')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('task-row-identity-dot-task-personal')),
      findsNothing,
    );
    final familyChip = find.byKey(const ValueKey('filter-chip-Family'));
    expect(familyChip, findsOneWidget);
    expect(
      find.byKey(const ValueKey('filter-chip-Family-dashed-border')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('filter-chip-Family-count-badge')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('filter-chip-Move')), findsNothing);
  });

  testWidgets('today groups overdue due-today reminder and completed tasks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-overdue',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-overdue@example.com',
                  title: 'Past due task',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(today.year, today.month, today.day - 1),
                  dueIsDateOnly: true,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-today',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-today@example.com',
                  title: 'Due today task',
                  status: TaskStatus.needsAction,
                  dueAt: today
                      .add(const Duration(days: 1))
                      .subtract(const Duration(milliseconds: 1)),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-earlier-today',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-earlier-today@example.com',
                  title: 'Earlier today task',
                  status: TaskStatus.needsAction,
                  dueAt: now.subtract(const Duration(minutes: 10)),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-url',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-url@example.com',
                  title: 'Read the exhibit guide https://example.com/exhibits/guide',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(today.year, today.month, today.day),
                  dueIsDateOnly: true,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-upcoming',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-upcoming@example.com',
                  title: 'Future task',
                  status: TaskStatus.needsAction,
                  dueAt: today.add(const Duration(days: 1, hours: 9)),
                  priority: 1,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-anytime',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-anytime@example.com',
                  title: 'Undated task',
                  status: TaskStatus.needsAction,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-reminder',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-reminder@example.com',
                  title: 'Reminder only task',
                  status: TaskStatus.needsAction,
                  reminderAt: today.add(const Duration(hours: 16)),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-completed',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-completed@example.com',
                  title: 'Finished task',
                  status: TaskStatus.completed,
                  completedAt: now,
                  dueAt: DateTime.utc(today.year, today.month, today.day),
                  dueIsDateOnly: true,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    final colorScheme = Theme.of(tester.element(find.byType(HomeScreen)))
        .colorScheme;
    // The 23:59 task is in Later before the 12:00 cut-off, Evening after it.
    final lateGroup = now.hour < 12 ? 'later' : 'evening';
    final lateHeader = now.hour < 12 ? 'LATER · 1' : 'EVENING · 1';
    expect(find.text('Due dates'), findsNothing);
    expect(find.text('OVERDUE · 2'), findsOneWidget);
    expect(find.text('Today'), findsWidgets);
    expect(find.textContaining('5 tasks'), findsOneWidget);
    expect(find.text('Upcoming'), findsNothing);
    expect(find.text('ANYTIME · 2'), findsOneWidget);
    // Before the 12:00 cut-off the rest of the day is one "Later" group; from
    // 12:00 it splits into Afternoon / Evening.
    expect(
      find.text(now.hour < 12 ? 'LATER · 1' : 'EVENING · 1'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('today-column-morning')), findsNothing);
    expect(find.byKey(const ValueKey('today-column-afternoon')), findsNothing);
    expect(find.textContaining(' · 0'), findsNothing);
    expect(find.text('Nothing scheduled'), findsNothing);
    expect(find.text('Show completed'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(
      find.byKey(const ValueKey('today-view-options-button')),
      findsOneWidget,
    );
    expect(find.text('Past due task'), findsWidgets);
    expect(find.text('Earlier today task'), findsWidgets);
    expect(find.text('Due today task'), findsWidgets);
    expect(find.text('Reminder only task'), findsWidgets);
    expect(find.text('Read the exhibit guide'), findsOneWidget);
    expect(find.textContaining('https://'), findsNothing);
    expect(find.text('Future task'), findsNothing);
    expect(find.text('Undated task'), findsNothing);
    expect(find.text('Finished task'), findsNothing);
    expect(find.byKey(const ValueKey('today-detail-drawer')), findsNothing);
    expect(find.text('No priority'), findsNothing);
    expect(find.text('Status'), findsNothing);
    expect(find.text('No notes for this task.'), findsNothing);

    final overdueHeader = tester.widget<Text>(find.text('OVERDUE · 2'));
    final overdueHeaderStyle = overdueHeader.style!;
    expect(overdueHeaderStyle.fontSize, 11);
    expect(overdueHeaderStyle.fontWeight, FontWeight.w500);
    expect(overdueHeaderStyle.letterSpacing, 0.5);
    expect(overdueHeaderStyle.color, colorScheme.error);
    final eveningGroupHeaderFinder = find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          widget.data == lateHeader &&
          widget.style?.fontSize == 11 &&
          widget.style?.fontWeight == FontWeight.w500 &&
          widget.style?.letterSpacing == 0.5,
    );
    final eveningGroupHeader = tester.widget<Text>(eveningGroupHeaderFinder);
    expect(eveningGroupHeader.style?.color, colorScheme.onSurfaceVariant);
    final overdueColumn = find.byKey(const ValueKey('today-column-overdue'));
    final eveningColumn = find.byKey(ValueKey('today-column-$lateGroup'));
    final anytimeColumn = find.byKey(const ValueKey('today-column-anytime'));
    for (final (groupName, headerLabel, taskId) in [
      ('overdue', 'OVERDUE · 2', 'task-overdue'),
      (lateGroup, lateHeader, 'task-today'),
      ('anytime', 'ANYTIME · 2', 'task-url'),
    ]) {
      final sectionLabel = find.descendant(
        of: find.byKey(ValueKey('today-column-header-$groupName')),
        matching: find.text(headerLabel),
      );
      final taskDivider = find.byKey(ValueKey('task-row-divider-$taskId'));
      expect(
        tester.getTopLeft(sectionLabel).dx - tester.getRect(taskDivider).left,
        closeTo(kTaskRowHorizontalPadding, 0.1),
      );
    }
    expect(
      tester
          .getRect(find.byKey(const ValueKey('task-row-divider-task-overdue')))
          .left,
      closeTo(tester.getRect(overdueColumn).left, 0.1),
    );
    final todayActions = find.byKey(
      const ValueKey('today-view-options-button'),
    );
    expect(
      tester
          .getRect(find.byKey(const ValueKey('task-row-divider-task-url')))
          .right,
      closeTo(
        tester.getRect(todayActions).right - _headerTargetOverhang(),
        0.1,
      ),
    );
    expect(
      tester.getTopLeft(overdueColumn).dx,
      lessThan(tester.getTopLeft(eveningColumn).dx),
    );
    expect(
      tester.getTopLeft(eveningColumn).dx,
      lessThan(tester.getTopLeft(anytimeColumn).dx),
    );
    expect(
      tester.getSize(overdueColumn).width,
      closeTo(tester.getSize(eveningColumn).width, 0.1),
    );

    tester.view.physicalSize = const Size(1089, 800);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-task-columns')), findsNothing);
    expect(
      find.byKey(const ValueKey('today-stacked-task-groups')),
      findsOneWidget,
    );

    tester.view.physicalSize = const Size(1090, 800);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-task-columns')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('today-stacked-task-groups')),
      findsNothing,
    );
    // The 320dp minimum is the column cell (gutters included): the same window
    // width switches to columns as before the gutter went 10 -> 12.
    expect(
      tester.getSize(find.byKey(const ValueKey('today-column-overdue'))).width,
      closeTo(kTodayColumnMinimumWidth, 0.1),
    );

    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Reminder only task').first).dy,
      lessThan(
        tester
            .getTopLeft(
              find.text('Read the exhibit guide').first,
            )
            .dy,
      ),
    );

    final todayRowTitle = tester.widget<Text>(
      find.text('Due today task').first,
    );
    final todayRowTitleStyle = todayRowTitle.style!;
    expect(todayRowTitle.maxLines, 1);
    expect(todayRowTitle.overflow, TextOverflow.ellipsis);
    expect(todayRowTitleStyle.fontSize, 16);
    expect(todayRowTitleStyle.fontWeight, FontWeight.w400);
    expect(todayRowTitleStyle.color, colorScheme.onSurface);
    final todayTaskRow = find.byKey(const ValueKey('task-row-card-task-today'));
    final todayTaskCard = tester.widget<Material>(todayTaskRow);
    final todayTaskPadding = tester.widget<Padding>(
      find.descendant(of: todayTaskRow, matching: find.byType(Padding)).first,
    );
    expect(todayTaskCard.color, Colors.transparent);
    expect(
      todayTaskPadding.padding,
      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    );
    final todayTaskTitle = find.descendant(
      of: todayTaskRow,
      matching: find.text('Due today task'),
    );
    final todayTaskCheckboxVisual = find.byKey(
      const ValueKey('task-row-checkbox-visual-task-today'),
    );
    expect(todayTaskTitle, findsOneWidget);
    expect(
      tester.getCenter(todayTaskCheckboxVisual).dy,
      closeTo(tester.getCenter(todayTaskRow).dy, 0.1),
    );
    final todayTaskDivider = find.byKey(
      const ValueKey('task-row-divider-task-today'),
    );
    expect(
      tester.getRect(todayTaskRow).left,
      tester.getRect(todayTaskDivider).left,
    );
    expect(
      tester.getRect(todayTaskRow).right,
      tester.getRect(todayTaskDivider).right,
    );
    final todayRowMetadata = tester
        .widgetList<Text>(
          find.descendant(of: todayTaskRow, matching: find.byType(Text)),
        )
        .singleWhere(
          (text) =>
              text.data != null &&
              text.data!.contains('Tasks') &&
              text.style?.fontSize == 12,
        );
    final todayRowMetadataStyle = todayRowMetadata.style!;
    expect(todayRowMetadataStyle.fontSize, 12);
    expect(todayRowMetadataStyle.fontWeight, FontWeight.w400);
    expect(todayRowMetadataStyle.color, colorScheme.onSurfaceVariant);
    expect(find.textContaining('Tasks'), findsWidgets);
    final earlierTodayTaskRow = find.byKey(
      const ValueKey('task-row-card-task-earlier-today'),
    );
    final earlierTodayMetadata = tester
        .widgetList<Text>(
          find.descendant(of: earlierTodayTaskRow, matching: find.byType(Text)),
        )
        .where((text) => text.style?.fontSize == 12)
        .toList();
    expect(earlierTodayMetadata.any((text) => text.data == 'Today'), isFalse);
    expect(
      earlierTodayMetadata
          .singleWhere((text) => text.data == 'Tasks')
          .style
          ?.color,
      colorScheme.onSurfaceVariant,
    );
    expect(
      earlierTodayMetadata.any(
        (text) => text.style?.color == colorScheme.error,
      ),
      isTrue,
    );

    await tester.tap(
      find.descendant(of: eveningColumn, matching: find.text('Due today task')),
    );
    await tester.pumpAndSettle();

    final stackedGroups = find.byKey(
      const ValueKey('today-stacked-task-groups'),
    );
    final stackedList = find.byKey(
      const PageStorageKey<String>('today-task-list-scroll'),
    );
    final eveningAnchor = find.byKey(
      ValueKey('today-stacked-group-header-$lateGroup'),
    );
    final selectedEveningRow = find.byKey(
      const ValueKey('task-row-card-task-today'),
    );
    expect(find.byKey(const ValueKey('today-task-columns')), findsNothing);
    expect(stackedGroups, findsOneWidget);
    expect(
      find.byKey(const ValueKey('today-stacked-group-header-overdue')),
      findsOneWidget,
    );
    expect(eveningAnchor, findsOneWidget);
    expect(
      find.byKey(const ValueKey('today-stacked-group-header-anytime')),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(eveningAnchor).dy,
      greaterThanOrEqualTo(tester.getTopLeft(stackedList).dy),
    );
    expect(
      tester.getTopLeft(selectedEveningRow).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(eveningAnchor).dy),
    );
    final persistentTodayTitle = find.descendant(
      of: find.byKey(const ValueKey('today-list-pane')),
      matching: find.text('Today'),
    );
    final persistentTodayOptions = find.byKey(
      const ValueKey('today-view-options-button'),
    );
    final titleRectWhileAnchored = tester.getRect(persistentTodayTitle);
    final optionsRectWhileAnchored = tester.getRect(persistentTodayOptions);
    expect(
      tester.getBottomLeft(persistentTodayTitle).dy,
      lessThan(tester.getTopLeft(stackedList).dy),
    );
    final stackedScrollable = tester.state<ScrollableState>(
      find.descendant(of: stackedList, matching: find.byType(Scrollable)),
    );
    expect(
      stackedScrollable.position.pixels,
      closeTo(stackedScrollable.position.maxScrollExtent, 0.1),
    );
    stackedScrollable.position.jumpTo(0);
    await tester.pump();
    final overdueAnchor = find.byKey(
      const ValueKey('today-stacked-group-header-overdue'),
    );
    expect(
      tester.getTopLeft(overdueAnchor).dy,
      closeTo(tester.getTopLeft(stackedList).dy, 0.1),
    );
    expect(
      tester.getTopLeft(eveningAnchor).dy,
      greaterThan(tester.getBottomLeft(overdueAnchor).dy),
    );
    expect(tester.getRect(persistentTodayTitle), titleRectWhileAnchored);
    expect(tester.getRect(persistentTodayOptions), optionsRectWhileAnchored);
    expect(
      tester.widget<Material>(selectedEveningRow).color,
      colorScheme.secondaryContainer,
    );
    expect(find.text('Past due task'), findsWidgets);
    expect(find.text('Read the exhibit guide'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('today-detail-drawer-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-task-columns')), findsOneWidget);
    expect(stackedGroups, findsNothing);
    expect(overdueColumn, findsOneWidget);
    expect(eveningColumn, findsOneWidget);
    expect(anytimeColumn, findsOneWidget);
    expect(find.text('Past due task'), findsWidgets);
    expect(find.text('Due today task'), findsWidgets);
    expect(find.text('Read the exhibit guide'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('today-view-options-button')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('today-view-options-menu')),
      findsOneWidget,
    );
    expect(find.text('Show completed'), findsOneWidget);
    expect(find.text('Title'), findsOneWidget);

    await tester.tap(find.text('Show completed'));
    await tester.pumpAndSettle();

    expect(find.text('Finished task'), findsWidgets);
    expect(find.text('COMPLETED · 1'), findsOneWidget);
    expect(find.textContaining('5 active · 1 done'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('today-view-options-active-dot')),
      findsOneWidget,
    );
    expect(find.text('Past due task'), findsWidgets);
    expect(find.text('Reminder only task'), findsWidgets);
  });

  testWidgets('a list with only completed tasks says nothing is active', (
    tester,
  ) async {
    // Medium width: Lists opens as the list overview, then the list's detail.
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    const collectionId = 'collection-done';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Finished list',
                  collectionUrl: Uri.parse('https://caldav.example.com/done/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-done',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-done@example.com',
                  title: 'Finished task',
                  status: TaskStatus.completed,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finished list').first);
    await tester.pumpAndSettle();

    // Nothing active: the list says so rather than showing only the disclosure.
    expect(find.text('ACTIVE · 0'), findsOneWidget);
    expect(find.text('No active tasks in this list.'), findsOneWidget);
    expect(find.text('COMPLETED · 1'), findsOneWidget);
  });

  testWidgets(
    'today task metadata icons match priority and recurrence styling',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now();
      const accountId = 'account-1';
      const collectionId = 'collection-1';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async {
              final database = AppDatabase.inMemory();
              ref.onDispose(database.close);
              return database;
            }),
            cachedHomeDataProvider(accountId).overrideWith((ref) async {
              return CachedHomeData(
                collections: [
                  TaskCollection(
                    collectionId: collectionId,
                    accountId: accountId,
                    displayName: 'Tasks',
                    collectionUrl: Uri.parse(
                      'https://caldav.example.com/tasks/',
                    ),
                  ),
                ],
                tasks: [
                  Task(
                    localId: 'task-priority',
                    accountId: accountId,
                    collectionId: collectionId,
                    uid: 'task-priority@example.com',
                    title: 'High priority task',
                    status: TaskStatus.needsAction,
                    dueAt: now,
                    recurrenceRule: 'FREQ=WEEKLY',
                    priority: 1,
                    createdAt: now,
                    updatedAt: now,
                    syncStatus: TaskSyncStatus.synced,
                  ),
                  Task(
                    localId: 'task-date-only',
                    accountId: accountId,
                    collectionId: collectionId,
                    uid: 'task-date-only@example.com',
                    title: 'Date only repeating task',
                    status: TaskStatus.needsAction,
                    dueAt: DateTime.utc(now.year, now.month, now.day),
                    dueIsDateOnly: true,
                    recurrenceRule: 'FREQ=DAILY',
                    createdAt: now,
                    updatedAt: now,
                    syncStatus: TaskSyncStatus.synced,
                  ),
                ],
              );
            }),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            themeMode: ThemeMode.dark,
            home: HomeScreen(account: account),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final taskCard = find.byKey(
        const ValueKey('task-row-card-task-priority'),
      );
      final repeatFinder = find.descendant(
        of: taskCard,
        matching: find.byWidgetPredicate(
          (widget) => widget is Icon && widget.icon == Symbols.loop,
        ),
      );
      final repeatIcon = tester.widget<Icon>(repeatFinder);
      expect(repeatIcon.size, 16);
      expect(repeatIcon.fill, 0);
      expect(repeatIcon.weight, 400);
      expect(repeatIcon.opticalSize, 24);
      expect(repeatIcon.color, OrlinTheme.dark.colorScheme.onSurfaceVariant);
      // A date-only due date keeps its recurrence marker too.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('task-row-card-task-date-only')),
          matching: find.byWidgetPredicate(
            (widget) => widget is Icon && widget.icon == Symbols.loop,
          ),
        ),
        findsOneWidget,
      );
      final metadataText = find.descendant(
        of: taskCard,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data != null &&
              widget.data!.contains('Tasks') &&
              widget.style?.fontSize == 12,
        ),
      );
      expect(
        tester.getTopLeft(repeatFinder).dx,
        lessThan(tester.getTopLeft(metadataText).dx),
      );
      final dateText = find.descendant(
        of: taskCard,
        matching: find.text('Today'),
      );
      final timeText = find.descendant(
        of: taskCard,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data != null &&
              RegExp(r'\d{1,2}:\d{2}').hasMatch(widget.data!),
        ),
      );
      expect(dateText, findsNothing);
      expect(timeText, findsOneWidget);
      expect(
        tester.getTopLeft(repeatFinder).dx,
        lessThan(tester.getTopLeft(timeText).dx),
      );
      expect(
        tester.getTopLeft(timeText).dx,
        lessThan(tester.getTopLeft(metadataText).dx),
      );

      final flagFinder = find.descendant(
        of: taskCard,
        matching: find.byWidgetPredicate(
          (widget) => widget is Icon && widget.icon == Symbols.flag,
        ),
      );
      final flagIcon = tester.widget<Icon>(flagFinder);
      expect(flagIcon.size, 18);
      expect(flagIcon.fill, 1);
      expect(flagIcon.weight, 400);
      expect(flagIcon.opticalSize, 24);
      expect(flagIcon.color, OrlinTheme.dark.colorScheme.error);

      // Trailing marks are centred on the row, like the checkbox.
      expect(
        tester.getCenter(flagFinder).dy,
        closeTo(tester.getCenter(taskCard).dy, 0.1),
      );

      final trailingRow = find.ancestor(
        of: flagFinder,
        matching: find.byType(Row),
      );
      expect(
        find.descendant(
          of: trailingRow.first,
          matching: find.byWidgetPredicate(
            (widget) => widget is SizedBox && widget.width == 11,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: taskCard,
          matching: find.byWidgetPredicate(
            (widget) => widget is SizedBox && widget.width == 9,
          ),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('today list updates when a remote snapshot adds a task', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: 'collection-1',
      accountId: accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskRepositoryProvider.overrideWith((ref) async => taskRepository),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Downloaded task'), findsNothing);

    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        Task(
          localId: 'downloaded-task',
          accountId: accountId,
          collectionId: collection.collectionId,
          uid: 'downloaded-task@example.com',
          title: 'Downloaded task',
          status: TaskStatus.needsAction,
          dueAt: now,
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );
    await tester.pumpAndSettle();

    expect(find.text('Downloaded task'), findsOneWidget);
  });

  testWidgets('today empty state links to lists when undated tasks exist', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-undated',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-undated@example.com',
                  title: 'Undated task',
                  status: TaskStatus.needsAction,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text("No tasks. Add one when you're ready."), findsOneWidget);
    expect(find.text('Browse your lists'), findsOneWidget);
    expect(find.text('Undated task'), findsNothing);

    await tester.tap(find.text('Browse your lists'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Back'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('lists-card-grid-overview')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('smart-list-detail-content')),
      findsOneWidget,
    );
    expect(find.textContaining('Select a list'), findsNothing);
    expect(find.text('Undated task'), findsNothing);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('lists-card-grid-overview')),
      findsOneWidget,
    );

    await tester.tap(find.text('Tasks').last);
    await tester.pumpAndSettle();

    expect(find.text('Undated task'), findsWidgets);
  });

  testWidgets(
    'today all-done state omits lone Completed group and list nudge',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now();
      const accountId = 'account-1';
      const collectionId = 'collection-1';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async {
              final database = AppDatabase.inMemory();
              ref.onDispose(database.close);
              await TodayViewPreferencesRepository(database: database)
                  .savePreferences(
                    const TodayViewPreferences(showCompleted: true),
                  );
              return database;
            }),
            cachedHomeDataProvider(accountId).overrideWith((ref) async {
              return CachedHomeData(
                collections: [
                  TaskCollection(
                    collectionId: collectionId,
                    accountId: accountId,
                    displayName: 'Tasks',
                    collectionUrl: Uri.parse(
                      'https://caldav.example.com/tasks/',
                    ),
                  ),
                ],
                tasks: [
                  Task(
                    localId: 'task-only-completed',
                    accountId: accountId,
                    collectionId: collectionId,
                    uid: 'task-only-completed@example.com',
                    title: 'Only completed task',
                    status: TaskStatus.completed,
                    dueAt: DateTime.utc(now.year, now.month, now.day),
                    dueIsDateOnly: true,
                    completedAt: now,
                    createdAt: now,
                    updatedAt: now,
                    syncStatus: TaskSyncStatus.synced,
                  ),
                ],
              );
            }),
          ],
          child: MaterialApp(home: HomeScreen(account: account)),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text("No tasks. Add one when you're ready."), findsOneWidget);
      expect(find.text('Browse your lists'), findsNothing);
      expect(find.textContaining('COMPLETED'), findsNothing);
      expect(find.text('Only completed task'), findsNothing);
    },
  );

  testWidgets('today task checkboxes follow dark selected and detail styling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-selected',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-selected@example.com',
                  title: 'Selected task',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(today.year, today.month, today.day),
                  dueIsDateOnly: true,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Selected task').first);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('today-detail-drawer')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('today-task-detail-task-selected')),
      findsOneWidget,
    );
    expect(find.textContaining('Nothing selected'), findsNothing);

    final rowCheckboxSurface = find.byKey(
      const ValueKey('task-row-checkbox-task-selected'),
    );
    final detailCheckboxSurface = find.byKey(
      const ValueKey('task-detail-checkbox-task-selected'),
    );
    final rowCheckboxVisual = find.byKey(
      const ValueKey('task-row-checkbox-visual-task-selected'),
    );
    final detailCheckboxVisual = find.byKey(
      const ValueKey('task-detail-checkbox-visual-task-selected'),
    );
    expect(rowCheckboxSurface, findsOneWidget);
    expect(detailCheckboxSurface, findsOneWidget);
    expect(rowCheckboxVisual, findsOneWidget);
    expect(detailCheckboxVisual, findsOneWidget);
    expect(tester.getSize(rowCheckboxSurface), const Size.square(48));
    expect(tester.getSize(detailCheckboxSurface), const Size.square(48));
    expect(tester.getSize(rowCheckboxVisual), const Size.square(18));
    expect(tester.getSize(detailCheckboxVisual), const Size.square(18));
    expect(
      tester.getCenter(rowCheckboxVisual),
      tester.getCenter(rowCheckboxSurface),
    );
    expect(
      tester.getCenter(detailCheckboxVisual),
      tester.getCenter(detailCheckboxSurface),
    );

    final rowCheckboxDecoration =
        tester.widget<AnimatedContainer>(rowCheckboxVisual).decoration
            as BoxDecoration;
    final detailCheckboxDecoration =
        tester.widget<AnimatedContainer>(detailCheckboxVisual).decoration
            as BoxDecoration;
    final rowCheckboxInkWell = tester.widget<InkResponse>(
      find.descendant(
        of: rowCheckboxSurface,
        matching: find.byType(InkResponse),
      ),
    );
    final checkboxOverlay = rowCheckboxInkWell.overlayColor!;
    // M3: a 40dp circular state layer inside the 48dp target.
    expect(rowCheckboxInkWell.radius, 20);
    expect(rowCheckboxInkWell.highlightShape, BoxShape.circle);
    expect(tester.getSize(rowCheckboxSurface), const Size.square(48));

    expect(
      rowCheckboxDecoration.border,
      Border.all(color: OrlinTheme.dark.colorScheme.onSurfaceVariant, width: 2),
    );
    expect(detailCheckboxDecoration.border, rowCheckboxDecoration.border);
    expect(rowCheckboxDecoration.borderRadius, BorderRadius.circular(2));
    expect(
      detailCheckboxDecoration.borderRadius,
      rowCheckboxDecoration.borderRadius,
    );
    expect(
      checkboxOverlay.resolve({WidgetState.hovered}),
      OrlinTheme.dark.colorScheme.primary.withValues(alpha: 0.08),
    );
    expect(
      checkboxOverlay.resolve({WidgetState.focused}),
      OrlinTheme.dark.colorScheme.primary.withValues(alpha: 0.10),
    );
    expect(
      checkboxOverlay.resolve({WidgetState.pressed}),
      OrlinTheme.dark.colorScheme.primary.withValues(alpha: 0.10),
    );
    expect(
      checkboxOverlay.resolve({WidgetState.dragged}),
      OrlinTheme.dark.colorScheme.primary.withValues(alpha: 0.16),
    );
  });

  testWidgets('today overdue checkbox border stays neutral', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final yesterday = DateUtils.dateOnly(now).subtract(const Duration(days: 1));
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-overdue-selected',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-overdue-selected@example.com',
                  title: 'Overdue selected task',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(
                    yesterday.year,
                    yesterday.month,
                    yesterday.day - 1,
                  ),
                  dueIsDateOnly: true,
                  reminderAt: yesterday.subtract(const Duration(days: 1)),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-overdue-resting',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-overdue-resting@example.com',
                  title: 'Overdue resting task',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(
                    yesterday.year,
                    yesterday.month,
                    yesterday.day,
                  ),
                  dueIsDateOnly: true,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Overdue selected task').first);
    await tester.pumpAndSettle();

    final rowCheckboxSurface = find.byKey(
      const ValueKey('task-row-checkbox-task-overdue-selected'),
    );
    final detailCheckboxSurface = find.byKey(
      const ValueKey('task-detail-checkbox-task-overdue-selected'),
    );
    final rowCheckboxVisual = find.byKey(
      const ValueKey('task-row-checkbox-visual-task-overdue-selected'),
    );
    final detailCheckboxVisual = find.byKey(
      const ValueKey('task-detail-checkbox-visual-task-overdue-selected'),
    );
    final selectedCard = tester.widget<Material>(
      find.byKey(const ValueKey('task-row-card-task-overdue-selected')),
    );
    final restingCard = tester.widget<Material>(
      find.byKey(const ValueKey('task-row-card-task-overdue-resting')),
    );
    final selectedShape = selectedCard.shape as RoundedRectangleBorder;

    expect(tester.getSize(rowCheckboxSurface), const Size.square(48));
    expect(tester.getSize(detailCheckboxSurface), const Size.square(48));
    expect(tester.getSize(rowCheckboxVisual), const Size.square(18));
    expect(tester.getSize(detailCheckboxVisual), const Size.square(18));

    final rowCheckboxDecoration =
        tester.widget<AnimatedContainer>(rowCheckboxVisual).decoration
            as BoxDecoration;
    final detailCheckboxDecoration =
        tester.widget<AnimatedContainer>(detailCheckboxVisual).decoration
            as BoxDecoration;
    final overdueDate = tester.widget<Text>(find.textContaining('Yesterday'));
    final dueCard = find
        .ancestor(of: find.text('Due'), matching: find.byType(Material))
        .first;
    final dueValue = tester
        .widgetList<Text>(
          find.descendant(of: dueCard, matching: find.byType(Text)),
        )
        .last;
    final reminderCard = find
        .ancestor(of: find.text('Reminder'), matching: find.byType(Material))
        .first;
    final reminderValue = tester
        .widgetList<Text>(
          find.descendant(of: reminderCard, matching: find.byType(Text)),
        )
        .last;

    expect(selectedCard.color, OrlinTheme.dark.colorScheme.secondaryContainer);
    expect(selectedShape.side, BorderSide.none);
    expect(restingCard.color, Colors.transparent);
    for (final taskId in ['task-overdue-selected', 'task-overdue-resting']) {
      final rowFinder = find.byKey(ValueKey('task-row-card-$taskId'));
      final dividerFinder = find.byKey(ValueKey('task-row-divider-$taskId'));
      final divider = tester.widget<Divider>(dividerFinder);
      expect(divider.height, 1);
      expect(divider.thickness, 1);
      // An M3 inset divider: the line is indented by the row's 14dp padding on
      // both sides (clear of the fill's rounded corners); its box is still the
      // row's full width.
      expect(divider.indent, kTaskRowHorizontalPadding);
      expect(divider.endIndent, kTaskRowHorizontalPadding);
      expect(divider.color, OrlinTheme.dark.colorScheme.outlineVariant);
      expect(
        tester.getSize(dividerFinder).width,
        tester.getSize(rowFinder).width,
      );
    }
    expect(overdueDate.style?.color, OrlinTheme.dark.colorScheme.error);
    expect(dueValue.style?.color, OrlinTheme.dark.colorScheme.error);
    expect(reminderValue.style?.color, OrlinTheme.dark.colorScheme.onSurface);
    expect(
      rowCheckboxDecoration.border,
      Border.all(color: OrlinTheme.dark.colorScheme.onSurfaceVariant, width: 2),
    );
    expect(detailCheckboxDecoration.border, rowCheckboxDecoration.border);
    expect(rowCheckboxDecoration.borderRadius, BorderRadius.circular(2));
    expect(
      detailCheckboxDecoration.borderRadius,
      rowCheckboxDecoration.borderRadius,
    );
  });

  testWidgets('today completed task checkbox uses primary fill', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            await TodayViewPreferencesRepository(
              database: database,
            ).savePreferences(const TodayViewPreferences(showCompleted: true));
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-active-alongside-completed',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-active-alongside-completed@example.com',
                  title: 'Active alongside completed',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(now.year, now.month, now.day),
                  dueIsDateOnly: true,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-completed-checkbox',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-completed-checkbox@example.com',
                  title: 'Completed checkbox task',
                  status: TaskStatus.completed,
                  completedAt: now,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    final checkboxVisual = find.byKey(
      const ValueKey('task-row-checkbox-visual-task-completed-checkbox'),
    );
    final checkboxDecoration =
        tester.widget<AnimatedContainer>(checkboxVisual).decoration
            as BoxDecoration;
    final checkboxAnimation = tester.widget<AnimatedContainer>(checkboxVisual);
    final completedRow = find.byKey(
      const ValueKey('task-row-card-task-completed-checkbox'),
    );
    final rowOpacity = tester.widget<AnimatedOpacity>(
      find.ancestor(of: completedRow, matching: find.byType(AnimatedOpacity)),
    );
    final titleAnimation = tester.widget<TweenAnimationBuilder<TextStyle?>>(
      find.ancestor(
        of: find.text('Completed checkbox task'),
        matching: find.byWidgetPredicate(
          (widget) => widget is TweenAnimationBuilder<TextStyle?>,
        ),
      ),
    );
    final completedTitle = tester.widget<Text>(
      find.text('Completed checkbox task'),
    );

    expect(tester.getSize(checkboxVisual), const Size.square(18));
    expect(checkboxAnimation.duration, OrlinMotion.complete);
    expect(checkboxAnimation.curve, OrlinMotion.curve);
    expect(rowOpacity.duration, OrlinMotion.complete);
    expect(rowOpacity.curve, OrlinMotion.curve);
    expect(titleAnimation.duration, OrlinMotion.complete);
    expect(titleAnimation.curve, OrlinMotion.curve);
    expect(checkboxDecoration.color, OrlinTheme.dark.colorScheme.primary);
    expect(checkboxDecoration.borderRadius, BorderRadius.circular(2));
    expect(completedTitle.style?.decoration, TextDecoration.lineThrough);
    expect(
      completedTitle.style?.color,
      OrlinTheme.dark.colorScheme.onSurfaceVariant,
    );
    expect(
      find.descendant(
        of: checkboxVisual,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Icon &&
              widget.icon == Symbols.check &&
              widget.size == 14 &&
              widget.color == OrlinTheme.dark.colorScheme.onPrimary,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('today warning state does not tint checkbox border', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-warning-checkbox',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-warning-checkbox@example.com',
                  title: 'Warning checkbox task',
                  status: TaskStatus.needsAction,
                  reminderAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.syncConflict,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Warning checkbox task').first);
    await tester.pumpAndSettle();

    final rowCheckboxVisual = find.byKey(
      const ValueKey('task-row-checkbox-visual-task-warning-checkbox'),
    );
    final detailCheckboxVisual = find.byKey(
      const ValueKey('task-detail-checkbox-visual-task-warning-checkbox'),
    );
    final rowCheckboxDecoration =
        tester.widget<AnimatedContainer>(rowCheckboxVisual).decoration
            as BoxDecoration;
    final detailCheckboxDecoration =
        tester.widget<AnimatedContainer>(detailCheckboxVisual).decoration
            as BoxDecoration;

    expect(find.text('Needs review'), findsWidgets);
    expect(
      rowCheckboxDecoration.border,
      Border.all(color: OrlinTheme.dark.colorScheme.onSurfaceVariant, width: 2),
    );
    expect(detailCheckboxDecoration.border, rowCheckboxDecoration.border);
  });

  testWidgets('today view uses system 24 hour time format', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: collectionId,
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-today-time',
                  accountId: accountId,
                  collectionId: collectionId,
                  uid: 'task-today-time@example.com',
                  title: 'Evening task',
                  status: TaskStatus.needsAction,
                  dueAt: today.add(const Duration(hours: 18, minutes: 45)),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(alwaysUse24HourFormat: true),
            child: HomeScreen(account: account),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.textContaining('18:45'), findsWidgets);
    expect(find.textContaining('6:45 PM'), findsNothing);
  });

  testWidgets('lists collection cards drive single-list preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    final tomorrowWithTime = today.add(
      const Duration(days: 1, hours: 14, minutes: 30),
    );
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'work',
                  accountId: accountId,
                  displayName: 'Work',
                  collectionUrl: Uri.parse('https://caldav.example.com/work/'),
                ),
                TaskCollection(
                  collectionId: 'home',
                  accountId: accountId,
                  displayName: 'Home',
                  collectionUrl: Uri.parse('https://caldav.example.com/home/'),
                ),
                TaskCollection(
                  collectionId: 'school',
                  accountId: accountId,
                  displayName: 'School',
                  collectionUrl: Uri.parse(
                    'https://caldav.example.com/school/',
                  ),
                ),
                TaskCollection(
                  collectionId: 'formula',
                  accountId: accountId,
                  displayName: 'Garden Club',
                  collectionUrl: Uri.parse(
                    'https://caldav.example.com/formula/',
                  ),
                ),
                TaskCollection(
                  collectionId: 'empty',
                  accountId: accountId,
                  displayName: 'Empty',
                  collectionUrl: Uri.parse('https://caldav.example.com/empty/'),
                ),
                TaskCollection(
                  collectionId: 'kids',
                  accountId: accountId,
                  displayName: 'Kids',
                  collectionUrl: Uri.parse('https://caldav.example.com/kids/'),
                ),
                TaskCollection(
                  collectionId: 'personal',
                  accountId: accountId,
                  displayName: 'Personal',
                  collectionUrl: Uri.parse(
                    'https://caldav.example.com/personal/',
                  ),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-work',
                  accountId: accountId,
                  collectionId: 'work',
                  uid: 'task-work@example.com',
                  title: 'Work list task',
                  description: 'work list detail',
                  status: TaskStatus.needsAction,
                  dueAt: DateTime.utc(today.year, today.month, today.day - 1),
                  dueIsDateOnly: true,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-home',
                  accountId: accountId,
                  collectionId: 'home',
                  uid: 'task-home@example.com',
                  title: 'Home list task https://example.com',
                  description: 'home list detail',
                  status: TaskStatus.needsAction,
                  dueAt: tomorrowWithTime,
                  recurrenceRule: 'FREQ=WEEKLY',
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-home-completed',
                  accountId: accountId,
                  collectionId: 'home',
                  uid: 'task-home-completed@example.com',
                  title: 'Completed home task',
                  description: 'completed home detail',
                  status: TaskStatus.completed,
                  completedAt: now,
                  createdAt: now,
                  updatedAt: now.subtract(const Duration(minutes: 5)),
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-overdue-completed',
                  accountId: accountId,
                  collectionId: 'work',
                  uid: 'task-overdue-completed@example.com',
                  title: 'Completed overdue task',
                  description: 'completed overdue detail',
                  status: TaskStatus.completed,
                  dueAt: DateTime.utc(today.year, today.month, today.day - 1),
                  dueIsDateOnly: true,
                  completedAt: now,
                  createdAt: now,
                  updatedAt: now.subtract(const Duration(minutes: 6)),
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-upcoming-completed',
                  accountId: accountId,
                  collectionId: 'personal',
                  uid: 'task-upcoming-completed@example.com',
                  title: 'Completed upcoming task',
                  description: 'completed upcoming detail',
                  status: TaskStatus.completed,
                  dueAt: tomorrowWithTime,
                  completedAt: now,
                  createdAt: now,
                  updatedAt: now.subtract(const Duration(minutes: 7)),
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-flagged',
                  accountId: accountId,
                  collectionId: 'school',
                  uid: 'task-flagged@example.com',
                  title: 'Flagged school task',
                  description: 'flagged school detail',
                  status: TaskStatus.needsAction,
                  priority: 1,
                  createdAt: now,
                  updatedAt: now.subtract(const Duration(minutes: 8)),
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-flagged-low',
                  accountId: accountId,
                  collectionId: 'kids',
                  uid: 'task-flagged-low@example.com',
                  title: 'Low flagged task',
                  description: 'low flagged detail',
                  status: TaskStatus.needsAction,
                  priority: 9,
                  createdAt: now,
                  updatedAt: now.subtract(const Duration(minutes: 9)),
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-flagged-completed',
                  accountId: accountId,
                  collectionId: 'formula',
                  uid: 'task-flagged-completed@example.com',
                  title: 'Completed flagged task',
                  description: 'completed flagged detail',
                  status: TaskStatus.completed,
                  priority: 1,
                  completedAt: now,
                  createdAt: now,
                  updatedAt: now.subtract(const Duration(minutes: 10)),
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();

    expect(find.text('Tasks in Work'), findsNothing);
    expect(find.text('SMART LISTS'), findsOneWidget);
    expect(find.text('YOUR LISTS'), findsOneWidget);
    final listTheme = Theme.of(
      tester.element(find.byKey(const ValueKey('lists-list-pane'))),
    );
    expect(find.textContaining('Select a list'), findsNothing);
    expect(find.text('Choose a list to see its tasks.'), findsNothing);
    final initiallySelectedOverdueRow = tester.widget<Material>(
      find.byKey(const ValueKey('smart-list-row-overdue')),
    );
    expect(
      initiallySelectedOverdueRow.color,
      listTheme.colorScheme.secondaryContainer,
    );
    final smartListsLabel = find.text('SMART LISTS');
    final yourListsLabel = find.text('YOUR LISTS');
    final smartListRow = find.byKey(const ValueKey('smart-list-row-overdue'));
    final firstCollectionRow = find.byKey(
      const ValueKey('collection-row-card-work'),
    );
    expect(
      tester.getTopLeft(smartListsLabel).dx - tester.getRect(smartListRow).left,
      closeTo(10, 0.1),
    );
    expect(
      tester.getTopLeft(yourListsLabel).dx -
          tester.getRect(firstCollectionRow).left,
      closeTo(10, 0.1),
    );
    final smartListRowLabel = tester.widget<Text>(
      find.descendant(of: smartListRow, matching: find.text('Overdue')),
    );
    final collectionRowLabel = tester.widget<Text>(
      find.descendant(of: firstCollectionRow, matching: find.text('Work')),
    );
    for (final label in [smartListRowLabel, collectionRowLabel]) {
      expect(label.style?.fontSize, 14);
      expect(label.style?.fontWeight, FontWeight.w500);
    }
    expect(find.text('1 active'), findsOneWidget);
    expect(find.text('Work list task'), findsWidgets);
    expect(find.text('Home list task'), findsNothing);
    expect(find.text('Flagged school task'), findsNothing);
    expect(find.byKey(const ValueKey('smart-list-row-today')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('task-row-card-task-work')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is SizedBox && widget.width == 9 && widget.height == 9,
        ),
      ),
      findsOneWidget,
    );
    final overdueIcon = tester.widget<Icon>(
      find
          .descendant(
            of: find.byKey(const ValueKey('smart-list-row-overdue')),
            matching: find.byIcon(Symbols.error),
          )
          .first,
    );
    expect(overdueIcon.color, listTheme.colorScheme.error);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('smart-list-row-overdue')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    final upcomingIcon = tester.widget<Icon>(
      find
          .descendant(
            of: find.byKey(const ValueKey('smart-list-row-upcoming')),
            matching: find.byIcon(Symbols.event_upcoming),
          )
          .first,
    );
    expect(upcomingIcon.color, listTheme.colorScheme.onSurfaceVariant);
    expect(upcomingIcon.fill, 0);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('smart-list-row-upcoming')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('smart-list-row-upcoming')),
        matching: find.byIcon(Symbols.sync_alt),
      ),
      findsNothing,
    );
    final flaggedIcon = tester.widget<Icon>(
      find
          .descendant(
            of: find.byKey(const ValueKey('smart-list-row-flagged')),
            matching: find.byIcon(Symbols.flag),
          )
          .first,
    );
    expect(flaggedIcon.color, listTheme.colorScheme.onSurfaceVariant);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('smart-list-row-flagged')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('smart-list-row-overdue')));
    await tester.pumpAndSettle();

    final selectedOverdueRow = tester.widget<Material>(
      find.byKey(const ValueKey('smart-list-row-overdue')),
    );
    expect(selectedOverdueRow.color, listTheme.colorScheme.secondaryContainer);
    final selectedOverdueCountText = tester.widget<Text>(
      find
          .descendant(
            of: find.byKey(const ValueKey('smart-list-row-overdue')),
            matching: find.text('1'),
          )
          .first,
    );
    expect(
      selectedOverdueCountText.style?.color,
      listTheme.colorScheme.onSecondaryContainer,
    );
    // Selected rows take the filled glyph (FILL 1); Overdue keeps its error hue.
    final selectedOverdueIcon = tester.widget<Icon>(
      find
          .descendant(
            of: find.byKey(const ValueKey('smart-list-row-overdue')),
            matching: find.byIcon(Symbols.error),
          )
          .first,
    );
    expect(selectedOverdueIcon.fill, 1);
    expect(selectedOverdueIcon.color, listTheme.colorScheme.error);
    expect(find.text('1 active'), findsOneWidget);
    expect(find.text('Work list task'), findsWidgets);
    expect(find.text('Home list task'), findsNothing);
    expect(find.text('Flagged school task'), findsNothing);
    expect(find.text('Completed overdue task'), findsNothing);
    expect(find.text('COMPLETED · 1'), findsNothing);
    expect(find.byTooltip('List actions'), findsOneWidget);

    await tester.tap(find.byTooltip('List actions'));
    await tester.pumpAndSettle();

    expect(find.text('Show completed'), findsNothing);
    expect(find.text('SORT BY'), findsOneWidget);
    expect(find.text('Title'), findsOneWidget);
    expect(find.text('Edit list'), findsNothing);
    expect(find.text('Rename list'), findsNothing);
    expect(find.text('List colour'), findsNothing);
    expect(find.text('Hide list'), findsNothing);

    // (The menu is open here, so the tooltip is off: find the button by key.)
    await tester.tap(find.byKey(const ValueKey('list-actions-button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('smart-list-row-upcoming')));
    await tester.pumpAndSettle();

    final selectedUpcomingRow = find.byKey(
      const ValueKey('smart-list-row-upcoming'),
    );
    final selectedUpcomingIcon = tester.widget<Icon>(
      find
          .descendant(
            of: selectedUpcomingRow,
            matching: find.byIcon(Symbols.event_upcoming),
          )
          .first,
    );
    expect(selectedUpcomingIcon.fill, 1);
    expect(
      selectedUpcomingIcon.color,
      listTheme.colorScheme.onSecondaryContainer,
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: selectedUpcomingRow,
              matching: find.text('Upcoming'),
            ),
          )
          .style
          ?.color,
      listTheme.colorScheme.onSecondaryContainer,
    );
    expect(find.text('1 active'), findsOneWidget);
    expect(find.text('COMPLETED · 1'), findsNothing);
    expect(find.text('Home list task'), findsWidgets);
    expect(find.text('Work list task'), findsNothing);
    expect(find.text('Completed overdue task'), findsNothing);
    expect(find.text('Completed upcoming task'), findsNothing);
    expect(
      find.byKey(const ValueKey('task-row-divider-task-home')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('smart-list-row-flagged')));
    await tester.pumpAndSettle();

    expect(find.text('2 active'), findsOneWidget);
    expect(find.text('COMPLETED · 1'), findsNothing);
    expect(find.text('Flagged school task'), findsWidgets);
    expect(find.text('Low flagged task'), findsWidgets);
    expect(find.text('Home list task'), findsNothing);
    expect(find.text('Completed flagged task'), findsNothing);
    final flaggedDividerFinder = find.byWidgetPredicate(
      (widget) =>
          widget is Divider &&
          widget.key is ValueKey<String> &&
          const {
            'task-row-divider-task-flagged',
            'task-row-divider-task-flagged-low',
          }.contains((widget.key! as ValueKey<String>).value),
    );
    expect(flaggedDividerFinder, findsNWidgets(2));
    for (final divider in tester.widgetList<Divider>(flaggedDividerFinder)) {
      expect(divider.height, 1);
      expect(divider.thickness, 1);
      expect(divider.color, listTheme.colorScheme.outlineVariant);
    }
    final highFlagIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('task-row-card-task-flagged')),
        matching: find.byIcon(Symbols.flag),
      ),
    );
    expect(highFlagIcon.color, listTheme.colorScheme.error);
    final lowFlagIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('task-row-card-task-flagged-low')),
        matching: find.byIcon(Symbols.flag),
      ),
    );
    expect(lowFlagIcon.color, listTheme.colorScheme.onPrimaryContainer);

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('collection-active-count-work')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('collection-active-count-home')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('collection-active-count-school')),
        matching: find.text('1'),
      ),
      findsOneWidget,
    );
    final unselectedWorkRow = tester.widget<Material>(
      find.byKey(const ValueKey('collection-row-card-work')),
    );
    expect(unselectedWorkRow.color, Colors.transparent);
    final workListIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('collection-row-card-work')),
        matching: find.byIcon(Symbols.list_alt),
      ),
    );
    expect(workListIcon.fill, 0);
    expect(workListIcon.weight, 400);
    expect(workListIcon.size, 18);
    expect(workListIcon.opticalSize, 24);
    await tester.drag(
      find.byKey(const ValueKey('lists-list-pane')),
      const Offset(0, -260),
    );
    await tester.pumpAndSettle();
    expect(find.text('New list'), findsOneWidget);
    final visibleCollectionTile = find
        .byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'collection-row-leading-tile-',
              ),
        )
        .hitTestable()
        .last;
    final visibleCollectionLabel = tester
        .widgetList<Text>(find.byType(Text).hitTestable())
        .where(
          (text) =>
              const {
                'Family',
                'Garden Club',
                'Kids',
                'Move',
                'Personal',
                'School',
                'Shopping',
                'Work',
              }.contains(text.data) &&
              text.style?.fontSize == 14,
        )
        .last;
    expect(
      tester.getSize(find.byKey(const ValueKey('new-list-leading-tile'))),
      const Size.square(32),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('new-list-leading-tile'))).dx,
      closeTo(tester.getTopLeft(visibleCollectionTile).dx, 0.1),
    );
    expect(
      tester.getTopLeft(find.text('New list')).dx,
      closeTo(
        tester
            .getTopLeft(
              find.byWidgetPredicate(
                (widget) =>
                    widget is Text &&
                    widget.data == visibleCollectionLabel.data &&
                    widget.style?.fontSize == 14,
              ),
            )
            .dx,
        0.1,
      ),
    );
    await tester.drag(
      find.byKey(const ValueKey('lists-list-pane')),
      const Offset(0, 260),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Empty').first);
    await tester.pumpAndSettle();

    expect(find.text('0 active · 0 completed'), findsOneWidget);
    expect(find.byKey(const ValueKey('empty-list-hero')), findsOneWidget);
    expect(find.text('No tasks in this list yet.'), findsOneWidget);
    final emptyListIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('empty-list-hero')),
        matching: find.byIcon(Symbols.task_alt),
      ),
    );
    expect(emptyListIcon.size, 32);

    await tester.tap(find.text('Home').first);
    await tester.pumpAndSettle();

    final clearedFlaggedRow = tester.widget<Material>(
      find.byKey(const ValueKey('smart-list-row-flagged')),
    );
    expect(clearedFlaggedRow.color, Colors.transparent);
    final selectedHomeRow = tester.widget<Material>(
      find.byKey(const ValueKey('collection-row-card-home')),
    );
    expect(selectedHomeRow.color, listTheme.colorScheme.secondaryContainer);
    final selectedCountText = tester.widget<Text>(
      find
          .descendant(
            of: find.byKey(const ValueKey('collection-active-count-home')),
            matching: find.text('1'),
          )
          .first,
    );
    expect(
      selectedCountText.style?.color,
      listTheme.colorScheme.onSecondaryContainer,
    );
    final railFinder = find.byKey(const ValueKey('home-navigation-rail'));
    await tester.tap(
      find.descendant(of: railFinder, matching: find.text('Today')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: railFinder, matching: find.text('Lists')),
    );
    await tester.pumpAndSettle();
    final restoredHomeRow = tester.widget<Material>(
      find.byKey(const ValueKey('collection-row-card-home')),
    );
    expect(restoredHomeRow.color, listTheme.colorScheme.secondaryContainer);
    expect(find.textContaining('Select a list'), findsNothing);
    expect(find.text('Tasks in Home'), findsNothing);
    expect(find.text('1 active · 1 completed'), findsOneWidget);
    expect(find.textContaining('· Fastmail'), findsNothing);
    expect(find.byTooltip('List actions'), findsOneWidget);
    final listActionsAnchor = tester.widget<MenuAnchor>(
      find.ancestor(
        of: find.byKey(const ValueKey('list-actions-button')),
        matching: find.byType(MenuAnchor),
      ),
    );
    expect(listActionsAnchor.style, isNotNull);
    expect(listActionsAnchor.style?.alignment, isNull);
    expect(listActionsAnchor.alignmentOffset, Offset.zero);
    await tester.tap(find.byTooltip('List actions'));
    await tester.pumpAndSettle();
    final listActionsMenu = find.byKey(const ValueKey('list-actions-menu'));
    expect(tester.getSize(listActionsMenu).width, 288);
    final listActionsMenuMaterial = tester.widget<Material>(
      find.descendant(of: listActionsMenu, matching: find.byType(Material)),
    );
    expect(
      listActionsMenuMaterial.borderRadius,
      const BorderRadius.all(Radius.circular(4)),
    );
    expect(find.text('Edit list'), findsOneWidget);
    expect(find.text('Rename list'), findsNothing);
    expect(find.text('List colour'), findsNothing);
    final editListTrailingSlot = tester.widget<SizedBox>(
      find.byKey(const ValueKey('app-menu-row-trailing-edit-list')),
    );
    expect(editListTrailingSlot.width, 24);
    final hideTrailingSlot = tester.widget<SizedBox>(
      find.byKey(const ValueKey('app-menu-row-trailing-hide-list')),
    );
    expect(hideTrailingSlot.width, 24);
    expect(
      find.descendant(
        of: find
            .ancestor(of: find.text('Hide list'), matching: find.byType(Row))
            .first,
        matching: find.byIcon(Symbols.visibility_off),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find
            .ancestor(of: find.text('Hide list'), matching: find.byType(Row))
            .first,
        matching: find.byIcon(Symbols.check),
      ),
      findsNothing,
    );
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    final detailContent = tester.widget<SizedBox>(
      find.byKey(const ValueKey('list-detail-content')),
    );
    expect(detailContent.width, double.infinity);
    expect(find.text('ACTIVE · 1'), findsOneWidget);
    expect(find.text('COMPLETED · 1'), findsOneWidget);
    expect(find.text('Home list task'), findsWidgets);
    final homeListTaskTitle = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('task-row-card-task-home')),
        matching: find.text('Home list task'),
      ),
    );
    expect(homeListTaskTitle.maxLines, 1);
    expect(homeListTaskTitle.overflow, TextOverflow.ellipsis);
    expect(find.text('Tomorrow'), findsWidgets);
    expect(find.textContaining('2:30'), findsWidgets);
    final tomorrowMetadata = tester.widget<Text>(
      find
          .descendant(
            of: find.byKey(const ValueKey('task-row-card-task-home')),
            matching: find.text('Tomorrow'),
          )
          .first,
    );
    expect(
      tomorrowMetadata.style?.color,
      Theme.of(
        tester.element(find.byKey(const ValueKey('task-row-card-task-home'))),
      ).colorScheme.onSurfaceVariant,
    );
    final homeTaskRow = find.byKey(const ValueKey('task-row-card-task-home'));
    final homeTaskTitle = find.descendant(
      of: homeTaskRow,
      matching: find.text('Home list task'),
    );
    final homeTaskCheckboxVisual = find.byKey(
      const ValueKey('task-row-checkbox-visual-task-home'),
    );
    // M3 two-line list item: the checkbox is centred on the row, not on
    // the title's line.
    expect(homeTaskTitle, findsOneWidget);
    expect(
      tester.getCenter(homeTaskCheckboxVisual).dy,
      closeTo(tester.getCenter(homeTaskRow).dy, 0.1),
    );
    final homeTaskDivider = find.byKey(
      const ValueKey('task-row-divider-task-home'),
    );
    expect(
      tester.getRect(homeTaskRow).left,
      tester.getRect(homeTaskDivider).left,
    );
    expect(
      tester.getRect(homeTaskRow).right,
      tester.getRect(homeTaskDivider).right,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('task-row-card-task-home')),
        matching: find.byIcon(Symbols.loop),
      ),
      findsOneWidget,
    );
    final repeatMetadataRow = find.ancestor(
      of: find.descendant(
        of: find.byKey(const ValueKey('task-row-card-task-home')),
        matching: find.byIcon(Symbols.loop),
      ),
      matching: find.byType(Row),
    );
    expect(
      find.descendant(
        of: repeatMetadataRow.first,
        matching: find.text('Tomorrow'),
      ),
      findsOneWidget,
    );
    expect(find.text('Completed home task'), findsNothing);
    expect(find.text('COMPLETED · 1'), findsOneWidget);
    await tester.tap(find.text('COMPLETED · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Completed home task'), findsWidgets);
    final completedHomeTaskRow = find.byKey(
      const ValueKey('task-row-card-task-home-completed'),
    );
    final completedHomeTaskTitle = find.descendant(
      of: completedHomeTaskRow,
      matching: find.text('Completed home task'),
    );
    final completedHomeCheckboxVisual = find.byKey(
      const ValueKey('task-row-checkbox-visual-task-home-completed'),
    );
    expect(
      tester.getCenter(completedHomeCheckboxVisual).dy,
      closeTo(tester.getCenter(completedHomeTaskTitle).dy, 0.1),
    );
    expect(
      tester.getCenter(completedHomeCheckboxVisual).dx,
      closeTo(tester.getCenter(homeTaskCheckboxVisual).dx, 0.1),
    );
    expect(
      tester.getSize(completedHomeTaskRow).height,
      lessThan(tester.getSize(homeTaskRow).height),
    );
    expect(find.text('home list detail'), findsNothing);
    expect(find.text('Work list task'), findsNothing);

    final listPaneRectBeforeDrawer = tester.getRect(
      find.byKey(const ValueKey('lists-list-pane')),
    );
    final listDetailRectBeforeDrawer = tester.getRect(
      find.byKey(const ValueKey('list-detail-content')),
    );
    expect(
      find.byKey(const ValueKey('lists-collapsed-detail-back')),
      findsNothing,
    );

    await tester.tap(find.text('Home list task').first);
    await tester.pump();

    final drawer = find.byKey(const ValueKey('today-detail-drawer'));
    final barrier = find.byKey(const ValueKey('today-detail-drawer-barrier'));
    final navigationScrim = find.byKey(
      const ValueKey('task-detail-navigation-scrim'),
    );
    expect(drawer, findsOneWidget);
    // Standard side sheet: nothing is scrimmed.
    expect(barrier, findsNothing);
    expect(navigationScrim, findsNothing);
    await tester.pump(const Duration(milliseconds: 150));
    final drawerLeftDuringRefit = tester.getRect(drawer).left;
    final detailRightDuringRefit = tester
        .getRect(find.byKey(const ValueKey('list-detail-content')))
        .right;
    expect(
      drawerLeftDuringRefit,
      lessThan(tester.getRect(find.byType(HomeScreen)).right),
    );
    expect(drawerLeftDuringRefit, greaterThan(listDetailRectBeforeDrawer.left));
    expect(detailRightDuringRefit, lessThan(listDetailRectBeforeDrawer.right));
    expect(
      detailRightDuringRefit,
      greaterThan(listDetailRectBeforeDrawer.left),
    );
    await tester.pumpAndSettle();

    expect(find.text('home list detail'), findsOneWidget);
    expect(find.byKey(const ValueKey('list-detail-content')), findsOneWidget);
    final collapsedDetailBack = find.byKey(
      const ValueKey('lists-collapsed-detail-back'),
    );
    expect(collapsedDetailBack, findsOneWidget);
    expect(
      find.descendant(
        of: collapsedDetailBack,
        matching: find.byIcon(Symbols.arrow_back),
      ),
      findsOneWidget,
    );
    expect(find.text('ACTIVE · 1'), findsOneWidget);
    _expectTrailingGlyphAligned(
      tester,
      action: find.byKey(const ValueKey('list-actions-button')),
      rowBox: find.byKey(const ValueKey('task-row-divider-task-home')),
    );
    expect(find.byKey(const ValueKey('lists-list-pane')), findsNothing);
    final drawerRect = tester.getRect(drawer);
    final refitDetailRect = tester.getRect(
      find.byKey(const ValueKey('list-detail-content')),
    );
    expect(refitDetailRect.width, lessThan(listDetailRectBeforeDrawer.width));
    expect(
      refitDetailRect.right,
      closeTo(drawerRect.left - kAppHorizontalContentMargin, 0.1),
    );
    expect(drawerRect.right, tester.getRect(find.byType(HomeScreen)).right);
    final selectedTaskRow = find.byKey(
      const ValueKey('task-row-card-task-home'),
    );
    final selectedTaskMaterial = tester.widget<Material>(selectedTaskRow);
    expect(
      selectedTaskMaterial.color,
      listTheme.colorScheme.secondaryContainer,
    );
    final selectedTaskDivider = find.byKey(
      const ValueKey('task-row-divider-task-home'),
    );
    expect(
      tester.getRect(selectedTaskRow).left,
      closeTo(tester.getRect(selectedTaskDivider).left, 0.1),
    );
    expect(
      tester.getRect(selectedTaskRow).right,
      closeTo(tester.getRect(selectedTaskDivider).right, 0.1),
    );
    expect(tester.getRect(selectedTaskRow).right, lessThan(drawerRect.left));
    final recurrenceMarker = find.descendant(
      of: selectedTaskRow,
      matching: find.byIcon(Symbols.loop),
    );
    expect(recurrenceMarker, findsOneWidget);
    expect(tester.getRect(recurrenceMarker).right, lessThan(drawerRect.left));
    final trailingLink = find.descendant(
      of: selectedTaskRow,
      matching: find.byIcon(Symbols.link),
    );
    expect(trailingLink, findsOneWidget);
    expect(
      tester.getRect(trailingLink).right,
      closeTo(
        tester.getRect(selectedTaskRow).right - kTaskRowHorizontalPadding,
        0.1,
      ),
    );
    final horizontalScrollableElements = tester.elementList(
      find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable &&
            axisDirectionToAxis(widget.axisDirection) == Axis.horizontal,
      ),
    );
    for (final element in horizontalScrollableElements) {
      var belongsToEditableText = false;
      element.visitAncestorElements((ancestor) {
        if (ancestor.widget is EditableText) {
          belongsToEditableText = true;
          return false;
        }
        return true;
      });
      expect(
        belongsToEditableText,
        isTrue,
        reason:
            'The Lists drawer must not introduce page-level horizontal '
            'scrolling.',
      );
    }

    final detailCardGrid = find.byKey(const ValueKey('task-detail-card-grid'));
    final closeGlyph = find.descendant(
      of: drawer,
      matching: find.byIcon(Symbols.close),
    );
    final moreGlyph = find.descendant(
      of: drawer,
      matching: find.byIcon(Symbols.more_vert),
    );
    expect(
      tester.getRect(closeGlyph).left,
      closeTo(tester.getRect(detailCardGrid).left, 0.1),
    );
    expect(
      tester.getRect(moreGlyph).right,
      closeTo(
        tester.getRect(detailCardGrid).right - kHeaderTrailingGlyphInset,
        0.1,
      ),
    );

    final detailCheckboxVisual = find.byKey(
      const ValueKey('task-detail-checkbox-visual-task-home'),
    );
    final detailTitle = find.descendant(
      of: drawer,
      matching: find.byKey(const ValueKey('task-detail-title-text')),
    );
    final detailTitleStyle = tester.widget<AnimatedDefaultTextStyle>(
      find
          .ancestor(
            of: detailTitle,
            matching: find.byType(AnimatedDefaultTextStyle),
          )
          .first,
    );
    expect(detailTitleStyle.style.fontSize, 28);
    final titleControl = find.byKey(
      const ValueKey('task-detail-title-control'),
    );
    final titleInkWell = tester.widget<InkWell>(titleControl);
    expect(titleInkWell.borderRadius, BorderRadius.circular(OrlinRadii.sm));
    expect(
      titleInkWell.overlayColor?.resolve({WidgetState.hovered}),
      listTheme.colorScheme.onSurface.withValues(alpha: 0.08),
    );
    expect(
      tester.getTopLeft(detailTitle).dx -
          tester.getTopRight(detailCheckboxVisual).dx,
      closeTo(16, 0.1),
    );

    // Opening the sheet moves focus into it, but it is not a focus trap: Tab
    // travels the whole window, so focus eventually leaves the drawer.
    bool focusIsInDrawer() {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      final focusedElement = find.byElementPredicate(
        (element) => identical(element, focused),
      );
      // The sheet's own focus node wraps the keyed drawer subtree.
      return find
              .descendant(of: drawer, matching: focusedElement)
              .evaluate()
              .isNotEmpty ||
          find
              .ancestor(of: drawer, matching: focusedElement)
              .evaluate()
              .isNotEmpty;
    }

    expect(focusIsInDrawer(), isTrue);
    var focusLeftDrawer = false;
    for (var index = 0; index < 60 && !focusLeftDrawer; index += 1) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      focusLeftDrawer = !focusIsInDrawer();
    }
    expect(focusLeftDrawer, isTrue);

    await tester.tap(find.byKey(const ValueKey('today-detail-drawer-close')));
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(find.byKey(const ValueKey('list-detail-content')), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('lists-list-pane'))),
      listPaneRectBeforeDrawer,
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('list-detail-content'))),
      listDetailRectBeforeDrawer,
    );

    await tester.tap(find.text('Home list task').first);
    await tester.pumpAndSettle();
    expect(drawer, findsOneWidget);
    // No scrim: a click on blank list space does not dismiss the sheet; the
    // close button and Esc do.
    await tester.tapAt(Offset(tester.getRect(drawer).left - 8, 700));
    await tester.pumpAndSettle();
    expect(drawer, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('today-detail-drawer-close')));
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);

    await tester.tap(find.text('Home list task').first);
    await tester.pumpAndSettle();
    expect(drawer, findsOneWidget);
    final todayDestination = find.byKey(
      const ValueKey('rail-destination-today'),
    );
    tester
        .widget<InkWell>(
          find.descendant(of: todayDestination, matching: find.byType(InkWell)),
        )
        .onTap!();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today-column-layout')), findsOneWidget);
    expect(drawer, findsNothing);
    expect(find.text('home list detail'), findsNothing);
  });

  testWidgets('medium lists view pushes list detail instead of stacking', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.utc(2026, 7, 9, 10);
    final yesterday = DateTime.utc(2026, 7, 8, 9);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collections = [
      for (final name in const [
        'Work',
        'Home',
        'Kids',
        'Personal',
        'School',
        'Shopping',
      ])
        TaskCollection(
          collectionId: name.toLowerCase(),
          accountId: accountId,
          displayName: name,
          collectionUrl: Uri.parse(
            'https://caldav.example.com/${name.toLowerCase()}/',
          ),
        ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: collections,
              tasks: [
                Task(
                  localId: 'task-overdue',
                  accountId: accountId,
                  collectionId: 'work',
                  uid: 'task-overdue@example.com',
                  title: 'Medium overdue task',
                  status: TaskStatus.needsAction,
                  dueAt: yesterday,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home-navigation-rail')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const ValueKey('lists-list-pane')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('smart-list-detail-content')),
      findsNothing,
    );
    expect(find.text('Tasks in Overdue'), findsNothing);
    expect(find.text('Medium overdue task'), findsNothing);
    final overdueRow = tester.widget<Material>(
      find.byKey(const ValueKey('smart-list-row-overdue')),
    );
    expect(overdueRow.color, Colors.transparent);

    await tester.tap(find.byKey(const ValueKey('smart-list-row-overdue')));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Back'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('smart-list-detail-content')),
      findsOneWidget,
    );
    expect(find.text('Medium overdue task'), findsOneWidget);
    expect(find.byKey(const ValueKey('lists-list-pane')), findsNothing);
    expect(find.text('Tasks in Overdue'), findsNothing);
    final mediumListActions = find.byKey(const ValueKey('list-actions-button'));
    final mediumListDivider = find.byKey(
      const ValueKey('task-row-divider-task-overdue'),
    );
    expect(
      tester.getRect(mediumListDivider).right,
      closeTo(
        tester.getRect(mediumListActions).right -
            _headerTargetOverhang() +
            kSinglePaneTaskRowBleed,
        0.1,
      ),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: mediumListActions,
      rowBox: mediumListDivider,
      rowBleed: kSinglePaneTaskRowBleed,
    );

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('lists-list-pane')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('smart-list-detail-content')),
      findsNothing,
    );
    expect(find.text('Medium overdue task'), findsNothing);
    expect(find.text('Tasks in Overdue'), findsNothing);
  });

  testWidgets('few-list smart rows open derived smart-list detail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now();
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'work',
                  accountId: accountId,
                  displayName: 'Work',
                  collectionUrl: Uri.parse('https://caldav.example.com/work/'),
                ),
                TaskCollection(
                  collectionId: 'home',
                  accountId: accountId,
                  displayName: 'Home',
                  collectionUrl: Uri.parse('https://caldav.example.com/home/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-overview-overdue',
                  accountId: accountId,
                  collectionId: 'work',
                  uid: 'task-overview-overdue@example.com',
                  title: 'Overview overdue task',
                  status: TaskStatus.needsAction,
                  dueAt: now.subtract(const Duration(minutes: 10)),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
                Task(
                  localId: 'task-overview-older-overdue',
                  accountId: accountId,
                  collectionId: 'work',
                  uid: 'task-overview-older-overdue@example.com',
                  title: 'Overview older overdue task',
                  status: TaskStatus.needsAction,
                  dueAt: now.subtract(const Duration(days: 2)),
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                ),
              ],
            );
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('lists-card-grid-overview')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('smart-list-detail-content')),
      findsOneWidget,
    );
    expect(find.textContaining('Select a list'), findsNothing);

    expect(find.text('Overview overdue task'), findsWidgets);
    expect(find.text('Overview older overdue task'), findsWidgets);
    expect(find.text('2 active'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('smart-list-detail-content')),
      findsOneWidget,
    );
    final sameDayOverdueMetadata = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(
              const ValueKey('task-row-card-task-overview-overdue'),
            ),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data ?? '')
        .toList();
    final olderOverdueMetadata = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(
              const ValueKey('task-row-card-task-overview-older-overdue'),
            ),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data ?? '')
        .toList();
    final timePattern = RegExp(r'\d{1,2}:\d{2}');
    expect(sameDayOverdueMetadata, isNot(contains('Today')));
    expect(sameDayOverdueMetadata.any(timePattern.hasMatch), isTrue);
    expect(olderOverdueMetadata, isNot(contains('Today')));
    expect(olderOverdueMetadata.any(timePattern.hasMatch), isFalse);
    final overdueColorScheme = Theme.of(
      tester.element(
        find.byKey(const ValueKey('task-row-card-task-overview-overdue')),
      ),
    ).colorScheme;
    final sameDayOverdueTime = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(
              const ValueKey('task-row-card-task-overview-overdue'),
            ),
            matching: find.byType(Text),
          ),
        )
        .singleWhere((text) => timePattern.hasMatch(text.data ?? ''));
    final olderOverdueDueText = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(
              const ValueKey('task-row-card-task-overview-older-overdue'),
            ),
            matching: find.byType(Text),
          ),
        )
        .singleWhere((text) => text.style?.color == overdueColorScheme.error);
    expect(sameDayOverdueTime.style?.color, overdueColorScheme.error);
    expect(olderOverdueDueText.style?.color, overdueColorScheme.error);

    await tester.tap(find.text('Overview overdue task').first);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('today-detail-drawer')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('smart-list-detail-content')),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('lists-card-grid-overview')),
      findsOneWidget,
    );
  });

  testWidgets('list checkbox completes task without opening task detail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final syncService = _CompletionTrackingTaskSyncService();
    final now = DateTime.now();
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Home',
      collectionUrl: Uri.parse('https://caldav.example.com/home/'),
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        Task(
          localId: 'task-active',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'task-active@example.com',
          title: 'Home list task',
          description: 'home detail note',
          status: TaskStatus.needsAction,
          dueAt: now.add(const Duration(days: 1)),
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
        Task(
          localId: 'task-completed',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'task-completed@example.com',
          title: 'Completed home task',
          status: TaskStatus.completed,
          completedAt: now.subtract(const Duration(hours: 1)),
          createdAt: now,
          updatedAt: now.subtract(const Duration(minutes: 5)),
          syncStatus: TaskSyncStatus.synced,
        ),
        ...List.generate(
          24,
          (index) => Task(
            localId: 'task-filler-$index',
            accountId: accountId,
            collectionId: collectionId,
            uid: 'task-filler-$index@example.com',
            title: 'Filler task ${index + 1}',
            status: TaskStatus.needsAction,
            createdAt: now.subtract(Duration(minutes: index + 1)),
            updatedAt: now.subtract(Duration(minutes: index + 1)),
            syncStatus: TaskSyncStatus.synced,
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            return database;
          }),
          configuredAccountsProvider.overrideWith((ref) async {
            return Success([account]);
          }),
          taskSyncServiceProvider.overrideWith((ref) => syncService),
        ],
        child: const OrlinApp(),
      ),
    );

    await tester.pumpAndSettle();
    final startupSyncCount = syncService.syncCount;
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('lists-card-grid-overview')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('smart-list-detail-content')),
      findsOneWidget,
    );
    expect(find.textContaining('Select a list'), findsNothing);
    expect(find.text('Home list task'), findsNothing);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Home').first);
    await tester.pumpAndSettle();

    expect(find.text('Tasks in Home'), findsNothing);
    expect(find.text('ACTIVE · 25'), findsOneWidget);
    expect(find.text('COMPLETED · 1'), findsWidgets);
    expect(find.text('home detail note'), findsNothing);
    expect(find.byTooltip('Mark complete'), findsNothing);
    Future<void> sortBy(String label) async {
      await tester.tap(find.byTooltip('List actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    double rowY(String title) => tester.getTopLeft(find.text(title)).dy;
    await sortBy('Title');
    expect(rowY('Filler task 1'), lessThan(rowY('Home list task')));
    await sortBy('Date created');
    expect(rowY('Filler task 24'), lessThan(rowY('Filler task 1')));
    await sortBy('Due time');
    expect(rowY('Home list task'), lessThan(rowY('Filler task 1')));

    final plainListDividerFinder = find.byWidgetPredicate(
      (widget) =>
          widget is Divider &&
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith(
            'task-row-divider-',
          ),
    );
    expect(plainListDividerFinder, findsNWidgets(25));
    expect(
      find.byKey(const ValueKey('task-row-divider-task-active')),
      findsOneWidget,
    );
    for (final divider in tester.widgetList<Divider>(plainListDividerFinder)) {
      expect(divider.height, 1);
      expect(divider.thickness, 1);
      expect(
        divider.color,
        Theme.of(tester.element(find.byType(HomeScreen)))
            .colorScheme
            .outlineVariant,
      );
    }
    final activeTaskCheckboxSurface = find.byKey(
      const ValueKey('task-row-checkbox-task-active'),
    );
    final activeTaskCheckboxVisual = find.byKey(
      const ValueKey('task-row-checkbox-visual-task-active'),
    );
    expect(
      tester.getCenter(activeTaskCheckboxVisual),
      tester.getCenter(activeTaskCheckboxSurface),
    );

    await tester.tap(
      find.byKey(const ValueKey('task-row-checkbox-task-active')),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey('task-present-task-active')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('task-departed-task-active')),
      findsNothing,
    );

    final beforeAcknowledgementResult = await taskRepository.loadTasks();
    final beforeAcknowledgementTasks =
        (beforeAcknowledgementResult as Success<List<Task>>).value;
    expect(
      beforeAcknowledgementTasks
          .singleWhere((task) => task.localId == 'task-active')
          .status,
      TaskStatus.needsAction,
    );

    await tester.pump(const Duration(milliseconds: 150));
    expect(
      find.byKey(const ValueKey('task-departed-task-active')),
      findsOneWidget,
    );

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(find.text('home detail note'), findsNothing);

    final tasksResult = await taskRepository.loadTasks();
    final tasks = (tasksResult as Success<List<Task>>).value;
    final completedTask = tasks.singleWhere(
      (task) => task.localId == 'task-active',
    );
    expect(completedTask.status, TaskStatus.completed);
    expect(completedTask.completedAt, isNotNull);
    expect(syncService.pushCount, 1);
    expect(syncService.syncCount, startupSyncCount);

    expect(find.text('Home list task'), findsNothing);
    expect(find.text('COMPLETED · 2'), findsOneWidget);

    final listView = find.byKey(
      const PageStorageKey<String>('list-detail-scroll-collection-1'),
    );
    final lowerTaskCheckbox = find.byKey(
      const ValueKey('task-row-checkbox-task-filler-12'),
    );
    await tester.ensureVisible(lowerTaskCheckbox);
    await tester.pumpAndSettle();

    final scrollable = find.descendant(
      of: listView,
      matching: find.byType(Scrollable),
    );
    final scrollPositionBeforeCompletion = tester
        .state<ScrollableState>(scrollable)
        .position
        .pixels;
    expect(scrollPositionBeforeCompletion, greaterThan(0));

    await tester.tap(lowerTaskCheckbox);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    final scrollPositionAfterCompletion = tester
        .state<ScrollableState>(scrollable)
        .position
        .pixels;
    expect(
      scrollPositionAfterCompletion,
      closeTo(
        math.min(
          scrollPositionBeforeCompletion,
          tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
        ),
        1,
      ),
    );
    expect(scrollPositionAfterCompletion, greaterThan(0));
  });

  testWidgets('list overflow opens edit list dialog and saves metadata', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final syncService = _SuccessfulTaskSyncService();
    final now = DateTime.now();
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Home',
      collectionUrl: Uri.parse('https://caldav.example.com/home/'),
      calendarColorHex: '#3D5A47',
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          configuredAccountsProvider.overrideWith((ref) async {
            return Success([account]);
          }),
          taskSyncServiceProvider.overrideWith((ref) => syncService),
        ],
        child: const OrlinApp(),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('List actions'));
    await tester.pumpAndSettle();

    expect(find.text('Edit list'), findsOneWidget);
    expect(find.text('Rename list'), findsNothing);
    expect(find.text('List colour'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('app-menu-row-edit-list')));
    await tester.pumpAndSettle();

    expect(find.text('Edit list'), findsOneWidget);
    expect(find.byKey(const ValueKey('edit-list-name-field')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('edit-list-swatch-amber')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('edit-list-swatch-custom')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('edit-list-swatch-custom')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('edit-list-custom-hue-slider')),
      findsOneWidget,
    );
    expect(find.text('Toned to match your theme'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('edit-list-name-field')),
      '  Personal Errands  ',
    );
    await tester.tap(find.byKey(const ValueKey('edit-list-swatch-amber')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edit-list-save-button')));
    await tester.pumpAndSettle();

    expect(find.text('Personal Errands'), findsWidgets);
    expect(syncService.pushCount, 1);

    final collectionsResult = await taskRepository.loadTaskCollections(
      accountId,
    );
    final savedCollection =
        (collectionsResult as Success<List<TaskCollection>>).value.single;
    expect(savedCollection.displayName, 'Personal Errands');
    expect(savedCollection.colorSelection, isA<TaskCollectionPaletteColor>());
    expect(
      (savedCollection.colorSelection! as TaskCollectionPaletteColor)
          .paletteKey,
      'amber',
    );
    expect(savedCollection.calendarColorHex, isNotNull);
    expect(
      savedCollection.metadataSyncStatus,
      TaskCollectionMetadataSyncStatus.pendingUpdate,
    );
  });

  testWidgets('add task dialog saves a typed due and a changed list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final syncService = _SuccessfulTaskSyncService();
    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final family = TaskCollection(
      collectionId: 'family',
      accountId: accountId,
      displayName: 'Family',
      collectionUrl: Uri.parse('https://caldav.example.com/family/'),
    );
    final work = TaskCollection(
      collectionId: 'work',
      accountId: accountId,
      displayName: 'Work',
      collectionUrl: Uri.parse('https://caldav.example.com/work/'),
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [family, work],
      tasks: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith((ref) async => syncService),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('collection-grid-card-family')));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add task'));
    await tester.pumpAndSettle();

    // The New task dialog: leading glyph, no close X (Cancel dismisses), and
    // Save is disabled until there is a title.
    final newTaskDialog = find.byType(Dialog).last;
    expect(
      find.descendant(
        of: newTaskDialog,
        matching: find.byIcon(Symbols.add_task),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: newTaskDialog, matching: find.byTooltip('Close')),
      findsNothing,
    );
    FilledButton newTaskSave() => tester.widget<FilledButton>(
      find.descendant(
        of: newTaskDialog,
        matching: find.widgetWithText(FilledButton, 'Save'),
      ),
    );
    expect(newTaskSave().onPressed, isNull);

    final listField = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>),
    );
    expect(listField.initialValue, family.collectionId);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work').last);
    await tester.pumpAndSettle();

    final titleField = find.widgetWithText(TextFormField, 'Task title');
    final preview = find.byType(QuickAddDueChip);
    final today = DateTime.now();
    const titleWithDue = 'Set up session today 11.15';
    await tester.enterText(titleField, 'Book hall 11am');
    await tester.pump();
    expect(preview, findsOneWidget);

    await tester.enterText(titleField, titleWithDue);
    await tester.pump();
    expect(preview, findsOneWidget);
    expect(tester.widget<QuickAddDueChip>(preview).label, contains('Today'));
    expect(tester.widget<QuickAddDueChip>(preview).label, contains('11:15'));

    await tester.tap(find.textContaining('11:15'));
    await tester.pumpAndSettle();
    expect(preview, findsNothing);
    expect(
      tester.widget<TextFormField>(titleField).controller!.text,
      titleWithDue,
    );

    await tester.enterText(titleField, '');
    await tester.enterText(titleField, titleWithDue);
    await tester.pump();
    expect(preview, findsOneWidget);
    expect(newTaskSave().onPressed, isNotNull);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text('New task'), findsNothing);
    expect(find.byTooltip('Mark complete'), findsNothing);
    expect(find.byKey(const ValueKey('list-detail-content')), findsOneWidget);
    expect(find.text('Set up session'), findsOneWidget);
    expect(find.text('Work').first, findsOneWidget);

    final tasksResult = await taskRepository.loadTasks();
    final tasks = (tasksResult as Success<List<Task>>).value;
    final createdTask = tasks.singleWhere(
      (task) => task.title == 'Set up session',
    );
    expect(createdTask.collectionId, work.collectionId);
    expect(
      createdTask.dueAt,
      DateTime(today.year, today.month, today.day, 11, 15).toUtc(),
    );
    expect(createdTask.dueIsDateOnly, isFalse);
    expect(createdTask.reminderAt, isNull);
  });

  testWidgets('shows the ambient glance while background sync is running', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final syncCompleter = Completer<void>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          cachedHomeDataProvider(accountId).overrideWith((ref) async {
            return CachedHomeData(
              collections: [
                TaskCollection(
                  collectionId: 'collection-1',
                  accountId: accountId,
                  displayName: 'Tasks',
                  collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
                ),
              ],
              tasks: [
                Task(
                  localId: 'task-1',
                  accountId: accountId,
                  collectionId: 'collection-1',
                  uid: 'task-1@example.com',
                  title: 'Loaded from cache',
                  status: TaskStatus.needsAction,
                  dueAt: now,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.syncError,
                ),
              ],
            );
          }),
          taskSyncServiceProvider.overrideWith((ref) async {
            return _DelayedTaskSyncService(syncCompleter);
          }),
        ],
        child: MaterialApp(home: HomeScreen(account: account)),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Loaded from cache').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry sync'));
    await tester.pump();

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byIcon(Symbols.sync), findsWidgets);
    expect(find.text('Syncing changes...'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);

    syncCompleter.complete();
    await tester.pumpAndSettle();

    expect(find.text('Synced.'), findsOneWidget);
  });

  testWidgets('task detail info cards edit task fields inline', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final preferencesRepository = DateTimePreferencesRepository(
      database: database,
    );
    final syncService = _SuccessfulTaskSyncService();
    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final personal = TaskCollection(
      collectionId: 'personal',
      accountId: accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
    );
    final errands = TaskCollection(
      collectionId: 'errands',
      accountId: accountId,
      displayName: 'Errands',
      collectionUrl: Uri.parse('https://caldav.example.com/errands/'),
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [personal, errands],
      tasks: [
        Task(
          localId: 'task-1',
          accountId: accountId,
          collectionId: personal.collectionId,
          uid: 'task-1@example.com',
          title: 'Buy light bulbs',
          status: TaskStatus.needsAction,
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );
    await preferencesRepository.savePreferences(
      const AppDateTimePreferences(
        timeZone: AppTimeZonePreference.utc,
        dateFormat: AppDateFormatPreference.dayMonthYear,
        timeFormat: AppTimeFormatPreference.twentyFourHour,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith((ref) async => syncService),
        ],
        child: MaterialApp(
          locale: const Locale('en', 'AU'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('en', 'AU')],
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    Finder infoCard(String label) => find
        .ancestor(of: find.text(label), matching: find.byType(InkWell))
        .last;

    Future<void> tapInfoCard(String label) async {
      await tester.tap(infoCard(label));
      await tester.pump(const Duration(milliseconds: 500));
    }

    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Personal').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buy light bulbs').first);
    await tester.pumpAndSettle();

    // Empty tiles read "None" / "Does not repeat"; the priority tile always
    // carries its flag tile (outlined when there is no priority).
    expect(
      find.descendant(of: infoCard('Due'), matching: find.text('None')),
      findsOneWidget,
    );
    expect(find.text('Does not repeat'), findsOneWidget);
    expect(
      find.descendant(of: infoCard('Reminder'), matching: find.text('None')),
      findsOneWidget,
    );
    expect(find.text('Priority'), findsOneWidget);
    expect(
      find.descendant(of: infoCard('Priority'), matching: find.text('None')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: infoCard('Priority'),
        matching: find.byIcon(Symbols.flag),
      ),
      findsOneWidget,
    );
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Add notes'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Icon && widget.icon == Symbols.edit,
      ),
      findsNothing,
    );
    final dueInfoCardInkWell = tester.widget<InkWell>(infoCard('Due'));
    expect(
      dueInfoCardInkWell.overlayColor?.resolve({WidgetState.hovered}),
      OrlinTheme.light.colorScheme.onSurface.withValues(alpha: 0.08),
    );
    expect(
      dueInfoCardInkWell.overlayColor?.resolve({WidgetState.pressed}),
      OrlinTheme.light.colorScheme.onSurface.withValues(alpha: 0.10),
    );

    await tapInfoCard('Repeat');
    final repeatContent = find.byKey(const ValueKey('repeat-dialog-content'));
    final repeatContentPadding = tester
        .widget<Padding>(repeatContent)
        .padding
        .resolve(TextDirection.ltr);
    final repeatContentRect = tester.getRect(repeatContent);
    final dailyOption = find.byKey(const ValueKey('repeat-option-DAILY'));
    final dailyOptionRect = tester.getRect(dailyOption);
    final dailyLeadingTarget = find.byKey(
      const ValueKey('repeat-option-DAILY-leading-target'),
    );
    final dailyLeadingTargetRect = tester.getRect(dailyLeadingTarget);
    expect(
      dailyOptionRect.left,
      closeTo(repeatContentRect.left + repeatContentPadding.left, 0.1),
    );
    expect(
      dailyOptionRect.right,
      closeTo(repeatContentRect.right - repeatContentPadding.right, 0.1),
    );
    expect(dailyOptionRect.height, 48);
    expect(dailyLeadingTargetRect.size, const Size.square(40));
    expect(
      dailyLeadingTargetRect.left - dailyOptionRect.left,
      closeTo(12, 0.1),
    );
    expect(dailyLeadingTargetRect.top - dailyOptionRect.top, closeTo(4, 0.1));
    expect(
      dailyOptionRect.bottom - dailyLeadingTargetRect.bottom,
      closeTo(4, 0.1),
    );
    final dailyOptionMaterial = tester.widget<Material>(
      find.descendant(of: dailyOption, matching: find.byType(Material)).first,
    );
    final dailyOptionInkWell = tester.widget<InkWell>(
      find.descendant(of: dailyOption, matching: find.byType(InkWell)).first,
    );
    expect(
      dailyOptionMaterial.borderRadius,
      BorderRadius.circular(OrlinRadii.md),
    );
    expect(dailyOptionMaterial.clipBehavior, Clip.antiAlias);
    expect(
      (dailyOptionInkWell.customBorder as RoundedRectangleBorder).borderRadius,
      BorderRadius.circular(OrlinRadii.md),
    );
    expect(
      dailyOptionInkWell.overlayColor?.resolve({WidgetState.hovered}),
      Colors.transparent,
    );
    final optionHover = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await optionHover.addPointer(location: Offset.zero);
    await optionHover.moveTo(tester.getCenter(dailyOption));
    await tester.pump();
    expect(tester.getRect(dailyOption), dailyOptionRect);
    final hoveredStateLayerFinder = find.descendant(
      of: dailyOption,
      matching: find.byKey(const ValueKey('dialog-option-state-layer')),
    );
    expect(tester.getRect(hoveredStateLayerFinder), dailyOptionRect);
    final hoveredStateLayer = tester.widget<Ink>(hoveredStateLayerFinder);
    expect(
      (hoveredStateLayer.decoration as ShapeDecoration).color,
      OrlinTheme.light.colorScheme.onSurface.withValues(alpha: 0.08),
    );
    await optionHover.removePointer();
    await tester.pump();
    await tester.tap(find.text('Weekly'));
    await tester.pumpAndSettle();
    final repeatDialog = find.byType(Dialog).last;
    final dueButton = find.byKey(const ValueKey('repeat-due-date'));
    expect(find.text('Due Today'), findsOneWidget);
    final today = DateTime.now().toUtc();
    for (final (offset, label) in [(1, 'Tomorrow'), (-1, 'Yesterday')]) {
      await tester.tap(dueButton);
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(DatePickerDialog))).pop(
        DateTime(today.year, today.month, today.day + offset),
      );
      await tester.pumpAndSettle();
      expect(find.text('Due $label'), findsOneWidget);
    }
    // Pick a Monday rather than depending on which day the test runs.
    await tester.tap(dueButton);
    await tester.pumpAndSettle();
    final monday = DateTime(2026, 11, 16);
    Navigator.of(tester.element(find.byType(DatePickerDialog))).pop(monday);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: repeatDialog, matching: find.byTooltip('Close')),
      findsNothing,
    );
    expect(
      [
        for (final code in const ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'])
          tester.getCenter(find.byKey(ValueKey('repeat-weekday-$code'))).dx,
      ],
      orderedEquals(
        [
          for (final code in const ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'])
            tester.getCenter(find.byKey(ValueKey('repeat-weekday-$code'))).dx,
        ]..sort(),
      ),
    );
    expect(find.byTooltip('Monday'), findsOneWidget);
    expect(find.byTooltip('Thursday'), findsOneWidget);
    expect(find.bySemanticsLabel('Monday'), findsOneWidget);
    final unselectedTuesday = find.byKey(
      const ValueKey('repeat-weekday-Tuesday-container'),
    );
    expect(tester.getSize(unselectedTuesday), const Size.square(40));
    final unselectedTuesdayDecoration =
        tester.widget<AnimatedContainer>(unselectedTuesday).decoration
            as BoxDecoration;
    expect(
      unselectedTuesdayDecoration.border,
      Border.all(color: OrlinTheme.light.colorScheme.outline),
    );
    final unselectedTuesdayLabel = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('repeat-weekday-TU')),
        matching: find.byType(Text),
      ),
    );
    expect(
      unselectedTuesdayLabel.style?.color,
      OrlinTheme.light.colorScheme.onSurfaceVariant,
    );
    final dayHover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await dayHover.addPointer(location: Offset.zero);
    await dayHover.moveTo(
      tester.getCenter(find.byKey(const ValueKey('repeat-weekday-TH'))),
    );
    await tester.pump(const Duration(seconds: 1));
    final thursdayTooltipText = find.text('Thursday');
    expect(thursdayTooltipText, findsOneWidget);
    expect(
      tester.getRect(thursdayTooltipText).top -
          tester
              .getRect(find.byKey(const ValueKey('repeat-weekday-TH')))
              .bottom,
      greaterThanOrEqualTo(8),
    );
    await dayHover.removePointer();
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('repeat-interval-field')),
      '2',
    );
    await tester.pump();
    expect(find.text('weeks'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('repeat-weekday-TH')));
    await tester.tap(find.byKey(const ValueKey('repeat-ends-never')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('After').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('repeat-occurrence-field')),
      '3',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pump(const Duration(milliseconds: 500));
    // The label spells out the days and the end, not just "Every 2 weeks".
    expect(
      find.text('Every 2 weeks on Mon, Thu for 3 occurrences'),
      findsOneWidget,
    );
    final savedRepeat =
        (await taskRepository.loadTasks() as Success<List<Task>>).value.single;
    expect(savedRepeat.repeatStartDate, isNull);
    expect(savedRepeat.dueAt, DateTime.utc(2026, 11, 16));
    expect(savedRepeat.dueIsDateOnly, isTrue);

    // With no due time there is nothing to be "before", so the reminder
    // picker explains that and offers only a custom date and time.
    await tapInfoCard('Reminder');
    expect(find.text('Reminder'), findsWidgets);
    expect(
      find.byKey(const ValueKey('reminder-needs-due-time')),
      findsOneWidget,
    );
    await _chooseReminderOption(tester, 'Custom date and time');
    expect(
      find.byKey(const ValueKey('reminder-custom-controls')),
      findsOneWidget,
    );
    expect(find.textContaining('Set ·'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.descendant(of: infoCard('Reminder'), matching: find.text('None')),
      findsNothing,
    );

    await tapInfoCard('Due');
    expect(find.text('Schedule'), findsOneWidget);
    expect(find.byTooltip('Previous month'), findsOneWidget);
    expect(find.textContaining('Set ·'), findsNothing);
    expect(
      [
        for (var index = 0; index < DateTime.daysPerWeek; index += 1)
          tester
              .widget<Text>(find.byKey(ValueKey('schedule-weekday-$index')))
              .data,
      ],
      const ['M.', 'Tu.', 'W.', 'Th.', 'F.', 'Sa.', 'Su.'],
    );
    final firstDayColumn =
        (DateTime(monday.year, monday.month).weekday -
            DateTime.monday) %
        DateTime.daysPerWeek;
    expect(
      tester.getCenter(find.byKey(const ValueKey('schedule-day-1'))).dx,
      tester
          .getCenter(find.byKey(ValueKey('schedule-weekday-$firstDayColumn')))
          .dx,
    );
    final dayTenLabels = tester
        .widgetList<Text>(find.text('10'))
        .where((text) => text.maxLines == 1 && text.softWrap == false)
        .toList(growable: false);
    expect(dayTenLabels, isNotEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.descendant(of: infoCard('Due'), matching: find.text('None')),
      findsNothing,
    );

    await tapInfoCard('List');
    await tester.tap(find.text('Errands').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Errands'), findsWidgets);

    await tapInfoCard('Priority');
    final priorityDialog = find.byType(Dialog).last;
    expect(
      find.descendant(of: priorityDialog, matching: find.text('None')),
      findsOneWidget,
    );
    expect(find.text('Medium'), findsOneWidget);
    final prioritySubtitle = tester.widget<Text>(
      find.descendant(
        of: priorityDialog,
        matching: find.text('Buy light bulbs'),
      ),
    );
    // A dialog with Cancel / Save needs neither a close X nor a footer divider.
    expect(
      find.descendant(of: priorityDialog, matching: find.byType(Divider)),
      findsNothing,
    );
    expect(
      find.descendant(of: priorityDialog, matching: find.byTooltip('Close')),
      findsNothing,
    );
    final priorityHeaderRow = tester.widget<Row>(
      find.descendant(
        of: priorityDialog,
        matching: find.byKey(const ValueKey('picker-header')),
      ),
    );
    final priorityHeaderIcon = tester.widget<Icon>(
      find.descendant(
        of: priorityDialog,
        matching: find.byKey(const ValueKey('picker-header-icon')),
      ),
    );
    final selectedNoneOption = tester.widget<Material>(
      find.byKey(const ValueKey('priority-option--1')),
    );
    final selectedNoneShape =
        selectedNoneOption.shape as RoundedRectangleBorder;
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('priority-option-icon--1')),
        matching: find.byIcon(Symbols.flag),
      ),
      findsNothing,
    );
    final lowFlagIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('priority-option-icon-9')),
        matching: find.byIcon(Symbols.flag),
      ),
    );
    final mediumIconTile = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('priority-option-icon-5')),
    );
    final mediumIconTileDecoration = mediumIconTile.decoration as BoxDecoration;
    final mediumFlagIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('priority-option-icon-5')),
        matching: find.byIcon(Symbols.flag),
      ),
    );
    final mediumIndicatorFinder = find
        .descendant(
          of: find.byKey(const ValueKey('priority-option-5')),
          matching: find.byWidgetPredicate((widget) {
            final decoration = widget is Container ? widget.decoration : null;
            return decoration is BoxDecoration &&
                decoration.shape == BoxShape.circle &&
                decoration.border != null;
          }),
        )
        .last;
    final mediumIndicator = tester.widget<Container>(mediumIndicatorFinder);
    final mediumIndicatorDecoration =
        mediumIndicator.decoration as BoxDecoration;
    final mediumInkWell = tester.widget<InkWell>(
      find
          .descendant(
            of: find.byKey(const ValueKey('priority-option-5')),
            matching: find.byType(InkWell),
          )
          .first,
    );
    final orlinColors = OrlinTheme.light.extension<OrlinColors>()!;
    final expectedOptionBackground =
        OrlinTheme.light.colorScheme.surfaceContainer;
    expect(prioritySubtitle.maxLines, 1);
    expect(prioritySubtitle.overflow, TextOverflow.ellipsis);
    expect(prioritySubtitle.softWrap, isFalse);
    expect(priorityHeaderRow.crossAxisAlignment, CrossAxisAlignment.start);
    expect(priorityHeaderIcon.fill, 0);
    expect(selectedNoneOption.color, expectedOptionBackground);
    expect(
      selectedNoneShape.side,
      BorderSide(color: OrlinTheme.light.colorScheme.primary, width: 2),
    );
    // Unselected rows carry no border at all.
    expect(
      (tester
                  .widget<Material>(
                    find.byKey(const ValueKey('priority-option-5')),
                  )
                  .shape
              as RoundedRectangleBorder)
          .side,
      BorderSide.none,
    );
    expect(lowFlagIcon.color, OrlinTheme.light.colorScheme.onPrimaryContainer);
    expect(lowFlagIcon.fill, 1);
    expect(mediumIconTileDecoration.color, orlinColors.warningContainer);
    expect(mediumFlagIcon.color, orlinColors.warning);
    expect(mediumFlagIcon.fill, 1);
    expect(mediumFlagIcon.size, 20);
    expect(
      tester.getSize(find.byKey(const ValueKey('priority-option-icon-5'))),
      const Size(40, 40),
    );
    expect(mediumFlagIcon.opticalSize, 24);
    expect(tester.getSize(mediumIndicatorFinder), const Size(20, 20));
    expect(
      mediumIndicatorDecoration.border,
      Border.all(
        color: OrlinTheme.light.colorScheme.onSurfaceVariant,
        width: 2,
      ),
    );
    expect(
      mediumInkWell.overlayColor?.resolve({WidgetState.hovered}),
      OrlinTheme.light.colorScheme.onSurface.withValues(alpha: 0.08),
    );
    expect(
      mediumInkWell.overlayColor?.resolve({WidgetState.pressed}),
      OrlinTheme.light.colorScheme.onSurface.withValues(alpha: 0.10),
    );
    await tester.tap(find.text('High'));
    await tester.pump(const Duration(milliseconds: 300));
    final selectedHighOption = tester.widget<Material>(
      find.byKey(const ValueKey('priority-option-1')),
    );
    final selectedHighShape =
        selectedHighOption.shape as RoundedRectangleBorder;
    final highIconTile = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('priority-option-icon-1')),
    );
    final highIconTileDecoration = highIconTile.decoration as BoxDecoration;
    final highFlagIcon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('priority-option-icon-1')),
        matching: find.byIcon(Symbols.flag),
      ),
    );
    // Selecting High is still a green selection, never a red row.
    expect(selectedHighOption.color, expectedOptionBackground);
    expect(
      selectedHighShape.side,
      BorderSide(color: OrlinTheme.light.colorScheme.primary, width: 2),
    );
    expect(
      highIconTileDecoration.color,
      OrlinTheme.light.colorScheme.errorContainer,
    );
    expect(highFlagIcon.color, OrlinTheme.light.colorScheme.error);
    expect(highFlagIcon.fill, 1);
    expect(highFlagIcon.size, 20);
    await tester.tap(find.text('Medium'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Medium'), findsWidgets);
    final mediumPriorityCard = find
        .ancestor(of: find.text('Medium'), matching: find.byType(InkWell))
        .last;
    final mediumDetailFlag = tester.widget<Icon>(
      find.descendant(
        of: mediumPriorityCard,
        matching: find.byIcon(Symbols.flag),
      ),
    );
    expect(
      mediumDetailFlag.color,
      OrlinTheme.light.extension<OrlinColors>()!.warning,
    );
    expect(mediumDetailFlag.fill, 1);

    final tasksResult = await taskRepository.loadTasks();
    final task = (tasksResult as Success<List<Task>>).value.single;
    expect(task.collectionId, errands.collectionId);
    expect(task.dueAt, isNotNull);
    expect(task.reminderAt, isNotNull);
    expect(task.recurrenceRule, 'FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH;COUNT=3');
    expect(task.priority, 5);
    expect(task.syncStatus, TaskSyncStatus.pendingUpdate);
    expect(syncService.pushCount, 5);
  });

  testWidgets('header actions are 48dp targets on touch, 40dp on desktop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    const collectionId = 'personal';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
    );
    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        Task(
          localId: 'task-1',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'task-1@example.com',
          title: 'Target task',
          status: TaskStatus.needsAction,
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    Future<void> pumpWith(MaterialTapTargetSize targetSize) async {
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(targetSize),
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith((ref) async {
              return _SuccessfulTaskSyncService();
            }),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light.copyWith(materialTapTargetSize: targetSize),
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lists').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
    }

    final actions = find.byKey(const ValueKey('list-actions-button'));
    final divider = find.byKey(const ValueKey('task-row-divider-task-1'));

    // Touch platforms: M3's 48dp target around the 40dp layer; the target
    // overhangs the content margin by 4dp so the glyph stays on it.
    await pumpWith(MaterialTapTargetSize.padded);
    expect(tester.getSize(actions), const Size.square(48));
    expect(
      500 - tester.getRect(actions).right,
      closeTo(kAppHorizontalContentMargin - 4, 0.1),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: actions,
      rowBox: divider,
      rowBleed: kSinglePaneTaskRowBleed,
    );

    // Desktop pointer platforms: the 40dp box, flush with the margin.
    await pumpWith(MaterialTapTargetSize.shrinkWrap);
    expect(tester.getSize(actions), const Size.square(40));
    expect(
      500 - tester.getRect(actions).right,
      closeTo(kAppHorizontalContentMargin, 0.1),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: actions,
      rowBox: divider,
      rowBleed: kSinglePaneTaskRowBleed,
    );
  });

  testWidgets('the detail sheet is non-modal: list checkboxes still work', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final now = DateTime.now().toUtc();
    final localNow = DateTime.now();
    final today = DateTime.utc(localNow.year, localNow.month, localNow.day);
    const accountId = 'account-1';
    const collectionId = 'personal';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
    );
    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        for (final id in ['one', 'two'])
          Task(
            localId: 'task-$id',
            accountId: accountId,
            collectionId: collectionId,
            uid: 'task-$id@example.com',
            title: 'Task $id',
            status: TaskStatus.needsAction,
            dueAt: today,
            dueIsDateOnly: true,
            createdAt: now,
            updatedAt: now,
            syncStatus: TaskSyncStatus.synced,
          ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith((ref) async {
            return _SuccessfulTaskSyncService();
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Task one').first);
    await tester.pumpAndSettle();
    final drawer = find.byKey(const ValueKey('today-detail-drawer'));
    expect(drawer, findsOneWidget);

    // The sheet has one rhythm: the 24dp content margin on both sides, 12dp
    // between the metadata tiles, 16 before the notes, tiles and notes on the
    // same 18dp text inset.
    final drawerRect = tester.getRect(drawer);
    final grid = tester.getRect(
      find.byKey(const ValueKey('task-detail-card-grid')),
    );
    expect(grid.left - drawerRect.left, kAppHorizontalContentMargin);
    expect(drawerRect.right - grid.right, kAppHorizontalContentMargin);
    Rect tile(String label) => tester.getRect(
      find
          .ancestor(
            of: find.descendant(of: drawer, matching: find.text(label)),
            matching: find.byType(InkWell),
          )
          .first,
    );
    expect(tile('Due').left - tile('List').right, 12);
    expect(tile('Repeat').top - tile('List').bottom, 12);
    expect(tile('Priority').top - tile('Repeat').bottom, 12);
    final notesLabel = tester.getRect(
      find.descendant(of: drawer, matching: find.text('Notes')),
    );
    final notesInput = tester.getRect(
      find.descendant(of: drawer, matching: find.byType(EditableText)),
    );
    expect(notesLabel.top - grid.bottom, 16 + 16); // 16 gap + 16 field padding
    expect(notesInput.left - grid.left, 18);
    expect(notesLabel.left - grid.left, 18);
    final dueGlyph = tester.getRect(
      find.descendant(of: drawer, matching: find.byIcon(Symbols.event)),
    );
    expect(dueGlyph.left - tile('Due').left, 18);

    final titleControl = find.byKey(
      const ValueKey('task-detail-title-control'),
    );
    final detailTitle = find.byKey(const ValueKey('task-detail-title-text'));
    expect(
      find.byKey(const ValueKey('task-detail-title-continuation-region')),
      findsNothing,
    );
    final titleBounds = tester.getRect(titleControl);
    final titleTextBounds = tester.getRect(detailTitle);
    final menuBounds = tester.getRect(
      find.byKey(const ValueKey('task-detail-header-actions')),
    );
    expect(titleBounds.right, closeTo(menuBounds.left, 0.1));
    expect(titleTextBounds.left - titleBounds.left, closeTo(8, 0.1));
    expect(titleBounds.right - titleTextBounds.right, closeTo(8, 0.1));
    expect(titleTextBounds.center.dy, closeTo(titleBounds.center.dy, 0.1));

    // Hovering the blank end of a short title must leave the task alone.
    // Clicking that same space opens the inline editor.
    final blank = Offset(menuBounds.left - 6, titleBounds.center.dy);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(blank);
    await tester.pumpAndSettle();
    expect(titleControl, findsOneWidget);
    expect(find.text('Task one'), findsWidgets);
    await mouse.down(blank);
    await mouse.up();
    await tester.pumpAndSettle();
    await mouse.removePointer();
    expect(titleControl, findsNothing);
    final input = find.widgetWithText(TextFormField, 'Task one');
    expect(input, findsOneWidget);
    expect(tester.getRect(input).right, closeTo(menuBounds.left, 0.1));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(titleControl, findsOneWidget);
    final untouched =
        (await taskRepository.loadTasks() as Success<List<Task>>).value;
    final task = untouched.singleWhere((t) => t.localId == 'task-one');
    expect(task.title, 'Task one');
    expect(task.syncStatus, TaskSyncStatus.synced);

    // The checkbox of a row in the list works with the sheet open: it
    // completes that task, and the sheet stays where it was.
    await tester.tap(find.byKey(const ValueKey('task-row-checkbox-task-two')));
    for (var step = 0; step < 20; step += 1) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(drawer, findsOneWidget);
    final tasks =
        (await taskRepository.loadTasks() as Success<List<Task>>).value;
    expect(
      tasks.singleWhere((task) => task.localId == 'task-two').isCompleted,
      isTrue,
    );
    expect(
      tasks.singleWhere((task) => task.localId == 'task-one').isCompleted,
      isFalse,
    );

    // The rail is live too: navigating away clears the selection.
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
  });

  testWidgets('bulk mark complete does not wait for the server', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final now = DateTime.now().toUtc();
    final localNow = DateTime.now();
    final today = DateTime.utc(localNow.year, localNow.month, localNow.day);
    const accountId = 'account-1';
    const collectionId = 'personal';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
    );
    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        for (final id in ['one', 'two', 'three'])
          Task(
            localId: 'task-$id',
            accountId: accountId,
            collectionId: collectionId,
            uid: 'task-$id@example.com',
            title: 'Task $id',
            status: TaskStatus.needsAction,
            dueAt: today,
            dueIsDateOnly: true,
            createdAt: now,
            updatedAt: now,
            syncStatus: TaskSyncStatus.synced,
          ),
      ],
    );
    // A server that never answers: anything that awaits the push would hang.
    final syncService = _DelayedPushTaskSyncService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith((ref) async => syncService),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(
      find.byKey(const ValueKey('task-row-card-task-one')),
    );
    await tester.pumpAndSettle();
    for (final id in ['two', 'three']) {
      await tester.tap(
        find.byKey(ValueKey('task-row-selection-checkbox-task-$id')),
      );
      await tester.pumpAndSettle();
    }
    expect(find.text('3 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bulk-selection-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark complete'));
    // Only the row animations (~0.5s, all rows together) — not three network
    // round trips one after another, and not the pending push at all.
    for (var step = 0; step < 15; step += 1) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // (The sync glance spins while the push is pending, so don't settle.)
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('bulk-selection-bar')), findsNothing);
    final tasks =
        (await taskRepository.loadTasks() as Success<List<Task>>).value;
    expect(tasks.every((task) => task.isCompleted), isTrue);
    // The push was started, but nothing waited for it.
    expect(syncService.pushCount, greaterThanOrEqualTo(1));
    syncService.completePush();
    await tester.pumpAndSettle();
  });

  testWidgets('compact bottom sheets show the M3 drag handle', (tester) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    const collectionId = 'personal';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
    );
    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        Task(
          localId: 'task-1',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'task-1@example.com',
          title: 'Sheet task',
          status: TaskStatus.needsAction,
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith((ref) async {
            return _SuccessfulTaskSyncService();
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Compact floats the add FAB over the list, so the end of the scroll
    // reserves room for the last row to clear it.
    final todayList = tester.widget<ListView>(
      find.byKey(const PageStorageKey<String>('today-task-list-scroll')),
    );
    expect((todayList.padding! as EdgeInsets).bottom, 88);

    // The compact bar is 64dp (M3 Expressive); its icon pill and label fit
    // inside it, and the FAB keeps 16dp above it.
    final navBar = find.byType(NavigationBar);
    expect(tester.getSize(navBar).height, 64);
    final navLabel = find.descendant(of: navBar, matching: find.text('Lists'));
    expect(
      tester.getRect(navLabel).bottom,
      lessThanOrEqualTo(tester.getRect(navBar).bottom),
    );
    expect(
      tester.getRect(navBar).top -
          tester.getRect(find.byType(FloatingActionButton)).bottom,
      closeTo(16, 0.1),
    );

    // Header controls sit on the title's optical centre — 2dp below its line
    // box, onto the lowercase x-height band — and the supporting line has
    // clear air under the title (DESIGN.md §page header). On compact the
    // title row is Today's pinned bar.
    final todayTitle = find.text('Today').first;
    final todayOptions = find.byKey(
      const ValueKey('today-view-options-button'),
    );
    final todayBar = find.byKey(const ValueKey('today-app-bar'));
    expect(find.descendant(of: todayBar, matching: todayTitle), findsOneWidget);
    expect(
      tester.getCenter(todayOptions).dy - tester.getCenter(todayTitle).dy,
      closeTo(2, 0.1),
    );
    final todaySummary = find.textContaining(' · ').first;
    expect(
      tester.getTopLeft(todaySummary).dy - tester.getBottomLeft(todayTitle).dy,
      greaterThanOrEqualTo(5.5),
    );

    // Today's view options open as a bottom sheet on compact.
    await tester.tap(find.byKey(const ValueKey('today-view-options-button')));
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('today-view-options-sheet'));
    expect(sheet, findsOneWidget);

    // The sheet sits on the app's 24dp content margin (not the floating
    // menu's 12dp), draws no second surface inside the sheet, and scrolls so
    // every section stays reachable under the sheet's height cap.
    expect(tester.getTopLeft(find.text('VIEW')).dx, 24);
    expect(
      tester
          .getTopLeft(
            find.byKey(const ValueKey('app-menu-checkbox-Show completed')),
          )
          .dx,
      24,
    );
    expect(
      tester
          .getTopRight(
            find.byKey(const ValueKey('app-menu-row-trailing-show-completed')),
          )
          .dx,
      500 - 24,
    );
    expect(
      find.descendant(of: sheet, matching: find.byType(Material)),
      findsNothing,
    );
    expect(
      find.descendant(of: sheet, matching: find.byType(Scrollable)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('sheet-drag-handle')), findsOneWidget);
    expect(
      tester.getSize(
        find.descendant(
          of: find.byKey(const ValueKey('sheet-drag-handle')),
          matching: find.byType(SizedBox),
        ),
      ),
      const Size(32, 4),
    );
    await tester.tapAt(const Offset(250, 40));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sheet-drag-handle')), findsNothing);

    // So does Edit list.
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Personal').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('List actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('app-menu-row-edit-list')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edit-list-name-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('sheet-drag-handle')), findsOneWidget);
  });

  testWidgets('compact task detail uses live cards and overflow menu', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    const collectionId = 'personal';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        Task(
          localId: 'task-1',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'task-1@example.com',
          title: 'D03',
          status: TaskStatus.needsAction,
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith((ref) async {
            return _SuccessfulTaskSyncService();
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Personal').first);
    await tester.pumpAndSettle();
    final compactListActions = find.byKey(
      const ValueKey('list-actions-button'),
    );
    final compactListDivider = find.byKey(
      const ValueKey('task-row-divider-task-1'),
    );
    final compactListTitle = find.text('Personal').first;
    expect(
      500 - tester.getRect(compactListActions).right,
      closeTo(kAppHorizontalContentMargin - _headerTargetOverhang(), 0.1),
    );
    // Single-pane rows reach 16dp past the title and the actions' edge.
    expect(
      tester.getTopLeft(compactListTitle).dx,
      closeTo(
        tester.getRect(compactListDivider).left + kSinglePaneTaskRowBleed,
        0.1,
      ),
    );
    expect(
      tester.getRect(compactListDivider).right,
      closeTo(
        tester.getRect(compactListActions).right -
            _headerTargetOverhang() +
            kSinglePaneTaskRowBleed,
        0.1,
      ),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: compactListActions,
      rowBox: compactListDivider,
      rowBleed: kSinglePaneTaskRowBleed,
    );
    await tester.tap(find.text('D03').first);
    await tester.pumpAndSettle();

    expect(
      500 - tester.getRect(find.byTooltip('More actions')).right,
      closeTo(kAppHorizontalContentMargin, 0.1),
    );
    _expectTrailingGlyphAligned(
      tester,
      action: find.byTooltip('More actions'),
      rowBox: find.byKey(const ValueKey('task-detail-card-grid')),
    );

    // The compact menu sits above the title, leaving the full width free.
    final detailGrid = find.byKey(const ValueKey('task-detail-card-grid'));
    final titleBounds = tester.getRect(
      find.byKey(const ValueKey('task-detail-title-control')),
    );
    expect(titleBounds.right, closeTo(tester.getRect(detailGrid).right, 0.1));
    expect(titleBounds.height, greaterThanOrEqualTo(48));

    // Compact stacks the metadata tiles in one column (DESIGN.md / DS
    // DetailTile); the List tile leads with the list's 32dp colour tile.
    Finder tileFor(String label) => find
        .ancestor(of: find.text(label), matching: find.byType(InkWell))
        .first;
    expect(
      tester.getTopLeft(tileFor('Due')).dx,
      tester.getTopLeft(tileFor('List')).dx,
    );
    expect(
      tester.getTopLeft(tileFor('Due')).dy,
      greaterThan(tester.getBottomLeft(tileFor('List')).dy),
    );
    final listColourTile = find
        .descendant(
          of: tileFor('List'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is SizedBox && widget.width == 32 && widget.height == 32,
          ),
        )
        .first;
    expect(
      find.descendant(
        of: listColourTile,
        matching: find.byIcon(Symbols.list_alt),
      ),
      findsOneWidget,
    );
    // Values are titleSmall; an empty value falls back to bodyMedium.
    final listValue = tester.widget<Text>(
      find.descendant(of: detailGrid, matching: find.text('Personal')),
    );
    expect(listValue.style?.fontSize, 14);
    expect(listValue.style?.fontWeight, FontWeight.w500);
    expect(listValue.maxLines, 1);
    final emptyValue = tester.widget<Text>(
      find.descendant(of: tileFor('Reminder'), matching: find.text('None')),
    );
    expect(emptyValue.style?.fontWeight, isNot(FontWeight.w500));

    expect(find.byTooltip('Flag'), findsNothing);
    expect(find.text('Mark complete'), findsNothing);
    expect(find.text('Mark incomplete'), findsNothing);
    expect(
      find.descendant(
        of: find
            .ancestor(of: find.text('Reminder'), matching: find.byType(InkWell))
            .last,
        matching: find.text('None'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('task-detail-checkbox-task-1')));
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('Mark incomplete'), findsNothing);
    final completedCheckboxDecoration =
        tester
                .widget<AnimatedContainer>(
                  find.byKey(
                    const ValueKey('task-detail-checkbox-visual-task-1'),
                  ),
                )
                .decoration
            as BoxDecoration;
    final completedCheckbox = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('task-detail-checkbox-visual-task-1')),
    );
    expect(completedCheckbox.duration, OrlinMotion.complete);
    expect(completedCheckbox.curve, OrlinMotion.curve);
    expect(
      completedCheckboxDecoration.color,
      Theme.of(
        tester.element(
          find.byKey(const ValueKey('task-detail-checkbox-visual-task-1')),
        ),
      ).colorScheme.primary,
    );
    final detailTitleRow = find
        .ancestor(
          of: find.byKey(const ValueKey('task-detail-checkbox-task-1')),
          matching: find.byType(Row),
        )
        .first;
    final detailTitleOpacity = tester.widget<AnimatedOpacity>(
      find
          .descendant(
            of: detailTitleRow,
            matching: find.byType(AnimatedOpacity),
          )
          .first,
    );
    expect(detailTitleOpacity.opacity, 0.6);
    final detailTitle = find.descendant(
      of: detailTitleRow,
      matching: find.byKey(const ValueKey('task-detail-title-text')),
    );
    final completedTitleStyle = tester.widget<AnimatedDefaultTextStyle>(
      find
          .ancestor(
            of: detailTitle,
            matching: find.byType(AnimatedDefaultTextStyle),
          )
          .first,
    );
    expect(completedTitleStyle.style.decoration, TextDecoration.lineThrough);

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    final completedTasksResult = await taskRepository.loadTasks();
    final completedTask =
        (completedTasksResult as Success<List<Task>>).value.single;
    expect(completedTask.status, TaskStatus.completed);

    await tester.tap(find.byKey(const ValueKey('task-detail-checkbox-task-1')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Mark complete'), findsNothing);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    final reopenedTasksResult = await taskRepository.loadTasks();
    final reopenedTask =
        (reopenedTasksResult as Success<List<Task>>).value.single;
    expect(reopenedTask.status, TaskStatus.needsAction);
    expect(reopenedTask.completedAt, isNull);

    await tester.tap(
      find
          .ancestor(of: find.text('Reminder'), matching: find.byType(InkWell))
          .last,
    );
    // Compact pickers are bottom sheets; let the reveal finish.
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('picker-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('sheet-drag-handle')), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Reminder'), findsWidgets);
    expect(find.byTooltip('Previous month'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More actions'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.widgetWithText(MenuItemButton, 'Edit'), findsNothing);
    expect(find.text('Duplicate'), findsOneWidget);
    expect(find.text('Move to…'), findsOneWidget);
    expect(find.text('Share'), findsNothing);
    expect(find.text('Delete'), findsOneWidget);
    final moreActionsMenu = tester.widget<Material>(
      find.descendant(
        of: find.byKey(const ValueKey('task-more-actions-menu')),
        matching: find.byType(Material),
      ),
    );
    expect(
      moreActionsMenu.color,
      Theme.of(
        tester.element(find.byKey(const ValueKey('task-more-actions-menu'))),
      ).colorScheme.surfaceContainer,
    );
    expect(moreActionsMenu.elevation, 3, reason: 'M3 menu: level 2');
    expect(moreActionsMenu.borderRadius, BorderRadius.circular(OrlinRadii.xs));
    // (The tooltip is off while its menu is open, so find the button by key.)
    final moreActionsButtonRect = tester.getRect(
      find.byKey(const ValueKey('task-more-actions-button')),
    );
    final moreActionsMenuRect = tester.getRect(
      find.byKey(const ValueKey('task-more-actions-menu')),
    );
    expect(
      moreActionsMenuRect.top,
      greaterThanOrEqualTo(moreActionsButtonRect.bottom),
    );
    expect(moreActionsMenuRect.right, closeTo(moreActionsButtonRect.right, 4));
  });

  testWidgets(
    'compact task detail shows each edit at once and never reverts an earlier one',
    (tester) async {
      tester.view.physicalSize = const Size(500, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accountRepository = SqliteAccountRepository(database: database);
      final taskRepository = SqliteTaskRepository(database: database);
      final now = DateTime.utc(2026, 6, 23, 10);
      const accountId = 'account-1';
      const collectionId = 'personal';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      await accountRepository.saveAccount(account);
      await taskRepository.saveRemoteSnapshot(
        collections: [
          TaskCollection(
            collectionId: collectionId,
            accountId: accountId,
            displayName: 'Personal',
            collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
          ),
        ],
        tasks: [
          Task(
            localId: 'task-1',
            accountId: accountId,
            collectionId: collectionId,
            uid: 'task-1@example.com',
            title: 'Pack a bag',
            status: TaskStatus.needsAction,
            etag: '"v1"',
            createdAt: now,
            updatedAt: now,
            syncStatus: TaskSyncStatus.synced,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith((ref) async {
              return _SuccessfulTaskSyncService();
            }),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lists').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pack a bag').first);
      await tester.pumpAndSettle();

      Finder tileFor(String label) => find
          .ancestor(of: find.text(label), matching: find.byType(InkWell))
          .first;
      expect(
        find.descendant(of: tileFor('Due'), matching: find.text('None')),
        findsOneWidget,
      );

      // Schedule it from the full-screen detail page.
      await tester.tap(tileFor('Due'));
      await tester.pumpAndSettle();
      // The Time switch's track ends on the same edge as the Quick set rows
      // (no M3 side padding left over) and keeps its 48dp target height.
      final timeSwitch = find.byKey(const ValueKey('schedule-time-switch'));
      final morning = find.ancestor(
        of: find.text('Morning'),
        matching: find.byType(OutlinedButton),
      );
      expect(
        tester.getRect(timeSwitch).right,
        closeTo(tester.getRect(morning).right, 0.1),
      );
      expect(tester.getSize(timeSwitch).height, greaterThanOrEqualTo(48));

      await tester.tap(find.byKey(const ValueKey('schedule-day-25')));
      await tester.pumpAndSettle();
      final scheduleSave = find.widgetWithText(FilledButton, 'Save').last;
      await tester.ensureVisible(scheduleSave);
      await tester.pumpAndSettle();
      await tester.tap(scheduleSave);
      await tester.pumpAndSettle();

      // The open page follows the saved task rather than the copy it opened
      // with: the new due shows without leaving the page.
      expect(find.text('Pack a bag'), findsWidgets);
      expect(
        find.descendant(of: tileFor('Due'), matching: find.text('None')),
        findsNothing,
      );

      // A second edit from the same page keeps the first.
      await tester.tap(tileFor('Priority'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('priority-option-1')));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Save');
      if (save.evaluate().isNotEmpty) {
        await tester.ensureVisible(save.last);
        await tester.pumpAndSettle();
        await tester.tap(save.last);
        await tester.pumpAndSettle();
      }

      final tasks =
          (await taskRepository.loadTasks() as Success<List<Task>>).value;
      final saved = tasks.single;
      expect(saved.dueAt, isNotNull);
      expect(saved.dueAt!.toLocal().day, 25);
      expect(saved.priority, 1);
    },
  );

  testWidgets(
    'today retains task detail when a due-date edit removes the selected row',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accountRepository = SqliteAccountRepository(database: database);
      final taskRepository = SqliteTaskRepository(database: database);
      final now = DateTime.now();
      final todayDateOnly = DateTime.utc(now.year, now.month, now.day);
      const accountId = 'account-1';
      const collectionId = 'personal';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now.toUtc(),
        updatedAt: now.toUtc(),
      );
      final collection = TaskCollection(
        collectionId: collectionId,
        accountId: accountId,
        displayName: 'Personal',
        collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
      );

      await accountRepository.saveAccount(account);
      await taskRepository.saveRemoteSnapshot(
        collections: [collection],
        tasks: [
          Task(
            localId: 'task-today',
            accountId: accountId,
            collectionId: collectionId,
            uid: 'task-today@example.com',
            title: 'Reschedule retained task',
            status: TaskStatus.needsAction,
            dueAt: todayDateOnly,
            dueIsDateOnly: true,
            createdAt: now.toUtc(),
            updatedAt: now.toUtc(),
            syncStatus: TaskSyncStatus.synced,
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith(
              (ref) async => _SuccessfulTaskSyncService(),
            ),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            home: HomeScreen(account: account),
          ),
        ),
      );

      await tester.pumpAndSettle();
      await tester.tap(find.text('Reschedule retained task').first);
      await tester.pumpAndSettle();

      final departureSwitcher = tester.widget<AnimatedSwitcher>(
        find.byKey(const ValueKey('task-departure-task-today')),
      );
      expect(departureSwitcher.duration, OrlinMotion.state);

      final detailPane = find.byKey(const ValueKey('today-detail-drawer'));
      final dueCardLabel = find.descendant(
        of: detailPane,
        matching: find.text('Today'),
      );
      expect(dueCardLabel, findsOneWidget);
      await tester.tap(
        find.ancestor(of: dueCardLabel, matching: find.byType(InkWell)).last,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '1'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('task-row-card-task-today')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: detailPane,
          matching: find.byKey(const ValueKey('task-detail-title-text')),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Nothing selected'), findsNothing);
      expect(find.textContaining('Due '), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      final dueSnackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(dueSnackBar.duration, const Duration(seconds: 4));
      expect(dueSnackBar.persist, isFalse);
      expect(dueSnackBar.showCloseIcon, isTrue);
      expect(
        dueSnackBar.closeIconColor,
        Theme.of(tester.element(find.byType(SnackBar)))
            .colorScheme
            .onInverseSurface,
      );
      final snackBarSurface = find.descendant(
        of: find.byType(SnackBar),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Material &&
              widget.color ==
                  Theme.of(tester.element(find.byType(SnackBar)))
                      .colorScheme
                      .inverseSurface,
        ),
      );
      expect(snackBarSurface, findsOneWidget);
      final snackBarRect = tester.getRect(snackBarSurface);
      // Clears the 80dp rail at Expanded+: rail + 16, never edge-to-edge.
      expect(snackBarRect.left, closeTo(80 + 16, 0.1));
      expect(snackBarRect.width, lessThanOrEqualTo(480));

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('task-row-card-task-today')),
        findsOneWidget,
      );
      expect(find.textContaining('Nothing selected'), findsNothing);

      await tester.tap(
        find.ancestor(of: dueCardLabel, matching: find.byType(InkWell)).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '1'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();

      final snackBarClose = find.descendant(
        of: find.byType(SnackBar),
        matching: find.byTooltip('Close'),
      );
      expect(snackBarClose, findsOneWidget);
      await tester.tap(snackBarClose);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);

      final dueLabel = find.descendant(
        of: detailPane,
        matching: find.text('Due'),
      );
      await tester.tap(
        find.ancestor(of: dueLabel, matching: find.byType(InkWell)).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '${now.day}'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();

      await tester.tap(
        find.ancestor(of: dueLabel, matching: find.byType(InkWell)).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '1'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      for (var attempt = 0; attempt < 20; attempt += 1) {
        await tester.pump(const Duration(milliseconds: 50));
        if (find.byType(SnackBar).evaluate().isNotEmpty) {
          break;
        }
      }

      final timedSnackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SnackBar), findsOneWidget);
      await tester.pump(timedSnackBar.duration);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  // The flag, not the clock value, says whether a due has a time. A timed due
  // that lands on 00:00 UTC (08:00 in Perth) must show its time; a date-only
  // due must not. Both hold in every zone because the value is the same.
  for (final dateOnly in [false, true]) {
    testWidgets('a ${dateOnly ? 'date-only' : 'timed'} due at 00:00 UTC '
        '${dateOnly ? 'shows no time' : 'still shows its time'}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accountRepository = SqliteAccountRepository(database: database);
      final taskRepository = SqliteTaskRepository(database: database);
      final now = DateTime.utc(2026, 7, 3, 10);
      const accountId = 'account-1';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      await accountRepository.saveAccount(account);
      await taskRepository.saveRemoteSnapshot(
        collections: [
          TaskCollection(
            collectionId: 'personal',
            accountId: accountId,
            displayName: 'Personal',
            collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
          ),
        ],
        tasks: [
          Task(
            localId: 'task-midnight-utc',
            accountId: accountId,
            collectionId: 'personal',
            uid: 'task-midnight-utc@example.com',
            title: 'Midnight UTC task',
            status: TaskStatus.needsAction,
            dueAt: DateTime.utc(2026, 7, 3),
            dueIsDateOnly: dateOnly,
            createdAt: now,
            updatedAt: now,
            syncStatus: TaskSyncStatus.synced,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith(
              (ref) async => _SuccessfulTaskSyncService(),
            ),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Midnight UTC task').first);
      await tester.pumpAndSettle();

      final dueCard = find.descendant(
        of: find.byKey(const ValueKey('task-detail-card-grid')),
        matching: find.textContaining(RegExp(r'\d:\d\d')),
      );
      expect(dueCard, dateOnly ? findsNothing : findsOneWidget);
    });
  }

  group('repeat due', () {
    Future<void> tap(WidgetTester tester, Finder target) async {
      await tester.ensureVisible(target.last);
      await tester.tap(target.last);
      await tester.pumpAndSettle();
    }

    Finder card(String label) =>
        find.ancestor(of: find.text(label), matching: find.byType(InkWell));

    Finder save() => find.widgetWithText(FilledButton, 'Save');

    Future<SqliteTaskRepository> openEditor(
      WidgetTester tester, {
      bool add = false,
      String? importedRule,
      bool bulk = false,
      bool completedChapter = false,
    }) async {
      tester.view.physicalSize = add
          ? const Size(420, 920)
          : const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final (:database, :account, :lists) = await twoListCache();
      final tasks = SqliteTaskRepository(database: database);
      await DateTimePreferencesRepository(database: database).savePreferences(
        const AppDateTimePreferences(timeZone: AppTimeZonePreference.utc),
      );
      if (!add) {
        final now = DateTime.utc(2026, 11, 16);
        await tasks.saveRemoteSnapshot(
          collections: lists,
          tasks: [
            Task(
              localId: 'reading',
              accountId: account.accountId,
              collectionId: 'Inbox',
              uid: 'reading',
              title: 'Read a chapter',
              status: completedChapter
                  ? TaskStatus.completed
                  : TaskStatus.needsAction,
              completedAt: completedChapter ? now : null,
              createdAt: now,
              updatedAt: now,
              syncStatus: TaskSyncStatus.synced,
              recurrenceRule: importedRule,
              repeatStartDate: importedRule != null ? now : null,
              sourceCalendarData: importedRule != null
                  ? 'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:reading\r\n'
                        'SUMMARY:Read a chapter\r\nDTSTART;VALUE=DATE:20261116\r\n'
                        'RRULE:$importedRule\r\nEND:VTODO\r\nEND:VCALENDAR\r\n'
                  : null,
            ),
            if (bulk)
              for (final id in ['regular', 'daily'])
                Task(
                  localId: id,
                  accountId: account.accountId,
                  collectionId: 'Inbox',
                  uid: id,
                  title: 'Read $id',
                  status: TaskStatus.needsAction,
                  createdAt: now,
                  updatedAt: now,
                  syncStatus: TaskSyncStatus.synced,
                  dueAt: now,
                  dueIsDateOnly: true,
                  recurrenceRule: id == 'daily' ? 'FREQ=DAILY' : null,
                ),
          ],
        );
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith(
              (ref) async => _SuccessfulTaskSyncService(),
            ),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (add) {
        await tap(tester, find.byTooltip('Add task'));
        expect(find.byKey(const ValueKey('picker-sheet')), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Task title'),
          'Read a chapter',
        );
        await tester.pumpAndSettle();
      } else {
        await tap(tester, find.text('Lists').first);
        await tap(tester, find.byTooltip('Back'));
        await tap(tester, find.text('Inbox').first);
        if (!bulk) await tap(tester, find.text('Read a chapter').first);
      }
      return tasks;
    }

    Future<Task> stored(SqliteTaskRepository tasks) async =>
        (await tasks.loadTasks() as Success<List<Task>>).value.single;

    DateTime today() {
      final now = DateTime.now().toUtc();
      return DateTime.utc(now.year, now.month, now.day);
    }

    testWidgets('Add sheet saves a new daily task due today', (tester) async {
      final tasks = await openEditor(tester, add: true);
      await tap(tester, find.text('Repeat'));
      await tap(tester, find.text('Daily'));
      expect(find.text('Due Today'), findsOneWidget);
      await tap(tester, save());
      await tap(tester, save());
      final task = await stored(tasks);
      expect(task.dueAt, today());
      expect(task.dueIsDateOnly, isTrue);
      expect(task.repeatStartDate, isNull);
      expect(task.recurrenceRule, 'FREQ=DAILY');
    });

    for (final last in [false, true]) {
      testWidgets(
        last
            ? 'list checkbox ends a daily repeat at COUNT=1'
            : 'list checkbox advances a daily repeat and keeps history',
        (tester) async {
          final tasks = await openEditor(tester, add: true);
          await tap(tester, find.text('Repeat'));
          await tap(tester, find.text('Daily'));
          if (last) {
            await tap(tester, find.byKey(const ValueKey('repeat-ends-never')));
            await tap(tester, find.text('After'));
            await tester.enterText(
              find.byKey(const ValueKey('repeat-occurrence-field')),
              '1',
            );
          }
          await tap(tester, save());
          await tap(tester, save());
          final original = await stored(tasks);
          final day = today();
          expect(original.dueAt, day);
          expect(original.dueIsDateOnly, isTrue);
          expect(
            original.recurrenceRule,
            last ? 'FREQ=DAILY;COUNT=1' : 'FREQ=DAILY',
          );

          tester.view.physicalSize = const Size(1280, 900);
          await tester.pumpAndSettle();
          await tap(tester, find.text('Lists').first);
          await tap(tester, find.byTooltip('Back'));
          await tap(tester, find.text(original.collectionId).first);
          await tester.tap(
            find.byKey(ValueKey('task-row-checkbox-${original.localId}')),
          );
          // Let both the acknowledgement and departure animations finish.
          await tester.pump(OrlinMotion.complete);
          await tester.pump(OrlinMotion.complete);
          await tester.pump(OrlinMotion.state);
          await tester.pumpAndSettle();

          final saved = (await tasks.loadTasks() as Success<List<Task>>).value;
          final active = saved.where((task) => !task.isCompleted);
          if (last) {
            expect(active, isEmpty);
            expect(find.text('ACTIVE · 0'), findsOneWidget);
          } else {
            final next = active.single;
            expect(next.uid, original.uid);
            expect(next.dueAt, day.add(const Duration(days: 1)));
            expect(next.dueIsDateOnly, isTrue);
            expect(next.recurrenceRule, 'FREQ=DAILY');
            expect(find.text('ACTIVE · 1'), findsOneWidget);
            expect(
              find.descendant(
                of: find.byKey(ValueKey('task-row-card-${next.localId}')),
                matching: find.text('Tomorrow'),
              ),
              findsOneWidget,
            );
          }
          final history = saved.singleWhere((task) => task.isCompleted);
          expect(history.title, original.title);
          expect(history.dueAt, day);
          expect(history.completedAt, isNotNull);
          await tap(tester, find.text('COMPLETED · 1'));
          expect(
            find.descendant(
              of: find.byKey(ValueKey('task-row-card-${history.localId}')),
              matching: find.text(original.title),
            ),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets('compact Repeat keeps its date and actions at large text', (
      tester,
    ) async {
      final tasks = await openEditor(tester, add: true);
      await tap(tester, find.text('Repeat'));
      await tap(tester, find.text('Daily'));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(find.text('Due Today'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('repeat-ends-never')));
      await tap(tester, find.text('On a date'));
      expect(find.text('Choose date'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('repeat-ends-onDate')));
      await tap(tester, find.text('Never'));
      expect(save().hitTestable(), findsOneWidget);
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      await tap(tester, save());
      await tap(tester, save());
      expect((await stored(tasks)).dueAt, today());
    });

    testWidgets('Add sheet discards a chosen day on Cancel', (tester) async {
      final tasks = await openEditor(tester, add: true);
      await tap(tester, find.text('Repeat'));
      await tap(tester, find.text('Daily'));
      await tap(tester, find.byKey(const ValueKey('repeat-due-date')));
      final day = today();
      Navigator.of(tester.element(find.byType(DatePickerDialog)))
          .pop(DateTime(day.year, day.month, day.day + 1));
      await tester.pumpAndSettle();
      expect(find.text('Due Tomorrow'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      expect(find.text('Due'), findsOneWidget);
      expect(find.text('Repeat'), findsOneWidget);
      await tap(tester, save());
      final task = await stored(tasks);
      expect(task.title, 'Read a chapter');
      expect(task.dueAt, isNull);
      expect(task.recurrenceRule, isNull);
    });

    testWidgets('Add sheet keeps the typed deadline when saving Repeat', (
      tester,
    ) async {
      final tasks = await openEditor(tester, add: true);
      final title = find.widgetWithText(TextFormField, 'Task title');
      await tester.enterText(title, 'Read a chapter tomorrow 9am');
      await tester.pumpAndSettle();
      expect(find.byType(QuickAddDueChip), findsOneWidget);
      await tap(tester, find.text('Repeat'));
      await tap(tester, find.text('Daily'));
      await tap(tester, save());
      expect(find.byType(QuickAddDueChip), findsNothing);
      expect(
        tester.widget<TextFormField>(title).controller!.text,
        'Read a chapter',
      );
      await tap(tester, save());
      final task = await stored(tasks);
      final day = today();
      // The title parser reads tomorrow in the display calendar and stores
      // 9am in the same device zone as the Schedule picker.
      expect(task.dueAt, DateTime(day.year, day.month, day.day + 1, 9).toUtc());
      expect(task.dueIsDateOnly, isFalse);
      expect(task.recurrenceRule, 'FREQ=DAILY');
      expect(task.title, 'Read a chapter');
    });

    testWidgets('Add sheet clears both fields only after confirmation', (
      tester,
    ) async {
      final tasks = await openEditor(tester, add: true);
      await tap(tester, find.text('Repeat'));
      await tap(tester, find.text('Daily'));
      await tap(tester, save());
      for (final action in ['Cancel', 'Remove both']) {
        expect(find.text('Every day'), findsOneWidget);
        await tap(
          tester,
          find.descendant(
            of: find.byKey(const ValueKey('picker-sheet')),
            matching: find.byIcon(Symbols.event),
          ),
        );
        await tap(tester, find.text('Clear date'));
        expect(find.text('Remove due date and repeat?'), findsOneWidget);
        await tap(tester, find.text(action));
      }
      expect(find.text('Due'), findsOneWidget);
      expect(find.text('Repeat'), findsOneWidget);
      await tap(tester, save());
      final task = await stored(tasks);
      expect(task.dueAt, isNull);
      expect(task.recurrenceRule, isNull);
    });

    testWidgets('Weekly follows the first selected weekday', (tester) async {
      final tasks = await openEditor(tester);
      final day = today();
      const days = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
      final tomorrow = days[day.weekday % 7];
      final current = days[day.weekday - 1];
      await tap(tester, card('Repeat'));
      await tap(tester, find.text('Weekly'));
      expect(find.text('Due Today'), findsOneWidget);
      await tap(tester, find.byKey(ValueKey('repeat-weekday-$tomorrow')));
      await tap(tester, find.byKey(ValueKey('repeat-weekday-$current')));
      expect(find.text('Due Tomorrow'), findsOneWidget);
      await tap(tester, save());
      final task = await stored(tasks);
      expect(task.recurrenceRule, 'FREQ=WEEKLY;BYDAY=$tomorrow');
      expect(task.dueAt, day.add(const Duration(days: 1)));
      expect(task.dueIsDateOnly, isTrue);
    });

    testWidgets('clearing a due date needs confirmation to remove both', (
      tester,
    ) async {
      final tasks = await openEditor(tester);
      await tap(tester, card('Repeat'));
      await tap(tester, find.text('Daily'));
      await tap(tester, save());
      for (final action in ['Cancel', 'Remove both']) {
        final before = await stored(tasks);
        expect(before.recurrenceRule, 'FREQ=DAILY');
        expect(before.dueAt, today());
        expect(before.dueIsDateOnly, isTrue);
        await tap(tester, card('Due'));
        await tap(tester, find.text('Clear date'));
        expect(find.text('Remove due date and repeat?'), findsOneWidget);
        await tap(tester, find.text(action));
      }
      final task = await stored(tasks);
      expect(task.dueAt, isNull);
      expect(task.recurrenceRule, isNull);
      expect(find.text('Does not repeat'), findsOneWidget);
    });

    testWidgets('turning off Repeat alone keeps the deadline', (tester) async {
      final tasks = await openEditor(tester);
      await tap(tester, card('Repeat'));
      await tap(tester, find.text('Daily'));
      await tap(tester, save());
      await tap(tester, card('Repeat'));
      await tap(tester, find.text('Does not repeat'));
      await tap(tester, save());
      final task = await stored(tasks);
      expect(task.recurrenceRule, isNull);
      expect(task.dueAt, today());
      expect(task.dueIsDateOnly, isTrue);
    });

    testWidgets('an open Repeat picker protects a newly synced deadline', (
      tester,
    ) async {
      final tasks = await openEditor(tester);
      await tap(tester, card('Repeat'));
      await tap(tester, find.text('Daily'));
      final task = await stored(tasks);
      final newDue = DateTime.utc(2027, 1, 20, 9);
      await tasks.updateTask(task.copyWith(dueAt: newDue));
      await tap(tester, save());
      expect(
        find.text('The schedule changed. Open the task to review it.'),
        findsOneWidget,
      );
      final saved = await stored(tasks);
      expect(saved.recurrenceRule, isNull);
      expect(saved.dueAt, newDue);
    });

    for (final rule in [
      'FREQ=MONTHLY;BYMONTHDAY=16',
      'byday=3mo;freq=monthly;interval=2',
      'FREQ=MONTHLY;BYDAY=MO;BYSETPOS=3;COUNT=7',
    ]) {
      testWidgets('Save preserves an imported custom repeat $rule', (
        tester,
      ) async {
        final tasks = await openEditor(tester, importedRule: rule);
        final before = await stored(tasks);
        expect(find.text('Custom repeat'), findsOneWidget);
        await tap(tester, card('Repeat'));
        expect(find.textContaining('Orlin can’t edit'), findsOneWidget);
        expect(find.byKey(const ValueKey('repeat-due-date')), findsNothing);
        await tap(tester, save());
        final after = await stored(tasks);
        expect(after.recurrenceRule, rule);
        expect(after.sourceCalendarData, before.sourceCalendarData);
        expect(after.dueAt, isNull);
        expect(after.repeatStartDate, before.repeatStartDate);
        expect(after.updatedAt, before.updatedAt);
        expect(after.syncStatus, TaskSyncStatus.synced);
      });
    }

    testWidgets('custom repeat actions stay visible at large text', (
      tester,
    ) async {
      const rule = 'FREQ=WEEKLY;WKST=SU;INTERVAL=2';
      final tasks = await openEditor(tester, importedRule: rule);
      await tap(tester, card('Repeat'));
      tester.view.physicalSize = const Size(420, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(save().hitTestable(), findsOneWidget);
      await tap(tester, find.text('Does not repeat'));
      await tap(tester, save());
      expect(
        find.widgetWithText(FilledButton, 'Remove').hitTestable(),
        findsOneWidget,
      );
      await tap(tester, find.text('Cancel'));
      await tap(tester, find.text('Cancel'));
      expect((await stored(tasks)).recurrenceRule, rule);
    });

    for (final remove in [false, true]) {
      final verb = remove ? 'Remove' : 'Replace';
      testWidgets('$verb custom repeat requires explicit confirmation', (
        tester,
      ) async {
        const rule = 'FREQ=MONTHLY;BYDAY=3MO';
        final tasks = await openEditor(tester, importedRule: rule);
        final option = find.text(remove ? 'Does not repeat' : 'Daily');
        await tap(tester, card('Repeat'));
        await tap(tester, option);
        await tap(tester, save());
        expect(find.text('$verb custom repeat?'), findsOneWidget);
        await tap(tester, find.text('Cancel'));
        await tap(tester, find.byKey(const ValueKey('repeat-option-custom')));
        await tap(tester, save());
        final unchanged = await stored(tasks);
        expect(unchanged.recurrenceRule, rule);
        expect(unchanged.dueAt, isNull);
        expect(unchanged.syncStatus, TaskSyncStatus.synced);

        await tap(tester, card('Repeat'));
        await tap(tester, option);
        await tap(tester, save());
        await tap(tester, find.widgetWithText(FilledButton, verb));
        final saved = await stored(tasks);
        expect(saved.recurrenceRule, remove ? null : 'FREQ=DAILY');
        expect(saved.dueAt, remove ? isNull : isNotNull);
        expect(saved.syncStatus, TaskSyncStatus.pendingUpdate);
      });
    }

    testWidgets('a priority edit keeps an imported repeat undated', (
      tester,
    ) async {
      final tasks = await openEditor(tester, importedRule: 'FREQ=DAILY');
      await tap(tester, card('Priority'));
      await tap(tester, find.byKey(const ValueKey('priority-option-1')));
      await tap(tester, save());
      final task = await stored(tasks);
      expect(task.priority, 1);
      expect(task.dueAt, isNull);
      expect(task.repeatStartDate, DateTime.utc(2026, 11, 16));
      expect(task.recurrenceRule, 'FREQ=DAILY');
    });

    testWidgets('task Delete refuses a replacement during confirmation', (
      tester,
    ) async {
      final tasks = await openEditor(tester);
      await tap(tester, find.byTooltip('More actions'));
      await tap(tester, find.text('Delete'));
      expect(find.textContaining('"Read a chapter"'), findsOneWidget);
      final original = await stored(tasks);
      await tasks.updateTask(
        original.copyWith(uid: 'replacement', etag: '"new"', title: 'New task'),
      );
      await tap(tester, find.widgetWithText(FilledButton, 'Delete task'));
      expect(find.textContaining('Nothing was deleted.'), findsOneWidget);
      expect((await stored(tasks)).uid, 'replacement');
      expect(
        (await tasks.loadPendingSyncTasks() as Success<List<Task>>).value,
        isEmpty,
      );
    });

    testWidgets('task Delete confirms and queues the displayed series', (
      tester,
    ) async {
      final tasks = await openEditor(tester, importedRule: 'FREQ=DAILY');
      await tap(tester, find.byTooltip('More actions'));
      await tap(tester, find.text('Delete'));
      expect(find.textContaining('whole series'), findsOneWidget);
      await tap(tester, find.widgetWithText(FilledButton, 'Delete task'));
      expect((await tasks.loadTasks() as Success<List<Task>>).value, isEmpty);
      final queue =
          (await tasks.loadPendingSyncTasks() as Success<List<Task>>).value;
      expect(queue.single.uid, 'reading');
      expect(queue.single.syncStatus, TaskSyncStatus.pendingDelete);
    });

    testWidgets(
      'bulk Delete confirms visible tasks and protects collapsed history',
      (tester) async {
        final tasks = await openEditor(
          tester,
          bulk: true,
          completedChapter: true,
        );
        final menu = find.byKey(const ValueKey('bulk-selection-more'));
        await tester.longPress(find.text('Read daily'));
        await tester.pumpAndSettle();
        await tap(tester, menu);
        await tap(tester, find.text('Select all'));
        expect(find.text('2 selected'), findsOneWidget);
        await tap(tester, menu);
        final delete = find.text('Delete');
        expect(
          tester.getTopLeft(delete).dy,
          greaterThan(tester.getTopLeft(find.text('Mark complete')).dy),
        );
        final trash = find.descendant(
          of: find.byKey(const ValueKey('bulk-selection-menu')),
          matching: find.byIcon(Symbols.delete),
        );
        expect(
          tester.widget<Icon>(trash).color,
          Theme.of(tester.element(trash)).colorScheme.error,
        );
        await tap(tester, delete);
        expect(find.text('Delete 2 tasks?'), findsOneWidget);
        expect(find.textContaining('whole series'), findsOneWidget);
        expect(find.textContaining('your server'), findsOneWidget);
        await tap(tester, find.text('Cancel'));
        expect(find.text('2 selected'), findsOneWidget);
        expect(
          (await tasks.loadPendingSyncTasks() as Success<List<Task>>).value,
          isEmpty,
        );
        await tap(tester, menu);
        await tap(tester, delete);
        await tap(tester, find.widgetWithText(FilledButton, 'Delete 2 tasks'));
        expect(find.byKey(const ValueKey('bulk-selection-bar')), findsNothing);
        expect((await stored(tasks)).localId, 'reading');
        final queue =
            (await tasks.loadPendingSyncTasks() as Success<List<Task>>).value;
        expect(
          queue.map((task) => task.localId),
          unorderedEquals(['daily', 'regular']),
        );
        expect(
          queue.every(
            (task) => task.syncStatus == TaskSyncStatus.pendingDelete,
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'bulk Delete keeps the selection when an edit arrives during confirmation',
      (tester) async {
        final tasks = await openEditor(tester, bulk: true);
        await tester.longPress(find.text('Read regular'));
        await tester.pumpAndSettle();
        await tap(tester, find.text('Read a chapter'));
        await tap(tester, find.byKey(const ValueKey('bulk-selection-more')));
        await tap(tester, find.text('Delete'));
        final chapter = (await tasks.loadTasks() as Success<List<Task>>).value
            .singleWhere((task) => task.localId == 'reading');
        await tasks.updateTask(chapter.copyWith(title: 'Updated chapter'));
        await tap(tester, find.widgetWithText(FilledButton, 'Delete 2 tasks'));
        expect(find.textContaining('Nothing was deleted.'), findsOneWidget);
        expect(find.text('2 selected'), findsOneWidget);
        final saved = (await tasks.loadTasks() as Success<List<Task>>).value;
        expect(saved, hasLength(3));
        expect(saved.map((task) => task.title), contains('Updated chapter'));
      },
    );

    testWidgets('bulk Clear date skips an imported undated repeat', (
      tester,
    ) async {
      final tasks = await openEditor(
        tester,
        importedRule: 'FREQ=DAILY',
        bulk: true,
      );
      await tester.longPress(find.byKey(const ValueKey('task-row-card-daily')));
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const ValueKey('bulk-selection-more')));
      await tap(tester, find.text('Select all'));
      expect(find.text('3 selected'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('bulk-selection-schedule')));
      await tap(tester, find.text('Clear date'));
      expect(find.text('Remove due dates and repeats?'), findsOneWidget);
      await tap(tester, find.text('Remove both'));
      final saved = (await tasks.loadTasks() as Success<List<Task>>).value;
      expect(saved, hasLength(3));
      for (final task in saved) {
        expect(task.dueAt, isNull);
        if (task.localId == 'reading') {
          expect(task.recurrenceRule, 'FREQ=DAILY');
          expect(task.repeatStartDate, DateTime.utc(2026, 11, 16));
          expect(task.syncStatus, TaskSyncStatus.synced);
        } else {
          expect(task.recurrenceRule, isNull);
          expect(task.syncStatus, TaskSyncStatus.pendingUpdate);
        }
      }
    });
  });

  // A weekly repeat follows the start, falling back to the due day. The
  // due is in the past on purpose (so the task is listed as overdue on Today):
  // only its weekday matters here.
  for (final scenario in [
    (
      name: 'a date-only Friday due',
      due: DateTime.utc(2026, 11, 20),
      start: null,
      dateOnly: true,
      rule: 'FREQ=WEEKLY;BYDAY=FR',
      label: 'Every week on Fri',
    ),
    (
      name: 'a timed Thursday due',
      due: DateTime(2026, 11, 19, 13).toUtc(),
      start: null,
      dateOnly: false,
      rule: 'FREQ=WEEKLY;BYDAY=TH',
      label: 'Every week on Thu',
    ),
    (
      name: 'a date-only Sunday due',
      due: DateTime.utc(2026, 11, 15),
      start: null,
      dateOnly: true,
      rule: 'FREQ=WEEKLY;BYDAY=SU',
      label: 'Every week on Sun',
    ),
    (
      name: 'an earlier Thursday start before a Friday due',
      due: DateTime.utc(2026, 11, 20),
      start: '20261119',
      dateOnly: true,
      rule: 'FREQ=WEEKLY;BYDAY=TH',
      label: 'Every week on Thu',
    ),
  ]) {
    testWidgets('weekly repeat defaults to the weekday of ${scenario.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accountRepository = SqliteAccountRepository(database: database);
      final taskRepository = SqliteTaskRepository(database: database);
      final now = DateTime.utc(2026, 7, 3, 10);
      const accountId = 'account-1';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      await accountRepository.saveAccount(account);
      await taskRepository.saveRemoteSnapshot(
        collections: [
          TaskCollection(
            collectionId: 'personal',
            accountId: accountId,
            displayName: 'Personal',
            collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
          ),
        ],
        tasks: [
          Task(
            localId: 'task-weekly',
            accountId: accountId,
            collectionId: 'personal',
            uid: 'task-weekly@example.com',
            title: 'Weekly test task',
            status: TaskStatus.needsAction,
            dueAt: scenario.due,
            dueIsDateOnly: scenario.dateOnly,
            recurrenceRule: scenario.start == null ? null : 'FREQ=WEEKLY',
            sourceCalendarData: scenario.start == null
                ? null
                : 'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\n'
                      'DTSTART;VALUE=DATE:${scenario.start}\r\n'
                      'DUE;VALUE=DATE:20261120\r\nRRULE:FREQ=WEEKLY\r\n'
                      'END:VTODO\r\nEND:VCALENDAR\r\n',
            createdAt: now,
            updatedAt: now,
            syncStatus: TaskSyncStatus.synced,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith(
              (ref) async => _SuccessfulTaskSyncService(),
            ),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weekly test task').first);
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .ancestor(of: find.text('Repeat'), matching: find.byType(InkWell))
            .last,
      );
      await tester.pumpAndSettle();
      if (scenario.start == null) {
        await tester.tap(find.text('Weekly'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();

      final tasks =
          (await taskRepository.loadTasks() as Success<List<Task>>).value;
      expect(tasks.single.recurrenceRule, scenario.rule);
      expect(tasks.single.dueAt, scenario.due);
      expect(tasks.single.dueIsDateOnly, scenario.dateOnly);
      // The repeat card names the day, so it is clear which one was chosen.
      expect(find.text(scenario.label), findsOneWidget);
    });
  }

  testWidgets('repeat label and picker use the last day in the start zone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final now = DateTime.utc(2026, 7, 3, 10);
    const accountId = 'account-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    await accountRepository.saveAccount(account);
    await DateTimePreferencesRepository(database: database).savePreferences(
      const AppDateTimePreferences(
        timeZone: AppTimeZonePreference.utc,
        dateFormat: AppDateFormatPreference.iso,
      ),
    );
    const rule = 'byday=mo,th;until=20261225T075959Z;freq=weekly';
    await taskRepository.saveRemoteSnapshot(
      collections: [
        TaskCollection(
          collectionId: 'personal',
          accountId: accountId,
          displayName: 'Personal',
          collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
        ),
      ],
      tasks: [
        Task(
          localId: 'task-until',
          accountId: accountId,
          collectionId: 'personal',
          uid: 'task-until@example.com',
          title: 'Ends on a date',
          status: TaskStatus.needsAction,
          dueAt: DateTime.utc(2026, 11, 20, 17),
          recurrenceRule: rule,
          sourceCalendarData:
              'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\n'
              'DTSTART;TZID=America/Los_Angeles:20261119T180000\r\n'
              'DUE:20261120T170000Z\r\nRRULE:$rule\r\n'
              'END:VTODO\r\nEND:VCALENDAR\r\n',
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith(
            (ref) async => _SuccessfulTaskSyncService(),
          ),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ends on a date').first);
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Every week on Mon, Thu until '),
      findsOneWidget,
    );
    expect(
      find.text('Every week on Mon, Thu until 2026-12-24'),
      findsOneWidget,
    );

    // The card wraps the sentence instead of cutting it off with an ellipsis.
    final label = tester.renderObject<RenderParagraph>(
      find.textContaining('Every week on Mon, Thu until '),
    );
    // (The test font is far wider than a real one, so this checks that the
    // card is allowed to wrap rather than measuring how much of it fits.)
    expect(label.softWrap, isTrue);
    expect(label.maxLines, greaterThan(1));

    // The picker shows the end date the way the label does, not in a second
    // format of its own.
    final labelText = label.text.toPlainText();
    await tester.tap(
      find
          .ancestor(of: find.text('Repeat'), matching: find.byType(InkWell))
          .last,
    );
    await tester.pumpAndSettle();
    final endDateButton = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('repeat-end-date-button')),
        matching: find.byType(Text),
      ),
    );
    expect(labelText, endsWith(endDateButton.data!));
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    final saved =
        (await taskRepository.loadTasks() as Success<List<Task>>).value.single;
    expect(saved.recurrenceRule, contains('UNTIL=20261225T075959Z'));
  });

  testWidgets('editing a date-only due date keeps it date-only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final now = DateTime.utc(2026, 7, 3, 10);
    const accountId = 'account-1';
    const collectionId = 'personal';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Personal',
      collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
    );
    final dueDate = DateTime.utc(2026, 7, 3);

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        Task(
          localId: 'task-date-only',
          accountId: accountId,
          collectionId: collectionId,
          uid: 'task-date-only@example.com',
          title: 'Sort donated books',
          status: TaskStatus.needsAction,
          dueAt: dueDate,
          dueIsDateOnly: true,
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskSyncServiceProvider.overrideWith((ref) async {
            return _SuccessfulTaskSyncService();
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Sort donated books').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.ancestor(of: find.text('Due'), matching: find.byType(InkWell)).last,
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('All day'), findsOneWidget);
    expect(find.text('Turn on to pick a time'), findsOneWidget);
    expect(find.text('09'), findsNothing);
    expect(find.textContaining('Set ·'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pump(const Duration(milliseconds: 500));

    final tasksResult = await taskRepository.loadTasks();
    final task = (tasksResult as Success<List<Task>>).value.single;
    expect(task.dueAt, dueDate);
    expect(task.dueIsDateOnly, isTrue);
    expect(task.syncStatus, TaskSyncStatus.pendingUpdate);
  });

  group('reminders relative to the due time', () {
    Future<
      ({
        AppDatabase database,
        SqliteTaskRepository tasks,
        CalDavAccount account,
      })
    >
    pumpReminderHome(
      WidgetTester tester, {
      required DateTime? due,
      required DateTime? reminder,
      String? calendar,
    }) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accountRepository = SqliteAccountRepository(database: database);
      final taskRepository = SqliteTaskRepository(database: database);
      final preferencesRepository = DateTimePreferencesRepository(
        database: database,
      );
      final now = DateTime.utc(2026, 6, 23, 10);
      const accountId = 'account-1';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      final personal = TaskCollection(
        collectionId: 'personal',
        accountId: accountId,
        displayName: 'Personal',
        collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
      );
      await accountRepository.saveAccount(account);
      await taskRepository.saveRemoteSnapshot(
        collections: [personal],
        tasks: [
          Task(
            localId: 'task-1',
            accountId: accountId,
            collectionId: personal.collectionId,
            uid: 'task-1@example.com',
            title: 'Buy light bulbs',
            status: TaskStatus.needsAction,
            dueAt: due,
            reminderAt: reminder,
            sourceCalendarData: calendar,
            createdAt: now,
            updatedAt: now,
            syncStatus: TaskSyncStatus.synced,
          ),
        ],
      );
      await preferencesRepository.savePreferences(
        const AppDateTimePreferences(
          timeZone: AppTimeZonePreference.utc,
          dateFormat: AppDateFormatPreference.dayMonthYear,
          timeFormat: AppTimeFormatPreference.twentyFourHour,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith(
              (ref) async => _SuccessfulTaskSyncService(),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en', 'AU'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const [Locale('en', 'AU')],
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lists').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Buy light bulbs').first);
      await tester.pumpAndSettle();
      return (database: database, tasks: taskRepository, account: account);
    }

    Future<void> tapInfoCard(WidgetTester tester, String label) async {
      await tester.tap(
        find
            .ancestor(of: find.text(label), matching: find.byType(InkWell))
            .last,
      );
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<Task> loadTask(SqliteTaskRepository repository) async {
      final result = await repository.loadTasks();
      return (result as Success<List<Task>>).value.single;
    }

    final dueDay = DateTime.now().month == 6 ? 12 : 10;
    final due = DateTime.utc(
      DateTime.now().year,
      DateTime.now().month,
      dueDay,
      13,
    );

    testWidgets('the picker is one dropdown of "before" choices', (
      tester,
    ) async {
      final home = await pumpReminderHome(
        tester,
        due: due,
        reminder: due.subtract(const Duration(hours: 1)),
      );

      expect(find.text('1 hour before'), findsOneWidget);

      await tapInfoCard(tester, 'Reminder');
      await tester.pumpAndSettle();
      expect(find.byType(DropdownMenu<int>), findsOneWidget);
      expect(find.byKey(const ValueKey('time-box-hour')), findsNothing);
      expect(find.text('Quick set'), findsNothing);
      expect(
        find.byKey(const ValueKey('reminder-resulting-time')),
        findsOneWidget,
      );
      await _chooseReminderOption(tester, '30 minutes before');
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();

      expect(find.text('30 minutes before'), findsOneWidget);
      expect(
        (await loadTask(home.tasks)).reminderAt,
        due.subtract(const Duration(minutes: 30)),
      );

      await tapInfoCard(tester, 'Reminder');
      await tester.pumpAndSettle();
      await _chooseReminderOption(tester, 'No reminder');
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();

      expect((await loadTask(home.tasks)).reminderAt, isNull);
    });

    testWidgets('the picker suggests the last "before" choice', (tester) async {
      final home = await pumpReminderHome(tester, due: due, reminder: null);

      await tapInfoCard(tester, 'Reminder');
      await tester.pumpAndSettle();
      // Nothing remembered yet: starts on "No reminder".
      expect(
        find.byKey(const ValueKey('reminder-resulting-time')),
        findsNothing,
      );
      await _chooseReminderOption(tester, '2 hours before');
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();
      expect(
        (await loadTask(home.tasks)).reminderAt,
        due.subtract(const Duration(hours: 2)),
      );

      await tapInfoCard(tester, 'Reminder');
      await tester.pumpAndSettle();
      await _chooseReminderOption(tester, 'No reminder');
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();
      expect((await loadTask(home.tasks)).reminderAt, isNull);

      // Opening the picker again suggests the remembered 2 hours.
      await tapInfoCard(tester, 'Reminder');
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(DropdownMenu<int>),
          matching: find.text('2 hours before'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();
      expect(
        (await loadTask(home.tasks)).reminderAt,
        due.subtract(const Duration(hours: 2)),
      );
    });

    testWidgets('a custom reminder shows its date and time inline', (
      tester,
    ) async {
      final home = await pumpReminderHome(tester, due: due, reminder: null);

      await tapInfoCard(tester, 'Reminder');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('reminder-custom-controls')),
        findsNothing,
      );
      await _chooseReminderOption(tester, 'Custom date and time');
      expect(
        find.byKey(const ValueKey('reminder-custom-controls')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('reminder-custom-date')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('time-box-hour')), findsOneWidget);
      // Still one dialog: no second picker is stacked on top.
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();

      // Seeded from the due time, so saving unchanged keeps that moment.
      expect((await loadTask(home.tasks)).reminderAt, due);
    });

    testWidgets(
      'changing the due date moves the reminder, and Undo restores it',
      (tester) async {
        final reminder = due.subtract(const Duration(hours: 1));
        final home = await pumpReminderHome(
          tester,
          due: due,
          reminder: reminder,
        );

        await tapInfoCard(tester, 'Due');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('schedule-day-20')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        final moved = await loadTask(home.tasks);
        final newDue = DateTime.utc(due.year, due.month, 20, 13);
        expect(moved.dueAt, newDue);
        expect(moved.reminderAt, newDue.subtract(const Duration(hours: 1)));
        expect(find.textContaining('Reminder moved with it'), findsOneWidget);

        await tester.tap(find.text('Undo'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        final restored = await loadTask(home.tasks);
        expect(restored.dueAt, due);
        expect(restored.reminderAt, reminder);
      },
    );

    testWidgets('Schedule protects an imported duration changed during an edit', (
      tester,
    ) async {
      const calendar = 'BEGIN:VCALENDAR\nBEGIN:VTODO\nUID:task-1@example.com\n'
          'DTSTART;VALUE=DATE:20400112\nDURATION:P1D\nEND:VTODO\nEND:VCALENDAR';
      final home = await pumpReminderHome(
        tester,
        due: null,
        reminder: null,
        calendar: calendar,
      );
      await tapInfoCard(tester, 'Due (from duration)');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('schedule-day-20')));
      await tester.pumpAndSettle();

      final task = await loadTask(home.tasks);
      final changed = calendar.replaceFirst('P1D', 'P2D');
      await home.tasks.updateTask(task.copyWith(sourceCalendarData: changed));
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();
      expect(
        find.text('The schedule changed. Open the task to review it.'),
        findsOneWidget,
      );
      final saved = await loadTask(home.tasks);
      expect(saved.sourceCalendarData, changed);
      expect(saved.dueAt, isNull);
    });

    testWidgets('Clear date protects a newly synced reminder', (tester) async {
      final home = await pumpReminderHome(tester, due: due, reminder: null);
      await tapInfoCard(tester, 'Due');
      await tester.pumpAndSettle();

      final task = await loadTask(home.tasks);
      final reminder = due.subtract(const Duration(minutes: 15));
      await home.tasks.updateTask(task.copyWith(reminderAt: reminder));
      await tester.tap(find.text('Clear date'));
      await tester.pumpAndSettle();

      expect(
        find.text('The schedule changed. Open the task to review it.'),
        findsOneWidget,
      );
      final saved = await loadTask(home.tasks);
      expect(saved.dueAt, due);
      expect(saved.reminderAt, reminder);
    });

    testWidgets('Schedule Undo cannot restore a task deleted in a selection', (
      tester,
    ) async {
      final home = await pumpReminderHome(
        tester,
        due: due,
        reminder: due.subtract(const Duration(hours: 1)),
      );
      await tapInfoCard(tester, 'Due');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('schedule-day-20')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();
      final moved = await loadTask(home.tasks);
      expect(find.text('Undo'), findsOneWidget);
      expect(await home.tasks.deleteTasks([moved]), isA<Success<void>>());
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not find this task. Check your list.'),
        findsOneWidget,
      );
      expect(
        (await home.tasks.loadTasks() as Success<List<Task>>).value,
        isEmpty,
      );
    });

    testWidgets('Undo protects a reminder removed after a due date edit', (
      tester,
    ) async {
      final home = await pumpReminderHome(
        tester,
        due: due,
        reminder: due.subtract(const Duration(hours: 1)),
      );
      await tapInfoCard(tester, 'Due');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('schedule-day-20')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();

      final moved = await loadTask(home.tasks);
      expect(moved.dueAt, DateTime.utc(due.year, due.month, 20, 13));
      await home.tasks.updateTask(moved.copyWith(clearReminderAt: true));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(
        find.text('The schedule changed. Open the task to review it.'),
        findsOneWidget,
      );
      final saved = await loadTask(home.tasks);
      expect(saved.dueAt, moved.dueAt);
      expect(saved.reminderAt, isNull);
    });

    testWidgets('quick-set moves an overdue date to today', (tester) async {
      final now = DateTime.now();
      final overdue = DateTime(now.year, now.month, now.day - 3, 9, 30).toUtc();
      final home = await pumpReminderHome(tester, due: overdue, reminder: null);

      await tapInfoCard(tester, 'Due');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Afternoon'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));

      final moved = (await loadTask(home.tasks)).dueAt!.toLocal();
      expect(DateUtils.dateOnly(moved), DateUtils.dateOnly(now));
      expect(moved.hour, 13);
      expect(moved.minute, 0);
    });

    testWidgets(
      'the More actions tooltip lines up with its button and steps aside for the menu',
      (tester) async {
        await pumpReminderHome(tester, due: due, reminder: null);
        final button = find.byKey(const ValueKey('task-more-actions-button'));
        final buttonRect = tester.getRect(button);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(button));
        await tester.pump(const Duration(seconds: 1));

        // Below the button, its right edge on the button's right edge (§tooltips)
        // — not centred under it and pushed in from the window edge.
        final tooltip = tester.getRect(find.text('More actions'));
        expect(tooltip.top, greaterThanOrEqualTo(buttonRect.bottom));
        expect(
          buttonRect.right - tooltip.right,
          inInclusiveRange(0, 12),
          reason:
              'tooltip right edge sits on the button right edge (plus padding)',
        );

        // Opening the menu removes it: the menu opens in the same place.
        await tester.tap(button);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey('task-more-actions-menu')),
          findsOneWidget,
        );
        expect(find.text('More actions'), findsNothing);
      },
    );

    testWidgets('a reminder set after the due time stays where it is', (
      tester,
    ) async {
      final afterDue = due.add(const Duration(days: 1));
      final home = await pumpReminderHome(tester, due: due, reminder: afterDue);

      await tapInfoCard(tester, 'Due');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('schedule-day-20')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));

      final saved = await loadTask(home.tasks);
      expect(saved.dueAt, DateTime.utc(due.year, due.month, 20, 13));
      expect(saved.reminderAt, afterDue);
      expect(find.textContaining('Reminder moved with it'), findsNothing);
    });
  });

  group('a list the server no longer has', () {
    Future<void> syncNow(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('sync-glance-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sync now'));
      await tester.pumpAndSettle();
    }

    Future<({SqliteTaskRepository tasks, _RemovedListSyncService sync})>
    pumpRemoved(
      WidgetTester tester, {
      bool withOtherList = true,
      bool goneIsEmpty = false,
      bool alsoEmptyList = false,
      bool syncOnStartup = false,
      bool secondAccountFails = false,
    }) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final taskRepository = SqliteTaskRepository(database: database);
      final now = DateTime.utc(2026, 6, 23, 10);
      const accountId = 'account-1';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      TaskCollection list(String id, String name) => TaskCollection(
        collectionId: id,
        accountId: accountId,
        displayName: name,
        collectionUrl: Uri.parse('https://caldav.example.com/$id/'),
      );
      Task task(String id, String collectionId, String title) => Task(
        localId: id,
        accountId: accountId,
        collectionId: collectionId,
        uid: '$id@example.com',
        title: title,
        status: TaskStatus.needsAction,
        createdAt: now,
        updatedAt: now,
        syncStatus: TaskSyncStatus.synced,
      );
      final gone = list('gone', 'Old list');
      final empty = list('empty', 'Empty list');
      final accounts = [
        account,
        if (secondAccountFails)
          CalDavAccount(
            accountId: 'account-2',
            displayName: 'Work',
            serverUrl: Uri.parse('https://work.example.com'),
            createdAt: now,
            updatedAt: now,
          ),
      ];
      final accountRepository = SqliteAccountRepository(database: database);
      for (final item in accounts) {
        await accountRepository.saveAccount(item);
      }
      await taskRepository.saveRemoteSnapshot(
        collections: [
          gone,
          if (alsoEmptyList) empty,
          if (withOtherList) list('kept', 'Kept list'),
        ],
        tasks: [
          if (!goneIsEmpty) ...[
            task('t1', 'gone', 'First old task'),
            task('t2', 'gone', 'Second old task'),
          ],
          if (withOtherList) task('t3', 'kept', 'Task in kept list'),
        ],
      );

      final sync = _RemovedListSyncService([
        RemovedTaskList(
          collection: gone,
          taskCount: goneIsEmpty ? 0 : 2,
          unsyncedCount: goneIsEmpty ? 0 : 1,
        ),
        if (alsoEmptyList)
          RemovedTaskList(collection: empty, taskCount: 0, unsyncedCount: 0),
      ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith((ref) async => sync),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            home: HomeScreen(accounts: accounts, syncOnStartup: syncOnStartup),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (!syncOnStartup) await syncNow(tester);
      return (tasks: taskRepository, sync: sync);
    }

    Future<List<Task>> allTasks(SqliteTaskRepository repository) async =>
        (await repository.loadTasks() as Success<List<Task>>).value;

    testWidgets('startup and periodic sync wait for an explicit Sync now', (
      tester,
    ) async {
      final home = await pumpRemoved(tester, syncOnStartup: true);
      final dialog = find.byKey(const ValueKey('removed-list-dialog'));
      expect(home.sync.syncCount, 1);
      expect(dialog, findsNothing);

      await tester.pump(const Duration(minutes: 30));
      await tester.pumpAndSettle();
      expect(home.sync.syncCount, 2);
      expect(dialog, findsNothing);
      expect(await allTasks(home.tasks), hasLength(3));

      await syncNow(tester);
      expect(home.sync.syncCount, 3);
      expect(dialog, findsOneWidget);
    });

    testWidgets('no cleanup prompts when another account fails to sync', (
      tester,
    ) async {
      final home = await pumpRemoved(tester, secondAccountFails: true);
      expect(home.sync.syncCount, 2);
      expect(
        find.text('The CalDAV request timed out (HTTP 408).'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('removed-list-dialog')), findsNothing);
      expect(await allTasks(home.tasks), hasLength(3));

      // A successful Retry after the outage still isn't a cleanup request.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sync-glance-button')));
      await tester.pumpAndSettle();
      expect(find.text('Reconnect account'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(home.sync.syncCount, 4);
      expect(find.byKey(const ValueKey('removed-list-dialog')), findsNothing);
      await syncNow(tester);
      expect(find.byKey(const ValueKey('removed-list-dialog')), findsOneWidget);
    });

    testWidgets('is explained, and nothing changes until the person chooses', (
      tester,
    ) async {
      final home = await pumpRemoved(tester);

      expect(find.byKey(const ValueKey('removed-list-dialog')), findsOneWidget);
      expect(find.text('List removed'), findsOneWidget);
      expect(find.textContaining('no longer on your server'), findsOneWidget);
      expect(find.textContaining('2 tasks on this device'), findsOneWidget);
      expect(
        find.textContaining('1 of them with a change that has not synced'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Nothing is deleted until you choose'),
        findsOneWidget,
      );

      await tester.tap(find.text('Decide later'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('removed-list-dialog')), findsNothing);
      expect((await allTasks(home.tasks)).map((task) => task.localId).toSet(), {
        't1',
        't2',
        't3',
      });
    });

    testWidgets('can move its tasks to a list that still exists', (
      tester,
    ) async {
      final home = await pumpRemoved(tester);

      expect(find.byKey(const ValueKey('removed-list-target')), findsOneWidget);
      // Let the manual sync snackbar clear before checking the move result.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move tasks'));
      await tester.pumpAndSettle();

      final tasks = await allTasks(home.tasks);
      expect(tasks, hasLength(3));
      expect(tasks.every((task) => task.collectionId == 'kept'), isTrue);
      expect(
        tasks.where((task) => task.syncStatus == TaskSyncStatus.pendingCreate),
        hasLength(2),
      );
      expect(
        find.textContaining('Moved 2 tasks to "Kept list"'),
        findsOneWidget,
      );
      final collections = (await home.tasks.loadTaskCollections(
        'account-1',
      ) as Success<List<TaskCollection>>).value;
      expect(collections.map((c) => c.collectionId), ['kept']);
    });

    testWidgets('deleting asks again before anything is removed', (
      tester,
    ) async {
      final home = await pumpRemoved(tester);

      await tester.tap(
        find.byKey(const ValueKey('removed-list-option-delete')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete…'));
      await tester.pumpAndSettle();
      // The second, explicit confirmation names the list and says it is final.
      expect(find.text('Delete "Old list"?'), findsOneWidget);
      expect(find.textContaining("can't be recovered"), findsOneWidget);
      expect((await allTasks(home.tasks)), hasLength(3));

      await tester.tap(find.text('Delete list'));
      await tester.pumpAndSettle();

      expect((await allTasks(home.tasks)).map((task) => task.localId), ['t3']);
    });

    testWidgets('an empty list is removed in one calm step', (tester) async {
      final home = await pumpRemoved(tester, goneIsEmpty: true);

      // Nothing to lose: no options, no warning, no second confirmation.
      expect(find.textContaining('has no tasks'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('removed-list-option-move')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('removed-list-option-delete')),
        findsNothing,
      );
      expect(find.textContaining("can't"), findsNothing);
      // With one list asked about there is no "1 of 1".
      expect(find.text('1 of 1'), findsNothing);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove list'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Delete "Old list"?'), findsNothing);
      expect(find.text('Removed "Old list" from this device.'), findsOneWidget);
      final collections = (await home.tasks.loadTaskCollections(
        'account-1',
      ) as Success<List<TaskCollection>>).value;
      expect(collections.map((c) => c.collectionId), ['kept']);
    });

    testWidgets('several lists are counted, one after another', (tester) async {
      await pumpRemoved(tester, alsoEmptyList: true);

      // The first says it is one of two...
      expect(find.text('1 of 2'), findsOneWidget);
      expect(find.textContaining('"Old list" is no longer'), findsOneWidget);
      await tester.tap(find.text('Move tasks'));
      await tester.pumpAndSettle();

      // ...so the next is clearly a different list, not the same dialog again.
      expect(find.text('2 of 2'), findsOneWidget);
      expect(find.textContaining('"Empty list" is no longer'), findsOneWidget);
      expect(find.text('1 of 2'), findsNothing);
    });

    testWidgets('with no other list there is nothing to move to', (
      tester,
    ) async {
      final home = await pumpRemoved(tester, withOtherList: false);

      expect(
        find.byKey(const ValueKey('removed-list-no-other-list')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('removed-list-option-move')),
        findsNothing,
      );
      // The only way forward is the destructive one, which is selected but not
      // taken until it is confirmed.
      expect(find.text('Delete…'), findsOneWidget);
      await tester.tap(find.text('Decide later'));
      await tester.pumpAndSettle();
      expect(await allTasks(home.tasks), hasLength(2));
    });
  });

  testWidgets('creates and edits a task in the local cache', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final taskRepository = SqliteTaskRepository(database: database);
    final now = DateTime.utc(2026, 6, 23, 10);
    const accountId = 'account-1';
    const collectionId = 'collection-1';
    final account = CalDavAccount(
      accountId: accountId,
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    final collection = TaskCollection(
      collectionId: collectionId,
      accountId: accountId,
      displayName: 'Tasks',
      collectionUrl: Uri.parse('https://caldav.example.com/tasks/'),
    );

    await accountRepository.saveAccount(account);
    await taskRepository.saveRemoteSnapshot(
      collections: [collection],
      tasks: [],
    );
    await TodayViewPreferencesRepository(database: database)
        .savePreferences(const TodayViewPreferences(showCompleted: true));

    final syncService = _SuccessfulTaskSyncService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            return database;
          }),
          taskSyncServiceProvider.overrideWith((ref) async {
            return syncService;
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          home: HomeScreen(account: account),
        ),
      ),
    );

    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add task'));
    await tester.pumpAndSettle();

    final editorDialog = find.byType(Dialog).last;
    final editorColorScheme = Theme.of(tester.element(editorDialog))
        .colorScheme;

    // The List field leads with the selected list's colour dot, never a
    // generic outlined circle (which reads as an unchecked radio button).
    final listDot = find.descendant(
      of: editorDialog,
      matching: find.byKey(const ValueKey('task-editor-list-dot')),
    );
    expect(listDot, findsOneWidget);
    expect(tester.getSize(listDot), const Size(9, 9));
    expect(
      find.descendant(of: editorDialog, matching: find.byIcon(Symbols.circle)),
      findsNothing,
    );

    void expectTaskEditorFilledField(Finder field) {
      final inputDecorator = tester.widget<InputDecorator>(
        find.descendant(of: field, matching: find.byType(InputDecorator)),
      );
      final decoration = inputDecorator.decoration;
      final enabledBorder = decoration.enabledBorder! as UnderlineInputBorder;
      final focusedBorder = decoration.focusedBorder! as UnderlineInputBorder;
      expect(decoration.filled, isTrue);
      expect(decoration.fillColor, editorColorScheme.surfaceContainerHighest);
      expect(enabledBorder.borderRadius.topLeft, const Radius.circular(4));
      expect(enabledBorder.borderRadius.topRight, const Radius.circular(4));
      expect(enabledBorder.borderRadius.bottomLeft, Radius.zero);
      expect(enabledBorder.borderRadius.bottomRight, Radius.zero);
      expect(enabledBorder.borderSide.color, editorColorScheme.outline);
      expect(focusedBorder.borderRadius.topLeft, const Radius.circular(4));
      expect(focusedBorder.borderRadius.bottomLeft, Radius.zero);
      expect(focusedBorder.borderSide.color, editorColorScheme.primary);
      expect(focusedBorder.borderSide.width, 2);
    }

    expect(find.text('caldav.example.com'), findsNothing);
    expectTaskEditorFilledField(
      find.widgetWithText(TextFormField, 'Task title'),
    );
    expectTaskEditorFilledField(find.byType(DropdownButtonFormField<String>));
    expectTaskEditorFilledField(
      find.widgetWithText(TextFormField, 'Add notes'),
    );

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Task title'),
      'Draft release notes',
    );
    await tester.tap(find.text('Due'));
    await tester.pumpAndSettle();
    final scheduleDialog = find.byType(Dialog).last;
    final scheduleColorScheme = Theme.of(tester.element(scheduleDialog))
        .colorScheme;
    final today = DateTime.now();
    final selectedTodayButton = tester.widget<TextButton>(
      find
          .descendant(
            of: scheduleDialog,
            matching: find.widgetWithText(TextButton, '${today.day}'),
          )
          .first,
    );
    expect(
      selectedTodayButton.style?.backgroundColor?.resolve({}),
      scheduleColorScheme.primary,
    );
    expect(
      selectedTodayButton.style?.foregroundColor?.resolve({}),
      scheduleColorScheme.onPrimary,
    );
    final activeHourBox = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('time-box-hour')),
            matching: find.byType(Material),
          )
          .first,
    );
    final activeHourIndicator = tester.widget<Container>(
      find.byKey(const ValueKey('time-box-hour-indicator')),
    );
    final activeHourText = tester.widget<Text>(
      find
          .descendant(
            of: find.byKey(const ValueKey('time-box-hour')),
            matching: find.byType(Text),
          )
          .first,
    );
    final inactiveMinuteBox = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('time-box-minute')),
            matching: find.byType(Material),
          )
          .first,
    );
    final inactiveMinuteIndicator = tester.widget<Container>(
      find.byKey(const ValueKey('time-box-minute-indicator')),
    );
    final inactiveMinuteInkWell = tester.widget<InkWell>(
      find
          .descendant(
            of: find.byKey(const ValueKey('time-box-minute')),
            matching: find.byType(InkWell),
          )
          .first,
    );
    final seededMinuteLabel = tester.widget<Text>(
      find
          .descendant(
            of: find.byKey(const ValueKey('time-box-minute')),
            matching: find.byType(Text),
          )
          .first,
    );
    final seededMinute = int.parse(seededMinuteLabel.data!);
    final morningButton = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Morning'),
    );
    final morningButtonStyle = morningButton.style;
    final morningLabel = tester.widget<Text>(find.text('Morning'));
    final morningTime = tester.widget<Text>(
      find
          .descendant(
            of: find.widgetWithText(OutlinedButton, 'Morning'),
            matching: find.byType(Text),
          )
          .last,
    );
    expect(activeHourBox.color, scheduleColorScheme.surfaceContainerHighest);
    expect(activeHourText.style?.color, scheduleColorScheme.onSurface);
    expect(activeHourIndicator.color, Colors.transparent);
    expect(
      inactiveMinuteBox.color,
      scheduleColorScheme.surfaceContainerHighest,
    );
    expect(inactiveMinuteIndicator.color, Colors.transparent);
    expect(
      inactiveMinuteInkWell.overlayColor?.resolve({WidgetState.hovered}),
      scheduleColorScheme.onSurface.withValues(alpha: 0.08),
    );
    expect(
      inactiveMinuteInkWell.overlayColor?.resolve({WidgetState.pressed}),
      scheduleColorScheme.onSurface.withValues(alpha: 0.10),
    );
    expect(seededMinute % 5, 0);
    expect(
      morningButtonStyle?.minimumSize?.resolve({}),
      const Size.fromHeight(44),
    );
    expect(
      morningButtonStyle?.padding?.resolve({}),
      const EdgeInsets.symmetric(horizontal: 14),
    );
    expect(
      morningButtonStyle?.shape?.resolve({}),
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(OrlinRadii.sm),
      ),
    );
    expect(morningLabel.style?.color, scheduleColorScheme.onSurface);
    expect(morningTime.style?.color, scheduleColorScheme.onSurfaceVariant);
    expect(
      morningButton.style?.overlayColor?.resolve({WidgetState.hovered}),
      scheduleColorScheme.onSurface.withValues(alpha: 0.08),
    );
    expect(
      morningButton.style?.overlayColor?.resolve({WidgetState.pressed}),
      scheduleColorScheme.onSurface.withValues(alpha: 0.10),
    );

    await tester.tap(find.byKey(const ValueKey('time-box-minute')));
    await tester.pumpAndSettle();
    final unfocusedHourBox = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('time-box-hour')),
            matching: find.byType(Material),
          )
          .first,
    );
    final unfocusedHourIndicator = tester.widget<Container>(
      find.byKey(const ValueKey('time-box-hour-indicator')),
    );
    final focusedMinuteBox = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('time-box-minute')),
            matching: find.byType(Material),
          )
          .first,
    );
    final focusedMinuteIndicator = tester.widget<Container>(
      find.byKey(const ValueKey('time-box-minute-indicator')),
    );
    expect(unfocusedHourBox.color, scheduleColorScheme.surfaceContainerHighest);
    expect(unfocusedHourIndicator.color, Colors.transparent);
    expect(focusedMinuteBox.color, scheduleColorScheme.primaryContainer);
    expect(focusedMinuteIndicator.color, scheduleColorScheme.primary);

    await tester.tap(find.text('Quick set'));
    await tester.pumpAndSettle();
    final quickSetBlurredMinuteBox = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('time-box-minute')),
            matching: find.byType(Material),
          )
          .first,
    );
    final quickSetBlurredMinuteIndicator = tester.widget<Container>(
      find.byKey(const ValueKey('time-box-minute-indicator')),
    );
    expect(
      quickSetBlurredMinuteBox.color,
      scheduleColorScheme.surfaceContainerHighest,
    );
    expect(quickSetBlurredMinuteIndicator.color, Colors.transparent);

    await tester.tap(find.byKey(const ValueKey('time-box-minute')));
    await tester.pumpAndSettle();
    final alternateDay = today.day == 1 ? 2 : 1;
    // Quick-set moves a past date to today, so day 1 becomes today.
    final expectedDay = alternateDay < today.day ? today.day : alternateDay;
    await tester.tap(find.widgetWithText(TextButton, '$alternateDay').first);
    await tester.pumpAndSettle();
    final todayButton = tester.widget<TextButton>(
      find
          .descendant(
            of: scheduleDialog,
            matching: find.widgetWithText(TextButton, '${today.day}'),
          )
          .first,
    );
    expect(todayButton.style?.backgroundColor?.resolve({}), isNull);
    expect(
      todayButton.style?.foregroundColor?.resolve({}),
      scheduleColorScheme.primary,
    );
    expect(
      todayButton.style?.side?.resolve({}),
      BorderSide(color: scheduleColorScheme.primary),
    );
    final blurredMinuteBox = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('time-box-minute')),
            matching: find.byType(Material),
          )
          .first,
    );
    final blurredMinuteIndicator = tester.widget<Container>(
      find.byKey(const ValueKey('time-box-minute-indicator')),
    );
    expect(blurredMinuteBox.color, scheduleColorScheme.surfaceContainerHighest);
    expect(blurredMinuteIndicator.color, Colors.transparent);
    await tester.tap(find.text('Afternoon'));
    await tester.pumpAndSettle();
    expect(find.text('AM'), findsNothing);
    expect(find.text('PM'), findsOneWidget);
    expect(find.text('01'), findsOneWidget);
    expect(find.text('1:00 PM'), findsWidgets);
    expect(find.textContaining('Set ·'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    final titleField = find.widgetWithText(TextFormField, 'Task title');
    await tester.enterText(titleField, 'Draft release notes tomorrow 11am');
    await tester.pump();
    expect(find.byType(QuickAddDueChip), findsNothing);
    await tester.enterText(titleField, 'Draft release notes');
    await tester.pump();
    await tester.tap(find.text('Remind'));
    await tester.pumpAndSettle();
    expect(find.byType(DropdownMenu<int>), findsOneWidget);
    await _chooseReminderOption(tester, '15 minutes before');
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    // The chip reads like the task detail card, not as a raw date and time.
    expect(find.text('15 minutes before'), findsOneWidget);
    expect(find.text('Remind'), findsNothing);
    await tester.tap(find.text('Repeat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weekly'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Priority'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('High'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Add notes'),
      'Summarise the todo app changes.',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();

    expect(find.text('New task'), findsNothing);
    expect(find.byTooltip('Mark complete'), findsNothing);

    await tester.tap(find.text('Lists').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tasks').first);
    await tester.pumpAndSettle();

    expect(find.text('Draft release notes'), findsOneWidget);
    expect(find.byTooltip('Mark complete'), findsNothing);
    await tester.tap(find.text('Draft release notes'));
    await tester.pumpAndSettle();

    expect(find.text('Draft release notes'), findsWidgets);
    expect(find.text('Summarise the todo app changes.'), findsWidgets);
    expect(find.byIcon(Symbols.loop), findsWidgets);

    final createdTasksResult = await taskRepository.loadTasks();
    final createdTasks = (createdTasksResult as Success<List<Task>>).value;
    final createdDue = createdTasks.single.dueAt!.toLocal();
    final createdReminder = createdTasks.single.reminderAt!.toLocal();
    expect(createdTasks.single.syncStatus, TaskSyncStatus.pendingCreate);
    expect(createdTasks.single.uid, matches(_taskUuid));
    expect(
      createdTasks.single.localId,
      isNot(contains(createdTasks.single.uid)),
    );
    expect(createdDue.year, today.year);
    expect(createdDue.month, today.month);
    expect(createdDue.day, expectedDay);
    expect(createdDue.hour, 13);
    expect(createdDue.minute, 0);
    // 15 minutes before the 13:00 due time.
    expect(createdReminder.year, today.year);
    expect(createdReminder.month, today.month);
    expect(createdReminder.day, expectedDay);
    expect(createdReminder.hour, 12);
    expect(createdReminder.minute, 45);
    // "Weekly" repeats on the weekday the task is due.
    const weekdayCodes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
    expect(
      createdTasks.single.recurrenceRule,
      'FREQ=WEEKLY;BYDAY=${weekdayCodes[createdDue.weekday - 1]}',
    );
    expect(createdTasks.single.priority, 1);
    expect(syncService.syncCount, 0);
    expect(syncService.pushCount, 1);

    await tester.tap(find.byKey(const ValueKey('today-detail-drawer-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft release notes').first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(OutlinedButton, 'Edit'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Delete'), findsNothing);
    expect(find.text('Mark complete'), findsNothing);
    expect(find.text('Mark incomplete'), findsNothing);
    expect(find.byTooltip('More actions'), findsOneWidget);
    expect(find.byTooltip('Unflag'), findsNothing);
    expect(find.byTooltip('Notifications'), findsNothing);
    expect(find.text('List'), findsOneWidget);
    expect(find.text('Due'), findsWidgets);
    expect(find.text('Repeat'), findsWidgets);
    expect(find.text('Reminder'), findsWidgets);
    expect(find.text('Priority'), findsOneWidget);
    expect(find.text('High'), findsOneWidget);
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Synced'), findsNothing);
    final notesField = find.widgetWithText(TextFormField, 'Notes');
    expectTaskEditorFilledField(notesField);
    expect(
      DefaultTextStyle.of(tester.element(find.text('Notes'))).style.color,
      editorColorScheme.onSurfaceVariant,
    );
    final infoCard = find.ancestor(
      of: find.text('List'),
      matching: find.byWidgetPredicate((widget) {
        if (widget is! Material) {
          return false;
        }
        final shape = widget.shape;
        return shape is RoundedRectangleBorder &&
            shape.borderRadius == BorderRadius.circular(12);
      }),
    );
    expect(
      tester.getSize(notesField).width,
      greaterThan(tester.getSize(infoCard).width),
    );
    await tester.tap(find.byKey(const ValueKey('task-detail-title-control')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Draft release notes'),
      'Publish release notes',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Publish release notes'), findsWidgets);

    await tester.tap(notesField);
    await tester.pump(const Duration(milliseconds: 300));
    expectTaskEditorFilledField(notesField);
    await tester.enterText(notesField, 'Updated inline notes.');
    await tester.tap(
      find.ancestor(of: find.text('Priority'), matching: find.byType(InkWell)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Medium'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pump(const Duration(milliseconds: 300));

    final editedTasksResult = await taskRepository.loadTasks();
    final editedTasks = (editedTasksResult as Success<List<Task>>).value;
    expect(editedTasks.single.title, 'Publish release notes');
    expect(editedTasks.single.description, 'Updated inline notes.');
    expect(editedTasks.single.priority, 5);
    expect(editedTasks.single.syncStatus, TaskSyncStatus.pendingCreate);
    expect(editedTasks.single.reminderAt, createdTasks.single.reminderAt);
    expect(syncService.syncCount, 0);
    expect(syncService.pushCount, 4);

    await tester.tap(
      find.byKey(
        ValueKey('task-detail-checkbox-${editedTasks.single.localId}'),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Nothing selected'), findsNothing);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.textContaining('Nothing selected'), findsNothing);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.textContaining('Nothing selected'), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    final completedTasksResult = await taskRepository.loadTasks();
    final completedTasks = (completedTasksResult as Success<List<Task>>).value;
    expect(completedTasks, hasLength(2));
    final history = completedTasks.singleWhere((task) => task.isCompleted);
    final next = completedTasks.singleWhere((task) => !task.isCompleted);
    expect(history.completedAt, isNotNull);
    expect(history.dueAt, editedTasks.single.dueAt);
    expect(history.description, 'Updated inline notes.');
    expect(history.recurrenceRule, isNull);
    expect(history.reminderAt, isNull);
    expect(next.uid, editedTasks.single.uid);
    expect(next.recurrenceRule, editedTasks.single.recurrenceRule);
    expect(next.dueAt!.toLocal().weekday, createdDue.weekday);
    expect(next.dueAt!.isAfter(editedTasks.single.dueAt!), isTrue);
    expect(
      next.reminderAt,
      editedTasks.single.reminderAt!.add(
        next.dueAt!.difference(editedTasks.single.dueAt!),
      ),
    );
    expect(syncService.syncCount, 0);
    expect(syncService.pushCount, 5);

    expect(find.text('Mark complete'), findsNothing);
    expect(find.text('Mark incomplete'), findsNothing);

    await tester.ensureVisible(find.byTooltip('More actions'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('More actions'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.widgetWithText(MenuItemButton, 'Edit'), findsNothing);
    expect(find.text('Duplicate'), findsOneWidget);
    expect(find.text('Move to…'), findsOneWidget);
    expect(find.text('Share'), findsNothing);
    expect(find.text('Delete'), findsOneWidget);

    await tester.tap(find.text('Duplicate'));
    await tester.pumpAndSettle();
    final afterCopy =
        (await taskRepository.loadTasks() as Success<List<Task>>).value;
    final duplicate = afterCopy.singleWhere(
      (task) => task.title.endsWith(' copy'),
    );
    expect(duplicate.uid, matches(_taskUuid));
    expect(duplicate.uid, isNot(next.uid));
    expect(duplicate.localId, isNot(next.localId));
    expect(duplicate.remoteUri, isNull);
    expect(duplicate.syncStatus, TaskSyncStatus.pendingCreate);
  });

  testWidgets(
    'tasks settings anchor tooltips to trailing controls and mark invalid rows',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accountRepository = SqliteAccountRepository(database: database);
      final preferencesRepository = TaskCreationPreferencesRepository(
        database: database,
      );
      final now = DateTime.now().toUtc();
      final account = CalDavAccount(
        accountId: 'account-invalid-quick-set',
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      await accountRepository.saveAccount(account);
      await preferencesRepository.savePreferences(
        const TaskCreationPreferences(
          eveningTime: TimeOfDay(hour: 11, minute: 0),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskCreationPreferencesRepositoryProvider.overrideWith(
              (ref) async => preferencesRepository,
            ),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-nav-tasks')));
      await tester.pumpAndSettle();

      final morningRow = find.byKey(const ValueKey('tasks-quick-set-morning'));
      final morningTooltipTarget = find.byKey(
        const ValueKey('tasks-quick-set-morning-tooltip-target'),
      );
      expect(tester.getSize(morningTooltipTarget).width, lessThan(160));
      expect(
        tester.getRect(morningTooltipTarget).right,
        closeTo(tester.getRect(morningRow).right - 16, 0.1),
      );

      // An out-of-range stored time is flagged as soon as the page opens.
      expect(
        find.byKey(const ValueKey('tasks-quick-set-error')),
        findsOneWidget,
      );
      expect(find.text('Evening must be 18:00 or later.'), findsOneWidget);
      expect(
        find.textContaining('Choose a Morning time before 12:00'),
        findsNothing,
      );
      final colorScheme = Theme.of(tester.element(morningRow)).colorScheme;
      final morningValue = tester.widget<Text>(
        find.byKey(const ValueKey('tasks-quick-set-morning-value')),
      );
      final eveningValue = tester.widget<Text>(
        find.byKey(const ValueKey('tasks-quick-set-evening-value')),
      );
      expect(morningValue.style?.color, colorScheme.onSurface);
      expect(eveningValue.style?.color, colorScheme.error);
      final eveningMaterial = tester.widget<Material>(
        find
            .descendant(
              of: find.byKey(const ValueKey('tasks-quick-set-evening')),
              matching: find.byType(Material),
            )
            .first,
      );
      final eveningShape = eveningMaterial.shape! as RoundedRectangleBorder;
      expect(eveningShape.side.color, colorScheme.error);
      final eveningSemantics = tester.widget<Semantics>(
        find.byKey(const ValueKey('tasks-quick-set-evening-error-state')),
      );
      expect(
        eveningSemantics.properties.label,
        'Evening quick-set time, invalid',
      );
    },
  );

  testWidgets('tasks settings retain full guidance for multiple invalid rows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final accountRepository = SqliteAccountRepository(database: database);
    final preferencesRepository = TaskCreationPreferencesRepository(
      database: database,
    );
    final now = DateTime.now().toUtc();
    final account = CalDavAccount(
      accountId: 'account-multiple-invalid-quick-set',
      displayName: 'Fastmail',
      serverUrl: Uri.parse('https://caldav.example.com'),
      createdAt: now,
      updatedAt: now,
    );
    await accountRepository.saveAccount(account);
    await preferencesRepository.savePreferences(
      const TaskCreationPreferences(
        morningTime: TimeOfDay(hour: 13, minute: 0),
        eveningTime: TimeOfDay(hour: 11, minute: 0),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async => database),
          taskCreationPreferencesRepositoryProvider.overrideWith(
            (ref) async => preferencesRepository,
          ),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-nav-tasks')));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Choose a Morning time before 12:00, an Afternoon time from 12:00 to 17:59, and an Evening time from 18:00.',
      ),
      findsOneWidget,
    );
    final colorScheme = Theme.of(
      tester.element(find.byKey(const ValueKey('tasks-quick-set-morning'))),
    ).colorScheme;
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('tasks-quick-set-morning-value')),
          )
          .style
          ?.color,
      colorScheme.error,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('tasks-quick-set-evening-value')),
          )
          .style
          ?.color,
      colorScheme.error,
    );
  });

  group('quick add reads a due date from the title', () {
    const quickAddKey = ValueKey('list-quick-add-collection-dates');
    const fieldKey = ValueKey('quick-add-field');
    const chipKey = ValueKey('quick-add-due-chip');

    Future<SqliteTaskRepository> pumpPersonalList(
      WidgetTester tester, {
      double width = 1280,
      double textScale = 1,
    }) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accountRepository = SqliteAccountRepository(database: database);
      final taskRepository = SqliteTaskRepository(database: database);
      final now = DateTime.now().toUtc();
      const accountId = 'account-dates';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      await accountRepository.saveAccount(account);
      await taskRepository.saveRemoteSnapshot(
        collections: [
          TaskCollection(
            collectionId: 'collection-dates',
            accountId: accountId,
            displayName: 'Personal',
            collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
          ),
        ],
        tasks: const [],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith(
              (ref) async => _SuccessfulTaskSyncService(),
            ),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lists').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      expect(find.byKey(quickAddKey), findsOneWidget);
      return taskRepository;
    }

    Future<List<Task>> storedTasks(SqliteTaskRepository repository) async {
      final result = await repository.loadTasks();
      return (result as Success<List<Task>>).value;
    }

    testWidgets('a typed date shows a chip and Enter saves it as the due', (
      tester,
    ) async {
      final repository = await pumpPersonalList(tester);
      final localNow = DateTime.now();

      await tester.enterText(find.byKey(fieldKey), 'Buy milk');
      await tester.pump();
      expect(find.byKey(chipKey), findsNothing);

      await tester.enterText(find.byKey(fieldKey), 'Call Ada tomorrow 9am');
      await tester.pump();
      expect(find.byKey(chipKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(chipKey),
          matching: find.textContaining('Tomorrow'),
        ),
        findsOneWidget,
      );

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      final tasks = await storedTasks(repository);
      expect(tasks, hasLength(1));
      expect(tasks.single.title, 'Call Ada');
      expect(tasks.single.uid, matches(_taskUuid));
      expect(tasks.single.localId, isNot(contains(tasks.single.uid)));
      expect(
        tasks.single.dueAt,
        DateTime(localNow.year, localNow.month, localNow.day + 1, 9).toUtc(),
      );
      expect(tasks.single.reminderAt, isNull);
      expect(
        tester.widget<TextField>(find.byKey(fieldKey)).controller?.text,
        '',
      );
      expect(find.byKey(chipKey), findsNothing);
    });

    testWidgets('today with a dotted time shows a chip and saves a timed due', (
      tester,
    ) async {
      final repository = await pumpPersonalList(tester);
      final localNow = DateTime.now();

      await tester.enterText(
        find.byKey(fieldKey),
        'Update the exhibit guide today 11.15',
      );
      await tester.pump();
      final chip = find.byKey(chipKey);
      expect(chip, findsOneWidget);
      expect(
        find.descendant(of: chip, matching: find.textContaining('Today')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: chip, matching: find.textContaining('11:15')),
        findsOneWidget,
      );

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      final tasks = await storedTasks(repository);
      expect(tasks, hasLength(1));
      expect(tasks.single.title, 'Update the exhibit guide');
      expect(tasks.single.dueIsDateOnly, isFalse);
      expect(
        tasks.single.dueAt,
        DateTime(localNow.year, localNow.month, localNow.day, 11, 15).toUtc(),
      );
    });

    testWidgets('a date-only phrase saves a date-only due', (tester) async {
      final repository = await pumpPersonalList(tester);
      final localNow = DateTime.now();

      await tester.enterText(find.byKey(fieldKey), 'Pay rent tomorrow');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      final task = (await storedTasks(repository)).single;
      expect(task.title, 'Pay rent');
      expect(
        task.dueAt,
        DateTime.utc(localNow.year, localNow.month, localNow.day + 1),
      );
    });

    testWidgets('dismissing the chip keeps the words in the title', (
      tester,
    ) async {
      final repository = await pumpPersonalList(tester);

      await tester.enterText(find.byKey(fieldKey), 'Plan for tomorrow');
      await tester.pump();
      expect(find.byKey(chipKey), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byKey(chipKey),
          matching: find.byIcon(Symbols.close),
        ),
      );
      await tester.pump();
      expect(find.byKey(chipKey), findsNothing);
      expect(
        tester.widget<TextField>(find.byKey(fieldKey)).focusNode?.hasFocus,
        isTrue,
      );

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      final task = (await storedTasks(repository)).single;
      expect(task.title, 'Plan for tomorrow');
      expect(task.dueAt, isNull);
    });

    testWidgets('the chip is reachable and dismissible from the keyboard', (
      tester,
    ) async {
      final repository = await pumpPersonalList(tester);

      await tester.enterText(find.byKey(fieldKey), 'Plan for tomorrow');
      await tester.pump();
      expect(find.byKey(chipKey), findsOneWidget);

      // Tab from the field lands on the chip; Enter keeps the text.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(focused?.findAncestorWidgetOfExactType<InputChip>(), isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.byKey(chipKey), findsNothing);
      expect(
        tester.widget<TextField>(find.byKey(fieldKey)).focusNode?.hasFocus,
        isTrue,
      );

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      final task = (await storedTasks(repository)).single;
      expect(task.title, 'Plan for tomorrow');
      expect(task.dueAt, isNull);
    });

    testWidgets('the chip has a semantic label and a dismiss button', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpPersonalList(tester);
      await tester.enterText(find.byKey(fieldKey), 'Call Ada tomorrow 9am');
      await tester.pump();

      expect(find.bySemanticsLabel(RegExp(r'^Due Tomorrow')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(chipKey),
          matching: find.byTooltip(QuickAddDueChip.dismissTooltip),
        ),
        findsWidgets,
      );
      handle.dispose();
    });

    for (final (width, scale) in [(1280.0, 2.0), (840.0, 1.0), (840.0, 2.0)]) {
      testWidgets('the chip lays out without overflow at ${width.toInt()}dp, '
          '${scale}x text', (tester) async {
        await pumpPersonalList(tester, width: width, textScale: scale);
        // The Lists grid behind the pane lays out at this scale too.
        expect(tester.takeException(), isNull);
        await tester.enterText(
          find.byKey(fieldKey),
          'A fairly long task title to compete with the chip tomorrow 9am',
        );
        await tester.pump();

        expect(find.byKey(chipKey), findsOneWidget);
        expect(tester.takeException(), isNull);
        final chip = tester.getRect(find.byKey(chipKey));
        final row = tester.getRect(find.byKey(quickAddKey));
        expect(chip.right, lessThanOrEqualTo(row.right));
        expect(chip.left, greaterThanOrEqualTo(row.left));
        // The field keeps real room for typing.
        expect(tester.getRect(find.byKey(fieldKey)).width, greaterThan(120));
      });
    }

    testWidgets('the chip returns for the next entry after a dismissal', (
      tester,
    ) async {
      await pumpPersonalList(tester);

      await tester.enterText(find.byKey(fieldKey), 'Plan for tomorrow');
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byKey(chipKey),
          matching: find.byIcon(Symbols.close),
        ),
      );
      await tester.pump();
      await tester.enterText(find.byKey(fieldKey), '');
      await tester.pump();
      await tester.enterText(find.byKey(fieldKey), 'Call Ada tomorrow');
      await tester.pump();
      expect(find.byKey(chipKey), findsOneWidget);
    });

    testWidgets('a phrase on its own stays a title with no chip', (
      tester,
    ) async {
      final repository = await pumpPersonalList(tester);

      await tester.enterText(find.byKey(fieldKey), 'tomorrow');
      await tester.pump();
      expect(find.byKey(chipKey), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      final task = (await storedTasks(repository)).single;
      expect(task.title, 'tomorrow');
      expect(task.dueAt, isNull);
    });
  });

  testWidgets(
    'expanded task lists support quick add bulk select and tasks settings',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final accountRepository = SqliteAccountRepository(database: database);
      final taskRepository = SqliteTaskRepository(database: database);
      final now = DateTime.now().toUtc();
      final localNow = DateTime.now();
      const accountId = 'account-bulk';
      const collectionId = 'collection-bulk';
      final account = CalDavAccount(
        accountId: accountId,
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      final collection = TaskCollection(
        collectionId: collectionId,
        accountId: accountId,
        displayName: 'Personal',
        collectionUrl: Uri.parse('https://caldav.example.com/personal/'),
      );
      final today = DateTime.utc(localNow.year, localNow.month, localNow.day);
      await accountRepository.saveAccount(account);
      await taskRepository.saveRemoteSnapshot(
        collections: [collection],
        tasks: [
          for (var index = 1; index <= 2; index++)
            Task(
              localId: 'bulk-task-$index',
              accountId: accountId,
              collectionId: collectionId,
              uid: 'bulk-task-$index@example.com',
              title: 'Bulk task $index',
              status: TaskStatus.needsAction,
              dueAt: today,
              dueIsDateOnly: true,
              createdAt: now,
              updatedAt: now,
              syncStatus: TaskSyncStatus.synced,
            ),
        ],
      );
      final syncService = _DelayedPushTaskSyncService();
      final taskCreationPreferencesRepository =
          _ControllableTaskCreationPreferencesRepository(database: database);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith((ref) async => syncService),
            taskCreationPreferencesRepositoryProvider.overrideWith(
              (ref) async => taskCreationPreferencesRepository,
            ),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lists').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personal').first);
      await tester.pumpAndSettle();
      const quickAddKey = ValueKey('list-quick-add-collection-bulk');
      expect(find.byKey(quickAddKey), findsOneWidget);
      // Inside a single list the placeholder names the list (DESIGN.md).
      expect(find.text('Add to Personal…'), findsOneWidget);
      final quickAddSurface = find
          .descendant(
            of: find.byKey(quickAddKey),
            matching: find.byType(AnimatedContainer),
          )
          .first;
      final quickAddTheme = Theme.of(tester.element(quickAddSurface));
      expect(
        (tester.widget<AnimatedContainer>(quickAddSurface).decoration
                as BoxDecoration)
            .color,
        Colors.transparent,
      );
      await tester.enterText(
        find.byKey(const ValueKey('quick-add-field')),
        'Quickly added task',
      );
      await tester.pump();
      expect(
        (tester.widget<AnimatedContainer>(quickAddSurface).decoration
                as BoxDecoration)
            .color,
        quickAddTheme.colorScheme.surfaceContainerHigh,
      );
      final focusedQuickAddDecoration =
          tester.widget<AnimatedContainer>(quickAddSurface).decoration
              as BoxDecoration;
      expect(
        focusedQuickAddDecoration.borderRadius,
        BorderRadius.circular(OrlinRadii.md),
      );
      // The hairline is a straight divider outside the fill, not a border that
      // follows the fill's radius.
      expect(focusedQuickAddDecoration.border, isNull);
      final quickAddDivider = tester.widget<Divider>(
        find.descendant(
          of: find.byKey(quickAddKey),
          matching: find.byType(Divider),
        ),
      );
      expect(quickAddDivider.color, quickAddTheme.colorScheme.outlineVariant);
      expect(quickAddDivider.thickness, 1);
      // An inset divider (same indent as task rows) that clears the fill's
      // rounded bottom corners instead of touching them.
      expect(quickAddDivider.indent, kTaskRowHorizontalPadding);
      expect(quickAddDivider.endIndent, kTaskRowHorizontalPadding);
      expect(
        tester.getRect(find.byKey(const ValueKey('quick-add-divider'))).top -
            tester.getRect(quickAddSurface).bottom,
        greaterThanOrEqualTo(4),
      );
      // Aligned with the list below: the glyph sits in the checkbox column and
      // the row spans the same width as a task row.
      final firstTaskCard = find.byKey(
        const ValueKey('task-row-card-bulk-task-1'),
      );
      expect(
        tester
            .getCenter(
              find.descendant(
                of: find.byKey(quickAddKey),
                matching: find.byIcon(Symbols.add),
              ),
            )
            .dx,
        closeTo(
          tester
              .getCenter(
                find.byKey(const ValueKey('task-row-checkbox-bulk-task-1')),
              )
              .dx,
          0.5,
        ),
      );
      expect(
        tester.getRect(find.byKey(quickAddKey)).left,
        closeTo(tester.getRect(firstTaskCard).left, 0.5),
      );
      expect(
        tester.getRect(find.byKey(quickAddKey)).right,
        closeTo(tester.getRect(firstTaskCard).right, 0.5),
      );
      final focusedQuickAddIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(quickAddKey),
          matching: find.byIcon(Symbols.add),
        ),
      );
      expect(focusedQuickAddIcon.color, quickAddTheme.colorScheme.primary);
      expect(focusedQuickAddIcon.size, 18);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      for (var frame = 0; frame < 20; frame += 1) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(
          find.byKey(quickAddKey),
          findsOneWidget,
          reason:
              'Quick-add must keep the current user list mounted on frame $frame',
        );
      }
      expect(find.text('Quickly added task'), findsOneWidget);
      expect(syncService.pushCount, 1);
      syncService.completePush();
      await tester.pumpAndSettle();
      expect(find.byKey(quickAddKey), findsOneWidget);
      final quickAddField = tester.widget<TextField>(
        find.byKey(const ValueKey('quick-add-field')),
      );
      expect(quickAddField.controller?.text, isEmpty);
      expect(quickAddField.focusNode?.hasFocus, isTrue);
      final storedTasks = await taskRepository.loadTasks();
      expect(storedTasks, isA<Success<List<Task>>>());
      final storedTaskValues = (storedTasks as Success<List<Task>>).value;
      expect(storedTaskValues, hasLength(3));
      final quickTask = storedTaskValues.singleWhere(
        (task) => task.title == 'Quickly added task',
      );
      expect(quickTask.collectionId, collectionId);

      await tester.enterText(
        find.byKey(const ValueKey('quick-add-field')),
        'Discard this draft',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      final clearedQuickAddField = tester.widget<TextField>(
        find.byKey(const ValueKey('quick-add-field')),
      );
      expect(clearedQuickAddField.controller?.text, isEmpty);
      expect(clearedQuickAddField.focusNode?.hasFocus, isTrue);
      final tasksAfterEscape = await taskRepository.loadTasks();
      expect((tasksAfterEscape as Success<List<Task>>).value, hasLength(3));

      await taskRepository.updateTask(
        quickTask.copyWith(
          syncStatus: TaskSyncStatus.synced,
          lastSyncedAt: DateTime.now().toUtc(),
        ),
      );
      for (var frame = 0; frame < 10; frame += 1) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(find.byKey(quickAddKey), findsOneWidget);
      }

      await tester.longPress(
        find.byKey(const ValueKey('task-row-card-bulk-task-1')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bulk-selection-bar')), findsOneWidget);
      expect(
        tester.widget(find.byKey(const ValueKey('bulk-selection-bar'))),
        isA<KeyedSubtree>(),
      );
      expect(find.text('1 selected'), findsOneWidget);
      bool addFabVisible() {
        final wrapper = find.ancestor(
          of: find.byType(FloatingActionButton),
          matching: find.byType(Visibility),
        );
        return wrapper.evaluate().isEmpty ||
            tester.widget<Visibility>(wrapper.first).visible;
      }

      expect(addFabVisible(), isFalse, reason: 'FAB hides while selecting');
      final firstSelectedMaterial = tester.widget<Material>(
        find.byKey(const ValueKey('task-row-card-bulk-task-1')),
      );
      expect(
        (firstSelectedMaterial.shape as RoundedRectangleBorder).side,
        BorderSide.none,
      );
      expect(
        (firstSelectedMaterial.shape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(OrlinRadii.md),
      );
      final bulkColorScheme = Theme.of(
        tester.element(find.byKey(const ValueKey('task-row-card-bulk-task-1'))),
      );
      expect(
        tester
            .widget<Divider>(
              find.byKey(const ValueKey('task-row-divider-bulk-task-1')),
            )
            .color,
        bulkColorScheme.colorScheme.outlineVariant,
      );
      expect(
        tester
            .widget<Divider>(
              find.byKey(const ValueKey('task-row-divider-bulk-task-2')),
            )
            .color,
        bulkColorScheme.colorScheme.outlineVariant,
      );
      final firstSelectedRow = find.byKey(
        const ValueKey('task-row-card-bulk-task-1'),
      );
      final firstSelectedDivider = find.byKey(
        const ValueKey('task-row-divider-bulk-task-1'),
      );
      final secondRow = find.byKey(const ValueKey('task-row-card-bulk-task-2'));
      final firstSelectedRowRect = tester.getRect(firstSelectedRow);
      final firstSelectedDividerRect = tester.getRect(firstSelectedDivider);
      final secondRowRect = tester.getRect(secondRow);
      expect(
        firstSelectedRowRect.bottom,
        closeTo(firstSelectedDividerRect.top, 0.1),
      );
      expect(firstSelectedDividerRect.bottom, closeTo(secondRowRect.top, 0.1));
      _expectTrailingGlyphAligned(
        tester,
        action: find.byKey(const ValueKey('bulk-selection-more')),
        rowBox: find.byKey(const ValueKey('task-row-divider-bulk-task-1')),
      );
      final bulkCloseGlyph = find.descendant(
        of: find.byKey(const ValueKey('bulk-selection-close')),
        matching: find.byIcon(Symbols.close),
      );
      expect(
        tester.getRect(bulkCloseGlyph).left,
        closeTo(
          tester
              .getRect(
                find.byKey(const ValueKey('task-row-divider-bulk-task-1')),
              )
              .left,
          0.1,
        ),
      );
      expect(
        find.byKey(const ValueKey('task-row-selection-checkbox-bulk-task-1')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('task-row-selection-checkbox-bulk-task-2')),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      // The close glyph is onSurface; the overflow is the shared AppMenu with
      // Select all and Mark complete (nothing selected is completed yet).
      final bulkClose = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('bulk-selection-close')),
          matching: find.byIcon(Symbols.close),
        ),
      );
      expect(
        bulkClose.color,
        Theme.of(tester.element(find.byType(HomeScreen))).colorScheme.onSurface,
      );
      expect(find.byType(PopupMenuButton<String>), findsNothing);
      await tester.tap(find.byKey(const ValueKey('bulk-selection-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bulk-selection-menu')), findsOneWidget);
      expect(find.text('Select all'), findsOneWidget);
      expect(find.text('Mark complete'), findsOneWidget);
      expect(find.text('Mark incomplete'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('bulk-selection-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bulk-selection-menu')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('bulk-selection-priority')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('High'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      for (var frame = 0; frame < 20; frame += 1) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(
          find.byKey(quickAddKey),
          findsOneWidget,
          reason:
              'Bulk update must keep the current list mounted on frame $frame',
        );
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bulk-selection-bar')), findsNothing);
      expect(
        addFabVisible(),
        isTrue,
        reason: 'FAB returns when selection ends',
      );
      final prioritizedTasks = await taskRepository.loadTasks();
      final prioritizedValues = (prioritizedTasks as Success<List<Task>>).value;
      expect(
        prioritizedValues
            .where((task) => task.localId.startsWith('bulk-task-'))
            .every((task) => task.priority == 1),
        isTrue,
      );

      // Mark complete lives in the selection bar's AppMenu overflow.
      await tester.longPress(
        find.byKey(const ValueKey('task-row-card-bulk-task-1')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bulk-selection-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark complete'));
      // The completion transition runs on timers; step through it.
      for (var step = 0; step < 20; step += 1) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bulk-selection-bar')), findsNothing);
      final afterComplete = await taskRepository.loadTasks();
      expect(
        (afterComplete as Success<List<Task>>).value
            .singleWhere((task) => task.localId == 'bulk-task-1')
            .isCompleted,
        isTrue,
      );

      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-nav-tasks')));
      await tester.pumpAndSettle();
      expect(
        find.text('Defaults for how new tasks are created.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('tasks-default-list-field')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('tasks-quick-set-morning')),
        findsOneWidget,
      );
      // Settings apply as soon as they change: there is no Save button and
      // no "Saved." toast (DESIGN.md §settings — one save model).
      expect(
        find.byKey(const ValueKey('tasks-quick-set-save')),
        findsNothing,
      );
      for (final label in ['Morning', 'Afternoon', 'Evening']) {
        expect(find.byTooltip('Edit $label time'), findsOneWidget);
      }
      final morningQuickSetRow = find.byKey(
        const ValueKey('tasks-quick-set-morning'),
      );
      final morningTooltipTarget = find.byKey(
        const ValueKey('tasks-quick-set-morning-tooltip-target'),
      );
      expect(
        tester.getSize(morningTooltipTarget).width,
        lessThan(tester.getSize(morningQuickSetRow).width / 2),
      );
      expect(
        tester.getRect(morningTooltipTarget).right,
        closeTo(tester.getRect(morningQuickSetRow).right - 16, 0.1),
      );
      final morningInkWells = find.descendant(
        of: morningQuickSetRow,
        matching: find.byType(InkWell),
      );
      expect(morningInkWells, findsOneWidget);
      expect(
        tester.widget<InkWell>(morningInkWells).splashFactory,
        NoSplash.splashFactory,
      );
      await tester.tap(morningQuickSetRow);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      final timeFields = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(timeFields.at(0), '8');
      await tester.enterText(timeFields.at(1), '30');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      final storedPreferences = await taskCreationPreferencesRepository
          .loadPreferences();
      expect(
        storedPreferences.morningTime,
        const TimeOfDay(hour: 8, minute: 30),
      );
      expect(
        find.byKey(const ValueKey('settings-saved-snackbar')),
        findsNothing,
      );
      expect(
        tester
            .getSize(
              find.byKey(const ValueKey('tasks-grouping-thresholds-copy')),
            )
            .width,
        lessThanOrEqualTo(560),
      );
      final selectedTasksIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('settings-nav-tasks')),
          matching: find.byIcon(Symbols.checklist),
        ),
      );
      expect(selectedTasksIcon.fill, 1);
    },
  );

  group('design review regressions', () {
    Future<void> pumpHome(
      WidgetTester tester, {
      required double width,
      double height = 900,
      double textScale = 1,
      int taskCount = 0,
      DateTime? reminderAt,
      String? firstTaskCalendar,
      String? firstTaskNotes,
      SecureCredentialStore? credentials,
    }) async {
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final now = DateTime.now().toUtc();
      final account = CalDavAccount(
        accountId: 'account-review',
        displayName: 'Fastmail',
        serverUrl: Uri.parse('https://caldav.example.com'),
        createdAt: now,
        updatedAt: now,
      );
      await SqliteAccountRepository(database: database).saveAccount(account);
      if (taskCount > 0) {
        // With reminders, the first task has only a reminder. Other tasks
        // keep their deadline so the row treatments can be compared.
        final dueAt = DateTime.now().subtract(const Duration(hours: 1));
        await SqliteTaskRepository(database: database).saveRemoteSnapshot(
          collections: [
            TaskCollection(
              collectionId: 'collection-review',
              accountId: account.accountId,
              displayName: 'Gifts',
              collectionUrl: Uri.parse('https://caldav.example.com/gifts/'),
            ),
          ],
          tasks: [
            for (var index = 0; index < taskCount; index++)
              Task(
                localId: 'review-task-$index',
                accountId: account.accountId,
                collectionId: 'collection-review',
                uid: 'review-task-$index@example.com',
                sourceCalendarData: index == 0 ? firstTaskCalendar : null,
                title: 'Review task ${index + 1}',
                description: index == 0 ? firstTaskNotes : null,
                status: TaskStatus.needsAction,
                dueAt: index == 0 && reminderAt != null ? null : dueAt,
                reminderAt: reminderAt,
                createdAt: now,
                updatedAt: now,
                syncStatus: TaskSyncStatus.synced,
              ),
          ],
        );
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async => database),
            taskSyncServiceProvider.overrideWith(
              (ref) async => _SuccessfulTaskSyncService(),
            ),
            if (credentials != null)
              secureCredentialStoreProvider.overrideWithValue(credentials),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            themeMode: ThemeMode.dark,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: HomeScreen(account: account),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Windows keeps long task notes in place for mouse selection and copy',
      (tester) async {
        const tracking = 'AB123456789';
        const notes =
            'Your parcel has left the warehouse and is on its way. '
            'The courier will leave it at the front door if nobody is home.\n'
            'Order 1234\n'
            'Standard delivery\n'
            'One parcel\n'
            'Tracking: $tracking\n'
            'Keep this number for your records.\n';
        await pumpHome(
          tester,
          width: 1280,
          taskCount: 1,
          firstTaskNotes: notes,
        );
        await tester.tap(find.text('Review task 1'));
        await tester.pumpAndSettle();

        final field = find.widgetWithText(TextFormField, 'Notes');
        final editable = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        final controller = tester.widget<EditableText>(editable).controller;
        Offset caretAt(int offset) {
          final render = tester
              .state<EditableTextState>(editable)
              .renderEditable;
          final caret = render.getLocalRectForCaret(
            TextPosition(offset: offset),
          );
          return render.localToGlobal(caret.center);
        }

        // Use the positions from before focus, including a line beyond the
        // old six-line limit and a paragraph that wraps at the drawer width.
        final bounds = tester.getRect(field);
        final index = notes.indexOf(tracking);
        final start = caretAt(index);
        final end = caretAt(index + tracking.length);
        expect(bounds.contains(caretAt(notes.length)), isTrue);
        await tester.tapAt(start, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(controller.selection, TextSelection.collapsed(offset: index));
        expect(tester.getRect(field), bounds);
        expect(caretAt(index), start);
        expect(caretAt(index + tracking.length), end);

        await tester.pump(kDoubleTapTimeout);
        await tester.dragFrom(
          start,
          end - start,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(controller.selection.textInside(controller.text), tracking);
        Object? clipboard;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') clipboard = call.arguments;
            return null;
          },
        );
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(clipboard, {'text': tracking});

        // Copying must not save an edit or trim the original trailing newline.
        await tester.tap(
          find.byKey(const ValueKey('today-detail-drawer-close')),
        );
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeScreen)),
        );
        final repository = await container.read(taskRepositoryProvider.future);
        final task =
            (await repository.loadTasks() as Success<List<Task>>).value.single;
        expect(task.description, notes);
        expect(task.syncStatus, TaskSyncStatus.synced);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    void expectNotClippedVertically(WidgetTester tester, Finder text) {
      final paragraph = tester.renderObject<RenderParagraph>(text);
      expect(
        paragraph.size.height,
        greaterThanOrEqualTo(
          paragraph.getMinIntrinsicHeight(paragraph.size.width) - 0.01,
        ),
        reason: 'descenders are clipped when the box is shorter than the text',
      );
    }

    for (final textScale in [1.0, 1.3, 2.0]) {
      testWidgets('page header grows with ${textScale}x text instead of '
          'clipping descenders', (tester) async {
        await pumpHome(tester, width: 393, textScale: textScale);

        final title = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data == 'Today' &&
              widget.style?.fontSize == 28,
        );
        expect(title, findsOneWidget);
        expectNotClippedVertically(tester, title);

        final supporting = find.byWidgetPredicate(
          (widget) =>
              widget is Text && (widget.data?.endsWith(' tasks') ?? false),
        );
        expect(supporting, findsOneWidget);
        expectNotClippedVertically(tester, supporting);
      });
    }

    testWidgets('periodic refresh is a menu where five segments do not fit', (
      tester,
    ) async {
      await pumpHome(tester, width: 393);
      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-nav-accounts')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('periodic-refresh-menu')), findsOne);
      expect(
        find.byKey(const ValueKey('periodic-refresh-segments')),
        findsNothing,
      );
      // Labels are never scaled down to fit.
      expect(find.byType(FittedBox), findsNothing);
    });

    testWidgets('periodic refresh segments are offered only where they fit', (
      tester,
    ) async {
        await pumpHome(tester, width: 1280);
        await tester.tap(find.text('Settings').first);
        await tester.pumpAndSettle();

        final segments = find.byKey(
          const ValueKey('periodic-refresh-segments'),
        );
        expect(segments, findsOneWidget);
        // Segments are only offered where they fit: never wider than the
        // card that holds them, and never laid out with an overflow.
        expect(tester.takeException(), isNull);
        final refreshCard = find
            .ancestor(
              of: find.text('Periodic refresh'),
              matching: find.byType(Card),
            )
            .first;
        expect(
          tester.getSize(segments).width,
          lessThan(tester.getSize(refreshCard).width),
        );
        final selectedLabel = tester.widget<Text>(find.text('30 min'));
        expect(selectedLabel.style?.fontSize, anyOf(isNull, 14));
        expect(
          tester.getSize(find.text('30 min')).height,
          tester.getSize(find.text('60 min')).height,
        );
    });

    testWidgets('default reminder time is a menu where segments do not fit', (
      tester,
    ) async {
      await pumpHome(tester, width: 393);
      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-nav-notifications')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('notification-default-reminder-menu')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('notification-default-reminder-segments')),
        findsNothing,
      );
    });

    testWidgets('settings subtitles are never cut off on a phone', (
      tester,
    ) async {
      await pumpHome(tester, width: 393);
      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      for (final section in [
        'accounts',
        'appearance',
        'tasks',
        'notifications',
        'about',
      ]) {
        await tester.tap(find.byKey(ValueKey('settings-nav-$section')));
        await tester.pumpAndSettle();
        // Nothing overflows at phone width (long menu values ellipsize).
        expect(tester.takeException(), isNull, reason: section);
        // The header's supporting line is the first two-line text on the
        // page (the header sits above the cards).
        final supporting = find
            .descendant(
              of: find.byKey(const ValueKey('settings-detail-content')),
              matching: find.byWidgetPredicate(
                (widget) => widget is Text && widget.maxLines == 2,
              ),
            )
            .first;
        expect(
          tester.renderObject<RenderParagraph>(supporting).didExceedMaxLines,
          isFalse,
          reason: '$section subtitle is truncated',
        );
        await tester.tap(find.byKey(const ValueKey('settings-section-back')));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('a phone settings page keeps back reachable while scrolling', (
      tester,
    ) async {
      await pumpHome(tester, width: 393);
      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-nav-notifications')));
      await tester.pumpAndSettle();

      final back = find.byKey(const ValueKey('settings-section-back'));
      final collapsedTitle = find.byKey(
        const ValueKey('settings-section-collapsed-title'),
      );
      final appBar = find.byKey(const ValueKey('settings-section-app-bar'));
      final colorScheme = Theme.of(tester.element(back)).colorScheme;
      final backTop = tester.getTopLeft(back).dy;
      expect(collapsedTitle, findsNothing);

      await tester.drag(
        find.byKey(const ValueKey('settings-section-page')),
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();

      // The back row is pinned: same place, still tappable, and the page
      // name has moved into it (M3 large top app bar, collapsed).
      expect(tester.getTopLeft(back).dy, backTop);
      expect(back.hitTestable(), findsOneWidget);
      expect(collapsedTitle, findsOneWidget);
      expect(
        find.descendant(of: collapsedTitle, matching: find.text('Notifications')),
        findsOneWidget,
      );
      expect(
        tester.widget<ColoredBox>(appBar).color,
        colorScheme.surfaceContainer,
      );
      // M3 64dp bar: the collapsed title is centred, not sat on the bottom.
      final barRect = tester.getRect(appBar);
      expect(barRect.height, 64);
      expect(
        tester.getCenter(find.text('Notifications').first).dy,
        closeTo(barRect.center.dy, 1),
      );

      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('settings-section-index')),
        findsOneWidget,
      );
    });

    Future<void> expectPinnedRowCollapses(
      WidgetTester tester, {
      required Finder appBar,
      required Finder pinnedControl,
      required Finder collapsedTitle,
      required String title,
      required Finder scrollable,
    }) async {
      final colorScheme = Theme.of(tester.element(appBar)).colorScheme;
      final controlTop = tester.getTopLeft(pinnedControl).dy;
      expect(tester.getSize(appBar).height, 64);
      expect(collapsedTitle, findsNothing);
      expect(
        tester.widget<ColoredBox>(appBar).color,
        colorScheme.surface,
      );

      await tester.drag(scrollable, const Offset(0, -300));
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(pinnedControl).dy, controlTop);
      expect(pinnedControl.hitTestable(), findsOneWidget);
      expect(collapsedTitle, findsOneWidget);
      expect(
        find.descendant(of: collapsedTitle, matching: find.text(title)),
        findsOneWidget,
      );
      expect(
        tester.widget<ColoredBox>(appBar).color,
        colorScheme.surfaceContainer,
      );
      expect(
        tester.getCenter(collapsedTitle).dy,
        closeTo(tester.getCenter(appBar).dy, 1),
      );

      // Back at the top the large title returns and the row clears.
      await tester.drag(scrollable, const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(collapsedTitle, findsNothing);
    }

    testWidgets('phone Today pins its title row and scrolls the rest', (
      tester,
    ) async {
      await pumpHome(tester, width: 393, taskCount: 30);
      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      final settingsTitleTop = tester.getTopLeft(find.text('Settings').first).dy;
      await tester.tap(find.text('Today').last);
      await tester.pumpAndSettle();

      final appBar = find.byKey(const ValueKey('today-app-bar'));
      final title = find.descendant(of: appBar, matching: find.text('Today'));
      final options = find.byKey(const ValueKey('today-view-options-button'));
      final list = find.byKey(
        const PageStorageKey<String>('today-task-list-scroll'),
      );
      final colorScheme = Theme.of(tester.element(appBar)).colorScheme;
      // Title, sync and options share one row, and the title sits where
      // every other tab's title does.
      expect(title, findsOneWidget);
      expect(tester.getTopLeft(title).dy, settingsTitleTop);
      expect(find.descendant(of: appBar, matching: options), findsOneWidget);
      expect(
        find.descendant(
          of: appBar,
          matching: find.byKey(const ValueKey('compact-header-sync-glance')),
        ),
        findsOneWidget,
      );
      // The date line and chips scroll with the tasks.
      expect(
        find.descendant(
          of: list,
          matching: find.byKey(const ValueKey('today-collection-chip-row')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: list, matching: find.textContaining(' tasks')),
        findsOneWidget,
      );
      expect(tester.widget<ColoredBox>(appBar).color, colorScheme.surface);
      // Nothing under the title touches the bar's bottom edge.
      expect(
        tester.getRect(appBar).bottom - tester.getRect(title).bottom,
        greaterThanOrEqualTo(8),
      );

      final titleTop = tester.getTopLeft(title).dy;
      await tester.drag(list, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(title).dy, titleTop);
      expect(options.hitTestable(), findsOneWidget);
      expect(
        tester.widget<ColoredBox>(appBar).color,
        colorScheme.surfaceContainer,
      );

      await tester.drag(list, const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(tester.widget<ColoredBox>(appBar).color, colorScheme.surface);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a short list never collapses, even pulled past its end',
      (tester) async {
        await pumpHome(tester, width: 393, taskCount: 3);
        await tester.tap(find.text('Lists').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gifts').first);
        await tester.pumpAndSettle();

        final appBar = find.byKey(const ValueKey('list-detail-app-bar'));
        final collapsedTitle = find.byKey(
          const ValueKey('list-detail-collapsed-title'),
        );
        final colorScheme = Theme.of(tester.element(appBar)).colorScheme;
        // Hold the pull: iOS bounces the list past its end while dragged.
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Review task 1')),
        );
        await gesture.moveBy(const Offset(0, -200));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -100));
        await tester.pump();
        expect(collapsedTitle, findsNothing);
        expect(tester.widget<ColoredBox>(appBar).color, colorScheme.surface);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(collapsedTitle, findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
    for (final view in ['Today', 'Gifts', 'Overdue']) {
      testWidgets(
        '$view bulk selection closes detail and clears its highlight',
        (tester) async {
          await pumpHome(tester, width: 1280, taskCount: 2);
          if (view != 'Today') {
            await tester.tap(find.text('Lists').first);
            await tester.pumpAndSettle();
            // The first visit opens the Overdue smart list.
            if (view == 'Gifts') {
              await tester.tap(find.byTooltip('Back'));
              await tester.pumpAndSettle();
              await tester.tap(find.text('Gifts').first);
              await tester.pumpAndSettle();
            }
          }

          final first = find.byKey(
            const ValueKey('task-row-card-review-task-0'),
          );
          final second = find.byKey(
            const ValueKey('task-row-card-review-task-1'),
          );
          final drawer = find.byKey(const ValueKey('today-detail-drawer'));
          final selected = Theme.of(tester.element(first))
              .colorScheme
              .secondaryContainer;
          await tester.tap(first);
          await tester.pumpAndSettle();
          expect(drawer, findsOneWidget);
          expect(tester.widget<Material>(first).color, selected);

          if (view == 'Today') {
            // Right-click another row before submitting the inline title.
            await tester.tap(
              find.byKey(const ValueKey('task-detail-title-control')),
            );
            await tester.pumpAndSettle();
            await tester.enterText(
              find
                  .descendant(of: drawer, matching: find.byType(TextFormField))
                  .first,
              'Revised title',
            );
            await tester.tap(
              second,
              kind: PointerDeviceKind.mouse,
              buttons: kSecondaryMouseButton,
            );
          } else {
            await tester.longPress(second);
          }
          await tester.pumpAndSettle();
          expect(find.text('1 selected'), findsOneWidget);
          expect(drawer, findsNothing);
          expect(tester.widget<Material>(first).color, Colors.transparent);
          expect(tester.widget<Material>(second).color, selected);

          await tester.tap(find.byKey(const ValueKey('bulk-selection-close')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('bulk-selection-bar')),
            findsNothing,
          );
          expect(drawer, findsNothing);
          expect(tester.widget<Material>(first).color, Colors.transparent);
          expect(tester.widget<Material>(second).color, Colors.transparent);
          if (view == 'Today') {
            expect(
              find.descendant(of: first, matching: find.text('Revised title')),
              findsOneWidget,
            );
          }
        },
      );
    }

    testWidgets(
      'phone Today Select returns to the list with the task selected',
      (tester) async {
        await pumpHome(tester, width: 393, taskCount: 2);
        await tester.tap(find.text('Review task 2'));
        await tester.pumpAndSettle();
        final menu = find.byKey(const ValueKey('task-more-actions-button'));
        await tester.tap(menu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Select'));
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(find.text('1 selected'), findsOneWidget);
        final row = find.byKey(const ValueKey('task-row-card-review-task-1'));
        expect(
          tester.widget<Material>(row).color,
          Theme.of(tester.element(row)).colorScheme.secondaryContainer,
        );
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('bulk-selection-bar')), findsNothing);
        expect(tester.widget<Material>(row).color, Colors.transparent);
        expect(menu, findsNothing);
      },
    );

    testWidgets(
      'a standalone reminder announces its time and taps open the task',
      (tester) async {
        tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
        addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
        final today = DateTime.now();
        await pumpHome(
          tester,
          width: 393,
          taskCount: 2,
          reminderAt: DateTime(today.year, today.month, today.day, 12, 30),
        );
        final row = find.byKey(const ValueKey('task-row-card-review-task-0'));
        final bell = find.descendant(
          of: row,
          matching: find.byIcon(Symbols.notifications),
        );
        final time = find.descendant(of: row, matching: find.text('12:30'));
        // find.byTooltip cannot read a material_ui tooltip excluded from
        // semantics. The time supplies the full announcement instead.
        final tooltip = tester.widget<Tooltip>(
          find.ancestor(of: bell, matching: find.byType(Tooltip)),
        );
        expect(tooltip.message, 'Reminder');
        expect(tooltip.excludeFromSemantics, isTrue);
        expect(time, findsOneWidget);
        expect(
          Focus.of(tester.element(bell)),
          same(Focus.of(tester.element(time))),
        );
        expect(
          find.bySemanticsLabel(RegExp('Reminder, 12:30')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('task-row-card-review-task-1')),
            matching: find.byIcon(Symbols.notifications),
          ),
          findsNothing,
          reason: 'A due date takes precedence over the reminder in the row.',
        );

        await tester.tap(bell);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('task-detail-checkbox-review-task-0')),
          findsOneWidget,
        );
      },
    );

    testWidgets('phone Today selection takes over the pinned row', (
      tester,
    ) async {
      await pumpHome(tester, width: 393, taskCount: 30);

      await tester.longPress(find.text('Review task 1'));
      await tester.pumpAndSettle();

      final appBar = find.byKey(const ValueKey('today-app-bar'));
      final selectionBar = find.byKey(const ValueKey('bulk-selection-bar'));
      expect(find.descendant(of: appBar, matching: selectionBar), findsOneWidget);
      expect(
        find.descendant(of: appBar, matching: find.text('1 selected')),
        findsOneWidget,
      );
      // The selection actions replace sync in the row.
      expect(
        find.descendant(
          of: appBar,
          matching: find.byKey(const ValueKey('compact-header-sync-glance')),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('bulk-selection-close')));
      await tester.pumpAndSettle();
      expect(selectionBar, findsNothing);
    });

    testWidgets('phone Accounts puts Add account in the page, not the bar', (
      tester,
    ) async {
      await pumpHome(tester, width: 393);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      // Settings has nothing to add: no add-task FAB over its pages.
      expect(find.byType(FloatingActionButton), findsNothing);
      await tester.tap(find.byKey(const ValueKey('settings-nav-accounts')));
      await tester.pumpAndSettle();
      expect(find.byType(FloatingActionButton), findsNothing);

      // The account comes first; Periodic refresh follows Add account.
      expect(
        tester.getTopLeft(find.text('Fastmail').first).dy,
        lessThan(tester.getTopLeft(find.text('Periodic refresh')).dy),
      );
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('accounts-add-account')))
            .dy,
        lessThan(tester.getTopLeft(find.text('Periodic refresh')).dy),
      );

      final appBar = find.byKey(const ValueKey('settings-section-app-bar'));
      expect(
        find.descendant(of: appBar, matching: find.text('Add account')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('settings-detail-content')),
          matching: find.byKey(const ValueKey('accounts-add-account')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('an account shows its username and a first-line sync icon', (
      tester,
    ) async {
      final credentials = _MemoryCredentialStore();
      await credentials.write(
        accountId: 'account-review',
        kind: CredentialKind.username,
        value: 'me@example.com',
      );
      await pumpHome(
        tester,
        width: 393,
        textScale: 1.5,
        taskCount: 3,
        credentials: credentials,
      );
      await tester.tap(find.text('Settings').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings-nav-accounts')));
      await tester.pumpAndSettle();

      final usernameField = find.ancestor(
        of: find.text('me@example.com'),
        matching: find.byType(TextField),
      );
      expect(usernameField, findsOneWidget);
      final field = tester.widget<TextField>(usernameField);
      expect(field.readOnly, isTrue);
      expect(field.decoration?.labelText, 'Username');

      // The status wraps at this size; the icon sits on its first line.
      final status = find.textContaining(' task list');
      final style = tester.widget<Text>(status).style!;
      final lineHeight = 1.5 * style.fontSize! * (style.height ?? 1);
      expect(tester.getSize(status).height, greaterThan(lineHeight * 1.5));
      final icon = find.descendant(
        of: find.ancestor(of: status, matching: find.byType(Row)).first,
        matching: find.byType(Icon),
      );
      final firstLineCentre = tester.getTopLeft(status).dy + lineHeight / 2;
      expect(tester.getCenter(icon).dy, closeTo(firstLineCentre, 1));

      // The status starts under the name and runs beneath the switch, rather
      // than squeezing into the column beside it.
      final name = find
          .descendant(
            of: find.byKey(
              const ValueKey('settings-account-card-account-review'),
            ),
            matching: find.text('Fastmail'),
          )
          .first;
      final statusRow = find.ancestor(of: status, matching: find.byType(Row)).first;
      expect(
        tester.getTopLeft(statusRow).dx,
        closeTo(tester.getTopLeft(name).dx, 0.5),
      );
      final accountSwitch = find.byKey(
        const ValueKey('settings-account-sync-account-review'),
      );
      expect(
        tester.getTopLeft(statusRow).dy,
        greaterThan(tester.getBottomLeft(accountSwitch).dy),
      );
      expect(
        tester.getTopRight(status).dx,
        greaterThan(tester.getTopLeft(accountSwitch).dx),
      );
      expect(tester.takeException(), isNull);
    });

    for (final width in [393.0, 1280.0]) {
      for (final hasDuration in [false, true]) {
        testWidgets('imported start, duration $hasDuration at $width', (
          tester,
        ) async {
          final now = DateTime.now();
          final day = now.toIso8601String().substring(0, 10).replaceAll('-', '');
          final duration = hasDuration ? 'DURATION:P1D\n' : '';
          await pumpHome(
            tester,
            width: width,
            textScale: 1.3,
            taskCount: 1,
            reminderAt: now.toUtc(),
            firstTaskCalendar: 'BEGIN:VCALENDAR\nBEGIN:VTODO\n'
                'UID:review-task-0@example.com\n'
                'DTSTART;VALUE=DATE:$day\n'
                '${duration}END:VTODO\nEND:VCALENDAR',
          );
          await tester.tap(find.text('Review task 1'));
          await tester.pumpAndSettle();
          expect(find.textContaining('Starts Today'), findsOneWidget);
          if (hasDuration) {
            expect(find.text('Due (from duration)'), findsOneWidget);
            expect(find.text('Tomorrow'), findsOneWidget);
            expect(find.textContaining('replaces the duration'), findsOneWidget);
            await tester.tap(find.text('Due (from duration)'));
            await tester.pumpAndSettle();
            expect(find.text('Clear date'), findsNothing);
            await tester.tap(find.widgetWithText(FilledButton, 'Save'));
            await tester.pumpAndSettle();
            expect(find.text('Due (from duration)'), findsOneWidget);
            expect(find.text('Tomorrow'), findsOneWidget);
          } else {
            expect(find.text('Due'), findsOneWidget);
            expect(find.textContaining('replaces the duration'), findsNothing);
          }
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('task attachments stay local and readable at $width', (
        tester,
      ) async {
        await pumpHome(
          tester,
          width: width,
          textScale: 1.3,
          taskCount: 2,
          firstTaskCalendar: 'BEGIN:VCALENDAR\nBEGIN:VTODO\n'
              'UID:review-task-0@example.com\n'
              'ATTACH;FILENAME=Notes.txt;FMTTYPE=text/plain;VALUE=BINARY;'
              'ENCODING=BASE64:SGVsbG8=\n'
              'ATTACH:https://files.example.test/private?secret=123\n'
              'END:VTODO\nEND:VCALENDAR',
        );
        await tester.tap(find.text('Review task 1'));
        await tester.pumpAndSettle();
        expect(find.text('2 files'), findsOneWidget);
        final tile = find.text('Attachments');
        await tester.ensureVisible(tile);
        await tester.pumpAndSettle();
        await tester.tap(tile);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('picker-sheet')),
          width == 393 ? findsOneWidget : findsNothing,
        );
        expect(find.text('Notes.txt'), findsOneWidget);
        expect(find.text('Linked file · files.example.test'), findsOneWidget);
        expect(find.textContaining('secret'), findsNothing);
        expect(find.text('Hello'), findsNothing);
        await tester.tap(find.text('Preview text'));
        await tester.pumpAndSettle();
        expect(find.text('Hello'), findsOneWidget);
        await tester.tap(find.text('Hide preview'));
        await tester.pumpAndSettle();
        expect(find.text('Hello'), findsNothing);
        await tester.tap(find.widgetWithText(TextButton, 'Close'));
        await tester.pumpAndSettle();
        expect(find.text('Notes.txt'), findsNothing);
        expect(find.text('2 files'), findsOneWidget);
        if (width == 1280) {
          await tester.tap(find.text('Review task 2'));
          await tester.pumpAndSettle();
          expect(find.text('Attachments'), findsNothing);
        }
        expect(tester.takeException(), isNull);
      });
    }

    Future<void> openSchedule(WidgetTester tester) async {
      await tester.tap(find.text('Review task 1'));
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .ancestor(of: find.text('Due'), matching: find.byType(InkWell))
            .last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Schedule'), findsOneWidget);
    }

    Finder pickerSave() => find.descendant(
      of: find.byKey(const ValueKey('picker-actions')),
      matching: find.widgetWithText(FilledButton, 'Save'),
    );

    void expectSaveOnScreen(WidgetTester tester, Size screen) {
      expect(pickerSave().hitTestable(), findsOneWidget);
      final save = tester.getRect(pickerSave());
      expect(save.top, greaterThanOrEqualTo(0));
      expect(save.bottom, lessThanOrEqualTo(screen.height));
    }

    testWidgets('a phone picker keeps Save pinned while its content scrolls', (
      tester,
    ) async {
      await pumpHome(tester, width: 393, height: 852, taskCount: 1);
      await openSchedule(tester);
      expect(find.byKey(const ValueKey('picker-sheet')), findsOneWidget);

      // Taller than the sheet: Save is on screen anyway, with a divider
      // marking the content still below.
      expectSaveOnScreen(tester, const Size(393, 852));
      expect(
        find.byKey(const ValueKey('picker-actions-divider')),
        findsOneWidget,
      );
      final saveTop = tester.getTopLeft(pickerSave()).dy;

      await tester.drag(
        find.byKey(const ValueKey('picker-content-scroll')),
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();
      expect(find.text('Evening').hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(pickerSave()).dy, saveTop);
      expect(find.byKey(const ValueKey('picker-actions-divider')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a landscape phone picker fits and scrolls inside its dialog', (
      tester,
    ) async {
      await pumpHome(tester, width: 852, height: 393, taskCount: 1);
      await openSchedule(tester);
      expect(find.byType(Dialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      expectSaveOnScreen(tester, const Size(852, 393));
      // The dialog is wide enough for the time column beside the calendar.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('time-box-hour'))).dx,
        greaterThan(
          tester.getTopRight(find.byKey(const ValueKey('schedule-day-7'))).dx,
        ),
      );
      // Nothing paints past the dialog's surface.
      final dialog = tester.getRect(
        find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first,
      );
      expect(tester.getRect(pickerSave()).bottom, lessThan(dialog.bottom));
    });

    testWidgets('a picker opened before rotating still fits after it', (
      tester,
    ) async {
      await pumpHome(tester, width: 852, height: 393, taskCount: 1);
      await openSchedule(tester);
      expect(find.byType(Dialog), findsOneWidget);

      tester.view.physicalSize = const Size(393, 852);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expectSaveOnScreen(tester, const Size(393, 852));
      // The narrower dialog stacks the time controls under the calendar.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('time-box-hour'))).dy,
        greaterThan(
          tester.getBottomLeft(find.byKey(const ValueKey('schedule-day-28'))).dy,
        ),
      );

      tester.view.physicalSize = const Size(852, 393);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expectSaveOnScreen(tester, const Size(852, 393));
    });

    testWidgets('phone task rows line up with the title and the actions', (
      tester,
    ) async {
      await pumpHome(tester, width: 393, taskCount: 2);
      final appBar = find.byKey(const ValueKey('today-app-bar'));
      final title = find.descendant(of: appBar, matching: find.text('Today'));
      final options = find.descendant(
        of: appBar,
        matching: find.byIcon(Symbols.more_vert),
      );
      final titleLeft = tester.getTopLeft(title).dx;

      // The checkbox's drawn box, the section header and the drawn divider
      // line all start on the title's keyline.
      final box = find.byKey(
        const ValueKey('task-row-checkbox-visual-review-task-0'),
      );
      expect(tester.getTopLeft(box).dx, closeTo(titleLeft, 0.1));
      expect(
        tester.getTopLeft(find.textContaining('OVERDUE')).dx,
        closeTo(titleLeft, 0.1),
      );
      final divider = tester.widget<Divider>(
        find.byKey(const ValueKey('task-row-divider-review-task-0')),
      );
      final dividerBox = tester.getRect(
        find.byKey(const ValueKey('task-row-divider-review-task-0')),
      );
      expect(dividerBox.left + divider.indent!, closeTo(titleLeft, 0.1));
      // ...and the line ends where the ⋮ glyph's box does, on the margin.
      expect(
        dividerBox.right - divider.endIndent!,
        closeTo(
          tester.getRect(options).right + kHeaderTrailingGlyphInset,
          0.1,
        ),
      );
      // The list dot stays centred under the ⋮ glyph.
      final dot = find.byKey(
        const ValueKey('task-row-identity-dot-review-task-0'),
      );
      expect(
        tester.getCenter(dot).dx,
        closeTo(tester.getCenter(options).dx, 2),
      );
      // The checkbox keeps its full 48dp target inside the row.
      final card = find.byKey(const ValueKey('task-row-card-review-task-0'));
      expect(
        tester.getRect(box).left - _taskRowCheckboxSlackForTest,
        greaterThanOrEqualTo(tester.getRect(card).left),
      );
      expect(tester.takeException(), isNull);
    });

    for (final list in ['Gifts', 'Overdue']) {
      testWidgets(
        'phone bulk Delete refreshes $list and keeps the other task',
        (tester) async {
          await pumpHome(tester, width: 393, taskCount: 2);
          await tester.tap(find.text('Lists').first);
          await tester.pumpAndSettle();
          await tester.tap(find.text(list).first);
          await tester.pumpAndSettle();
          await tester.longPress(find.text('Review task 1'));
          await tester.pumpAndSettle();
          expect(find.text('1 selected'), findsOneWidget);
          expect(find.byTooltip('Add task'), findsNothing);
          await tester.tap(find.byKey(const ValueKey('bulk-selection-more')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete'));
          await tester.pumpAndSettle();
          expect(find.text('Delete task?'), findsOneWidget);
          expect(find.textContaining('whole series'), findsNothing);
          await tester.tap(find.widgetWithText(FilledButton, 'Delete task'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('bulk-selection-bar')),
            findsNothing,
          );
          expect(find.text('Review task 1'), findsNothing);
          expect(find.text('Review task 2'), findsOneWidget);
          expect(find.byTooltip('Add task'), findsOneWidget);
        },
      );
    }

    testWidgets('a phone list page adds a task to that list', (tester) async {
      await pumpHome(tester, width: 393, taskCount: 1);
      await tester.tap(find.text('Lists').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gifts').first);
      await tester.pumpAndSettle();

      // The pushed page covers the home FAB, so it has its own.
      final fab = find.byKey(const ValueKey('list-detail-add-task'));
      expect(fab.hitTestable(), findsOneWidget);
      await tester.tap(fab);
      await tester.pumpAndSettle();

      final sheet = find.byKey(const ValueKey('picker-sheet'));
      expect(
        find.descendant(of: sheet, matching: find.text('New task')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Gifts')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a phone list page keeps back pinned while scrolling', (
      tester,
    ) async {
      await pumpHome(tester, width: 393, taskCount: 30);
      await tester.tap(find.text('Lists').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gifts').first);
      await tester.pumpAndSettle();

      final appBar = find.byKey(const ValueKey('list-detail-app-bar'));
      final back = find.descendant(
        of: appBar,
        matching: find.byTooltip('Back'),
      );
      expect(back, findsOneWidget);
      // The bar spans the screen; the pane supplies its own margins.
      expect(tester.getSize(appBar).width, 393);

      await expectPinnedRowCollapses(
        tester,
        appBar: appBar,
        pinnedControl: back,
        collapsedTitle: find.byKey(
          const ValueKey('list-detail-collapsed-title'),
        ),
        title: 'Gifts',
        scrollable: find.byKey(
          const PageStorageKey<String>('list-detail-scroll-collection-review'),
        ),
      );

      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(appBar, findsNothing);
    });
  });
}

class _ControllableTaskCreationPreferencesRepository
    extends TaskCreationPreferencesRepository {
  _ControllableTaskCreationPreferencesRepository({required super.database});

  Completer<void>? _pausedSave;

  void pauseNextSave() {
    _pausedSave = Completer<void>();
  }

  void completePausedSave() {
    _pausedSave?.complete();
  }

  @override
  Future<void> savePreferences(TaskCreationPreferences preferences) async {
    final pausedSave = _pausedSave;
    if (pausedSave != null) {
      await pausedSave.future;
      _pausedSave = null;
    }
    await super.savePreferences(preferences);
  }
}

class _StartupSnapshotSyncService extends _SuccessfulTaskSyncService {
  _StartupSnapshotSyncService(this.collection, this.now);

  final TaskCollection collection;
  final DateTime now;
  final finish = Completer<void>();
  late TaskRepository repository;
  var started = false;

  @override
  Future<Result<TaskSyncSummary>> syncAccount(
    CalDavAccount account, {
    bool userInitiated = true,
  }) async {
    final repositoryAtStart = repository;
    started = true;
    await finish.future;
    final result = await repositoryAtStart.saveRemoteSnapshot(
      collections: [collection],
      tasks: [
        Task(
          localId: 'task-1',
          accountId: account.accountId,
          collectionId: collection.collectionId,
          uid: 'task-1@example.com',
          title: 'Fetched during startup',
          status: TaskStatus.needsAction,
          dueAt: now.subtract(const Duration(minutes: 1)),
          createdAt: now,
          updatedAt: now,
          syncStatus: TaskSyncStatus.synced,
        ),
      ],
    );
    return switch (result) {
      Success() => const Success(
        TaskSyncSummary(pushedChanges: 0, refreshedLists: 1, refreshedTasks: 1),
      ),
      Failure(:final error) => Failure(error),
    };
  }
}

class _SuccessfulTaskSyncService extends TaskSyncService {
  _SuccessfulTaskSyncService()
    : super(
        taskRepository: _UnusedTaskRepository(),
        calDavService: _UnusedCalDavService(),
        credentialStore: const _UnusedCredentialStore(),
      );

  var syncCount = 0;
  var pushCount = 0;

  @override
  Future<Result<TaskSyncSummary>> syncAccount(
    CalDavAccount account, {
    bool userInitiated = true,
  }) async {
    syncCount += 1;
    return const Success(
      TaskSyncSummary(pushedChanges: 1, refreshedLists: 1, refreshedTasks: 1),
    );
  }

  @override
  Future<Result<TaskSyncSummary>> pushAccountChanges(
    CalDavAccount account,
  ) async {
    pushCount += 1;
    return const Success(
      TaskSyncSummary(pushedChanges: 1, refreshedLists: 0, refreshedTasks: 0),
    );
  }
}

class _BlockedWriteSyncService extends _SuccessfulTaskSyncService {
  _BlockedWriteSyncService({required this.storageBlocked});

  final bool storageBlocked;
  final requests = <bool>[];
  Completer<void>? delay;

  @override
  Future<Result<TaskSyncSummary>> syncAccount(
    CalDavAccount account, {
    bool userInitiated = true,
  }) async {
    requests.add(userInitiated);
    await delay?.future;
    return Success(
      TaskSyncSummary(
        pushedChanges: 0,
        refreshedLists: 0,
        refreshedTasks: 0,
        storageBlockedCount: storageBlocked ? 1 : 0,
      ),
    );
  }
}

/// A sync that reports one list as removed from the server.
class _RemovedListSyncService extends _SuccessfulTaskSyncService {
  _RemovedListSyncService(this.removed);

  final List<RemovedTaskList> removed;

  @override
  Future<Result<TaskSyncSummary>> syncAccount(
    CalDavAccount account, {
    bool userInitiated = true,
  }) async {
    syncCount += 1;
    if (account.accountId != removed.first.collection.accountId) {
      if (syncCount > 2) {
        return const Success(
          TaskSyncSummary(pushedChanges: 0, refreshedLists: 1, refreshedTasks: 1),
        );
      }
      return const Failure(
        AppError(
          code: AppErrorCode.serverUnavailable,
          message: 'The CalDAV request timed out (HTTP 408).',
        ),
      );
    }
    return Success(
      TaskSyncSummary(
        pushedChanges: 0,
        refreshedLists: 0,
        refreshedTasks: 0,
        removedLists: removed,
      ),
    );
  }
}

class _DelayedPushTaskSyncService extends _SuccessfulTaskSyncService {
  final Completer<Result<TaskSyncSummary>> _pushCompleter = Completer();

  @override
  Future<Result<TaskSyncSummary>> pushAccountChanges(CalDavAccount account) {
    pushCount += 1;
    return _pushCompleter.future;
  }

  void completePush() {
    if (_pushCompleter.isCompleted) return;
    _pushCompleter.complete(
      const Success(
        TaskSyncSummary(pushedChanges: 1, refreshedLists: 0, refreshedTasks: 0),
      ),
    );
  }
}

class _CompletionTrackingTaskSyncService extends _SuccessfulTaskSyncService {
  @override
  Future<Result<TaskSyncSummary>> pushAccountChanges(
    CalDavAccount account,
  ) async {
    pushCount += 1;
    return const Success(
      TaskSyncSummary(pushedChanges: 1, refreshedLists: 0, refreshedTasks: 0),
    );
  }
}

class _DelayedTaskSyncService extends TaskSyncService {
  _DelayedTaskSyncService(this.completer)
    : super(
        taskRepository: _UnusedTaskRepository(),
        calDavService: _UnusedCalDavService(),
        credentialStore: const _UnusedCredentialStore(),
      );

  final Completer<void> completer;

  @override
  Future<Result<TaskSyncSummary>> syncAccount(
    CalDavAccount account, {
    bool userInitiated = true,
  }) async {
    await completer.future;
    return const Success(
      TaskSyncSummary(pushedChanges: 0, refreshedLists: 0, refreshedTasks: 0),
    );
  }
}

class _ReconnectCalDavService implements CalDavDiscoveryService {
  _ReconnectCalDavService({Result<CalDavDiscoveryResult>? validationResult})
    : validationResult =
          validationResult ??
          Success(
            CalDavDiscoveryResult(
              serverUrl: Uri.parse('https://caldav.example.com'),
              principalUrl: Uri.parse('https://caldav.example.com/principal/'),
              homeSetUrl: Uri.parse('https://caldav.example.com/home/'),
            ),
          );

  final Result<CalDavDiscoveryResult> validationResult;
  final validations = <({Uri serverUrl, String username, String password})>[];

  Never _unused() => throw UnimplementedError('Unused test dependency.');

  @override
  Future<Result<CalDavDiscoveryResult>> validateAccount({
    required Uri serverUrl,
    required String username,
    required String password,
  }) async {
    validations.add((
      serverUrl: serverUrl,
      username: username,
      password: password,
    ));
    return validationResult;
  }

  @override
  Future<Result<CalDavTaskCollectionDiscoveryResult>> discoverTaskCollections({
    required String accountId,
    required Uri serverUrl,
    required Uri? principalUrl,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<List<Task>>> loadTasks({
    required Uri serverUrl,
    required String accountId,
    required List<TaskCollection> collections,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<Task>> createTask({
    required Uri serverUrl,
    required Task task,
    required TaskCollection collection,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<Task>> updateTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<void>> deleteTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<TaskCollection>> updateTaskCollection({
    required Uri serverUrl,
    required TaskCollection collection,
    required String username,
    required String password,
  }) => _unused();
}

class _WarningTaskSyncService extends TaskSyncService {
  _WarningTaskSyncService()
    : super(
        taskRepository: _UnusedTaskRepository(),
        calDavService: _UnusedCalDavService(),
        credentialStore: const _UnusedCredentialStore(),
      );

  @override
  Future<Result<TaskSyncSummary>> syncAccount(
    CalDavAccount account, {
    bool userInitiated = true,
  }) async {
    return const Success(
      TaskSyncSummary(
        pushedChanges: 0,
        refreshedLists: 1,
        refreshedTasks: 1,
        warnings: [
          TaskSyncWarning(
            action: TaskSyncStatus.pendingUpdate,
            uid: 'conflict-task@example.com',
            localId: 'task-1',
            collectionId: 'collection-1',
            taskTitle: 'Conflict task',
            message: 'Server changed first.',
          ),
        ],
      ),
    );
  }
}

class _FailureTaskSyncService extends TaskSyncService {
  _FailureTaskSyncService()
    : super(
        taskRepository: _UnusedTaskRepository(),
        calDavService: _UnusedCalDavService(),
        credentialStore: const _UnusedCredentialStore(),
      );

  @override
  Future<Result<TaskSyncSummary>> syncAccount(
    CalDavAccount account, {
    bool userInitiated = true,
  }) async {
    return const Failure(
      AppError(code: AppErrorCode.unknown, message: 'HTTP 408 was returned.'),
    );
  }
}

class _UnusedTaskRepository implements TaskRepository {
  Never _unused() => throw UnimplementedError('Unused test dependency.');

  @override
  Stream<List<Task>> watchTasks() => _unused();

  @override
  Future<Result<List<Task>>> loadTasks() => _unused();

  @override
  Future<Result<List<Task>>> loadPendingSyncTasks() => _unused();

  @override
  Future<Result<List<TaskCollection>>> loadPendingSyncCollections() =>
      _unused();

  @override
  Future<Result<List<TaskCollection>>> loadTaskCollections(String accountId) =>
      _unused();

  @override
  Future<Result<TaskSnapshotResult>> saveRemoteSnapshot({
    required List<TaskCollection> collections,
    required List<Task> tasks,
  }) => _unused();

  @override
  Future<Result<void>> applyCollectionSyncStatus(
    TaskCollection submitted,
    TaskCollectionMetadataSyncStatus status,
  ) => _unused();

  @override
  Future<Result<TaskCollection>> saveTaskCollection(
    TaskCollection collection,
  ) => _unused();

  @override
  Future<Result<Task>> createTask(Task task) => _unused();

  @override
  Future<Result<Task>> applyUploadedTask({
    required Task submitted,
    required Task uploaded,
  }) => _unused();

  @override
  Future<Result<Task>> resolveTaskConflict(
    Task task, {
    required bool keepLocal,
  }) => _unused();

  @override
  Future<Result<Task>> updateTask(Task task) => _unused();

  @override
  Future<Result<void>> deleteTask(String localId) => _unused();

  @override
  Future<Result<void>> removeTask(String localId, {Task? expected}) =>
      _unused();
}

class _UnusedCalDavService implements CalDavDiscoveryService {
  Never _unused() => throw UnimplementedError('Unused test dependency.');

  @override
  Future<Result<CalDavDiscoveryResult>> validateAccount({
    required Uri serverUrl,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<CalDavTaskCollectionDiscoveryResult>> discoverTaskCollections({
    required String accountId,
    required Uri serverUrl,
    required Uri? principalUrl,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<List<Task>>> loadTasks({
    required Uri serverUrl,
    required String accountId,
    required List<TaskCollection> collections,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<Task>> createTask({
    required Uri serverUrl,
    required Task task,
    required TaskCollection collection,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<Task>> updateTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<void>> deleteTask({
    required Uri serverUrl,
    required Task task,
    required String username,
    required String password,
  }) => _unused();

  @override
  Future<Result<TaskCollection>> updateTaskCollection({
    required Uri serverUrl,
    required TaskCollection collection,
    required String username,
    required String password,
  }) => _unused();
}

class _MemoryCredentialStore implements SecureCredentialStore {
  final values = <String, String>{};

  @override
  Future<Result<void>> write({
    required String accountId,
    required CredentialKind kind,
    required String value,
  }) async {
    values['$accountId:${kind.name}'] = value;
    return const Success(null);
  }

  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) async {
    return Success(values['$accountId:${kind.name}']);
  }

  @override
  Future<Result<void>> deleteAccountCredentials(String accountId) async {
    values.removeWhere((key, _) => key.startsWith('$accountId:'));
    return const Success(null);
  }
}

class _UnusedCredentialStore implements SecureCredentialStore {
  const _UnusedCredentialStore();

  Never _unused() => throw UnimplementedError('Unused test dependency.');

  @override
  Future<Result<void>> write({
    required String accountId,
    required CredentialKind kind,
    required String value,
  }) => _unused();

  @override
  Future<Result<String?>> read({
    required String accountId,
    required CredentialKind kind,
  }) => _unused();

  @override
  Future<Result<void>> deleteAccountCredentials(String accountId) => _unused();
}

class _RecordingNotificationGateway implements TaskNotificationGateway {
  int prepareRequests = 0;
  int permissionRequests = 0;
  bool permissionGranted = true;
  final scheduledRequests = <TaskNotificationRequest>[];
  final scheduleVerifyPending = <bool>[];
  final overdueSummaryNotifications = <TaskOverdueSummaryNotification>[];
  final cancelledIds = <int>[];
  int cancelAllPendingRequests = 0;
  int testNotifications = 0;

  @override
  Future<Result<void>> prepareForReminders() async {
    prepareRequests += 1;
    return const Success(null);
  }

  @override
  Future<Result<void>> requestPermissionIfNeeded() async {
    permissionRequests += 1;
    if (!permissionGranted) {
      return const Failure(
        AppError(
          code: AppErrorCode.validationFailed,
          message: 'Notifications are disabled for orlin. Enable access in system settings.',
        ),
      );
    }
    return const Success(null);
  }

  @override
  Future<Result<void>> schedule(
    TaskNotificationRequest request, {
    bool verifyPending = true,
  }) async {
    scheduledRequests.add(request);
    scheduleVerifyPending.add(verifyPending);
    return const Success(null);
  }

  @override
  Future<Result<void>> showOverdueSummaryNotification(
    TaskOverdueSummaryNotification notification,
  ) async {
    overdueSummaryNotifications.add(notification);
    return const Success(null);
  }

  @override
  Future<Result<void>> showTestNotification() async {
    testNotifications += 1;
    return const Success(null);
  }

  @override
  Future<Result<void>> cancel(int id) async {
    cancelledIds.add(id);
    return const Success(null);
  }

  @override
  Future<Result<void>> cancelAllPending() async {
    cancelAllPendingRequests += 1;
    return const Success(null);
  }
}

class _FixedClock implements Clock {
  const _FixedClock(this.value);

  final DateTime value;

  @override
  DateTime now() => value;
}

/// Header action buttons keep a 40dp layer but get M3's 48dp tap target on touch
/// platforms (the tests run as Android): the target overhangs the content margin
/// by 4dp while the glyph stays on it.
double _headerTargetOverhang() => switch (defaultTargetPlatform) {
  TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.fuchsia => 4,
  _ => 0,
};

void _expectTrailingGlyphAligned(
  WidgetTester tester, {
  required Finder action,
  required Finder rowBox,
  double rowBleed = 0,
}) {
  final glyph = find.descendant(
    of: action,
    matching: find.byIcon(Symbols.more_vert),
  );
  expect(glyph, findsOneWidget);
  expect(
    tester.getRect(glyph).right + kHeaderTrailingGlyphInset,
    closeTo(tester.getRect(rowBox).right - rowBleed, 0.1),
  );
  // The hover/press circle is concentric with the glyph, not lopsided around it.
  final button = find.ancestor(of: glyph, matching: find.byType(IconButton));
  expect(
    tester.getRect(button.first).center.dx,
    closeTo(tester.getRect(glyph).center.dx, 0.1),
  );
}

/// Opens the reminder picker's dropdown and chooses the option labelled [label].
Future<void> _chooseReminderOption(WidgetTester tester, String label) async {
  await tester.tap(find.byType(DropdownMenu<int>));
  await tester.pumpAndSettle();
  // The menu opens scrolled to the current choice; bring the one we want into view.
  await tester.ensureVisible(find.text(label).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

class _FixedAppVersionSource implements AppVersionSource {
  const _FixedAppVersionSource(this.version);

  final String? version;

  @override
  Future<String?> loadVersion() async => version;
}

/// The empty part of the checkbox's 48dp target on each side of its 18dp box.
const double _taskRowCheckboxSlackForTest = (48 - 18) / 2;
