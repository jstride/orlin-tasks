import 'dart:async';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class FlutterLocalTaskNotificationGateway
    implements TaskNotificationGateway, PendingNotificationReader {
  FlutterLocalTaskNotificationGateway({
    FlutterLocalNotificationsPlugin? plugin,
    this.onActivation,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const taskReminderChannelId = 'task_reminders';
  static const taskReminderChannelName = 'Task reminders';
  static const taskReminderChannelDescription =
      'Reminders for upcoming orlin tasks.';
  static const windowsAppUserModelId = 'Orlin.OrlinTasks';
  static const windowsActivationGuid = '9c7f3e0a-55be-4db2-a67a-9e70bb4af76d';
  static const _pluginTimeout = Duration(seconds: 5);
  static final _log = appLogger('notifications');

  // flutter_local_notifications_windows 4.0.1 passes epoch seconds as a
  // signed C int. A later instant wraps into the past and can abort the
  // process inside WinRT before Dart can catch an error.
  static final _windowsScheduleBefore = DateTime.fromMillisecondsSinceEpoch(
    0x80000000 * Duration.millisecondsPerSecond,
    isUtc: true,
  );

  static DateTime? get scheduleBefore =>
      defaultTargetPlatform == TargetPlatform.windows
      ? _windowsScheduleBefore
      : null;

  final FlutterLocalNotificationsPlugin _plugin;
  final ValueChanged<String>? onActivation;
  final Map<int, Timer> _windowsAuditTimers = {};

  Future<Result<void>>? _initialization;
  Future<Result<void>>? _permissionRequest;
  bool get _isApple =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;

  Failure<void> _appleFailure(String stage, Object error) {
    // Exception messages can contain external data. Log only safe diagnostics.
    final code = error is PlatformException ? ' code=${error.code}' : '';
    _log.warning(
      'Apple notification $stage failed type=${error.runtimeType}$code',
    );
    return Failure(
      AppError(
        code: AppErrorCode.unknown,
        message: stage == 'initialization'
            ? 'Could not initialise notifications.'
            : 'Could not request notification permission. Please try again.',
        cause: error,
      ),
    );
  }

  @override
  Future<Result<void>> prepareForReminders() async {
    final initialized = await _ensureInitialized();
    if (initialized case Failure(:final error)) {
      return Failure(error);
    }
    if (defaultTargetPlatform == TargetPlatform.windows) {
      _log.info('Windows notification registration prepared');
    }
    return const Success(null);
  }

  @override
  Future<Map<int, String>> pendingPayloads() async {
    final pending = await _plugin.pendingNotificationRequests().timeout(
      _pluginTimeout,
    );
    return {for (final item in pending) item.id: ?item.payload};
  }

  @override
  Future<Result<void>> requestPermissionIfNeeded() {
    return _permissionRequest ??= _requestPermission().whenComplete(() {
      _permissionRequest = null;
    });
  }

  Future<Result<void>> _requestPermission() async {
    final initialized = await _ensureInitialized();
    if (initialized case Failure(:final error)) {
      return Failure(error);
    }
    try {
      final granted = switch (defaultTargetPlatform) {
        TargetPlatform.android =>
          await _plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.requestNotificationsPermission()
              .timeout(_pluginTimeout),
        TargetPlatform.iOS =>
          await _plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              // The native prompt waits for a human response, with no deadline.
              ?.requestPermissions(alert: true, badge: false, sound: true),
        TargetPlatform.macOS =>
          await _plugin
              .resolvePlatformSpecificImplementation<
                MacOSFlutterLocalNotificationsPlugin
              >()
              // The native prompt waits for a human response, with no deadline.
              ?.requestPermissions(alert: true, badge: false, sound: true),
        _ => true,
      };
      if (_isApple && granted == null) {
        return _appleFailure('permission', StateError('No permission result'));
      }
      if (granted == false) {
        return const Failure(
          AppError(
            code: AppErrorCode.validationFailed,
            message: 'Notifications are disabled for orlin. Enable access in system settings.',
          ),
        );
      }
      return const Success(null);
    } on MissingPluginException catch (error) {
      return _isApple
          ? _appleFailure('permission', error)
          : const Success(null);
    } on TimeoutException catch (error) {
      return _isApple
          ? _appleFailure('permission', error)
          : const Success(null);
    } on Object catch (error) {
      if (_isApple) {
        return _appleFailure('permission', error);
      }
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not request notification permission.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> schedule(
    TaskNotificationRequest request, {
    bool verifyPending = true,
  }) async {
    // Defend direct calls too, before replacing any existing schedule.
    final limit = scheduleBefore;
    if (limit != null && !request.scheduledAt.isBefore(limit)) {
      return const Failure(
        AppError(
          code: AppErrorCode.validationFailed,
          message: 'This reminder is too far in the future for Windows.',
        ),
      );
    }
    final initialized = await _ensureInitialized();
    if (initialized case Failure(:final error)) {
      return Failure(error);
    }

    try {
      final windowsReplacement = await _replaceExistingWindowsSchedule(
        request.id,
      );
      if (windowsReplacement case Failure(:final error)) {
        return Failure(error);
      }
      await _plugin
          .zonedSchedule(
            id: request.id,
            title: request.title,
            body: request.body,
            scheduledDate: tz.TZDateTime.from(request.scheduledAt, tz.UTC),
            notificationDetails: NotificationDetails(
              android: const AndroidNotificationDetails(
                taskReminderChannelId,
                taskReminderChannelName,
                channelDescription: taskReminderChannelDescription,
                category: AndroidNotificationCategory.reminder,
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
              ),
              iOS: const DarwinNotificationDetails(
                presentAlert: true,
                presentSound: true,
              ),
              macOS: const DarwinNotificationDetails(
                presentAlert: true,
                presentSound: true,
              ),
              windows: _windowsNotificationDetails(),
            ),
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            payload: request.payload,
          )
          .timeout(_pluginTimeout);
      if (verifyPending) {
        final windowsVerification = await _verifyWindowsPendingSchedule(
          request,
        );
        if (windowsVerification case Failure(:final error)) {
          return Failure(error);
        }
      }
      _scheduleWindowsDeliveryAudit(request);
      return const Success(null);
    } on MissingPluginException {
      return const Success(null);
    } on TimeoutException {
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not schedule the reminder.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> showTestNotification() async {
    final initialized = await _ensureInitialized();
    if (initialized case Failure(:final error)) {
      return Failure(error);
    }

    try {
      await _plugin
          .show(
            id: 1,
            title: 'orlin tasks',
            body: 'Test notification',
            notificationDetails: NotificationDetails(
              android: const AndroidNotificationDetails(
                taskReminderChannelId,
                taskReminderChannelName,
                channelDescription: taskReminderChannelDescription,
                category: AndroidNotificationCategory.reminder,
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
              ),
              iOS: const DarwinNotificationDetails(
                presentAlert: true,
                presentSound: true,
              ),
              macOS: const DarwinNotificationDetails(
                presentAlert: true,
                presentSound: true,
              ),
              windows: _windowsNotificationDetails(),
            ),
            payload: 'settings:test-notification',
          )
          .timeout(_pluginTimeout);
      _log.info('Immediate test notification shown');
      return const Success(null);
    } on MissingPluginException {
      return const Success(null);
    } on TimeoutException {
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not send the test notification.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> showOverdueSummaryNotification(
    TaskOverdueSummaryNotification notification,
  ) async {
    final initialized = await _ensureInitialized();
    if (initialized case Failure(:final error)) {
      return Failure(error);
    }

    try {
      await _plugin
          .show(
            id: notification.id,
            title: notification.title,
            body: notification.body,
            notificationDetails: NotificationDetails(
              android: const AndroidNotificationDetails(
                taskReminderChannelId,
                taskReminderChannelName,
                channelDescription: taskReminderChannelDescription,
                category: AndroidNotificationCategory.reminder,
                importance: Importance.defaultImportance,
                priority: Priority.defaultPriority,
              ),
              iOS: const DarwinNotificationDetails(
                presentAlert: true,
                presentSound: true,
              ),
              macOS: const DarwinNotificationDetails(
                presentAlert: true,
                presentSound: true,
              ),
              windows: _windowsNotificationDetails(),
            ),
            payload: notification.payload,
          )
          .timeout(_pluginTimeout);
      _log.info('Overdue summary notification shown');
      return const Success(null);
    } on MissingPluginException {
      return const Success(null);
    } on TimeoutException {
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not show overdue task summary.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> cancel(int id) async {
    final initialized = await _ensureInitialized();
    if (initialized case Failure(:final error)) {
      return Failure(error);
    }

    try {
      _windowsAuditTimers.remove(id)?.cancel();
      await _plugin.cancel(id: id).timeout(_pluginTimeout);
      return const Success(null);
    } on MissingPluginException {
      return const Success(null);
    } on TimeoutException {
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not cancel the reminder.',
          cause: error,
        ),
      );
    }
  }

  @override
  Future<Result<void>> cancelAllPending() async {
    final initialized = await _ensureInitialized();
    if (initialized case Failure(:final error)) {
      return Failure(error);
    }

    try {
      for (final timer in _windowsAuditTimers.values) {
        timer.cancel();
      }
      _windowsAuditTimers.clear();

      final windowsCancellation = await _cancelWindowsPendingNotifications();
      if (windowsCancellation case Failure(:final error)) {
        return Failure(error);
      }

      await _plugin.cancelAll().timeout(_pluginTimeout);
      return const Success(null);
    } on MissingPluginException {
      return const Success(null);
    } on TimeoutException {
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not cancel scheduled reminders.',
          cause: error,
        ),
      );
    }
  }

  void _scheduleWindowsDeliveryAudit(TaskNotificationRequest request) {
    if (defaultTargetPlatform != TargetPlatform.windows) {
      return;
    }

    _windowsAuditTimers.remove(request.id)?.cancel();
    final auditAt = request.scheduledAt.toUtc().add(
      const Duration(seconds: 15),
    );
    final delay = auditAt.difference(DateTime.now().toUtc());
    if (delay <= Duration.zero) {
      return;
    }

    _windowsAuditTimers[request.id] = Timer(delay, () async {
      _windowsAuditTimers.remove(request.id);
      await _auditWindowsDelivery(request);
    });
  }

  Future<void> _auditWindowsDelivery(TaskNotificationRequest request) async {
    final windowsPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          FlutterLocalNotificationsWindows
        >();
    if (windowsPlugin == null) {
      _log.warning(
        'Windows notification delivery audit unavailable '
        'notificationId=${request.id} reason=plugin-unavailable',
      );
      return;
    }

    try {
      final pending = await windowsPlugin.pendingNotificationRequests().timeout(
        _pluginTimeout,
      );
      final stillPending = pending.any((pending) => pending.id == request.id);
      if (stillPending) {
        _log.warning(
          'Windows notification still pending after fire time '
          'notificationId=${request.id} '
          'at=${request.scheduledAt.toIso8601String()} '
          'pendingCount=${pending.length}',
        );
        return;
      }
      _log.info(
        'Windows notification no longer pending after fire time '
        'notificationId=${request.id} '
        'at=${request.scheduledAt.toIso8601String()} '
        'pendingCount=${pending.length}',
      );
    } on Object catch (error) {
      _log.warning(
        'Windows notification delivery audit failed '
        'notificationId=${request.id}',
        error,
      );
    }
  }

  Future<Result<void>> _replaceExistingWindowsSchedule(
    int notificationId,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.windows) {
      return const Success(null);
    }

    final windowsPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          FlutterLocalNotificationsWindows
        >();
    if (windowsPlugin == null) {
      return const Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not prepare the reminder schedule.',
        ),
      );
    }

    try {
      final pending = await windowsPlugin.pendingNotificationRequests().timeout(
        _pluginTimeout,
      );
      final existingCount = pending
          .where((request) => request.id == notificationId)
          .length;
      for (var index = 0; index < existingCount; index += 1) {
        await windowsPlugin.cancel(id: notificationId).timeout(_pluginTimeout);
      }
      if (existingCount > 0) {
        _log.info(
          'Windows pending notification replaced '
          'notificationId=$notificationId removed=$existingCount',
        );
      }
      return const Success(null);
    } on MissingPluginException {
      return const Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not prepare the reminder schedule.',
        ),
      );
    } on TimeoutException {
      return const Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Timed out preparing the reminder schedule.',
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not prepare the reminder schedule.',
          cause: error,
        ),
      );
    }
  }

  Future<Result<void>> _cancelWindowsPendingNotifications() async {
    if (defaultTargetPlatform != TargetPlatform.windows) {
      return const Success(null);
    }

    final windowsPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          FlutterLocalNotificationsWindows
        >();
    if (windowsPlugin == null) {
      return const Success(null);
    }

    try {
      final pending = await windowsPlugin.pendingNotificationRequests().timeout(
        _pluginTimeout,
      );
      for (final request in pending) {
        await windowsPlugin.cancel(id: request.id).timeout(_pluginTimeout);
      }
      if (pending.isNotEmpty) {
        _log.info(
          'Windows pending notifications cancelled count=${pending.length}',
        );
      }
      return const Success(null);
    } on MissingPluginException {
      return const Success(null);
    } on TimeoutException {
      return const Success(null);
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not cancel scheduled reminders.',
          cause: error,
        ),
      );
    }
  }

  Future<Result<void>> _verifyWindowsPendingSchedule(
    TaskNotificationRequest request,
  ) async {
    if (defaultTargetPlatform != TargetPlatform.windows) {
      return const Success(null);
    }

    if (request.scheduledAt.difference(DateTime.now().toUtc()) <
        const Duration(seconds: 10)) {
      _log.info(
        'Windows pending notification verification skipped '
        'notificationId=${request.id} reason=near-fire-time',
      );
      return const Success(null);
    }

    final windowsPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          FlutterLocalNotificationsWindows
        >();
    if (windowsPlugin == null) {
      return const Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not verify the reminder schedule.',
        ),
      );
    }

    try {
      final pending = await windowsPlugin.pendingNotificationRequests().timeout(
        _pluginTimeout,
      );
      final pendingIds = pending.map((request) => request.id).toSet();
      if (!pendingIds.contains(request.id)) {
        _log.warning(
          'Windows pending notification missing '
          'notificationId=${request.id} pendingCount=${pending.length}',
        );
        return const Failure(
          AppError(
            code: AppErrorCode.unknown,
            message: 'The system did not keep the scheduled reminder.',
          ),
        );
      }
      _log.info(
        'Windows pending notification verified '
        'notificationId=${request.id} pendingCount=${pending.length}',
      );
      return const Success(null);
    } on MissingPluginException {
      return const Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not verify the reminder schedule.',
        ),
      );
    } on TimeoutException {
      return const Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Timed out verifying the reminder schedule.',
        ),
      );
    } on Object catch (error) {
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not verify the reminder schedule.',
          cause: error,
        ),
      );
    }
  }

  Future<Result<void>> _ensureInitialized() async {
    final existing = _initialization;
    if (existing != null) {
      final result = await existing;
      if (result is Success<void>) {
        return result;
      }
      _initialization = null;
    }

    final initialization = _initialize();
    _initialization = initialization;
    final result = await initialization;
    if (result is Failure<void>) {
      _initialization = null;
    }
    return result;
  }

  Future<Result<void>> _initialize() async {
    if (kIsWeb) {
      return const Success(null);
    }

    try {
      tz_data.initializeTimeZones();
      final initialized = await _plugin
          .initialize(
            settings: InitializationSettings(
              android: const AndroidInitializationSettings('ic_launcher'),
              iOS: const DarwinInitializationSettings(
                requestAlertPermission: false,
                requestSoundPermission: false,
                requestBadgePermission: false,
              ),
              macOS: const DarwinInitializationSettings(
                requestAlertPermission: false,
                requestSoundPermission: false,
                requestBadgePermission: false,
              ),
              windows: WindowsInitializationSettings(
                appName: 'orlin tasks',
                appUserModelId: windowsAppUserModelId,
                guid: windowsActivationGuid,
                iconPath: _windowsNotificationIconPath(),
              ),
            ),
            onDidReceiveNotificationResponse: (response) {
              final payload = response.payload;
              if (payload != null && payload.isNotEmpty) {
                onActivation?.call(payload);
              }
            },
          )
          .timeout(_pluginTimeout);
      // On Apple, initialize returns the authorization result: false is
      // expected when all permission requests above are deliberately disabled.
      if (_isApple && initialized == null) {
        return _appleFailure(
          'initialization',
          StateError('No initialization result'),
        );
      }
      if (!_isApple && initialized == false) {
        return const Failure(
          AppError(
            code: AppErrorCode.unknown,
            message: 'Could not initialise notifications.',
          ),
        );
      }

      final launchDetails = await _plugin
          .getNotificationAppLaunchDetails()
          .timeout(_pluginTimeout);
      final payload = launchDetails?.notificationResponse?.payload;
      if (payload != null && payload.isNotEmpty) {
        onActivation?.call(payload);
      }
      _log.info('Notification gateway initialized');
      return const Success(null);
    } on MissingPluginException catch (error) {
      return _isApple
          ? _appleFailure('initialization', error)
          : const Success(null);
    } on TimeoutException catch (error) {
      return _isApple
          ? _appleFailure('initialization', error)
          : const Success(null);
    } on Object catch (error) {
      if (_isApple) {
        return _appleFailure('initialization', error);
      }
      return Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Could not initialise notifications.',
          cause: error,
        ),
      );
    }
  }

  String? _windowsNotificationIconPath() {
    if (defaultTargetPlatform != TargetPlatform.windows) {
      return null;
    }
    final executablePath = io.Platform.resolvedExecutable;
    final separatorIndex = executablePath.lastIndexOf(r'\');
    if (separatorIndex < 0) {
      return executablePath;
    }
    return '${executablePath.substring(0, separatorIndex)}\\app_icon.ico';
  }

  WindowsNotificationDetails _windowsNotificationDetails() {
    return WindowsNotificationDetails(
      audio: WindowsNotificationAudio.preset(
        sound: WindowsNotificationSound.reminder,
      ),
      duration: WindowsNotificationDuration.long,
      images: [
        WindowsImage(
          _windowsToastLogoUri(),
          altText: 'orlin tasks',
          placement: WindowsImagePlacement.appLogoOverride,
          crop: WindowsImageCrop.circle,
        ),
      ],
    );
  }

  Uri _windowsToastLogoUri() {
    final executablePath = io.Platform.resolvedExecutable;
    final separatorIndex = executablePath.lastIndexOf(r'\');
    if (separatorIndex < 0) {
      return WindowsImage.getAssetUri('assets/branding/orlin-icon.png');
    }
    return Uri.file(
      '${executablePath.substring(0, separatorIndex)}'
      r'\data\flutter_assets\assets\branding\orlin-icon.png',
      windows: true,
    );
  }
}
