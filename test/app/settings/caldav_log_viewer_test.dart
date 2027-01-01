import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:orlin_tasks/app/startup/startup_content.dart';
import 'package:orlin_tasks/app/theme/app_theme.dart';
import 'package:orlin_tasks/core/app_info/app_version.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/local_database/app_database.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

void main() {
  testWidgets('About shows and copies redacted CalDAV write refusals', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final logs = AppLogStore(printToConsole: false);
    final previousLevel = Logger.root.level;
    final previousHierarchy = hierarchicalLoggingEnabled;
    configureAppLogging(logs);
    addTearDown(() {
      logs.dispose();
      Logger.root.level = previousLevel;
      hierarchicalLoggingEnabled = previousHierarchy;
    });

    final now = DateTime.utc(2026, 12, 29);
    final account = CalDavAccount(
      accountId: 'private-account',
      displayName: 'private-name',
      serverUrl: Uri.parse('https://private-host.test/'),
      createdAt: now,
      updatedAt: now,
    );
    final task = Task(
      localId: 'private-id',
      accountId: account.accountId,
      collectionId: 'private-list',
      remoteUri: account.serverUrl.resolve('private-path/private-task.ics'),
      uid: 'private-uid',
      etag: '"private-tag"',
      title: 'private-edit',
      sourceCalendarData:
          'BEGIN:VCALENDAR\r\nBEGIN:VTODO\r\nUID:private-uid\r\n'
          'SUMMARY:private-original\r\nEND:VTODO\r\nEND:VCALENDAR\r\n',
      status: TaskStatus.needsAction,
      syncStatus: TaskSyncStatus.pendingUpdate,
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appLogStoreProvider.overrideWithValue(logs),
          appLoggingInitializerProvider.overrideWith((ref) async {}),
          appVersionProvider.overrideWith((ref) async => null),
          appDatabaseProvider.overrideWith((ref) async {
            final database = AppDatabase.inMemory();
            ref.onDispose(database.close);
            return database;
          }),
        ],
        child: MaterialApp(
          theme: OrlinTheme.light,
          home: HomeScreen(account: account),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // A read-only server may return 403 or hide the refusal behind 404.
    // In the latter case the client checks the original resource with GET.
    const username = 'private-login';
    const password = 'private-password';
    final credentials = base64Encode(utf8.encode('$username:$password'));
    for (final status in [403, 404]) {
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            task.sourceCalendarData!,
            200,
            headers: {'etag': task.etag!},
          );
        }
        return http.Response('private-server-message', status);
      });
      addTearDown(client.close);
      final service = HttpCalDavDiscoveryService(client: client);
      await service.updateTask(
        serverUrl: account.serverUrl,
        task: task,
        username: username,
        password: password,
      );
      await service.deleteTask(
        serverUrl: account.serverUrl,
        task: task,
        username: username,
        password: password,
      );
    }
    // Exercise the log store's fallback if a caller supplies sensitive text.
    appLogger('caldav').warning(
      'Authorization: Basic $credentials',
      const FormatException('private-error'),
      StackTrace.fromString('private-stack'),
    );

    await tester.tap(find.text('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View logs'));
    await tester.pumpAndSettle();
    final viewer = find.descendant(
      of: find.widgetWithText(AlertDialog, 'App logs'),
      matching: find.byType(SelectableText),
    );
    final shown = tester.widget<SelectableText>(viewer).data!;
    final requests = RegExp(r'(PUT|DELETE|GET) status=(\d+) duration=\d+ms')
        .allMatches(shown);
    expect(requests.map((match) => match.groups([1, 2]).join(' ')), [
      'PUT 403',
      'DELETE 403',
      'PUT 404',
      'GET 200',
      'DELETE 404',
      'GET 200',
    ]);
    expect(shown, contains('<redacted> error=FormatException'));
    expect(shown, isNot(contains('private-')));
    expect(shown, isNot(contains(credentials)));

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    Object? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') clipboard = call.arguments;
        return null;
      },
    );
    await tester.tap(find.text('Copy logs'));
    await tester.pumpAndSettle();
    expect(clipboard, {'text': shown});
    expect(find.text('Logs copied.'), findsOneWidget);
  });
}
