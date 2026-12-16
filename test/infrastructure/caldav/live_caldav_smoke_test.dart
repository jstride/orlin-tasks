import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';

import '../../support/live_caldav_credentials.dart';

void main() {
  final credentials = LiveCalDavCredentials.tryLoad();
  final runLiveTests = Platform.environment['ORLIN_RUN_LIVE_CALDAV'] == 'true';

  test(
    'live CalDAV server validates discovers task lists and loads tasks',
    () async {
      final client = http.Client();
      addTearDown(client.close);
      final service = HttpCalDavDiscoveryService(client: client);
      final live = credentials!;

      final validation = await service.validateAccount(
        serverUrl: live.serverUrl,
        username: live.username,
        password: live.password,
      );
      expect(validation, isA<Success<CalDavDiscoveryResult>>());

      final discovery = (validation as Success<CalDavDiscoveryResult>).value;
      final collectionsResult = await service.discoverTaskCollections(
        accountId: live.accountId,
        serverUrl: discovery.serverUrl,
        principalUrl: discovery.principalUrl,
        username: live.username,
        password: live.password,
      );
      expect(
        collectionsResult,
        isA<Success<CalDavTaskCollectionDiscoveryResult>>(),
      );

      final collections =
          (collectionsResult as Success<CalDavTaskCollectionDiscoveryResult>)
              .value
              .collections;
      expect(collections, isNotEmpty);

      final tasksResult = await service.loadTasks(
        serverUrl: discovery.serverUrl,
        accountId: live.accountId,
        collections: collections,
        username: live.username,
        password: live.password,
      );
      expect(tasksResult, isA<Success<List<Task>>>());
    },
    skip: credentials == null || !runLiveTests
        ? 'Create ${LiveCalDavCredentials.defaultPath} and set '
              'ORLIN_RUN_LIVE_CALDAV=true to run live CalDAV tests.'
        : false,
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
