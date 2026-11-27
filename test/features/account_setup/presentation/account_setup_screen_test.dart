import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:orlin_tasks/app/settings/notification_preferences.dart';
import 'package:orlin_tasks/app/theme/app_theme.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/time/clock.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_controller.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_state.dart';
import 'package:orlin_tasks/features/account_setup/application/local_dev_caldav_prefill.dart';
import 'package:orlin_tasks/features/account_setup/presentation/account_setup_screen.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

void main() {
  Future<void> pumpScreen(
    WidgetTester tester, {
    bool isFirstRun = false,
    Size? size,
  }) async {
    if (size != null) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: AccountSetupScreen(isFirstRun: isFirstRun),
        ),
      ),
    );
  }

  testWidgets('requires an https CalDAV server URL', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Server URL'),
      'http://example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email or username'),
      'demo',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'secret',
    );
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await tester.pump();

    expect(find.text('Use an HTTPS CalDAV server URL.'), findsOneWidget);
  });

  testWidgets('prefills the account name with Default on first run', (
    tester,
  ) async {
    await pumpScreen(tester, isFirstRun: true);

    expect(find.widgetWithText(TextFormField, 'Default'), findsOneWidget);
    expect(
      find.widgetWithText(TextFormField, 'Display name (optional)'),
      findsOneWidget,
    );
  });

  testWidgets('uses the M3 filled field treatment for account inputs', (
    tester,
  ) async {
    await pumpScreen(tester);

    final inputDecorator = tester.widget<InputDecorator>(
      find.byType(InputDecorator).first,
    );
    final decoration = inputDecorator.decoration;
    final enabledBorder = decoration.enabledBorder! as UnderlineInputBorder;
    final focusedBorder = decoration.focusedBorder! as UnderlineInputBorder;

    expect(decoration.filled, isTrue);
    expect(
      decoration.fillColor,
      equals(OrlinTheme.dark.colorScheme.surfaceContainerHighest),
    );
    expect(enabledBorder.borderRadius.topLeft, const Radius.circular(4));
    expect(enabledBorder.borderRadius.bottomLeft, Radius.zero);
    expect(
      enabledBorder.borderSide.color,
      OrlinTheme.dark.colorScheme.onSurfaceVariant,
    );
    expect(focusedBorder.borderSide.color, OrlinTheme.dark.colorScheme.primary);
    expect(focusedBorder.borderSide.width, 2);
  });

  testWidgets('uses bare role-tinted step glyphs on first run', (tester) async {
    await pumpScreen(tester, isFirstRun: true);

    final colorScheme = OrlinTheme.dark.colorScheme;
    for (final key in const [Key('account-setup-caldav-symbol-block')]) {
      final glyph = find.byKey(key);
      expect(glyph, findsOneWidget);
      // No filled tile behind a settings-group glyph (DESIGN.md).
      expect(
        find.descendant(of: glyph, matching: find.byType(DecoratedBox)),
        findsNothing,
      );
      final icon = tester.widget<Icon>(
        find.descendant(of: glyph, matching: find.byType(Icon)),
      );
      expect(icon.color, colorScheme.primary);
    }
  });

  testWidgets('uses the filled connect button styling', (tester) async {
    await pumpScreen(tester);

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Connect'),
    );
    final element = tester.element(
      find.widgetWithText(FilledButton, 'Connect'),
    );
    final style = button.style ?? Theme.of(element).filledButtonTheme.style!;

    expect(
      style.backgroundColor?.resolve({}),
      OrlinTheme.dark.colorScheme.primary,
    );
    expect(
      style.foregroundColor?.resolve({}),
      OrlinTheme.dark.colorScheme.onPrimary,
    );
    expect(style.minimumSize?.resolve({}), const Size(0, 40));
    expect(style.shape?.resolve({}), isA<StadiumBorder>());
  });

  testWidgets('top-anchors first-run content on tall narrow windows', (
    tester,
  ) async {
    await pumpScreen(tester, isFirstRun: true, size: const Size(700, 1000));

    await tester.pumpAndSettle();

    final titleTop = tester.getTopLeft(find.text('Connect your account')).dy;
    expect(titleTop, greaterThanOrEqualTo(88));
    expect(titleTop, lessThan(130));
    expect(find.byKey(const Key('account-setup-scroll-view')), findsOneWidget);
  });

  testWidgets('top-anchors first-run content on tall wide windows', (
    tester,
  ) async {
    await pumpScreen(tester, isFirstRun: true, size: const Size(1700, 1300));

    await tester.pumpAndSettle();

    final titleTop = tester.getTopLeft(find.text('Connect your account')).dy;
    expect(titleTop, greaterThanOrEqualTo(96));
    expect(titleTop, lessThan(140));
    expect(find.byKey(const Key('account-setup-scroll-view')), findsOneWidget);
  });

  testWidgets('top-anchors additional account content on tall narrow windows', (
    tester,
  ) async {
    await pumpScreen(tester, size: const Size(700, 1000));

    await tester.pumpAndSettle();

    final contentTop = tester
        .getTopLeft(find.byKey(const Key('account-setup-content')))
        .dy;
    expect(contentTop, greaterThanOrEqualTo(88));
    expect(contentTop, lessThan(130));
    expect(find.byKey(const Key('account-setup-scroll-view')), findsOneWidget);
  });

  testWidgets('first run asks only for the server, not periodic refresh', (
    tester,
  ) async {
    // Refresh keeps its 30 min default and lives in Settings → Accounts; the
    // first screen is one thing at a time.
    await pumpScreen(tester, isFirstRun: true, size: const Size(520, 900));

    await tester.pumpAndSettle();

    expect(find.text('Periodic refresh'), findsNothing);
    expect(find.byType(SegmentedButton<Object>), findsNothing);
    expect(find.text('Add a CalDAV server'), findsOneWidget);
  });

  testWidgets('describes where data lives without mentioning the cache', (
    tester,
  ) async {
    await pumpScreen(tester, isFirstRun: true);

    expect(find.textContaining('Your data stays on your server.'), findsOne);
    expect(find.textContaining('stored locally'), findsNothing);
  });

  testWidgets('password helper wraps instead of truncating', (tester) async {
    await pumpScreen(tester, isFirstRun: true, size: const Size(393, 852));

    final passwordField = tester.widget<TextField>(
      find.descendant(
        of: find.widgetWithText(TextFormField, 'Password'),
        matching: find.byType(TextField),
      ),
    );
    expect(passwordField.decoration!.helperMaxLines, greaterThan(1));
  });

  testWidgets('groups credentials for the platform password manager', (
    tester,
  ) async {
    await pumpScreen(tester, isFirstRun: true);

    for (final label in ['Server URL', 'Email or username', 'Password']) {
      expect(
        find.ancestor(
          of: find.widgetWithText(TextFormField, label),
          matching: find.byType(AutofillGroup),
        ),
        findsOneWidget,
        reason: '$label must be inside the AutofillGroup',
      );
    }
  });

  testWidgets(
    'local dev prefill waits until after first build to update state',
    (tester) async {
      const prefill = LocalDevCalDavPrefill(
        serverUrl: 'https://caldav.example.com/',
        username: 'dev@example.com',
        password: 'app-password',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) async {
              final database = AppDatabase.inMemory();
              ref.onDispose(database.close);
              return database;
            }),
            localDevCalDavPrefillProvider.overrideWithValue(prefill),
          ],
          child: MaterialApp(
            theme: OrlinTheme.light,
            darkTheme: OrlinTheme.dark,
            themeMode: ThemeMode.dark,
            home: const AccountSetupScreen(isFirstRun: true),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.widgetWithText(TextFormField, prefill.serverUrl),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextFormField, prefill.username),
        findsOneWidget,
      );

      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(AccountSetupScreen)),
      );
      final state = container.read(accountSetupControllerProvider);

      expect(state.serverUrl, prefill.serverUrl);
      expect(state.username, prefill.username);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('caps the account setup panel width on larger windows', (
    tester,
  ) async {
    await pumpScreen(tester, isFirstRun: true, size: const Size(900, 800));

    await tester.pumpAndSettle();

    final panelSize = tester.getSize(
      find.byKey(const Key('account-setup-panel')).last,
    );
    expect(panelSize.width, lessThanOrEqualTo(520));
    expect(panelSize.width, greaterThanOrEqualTo(519));
  });

  testWidgets('shows the success state message when setup completes', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          accountSetupControllerProvider.overrideWith(
            () => _TestAccountSetupController(
              AccountSetupState(
                status: AccountSetupStatus.connected,
                successMessage: accountSetupSuccessMessage,
                taskCollections: [
                  TaskCollection(
                    collectionId: 'personal',
                    accountId: 'account-1',
                    displayName: 'Personal',
                    collectionUrl: Uri.parse(
                      'https://caldav.example.com/personal/',
                    ),
                  ),
                ],
                tasks: [
                  Task(
                    localId: 'task-1',
                    accountId: 'account-1',
                    collectionId: 'personal',
                    uid: 'task-1@example.com',
                    title: 'Preview task',
                    status: TaskStatus.needsAction,
                    createdAt: DateTime.utc(2026, 6, 24),
                    updatedAt: DateTime.utc(2026, 6, 24),
                    syncStatus: TaskSyncStatus.synced,
                  ),
                ],
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          darkTheme: OrlinTheme.dark,
          themeMode: ThemeMode.dark,
          home: const AccountSetupScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text(accountSetupSuccessMessage), findsOneWidget);
  });

  testWidgets('first run shows the connected account then reminders', (
    tester,
  ) async {
    var completed = false;
    final gateway = _RecordingNotificationGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          accountSetupControllerProvider.overrideWith(
            () => _TestAccountSetupController(
              const AccountSetupState(
                status: AccountSetupStatus.connected,
                successMessage: accountSetupSuccessMessage,
              ),
            ),
          ),
          taskNotificationServiceProvider.overrideWithValue(
            TaskNotificationService(
              gateway: gateway,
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
          themeMode: ThemeMode.dark,
          home: AccountSetupScreen(
            isFirstRun: true,
            onCancel: () {},
            onConnected: () {
              completed = true;
            },
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Task reminders'), findsOneWidget);
    expect(find.text('Periodic refresh'), findsNothing);
    expect(find.text('Account connected'), findsOneWidget);
    expect(find.text('Connect your account'), findsNothing);

    // Once connected, the way on is Continue; back would strand the saved
    // account behind onboarding.
    expect(find.byTooltip('Back'), findsNothing);

    // The account reads like its Settings row: teal identity tile, one status
    // line, no button-shaped "Connected" pill.
    final colorScheme = OrlinTheme.dark.colorScheme;
    final connectedCard = find.byKey(const Key('account-setup-connected-card'));
    expect(connectedCard, findsOneWidget);
    expect(
      tester
          .widget<Card>(
            find.descendant(of: connectedCard, matching: find.byType(Card)),
          )
          .color,
      colorScheme.surfaceContainer,
    );
    expect(
      find.descendant(
        of: connectedCard,
        matching: find.byIcon(Symbols.account_circle),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: connectedCard,
        matching: find.textContaining('Connected'),
      ),
      findsOneWidget,
    );

    // Continue finishes the page; it is not part of the reminders card.
    expect(
      find.ancestor(
        of: find.widgetWithText(FilledButton, 'Continue'),
        matching: find.byType(Card),
      ),
      findsNothing,
    );
    final remindersTitle = tester.widget<Text>(find.text('Task reminders'));
    expect(remindersTitle.style?.fontSize, 22);
    expect(find.text('Task lists'), findsNothing);
    expect(find.text('Tasks'), findsNothing);
    expect(find.text('Preview task'), findsNothing);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AccountSetupScreen)),
    );
    expect(
      container
          .read(notificationPreferencesControllerProvider)
          .requireValue
          .remindersEnabled,
      isFalse,
    );
    expect(gateway.permissionRequests, 0);
    expect(completed, isTrue);
  });

  testWidgets('first run requests notification permission before continuing', (
    tester,
  ) async {
    var completed = false;
    final gateway = _RecordingNotificationGateway(
      permissionResult: const Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not initialise notifications.',
        ),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
          accountSetupControllerProvider.overrideWith(
            () => _TestAccountSetupController(
              const AccountSetupState(
                status: AccountSetupStatus.connected,
                successMessage: accountSetupSuccessMessage,
              ),
            ),
          ),
          taskNotificationServiceProvider.overrideWithValue(
            TaskNotificationService(
              gateway: gateway,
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
          themeMode: ThemeMode.dark,
          home: AccountSetupScreen(
            isFirstRun: true,
            onConnected: () {
              completed = true;
            },
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.text('Task reminders'));
    await tester.pumpAndSettle();

    expect(gateway.permissionRequests, 1);
    expect(completed, isFalse);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AccountSetupScreen)),
    );
    expect(
      container
          .read(notificationPreferencesControllerProvider)
          .requireValue
          .remindersEnabled,
      isFalse,
    );
    expect(
      find.textContaining('Notification permission could not be requested'),
      findsOneWidget,
    );
  });
}

class _TestAccountSetupController extends AccountSetupController {
  _TestAccountSetupController(this._initialState);

  final AccountSetupState _initialState;

  @override
  AccountSetupState build() => _initialState;
}

class _RecordingNotificationGateway implements TaskNotificationGateway {
  _RecordingNotificationGateway({this.permissionResult = const Success(null)});

  final Result<void> permissionResult;
  int permissionRequests = 0;

  @override
  Future<Result<void>> prepareForReminders() async {
    return const Success(null);
  }

  @override
  Future<Result<void>> requestPermissionIfNeeded() async {
    permissionRequests += 1;
    return permissionResult;
  }

  @override
  Future<Result<void>> schedule(
    TaskNotificationRequest request, {
    bool verifyPending = true,
  }) async {
    return const Success(null);
  }

  @override
  Future<Result<void>> showOverdueSummaryNotification(
    TaskOverdueSummaryNotification notification,
  ) async {
    return const Success(null);
  }

  @override
  Future<Result<void>> showTestNotification() async {
    return const Success(null);
  }

  @override
  Future<Result<void>> cancel(int id) async {
    return const Success(null);
  }

  @override
  Future<Result<void>> cancelAllPending() async {
    return const Success(null);
  }
}
