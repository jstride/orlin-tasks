import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:orlin_tasks/app/settings/date_time_preferences.dart';
import 'package:orlin_tasks/app/settings/notification_preferences.dart';
import 'package:orlin_tasks/app/settings/sync_preferences.dart';
import 'package:orlin_tasks/app/theme/app_theme.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_controller.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_state.dart';
import 'package:orlin_tasks/features/account_setup/application/local_dev_caldav_prefill.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';

class AccountSetupScreen extends ConsumerStatefulWidget {
  const AccountSetupScreen({
    this.onConnected,
    this.onCancel,
    this.isFirstRun = false,
    super.key,
  });

  final VoidCallback? onConnected;
  final VoidCallback? onCancel;
  final bool isFirstRun;

  @override
  ConsumerState<AccountSetupScreen> createState() => _AccountSetupScreenState();
}

class _AccountSetupScreenState extends ConsumerState<AccountSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _displayNameController;
  late final TextEditingController _serverUrlController;
  late final TextEditingController _usernameController;
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _isRequestingNotificationPermission = false;
  String? _notificationPermissionMessage;

  @override
  void initState() {
    super.initState();
    final state = ref.read(accountSetupControllerProvider);
    _displayNameController = TextEditingController(text: state.displayName);
    _serverUrlController = TextEditingController(text: state.serverUrl);
    _usernameController = TextEditingController(text: state.username);

    final prefill = ref.read(localDevCalDavPrefillProvider);
    if (widget.isFirstRun && prefill != null) {
      _serverUrlController.text = prefill.serverUrl;
      _usernameController.text = prefill.username;
      _passwordController.text = prefill.password;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }

        ref
            .read(accountSetupControllerProvider.notifier)
            .applyLocalDevPrefill(
              serverUrl: prefill.serverUrl,
              username: prefill.username,
            );
      });
    }
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    _serverUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountSetupControllerProvider);
    final controller = ref.read(accountSetupControllerProvider.notifier);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isFormEnabled =
        !state.isSubmitting && state.status != AccountSetupStatus.connected;
    final syncPreferences =
        ref.watch(syncPreferencesControllerProvider).value ??
        const SyncPreferences();
    final notificationPreferences =
        ref.watch(notificationPreferencesControllerProvider).value ??
        const NotificationPreferences();
    final collectionNames = {
      for (final collection in state.taskCollections)
        collection.collectionId: collection.displayName,
    };

    ref.listen(accountSetupControllerProvider, (previous, next) {
      if (previous?.status != AccountSetupStatus.connected &&
          next.status == AccountSetupStatus.connected) {
        if (!widget.isFirstRun) {
          widget.onConnected?.call();
        }
      }
    });

    final title = widget.isFirstRun ? 'Connect your account' : 'Accounts';

    return Scaffold(
      appBar: AppBar(
        title: widget.isFirstRun ? null : const Text('Accounts'),
        leading: widget.onCancel == null
            ? null
            : IconButton(
                tooltip: 'Back',
                icon: const Icon(Symbols.arrow_back),
                onPressed: widget.onCancel,
              ),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final contentPadding = _contentPadding(constraints);
            final isTopAnchored = _isTopAnchoredLayout(constraints);
            final minContentHeight = math.max(
              0.0,
              constraints.maxHeight - contentPadding.vertical,
            );

            return SingleChildScrollView(
              key: const Key('account-setup-scroll-view'),
              padding: contentPadding,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: isTopAnchored ? 0.0 : minContentHeight,
                ),
                child: Align(
                  alignment: isTopAnchored
                      ? Alignment.topCenter
                      : Alignment.center,
                  child: ConstrainedBox(
                    key: const Key('account-setup-content'),
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: textTheme.headlineMedium),
                        const SizedBox(height: 8),
                        Text(
                          'Connect any CalDAV server to sync your tasks and '
                          'lists. All data is stored locally and securely.',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 28),
                        if (state.status == AccountSetupStatus.connected) ...[
                          _ConnectedAccountCard(state: state),
                          const SizedBox(height: 20),
                        ],
                        if (widget.isFirstRun &&
                            state.status == AccountSetupStatus.connected) ...[
                          _FirstRunNotificationsPanel(
                            remindersEnabled:
                                notificationPreferences.remindersEnabled,
                            isRequestingPermission:
                                _isRequestingNotificationPermission,
                            permissionMessage: _notificationPermissionMessage,
                            onRemindersEnabledChanged:
                                _setFirstRunRemindersEnabled,
                            onContinue: _finishFirstRun,
                          ),
                        ],
                        if (widget.isFirstRun &&
                            state.status != AccountSetupStatus.connected) ...[
                          _FirstRunRefreshPanel(
                            refreshInterval: syncPreferences.refreshInterval,
                            onRefreshIntervalChanged: (interval) {
                              ref
                                  .read(
                                    syncPreferencesControllerProvider.notifier,
                                  )
                                  .setRefreshInterval(interval);
                            },
                          ),
                          const SizedBox(height: 20),
                        ],
                        if (!(widget.isFirstRun &&
                            state.status == AccountSetupStatus.connected))
                          _AccountSetupPanel(
                            child: Form(
                              key: _formKey,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const _StepGlyph(
                                        key: Key(
                                          'account-setup-caldav-symbol-block',
                                        ),
                                        symbol: Symbols.link,
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              widget.isFirstRun
                                                  ? 'Add a CalDAV server'
                                                  : 'Add CalDAV account',
                                              style: textTheme.titleLarge,
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              'Use the server URL from your provider.',
                                              style: textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 24),
                                  TextFormField(
                                    controller: _serverUrlController,
                                    autocorrect: false,
                                    autofillHints: const [AutofillHints.url],
                                    keyboardType: TextInputType.url,
                                    textInputAction: TextInputAction.next,
                                    decoration: _fieldDecoration(
                                      context,
                                      labelText: 'Server URL',
                                      hintText: 'https://example.com/caldav',
                                    ),
                                    enabled: isFormEnabled,
                                    onChanged: controller.serverUrlChanged,
                                  ),
                                  const SizedBox(height: 16),
                                  TextFormField(
                                    controller: _usernameController,
                                    autocorrect: false,
                                    autofillHints: const [
                                      AutofillHints.username,
                                    ],
                                    textInputAction: TextInputAction.next,
                                    decoration: _fieldDecoration(
                                      context,
                                      labelText: 'Email or username',
                                    ),
                                    enabled: isFormEnabled,
                                    onChanged: controller.usernameChanged,
                                  ),
                                  const SizedBox(height: 16),
                                  TextFormField(
                                    controller: _passwordController,
                                    autocorrect: false,
                                    autofillHints: const [
                                      AutofillHints.password,
                                    ],
                                    obscureText: _obscurePassword,
                                    textInputAction: TextInputAction.next,
                                    decoration: _fieldDecoration(
                                      context,
                                      labelText: 'Password',
                                      helperText: 'Use an app-specific password if your provider requires one.',
                                      suffixIcon: IconButton(
                                        tooltip: _obscurePassword
                                            ? 'Show password'
                                            : 'Hide password',
                                        icon: Icon(
                                          _obscurePassword
                                              ? Symbols.visibility
                                              : Symbols.visibility_off,
                                          weight: 400,
                                          opticalSize: 24,
                                        ),
                                        onPressed: isFormEnabled
                                            ? () {
                                                setState(() {
                                                  _obscurePassword =
                                                      !_obscurePassword;
                                                });
                                              }
                                            : null,
                                      ),
                                    ),
                                    enabled: isFormEnabled,
                                  ),
                                  const SizedBox(height: 16),
                                  TextFormField(
                                    controller: _displayNameController,
                                    autocorrect: false,
                                    autofillHints: const [AutofillHints.name],
                                    textInputAction: TextInputAction.done,
                                    decoration: _fieldDecoration(
                                      context,
                                      labelText: 'Display name (optional)',
                                    ),
                                    enabled: isFormEnabled,
                                    onChanged: controller.displayNameChanged,
                                    onFieldSubmitted: (_) =>
                                        _submit(state, controller),
                                  ),
                                  if (state.errorMessage != null) ...[
                                    const SizedBox(height: 16),
                                    _StatusMessage(
                                      message: state.errorMessage!,
                                      isError: true,
                                    ),
                                  ],
                                  if (state.successMessage != null) ...[
                                    const SizedBox(height: 16),
                                    _StatusMessage(
                                      message: state.successMessage!,
                                    ),
                                  ],
                                  const SizedBox(height: 24),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: FilledButton.icon(
                                      onPressed: isFormEnabled
                                          ? () => _submit(state, controller)
                                          : null,
                                      icon: state.isSubmitting
                                          ? SizedBox.square(
                                              dimension: 18,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: colorScheme.onPrimary,
                                              ),
                                            )
                                          : const Icon(Symbols.link),
                                      label: Text(
                                        state.isSubmitting
                                            ? 'Connecting…'
                                            : 'Connect',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (!widget.isFirstRun &&
                            state.taskCollections.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          _SectionHeader(
                            title: 'Task lists',
                            count: state.taskCollections.length,
                          ),
                          const SizedBox(height: 12),
                          ...state.taskCollections.map(
                            (collection) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _TaskListPreview(collection: collection),
                            ),
                          ),
                        ],
                        if (!widget.isFirstRun && state.tasks.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          _SectionHeader(
                            title: 'Tasks',
                            count: state.tasks.length,
                          ),
                          const SizedBox(height: 12),
                          ...state.tasks.map(
                            (task) => Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _TaskPreviewItem(
                                task: task,
                                collectionName:
                                    collectionNames[task.collectionId] ??
                                    'Tasks',
                                formatDate: _formatDate,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _submit(
    AccountSetupState state,
    AccountSetupController controller,
  ) async {
    if (state.isSubmitting) {
      return;
    }

    await controller.submit(password: _passwordController.text);
  }

  Future<void> _finishFirstRun() async {
    final preferences =
        ref.read(notificationPreferencesControllerProvider).value ??
        const NotificationPreferences();
    if (preferences.remindersEnabled) {
      final permission = await _requestNotificationPermission();
      if (permission case Failure()) {
        return;
      }
    }
    if (!mounted) {
      return;
    }
    widget.onConnected?.call();
  }

  Future<void> _setFirstRunRemindersEnabled(bool enabled) async {
    setState(() {
      _notificationPermissionMessage = null;
    });
    final notificationService = ref.read(taskNotificationServiceProvider);
    await ref
        .read(notificationPreferencesControllerProvider.notifier)
        .setRemindersEnabled(enabled);
    if (!enabled) {
      await notificationService.cancelAllPending();
      return;
    }
    final permission = await _requestNotificationPermission();
    if (permission case Failure()) {
      await ref
          .read(notificationPreferencesControllerProvider.notifier)
          .setRemindersEnabled(false);
    }
  }

  Future<Result<void>> _requestNotificationPermission() async {
    if (_isRequestingNotificationPermission) {
      return const Success(null);
    }
    setState(() {
      _isRequestingNotificationPermission = true;
      _notificationPermissionMessage = null;
    });
    final result = await ref
        .read(taskNotificationServiceProvider)
        .requestPermission();
    if (!mounted) {
      return result;
    }
    setState(() {
      _isRequestingNotificationPermission = false;
      _notificationPermissionMessage = switch (result) {
        Success<void>() => null,
        Failure<void>() =>
          'Notification permission could not be requested on this device. '
              'Turn reminders off to continue, or check system notification '
              'settings and try again.',
      };
    });
    return result;
  }

  String _formatDate(DateTime dateTime) {
    return const AppDateTimeFormatter(AppDateTimePreferences())
        .formatHumanDate(dateTime);
  }

  bool _isTopAnchoredLayout(BoxConstraints constraints) {
    return constraints.maxHeight >= 760;
  }

  EdgeInsets _contentPadding(BoxConstraints constraints) {
    final topPadding = _isTopAnchoredLayout(constraints)
        ? (constraints.maxHeight * 0.04).clamp(32.0, 64.0)
        : 24.0;
    return EdgeInsets.fromLTRB(24, topPadding, 24, 32);
  }

  InputDecoration _fieldDecoration(
    BuildContext context, {
    required String labelText,
    String? hintText,
    String? helperText,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: labelText,
      hintText: hintText,
      helperText: helperText,
      suffixIcon: suffixIcon,
    );
  }
}

class _ConnectedAccountCard extends StatelessWidget {
  const _ConnectedAccountCard({required this.state});

  final AccountSetupState state;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final serverHost = Uri.tryParse(state.serverUrl)?.host;
    final listCount = state.taskCollections.length;
    final taskCount = state.tasks.length;
    final details = [
      if (listCount > 0) '$listCount task list${listCount == 1 ? '' : 's'}',
      if (taskCount > 0) '$taskCount task${taskCount == 1 ? '' : 's'}',
    ].join(' · ');

    return _AccountSetupPanel(
      backgroundColor: colorScheme.primaryContainer,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SymbolBlock(
            symbol: Symbols.cloud_done,
            backgroundColor: colorScheme.primary,
            foregroundColor: colorScheme.onPrimary,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            state.displayName.trim().isEmpty
                                ? 'CalDAV account'
                                : state.displayName.trim(),
                            style: textTheme.titleMedium,
                          ),
                          if (serverHost != null && serverHost.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              serverHost,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    const _StatusPill(label: 'Connected'),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Icon(
                      Symbols.cloud_done,
                      size: 18,
                      color: colorScheme.onSurfaceVariant,
                      weight: 400,
                      opticalSize: 24,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        details.isEmpty
                            ? 'Connection verified'
                            : 'Connection verified · $details',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FirstRunRefreshPanel extends StatelessWidget {
  const _FirstRunRefreshPanel({
    required this.refreshInterval,
    required this.onRefreshIntervalChanged,
  });

  final AppRefreshInterval refreshInterval;
  final ValueChanged<AppRefreshInterval> onRefreshIntervalChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _AccountSetupPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _StepGlyph(
                key: Key('account-setup-refresh-symbol-block'),
                symbol: Symbols.sync,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Periodic refresh', style: textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(
                      'Choose how often orlin refreshes while the app is open.',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          SegmentedButton<AppRefreshInterval>(
            segments: [
              for (final interval in AppRefreshInterval.values)
                ButtonSegment(
                  value: interval,
                  label: _RefreshIntervalSegmentLabel(interval.label),
                ),
            ],
            selected: {refreshInterval},
            onSelectionChanged: (selection) {
              onRefreshIntervalChanged(selection.single);
            },
          ),
        ],
      ),
    );
  }
}

class _RefreshIntervalSegmentLabel extends StatelessWidget {
  const _RefreshIntervalSegmentLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(label, maxLines: 1, softWrap: false),
    );
  }
}

class _FirstRunNotificationsPanel extends StatelessWidget {
  const _FirstRunNotificationsPanel({
    required this.remindersEnabled,
    required this.isRequestingPermission,
    required this.permissionMessage,
    required this.onRemindersEnabledChanged,
    required this.onContinue,
  });

  final bool remindersEnabled;
  final bool isRequestingPermission;
  final String? permissionMessage;
  final ValueChanged<bool> onRemindersEnabledChanged;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return _AccountSetupPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: Icon(
              Symbols.notifications,
              color: colorScheme.primary,
              weight: 400,
              opticalSize: 24,
            ),
            title: const Text('Enable task reminders'),
            subtitle: Text(
              'When prompted by your system, allow notifications to receive reminders. You can take your time to choose.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            value: remindersEnabled,
            onChanged: isRequestingPermission
                ? null
                : onRemindersEnabledChanged,
          ),
          if (permissionMessage != null) ...[
            const SizedBox(height: 12),
            _StatusMessage(message: permissionMessage!, isError: true),
          ],
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: isRequestingPermission ? null : onContinue,
              icon: isRequestingPermission
                  ? SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colorScheme.onPrimary,
                      ),
                    )
                  : const Icon(Symbols.arrow_forward),
              label: Text(isRequestingPermission ? 'Checking…' : 'Continue'),
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountSetupPanel extends StatelessWidget {
  const _AccountSetupPanel({required this.child, this.backgroundColor});

  final Widget child;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: double.infinity,
      child: Card(
        key: const Key('account-setup-panel'),
        color: backgroundColor ?? colorScheme.surfaceContainer,
        child: Padding(padding: const EdgeInsets.all(20), child: child),
      ),
    );
  }
}

/// A settings-group style header glyph: bare, role-tinted, anchored to the
/// title's line box (DESIGN.md §card-header icon treatment).
class _StepGlyph extends StatelessWidget {
  const _StepGlyph({super.key, required this.symbol});

  final IconData symbol;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 32,
      child: Align(
        alignment: Alignment.topCenter,
        child: Icon(
          symbol,
          color: Theme.of(context).colorScheme.primary,
          weight: 400,
          opticalSize: 24,
        ),
      ),
    );
  }
}

class _SymbolBlock extends StatelessWidget {
  const _SymbolBlock({
    required this.symbol,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData symbol;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
      ),
      child: Icon(symbol, color: foregroundColor, weight: 400, opticalSize: 24),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.primary,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: colorScheme.onPrimary),
        ),
      ),
    );
  }
}

class _StatusMessage extends StatelessWidget {
  const _StatusMessage({required this.message, this.isError = false});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final backgroundColor = isError
        ? colorScheme.errorContainer
        : colorScheme.primaryContainer;
    final foregroundColor = isError
        ? colorScheme.onErrorContainer
        : colorScheme.onPrimaryContainer;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(OrlinRadii.sm),
      ),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: foregroundColor),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(OrlinRadii.sm),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text(
              '$count',
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: colorScheme.onPrimaryContainer),
            ),
          ),
        ),
      ],
    );
  }
}

class _TaskListPreview extends StatelessWidget {
  const _TaskListPreview({required this.collection});

  final TaskCollection collection;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(OrlinRadii.sm),
      ),
      child: Row(
        children: [
          Icon(
            Symbols.list_alt,
            color: colorScheme.onSurfaceVariant,
            weight: 400,
            opticalSize: 24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  collection.displayName,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  collection.collectionUrl.host,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskPreviewItem extends StatelessWidget {
  const _TaskPreviewItem({
    required this.task,
    required this.collectionName,
    required this.formatDate,
  });

  final Task task;
  final String collectionName;
  final String Function(DateTime dateTime) formatDate;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isCompleted = task.isCompleted;
    final foregroundColor = isCompleted
        ? colorScheme.onSurfaceVariant
        : colorScheme.onSurface;
    final metadata = _metadataText();

    return Opacity(
      opacity: isCompleted ? 0.6 : 1,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(OrlinRadii.sm),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // A real checkbox, shown as a non-interactive preview.
            ExcludeFocus(
              child: IgnorePointer(
                child: Checkbox(
                  value: isCompleted,
                  onChanged: (_) {},
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: foregroundColor,
                      decoration: isCompleted
                          ? TextDecoration.lineThrough
                          : TextDecoration.none,
                    ),
                  ),
                  if (metadata != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      metadata,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            _ListChip(label: collectionName),
          ],
        ),
      ),
    );
  }

  String? _metadataText() {
    final parts = <String>[];
    final dueAt = task.dueAt;
    if (dueAt != null) {
      // A date-only due is a zone-less day: show its own day, not its local
      // conversion (the previous day west of UTC).
      final day = dueAt.toUtc();
      final shown = task.dueIsDateOnly
          ? DateTime(day.year, day.month, day.day)
          : dueAt;
      parts.add('due ${formatDate(shown)}');
    }
    if (task.completedAt != null) {
      parts.add('done ${formatDate(task.completedAt!)}');
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

class _ListChip extends StatelessWidget {
  const _ListChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(OrlinRadii.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: colorScheme.onPrimaryContainer),
        ),
      ),
    );
  }
}
