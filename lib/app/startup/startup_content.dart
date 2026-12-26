import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:orlin_tasks/app/brand/orlin_brand.dart';
import 'package:orlin_tasks/app/settings/calendar_color_preferences.dart';
import 'package:orlin_tasks/app/settings/date_time_preferences.dart';
import 'package:orlin_tasks/app/settings/list_visibility_preferences.dart';
import 'package:orlin_tasks/app/settings/notification_preferences.dart';
import 'package:orlin_tasks/app/settings/sync_preferences.dart';
import 'package:orlin_tasks/app/settings/task_creation_preferences.dart';
import 'package:orlin_tasks/app/settings/today_view_preferences.dart';
import 'package:orlin_tasks/app/startup/quick_add_due_chip.dart';
import 'package:orlin_tasks/app/startup/quick_add_interpreter.dart';
import 'package:orlin_tasks/app/startup/startup_providers.dart';
import 'package:orlin_tasks/app/startup/task_attachment_list.dart';
import 'package:orlin_tasks/app/startup/today_grouping.dart';
import 'package:orlin_tasks/app/theme/app_theme.dart';
import 'package:orlin_tasks/app/theme/task_collection_colors.dart';
import 'package:orlin_tasks/app/theme/theme_mode_controller.dart';
import 'package:orlin_tasks/core/app_info/app_version.dart';
import 'package:orlin_tasks/core/errors/app_error.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/core/security/secure_credential_store.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_controller.dart';
import 'package:orlin_tasks/features/account_setup/application/account_setup_state.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_account.dart';
import 'package:orlin_tasks/features/account_setup/domain/caldav_credentials.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_models.dart';
import 'package:orlin_tasks/features/tasks/application/notifications/task_notification_service.dart';
import 'package:orlin_tasks/features/tasks/application/repeat_start.dart';
import 'package:orlin_tasks/features/tasks/application/task_completion.dart';
import 'package:orlin_tasks/features/tasks/application/task_list_removal_service.dart';
import 'package:orlin_tasks/features/tasks/application/task_sync_service.dart';
import 'package:orlin_tasks/features/tasks/domain/quick_add_parser.dart';
import 'package:orlin_tasks/features/tasks/domain/task.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';
import 'package:orlin_tasks/features/tasks/domain/task_identity.dart';
import 'package:orlin_tasks/features/tasks/domain/task_reminder.dart';
import 'package:orlin_tasks/features/tasks/domain/task_repository.dart';
import 'package:orlin_tasks/infrastructure/caldav/caldav_discovery_service.dart';
import 'package:orlin_tasks/infrastructure/local_database/local_database_providers.dart';

class _AccountSyncStatus {
  const _AccountSyncStatus({
    required this.label,
    required this.message,
    required this.updatedAt,
  });

  final String label;
  final String message;
  final DateTime updatedAt;
}

class _TaskCompletionViewState extends ChangeNotifier {
  final Map<String, bool> _values = {};

  bool valueFor(Task task) => _values[task.localId] ?? task.isCompleted;

  void setValue(String taskId, bool isCompleted) {
    if (_values[taskId] == isCompleted) {
      return;
    }
    _values[taskId] = isCompleted;
    notifyListeners();
  }

  void clear(String taskId) {
    if (_values.remove(taskId) != null) {
      notifyListeners();
    }
  }

  bool get hasOverrides => _values.isNotEmpty;

  /// Drops overrides the stored tasks contradict ([actual]: localId → stored
  /// completion), except those for [pendingTaskIds] that are still mid-toggle.
  /// A leftover override would keep showing "completed" for a task a sync
  /// conflict had replaced with the server's open copy.
  void dropStale(
    Map<String, bool> actual, {
    required Set<String> pendingTaskIds,
  }) {
    final before = _values.length;
    _values.removeWhere(
      (taskId, value) =>
          !pendingTaskIds.contains(taskId) &&
          actual.containsKey(taskId) &&
          actual[taskId] != value,
    );
    if (_values.length != before) {
      notifyListeners();
    }
  }
}

class _BulkSelectionController extends ChangeNotifier {
  final Set<String> _selectedTaskIds = {};

  bool get isActive => _selectedTaskIds.isNotEmpty;
  bool contains(String taskId) => _selectedTaskIds.contains(taskId);

  void toggle(String taskId) {
    if (!_selectedTaskIds.add(taskId)) _selectedTaskIds.remove(taskId);
    notifyListeners();
  }

  void select(String taskId) {
    if (_selectedTaskIds.add(taskId)) notifyListeners();
  }

  void selectAll(Iterable<String> taskIds) {
    _selectedTaskIds
      ..clear()
      ..addAll(taskIds);
    notifyListeners();
  }

  void deselectAll(Iterable<String> taskIds) {
    final count = _selectedTaskIds.length;
    _selectedTaskIds.removeAll(taskIds);
    if (count != _selectedTaskIds.length) notifyListeners();
  }

  void clear() {
    if (_selectedTaskIds.isEmpty) return;
    _selectedTaskIds.clear();
    notifyListeners();
  }
}

class _BulkSelectionScope extends InheritedWidget {
  const _BulkSelectionScope({
    required this.controller,
    required this.onSchedule,
    required this.onMove,
    required this.onPriority,
    required this.onMarkComplete,
    required this.onMarkIncomplete,
    required this.onDelete,
    required super.child,
  });

  final _BulkSelectionController controller;
  final Future<void> Function(List<Task> tasks) onSchedule;
  final Future<void> Function(List<Task> tasks) onMove;
  final Future<void> Function(List<Task> tasks) onPriority;
  final Future<void> Function(List<Task> tasks) onMarkComplete;
  final Future<void> Function(List<Task> tasks) onMarkIncomplete;
  final Future<void> Function(List<Task> tasks) onDelete;

  static _BulkSelectionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BulkSelectionScope>();

  @override
  bool updateShouldNotify(_BulkSelectionScope oldWidget) =>
      controller != oldWidget.controller;
}

Widget _preserveBulkSelectionScope(_BulkSelectionScope? scope, Widget child) {
  if (scope == null) return child;
  return _BulkSelectionScope(
    controller: scope.controller,
    onSchedule: scope.onSchedule,
    onMove: scope.onMove,
    onPriority: scope.onPriority,
    onMarkComplete: scope.onMarkComplete,
    onMarkIncomplete: scope.onMarkIncomplete,
    onDelete: scope.onDelete,
    child: child,
  );
}

enum _HomeDestination { today, lists, settings }

enum _SettingsSection { accounts, appearance, tasks, notifications, about }

enum _WindowSizeClass { compact, medium, expanded, large, extraLarge }

const double kCompactBreakpoint = 600;
const double kExpandedBreakpoint = 840;
const double kLargeBreakpoint = 1200;
const double kExtraLargeBreakpoint = 1600;
const double kAppHorizontalContentMargin = 24;

/// Gap from a header icon button's 40dp circle to its centred 24dp glyph. The
/// circle's right edge sits on the content margin, so the glyph's box ends this
/// far inside it.
const double kHeaderTrailingGlyphInset = 8;
const double kTaskRowHorizontalPadding = 14;

/// How far task rows reach past the page margin on a single-pane page (a phone
/// or a medium window), so the checkbox's drawn box sits on the page title's
/// keyline: the 48dp target's slack around the 18dp box becomes the row's
/// leading padding (DESIGN.md §task item — keyline).
const double kSinglePaneTaskRowBleed = 16;

/// The empty part of the checkbox's 48dp target on each side of its 18dp box.
const double _taskRowCheckboxSlack = (48 - 18) / 2;

/// Marks task rows that reach [bleed] past the page margin (see
/// [kSinglePaneTaskRowBleed]); section headers inside it inset by the same
/// amount so they stay on the title's keyline.
class _TaskRowBleedScope extends InheritedWidget {
  const _TaskRowBleedScope({required this.bleed, required super.child});

  final double bleed;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TaskRowBleedScope>()?.bleed ??
      0;

  @override
  bool updateShouldNotify(_TaskRowBleedScope oldWidget) =>
      bleed != oldWidget.bleed;
}

/// Where a list's labels (section headers, Completed, empty notes) start
/// within the list: on the title's keyline where rows bleed, otherwise on the
/// rows' own inner padding.
double _taskListLabelInset(BuildContext context) {
  final bleed = _TaskRowBleedScope.of(context);
  return bleed > 0 ? bleed : kTaskRowHorizontalPadding;
}
const double _taskRowTitleLineHeight = 24;
const double kTodayColumnMinimumWidth = 320;

/// Padding either side of each `outlineVariant` divider between Today columns
/// (on the 4dp grid; DESIGN.md spacing scale).
const double kTodayColumnGutter = 12;
const double kMaxContentWidth =
    kExtraLargeBreakpoint - (2 * kAppHorizontalContentMargin);
const double _desktopNavigationRailWidth = 80;
const double _desktopTaskListPaneWidth = 420;
const double _desktopSettingsListPaneWidth = 300;
const double _pageHeaderTopOffset = 28;
const double _pageHeaderTitleRowHeight = 40;
const double _pageHeaderSupportingRowHeight = 24;

/// Controls that share a row with a `headlineMedium` page title are centred on
/// its line box, which is its cap height. Most titles are mostly lowercase
/// ("Today", "Your lists"), and their visual centre is the x-height band,
/// about 2.5dp lower. This drops the controls onto that optical centre
/// (DESIGN.md §page header — one optical centre). Task detail, whose title
/// is a wrapping task name with its own checkbox, aligns its controls itself.
const double _pageHeaderControlOpticalDrop = 2;

/// The space above a page header's supporting line. The line is 20 tall in its
/// 24dp row, so this takes the row's spare space and nothing below moves.
const double _pageHeaderSupportingGap = 4;

/// Space above and below the back / actions row on a phone-width page: with
/// the 48dp row this is M3's 64dp small top app bar, so the row's controls,
/// and the collapsed title, sit centred in the bar.
const double _compactAppBarVerticalPadding = 8;

/// Which part of a [_PageHeader] to build. A page that scrolls as one piece
/// (a compact Settings section) pins the [chrome] row and scrolls the
/// [titleBlock] with its content: the M3 large top app bar
/// (DESIGN.md §page header — collapsing header).
enum _PageHeaderPart { whole, chrome, titleBlock }
const double _menuHeaderHeight = 36;

_WindowSizeClass _windowSizeClassForWidth(double width) {
  if (width < kCompactBreakpoint) {
    return _WindowSizeClass.compact;
  }
  if (width < kExpandedBreakpoint) {
    return _WindowSizeClass.medium;
  }
  if (width < kLargeBreakpoint) {
    return _WindowSizeClass.expanded;
  }
  if (width < kExtraLargeBreakpoint) {
    return _WindowSizeClass.large;
  }
  return _WindowSizeClass.extraLarge;
}

bool _isCompactWidth(double width) {
  return _windowSizeClassForWidth(width) == _WindowSizeClass.compact;
}

/// Bottom padding for a scrolling page body. Compact windows float the add FAB
/// (56dp, 16dp from the bottom) over the content, so the end of the scroll
/// reserves the FAB plus a 16dp gap and the last row can scroll clear of it
/// (M3). Wider windows put add in the rail and keep the plain 32dp end padding.
double _pageBottomPadding(BuildContext context) {
  return _isCompactWidth(MediaQuery.sizeOf(context).width) ? 88 : 32;
}

bool _hasDetailPaneForWidth(double width) {
  return switch (_windowSizeClassForWidth(width)) {
    _WindowSizeClass.compact || _WindowSizeClass.medium => false,
    _WindowSizeClass.expanded ||
    _WindowSizeClass.large ||
    _WindowSizeClass.extraLarge => true,
  };
}

class ContentWidthConstraint extends StatelessWidget {
  const ContentWidthConstraint({
    required this.child,
    this.contentKey,
    super.key,
  });

  final Widget child;
  final Key? contentKey;

  @override
  Widget build(BuildContext context) {
    final windowWidth = MediaQuery.sizeOf(context).width;
    final content = SizedBox(
      key: contentKey,
      width: double.infinity,
      child: child,
    );
    if (_windowSizeClassForWidth(windowWidth) != _WindowSizeClass.extraLarge) {
      return content;
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        key: contentKey,
        constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
  }
}

const Map<int, String> _priorityLabels = {1: 'High', 5: 'Medium', 9: 'Low'};

/// Only an undated task can get a new, all-day deadline from Repeat.
typedef _RepeatChoice = ({String? rule, DateTime? newDue});

const String _dialogClearedString = '__orlin_cleared__';
const int _dialogCancelledPriority = -1000;
const int _dialogClearedPriority = -1;
final DateTime _dialogClearedDateTime = DateTime.fromMillisecondsSinceEpoch(
  0,
  isUtc: true,
);

/// What the schedule picker hands back: a new due, or none ("Clear date").
///
/// [dateOnly] is the person's choice (the Time switch), carried explicitly so a
/// timed due that lands on 00:00 UTC is never mistaken for a date.
class _ScheduleChoice {
  const _ScheduleChoice.cleared() : dueAt = null, dateOnly = false;
  const _ScheduleChoice.due(DateTime this.dueAt, {required this.dateOnly});

  final DateTime? dueAt;
  final bool dateOnly;
}

class OnboardingScreen extends StatelessWidget {
  const OnboardingScreen({
    required this.onConnect,
    this.errorMessage,
    super.key,
  });

  final VoidCallback onConnect;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isSingleColumn = !_hasDetailPaneForWidth(
              constraints.maxWidth,
            );
            final content = _OnboardingPrimaryPanel(
              errorMessage: errorMessage,
              onConnect: onConnect,
            );

            if (isSingleColumn) {
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 48, 24, 32),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: content,
                  ),
                ),
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 5,
                  child: ColoredBox(
                    color: colorScheme.surface,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 48, 24, 48),
                      child: LayoutBuilder(
                        builder: (context, panelConstraints) {
                          return SingleChildScrollView(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: panelConstraints.maxHeight,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 520,
                                  ),
                                  child: content,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                Expanded(
                  flex: 7,
                  child: ColoredBox(
                    color: colorScheme.surface,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 48, 24, 48),
                      child: LayoutBuilder(
                        builder: (context, panelConstraints) {
                          return SingleChildScrollView(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: panelConstraints.maxHeight,
                              ),
                              child: const Align(
                                alignment: Alignment.center,
                                child: _OnboardingIllustrationCard(),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _OnboardingPrimaryPanel extends StatelessWidget {
  const _OnboardingPrimaryPanel({required this.onConnect, this.errorMessage});

  final VoidCallback onConnect;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPadding = constraints.maxWidth < 500 ? 0.0 : 24.0;
        final wordmarkWidth = math.min(
          230.0,
          math.max(0.0, constraints.maxWidth - (horizontalPadding * 2)),
        );

        return Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              OrlinWordmark(
                key: const Key('onboarding-wordmark'),
                width: wordmarkWidth,
                alignContentStart: true,
              ),
              const SizedBox(height: 20),
              Text(
                'Your tasks, synced. Open standards, privacy first.',
                style: textTheme.titleLarge?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 32),
              const _OnboardingFeature(
                icon: Symbols.sync,
                label: 'Two-way sync with any CalDAV server',
              ),
              const SizedBox(height: 16),
              const _OnboardingFeature(
                icon: Symbols.lock,
                label: 'Your data stays yours, self-host or cloud',
              ),
              const SizedBox(height: 16),
              const _OnboardingFeature(
                icon: Symbols.devices,
                label: 'Phone, tablet and desktop, one experience',
              ),
              if (errorMessage != null) ...[
                const SizedBox(height: 32),
                _OnboardingStatus(message: errorMessage!),
              ],
              const SizedBox(height: 48),
              FilledButton.icon(
                onPressed: onConnect,
                icon: const Icon(
                  Symbols.add_link,
                  weight: 400,
                  opticalSize: 24,
                ),
                label: const Text('Connect your account'),
              ),
              const SizedBox(height: 16),
              Text(
                'Works with Fastmail, Nextcloud, iCloud and more.',
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OnboardingIllustrationCard extends StatelessWidget {
  const _OnboardingIllustrationCard();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(OrlinRadii.xl);

    return SizedBox(
      key: const Key('onboarding-illustration-card'),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainer,
          borderRadius: borderRadius,
        ),
        child: ClipRRect(
          borderRadius: borderRadius,
          child: const Center(child: _OnboardingIllustration()),
        ),
      ),
    );
  }
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({
    this.account,
    this.accounts,
    this.syncOnStartup = false,
    super.key,
  }) : assert(account != null || accounts != null);

  final CalDavAccount? account;
  final List<CalDavAccount>? accounts;
  final bool syncOnStartup;

  List<CalDavAccount> get allAccounts => accounts ?? [account!];

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static final _log = appLogger('ui');
  _HomeDestination _destination = _HomeDestination.today;
  _SettingsSection _settingsSection = _SettingsSection.accounts;
  bool _isSettingsSectionOpen = false;
  String? _selectedTaskId;
  String? _selectedListId;
  String? _lastSelectedListId;
  _SmartListType? _selectedSmartListType;
  bool _listsSelectionClearedForOverview = false;
  final Set<String> _expandedCompletedListIds = {};
  final Map<String, _ListSortMode> _listSortModes = {};
  final Set<_SmartListType> _expandedCompletedSmartLists = {};
  final Map<_SmartListType, _ListSortMode> _smartListSortModes = {};
  final Map<String, bool> _pendingTaskCompletionStates = {};
  final Set<String> _departingTaskIds = {};
  final _taskCompletionViewState = _TaskCompletionViewState();
  late final _bulkSelectionController = _BulkSelectionController()
    ..addListener(_closeDetailForSelection);
  bool _deletingSelection = false;

  void _closeDetailForSelection() {
    if (_bulkSelectionController.isActive && _selectedTaskId != null) {
      setState(() => _selectedTaskId = null);
    }
  }

  List<String>? _todayChipSnapshotCollectionIds;
  Set<String>? _todayActiveFilterOverride;
  bool _isPeekingAllTodayLists = false;
  bool _isSyncing = false;
  String? _queuedSyncSource;

  /// Avoid repeating the question this session after "Decide later".
  final Set<String> _askedAboutRemovedListIds = {};
  bool _notificationsRehydrated = false;
  DateTime? _lastSyncedAt;
  Size? _lastLoggedWindowSize;
  final Map<String, _AccountSyncStatus> _accountSyncStatuses = {};
  AppRefreshInterval? _activeRefreshInterval;
  Timer? _periodicRefreshTimer;
  late final Timer _zoneTimer;
  late final AppLifecycleListener _zoneListener;
  bool _zoneCheckQueued = false;
  bool _initialSyncScheduled = false;
  bool _loggedThemeSnapshot = false;

  FutureProvider<CachedHomeData> get _homeDataProvider =>
      widget.accounts == null && widget.account != null
      ? cachedHomeDataProvider(widget.account!.accountId)
      : cachedAccountsHomeDataProvider(widget.allAccounts);

  @override
  void initState() {
    super.initState();
    _zoneListener = AppLifecycleListener(
      onResume: () => _checkDeviceZone(resume: true),
    );
    // A desktop window may remain in focus while the system clock changes.
    // This is a local check, independent of the user's network sync interval.
    _zoneTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _checkDeviceZone();
      }
    });
  }

  bool _checkDeviceZone({bool resume = false}) {
    if (_isSyncing) {
      _zoneCheckQueued = true;
      return false;
    }
    return ref.read(refreshDeviceTimeZoneProvider)(
      widget.allAccounts,
      resume: resume,
    );
  }

  @override
  void dispose() {
    _zoneTimer.cancel();
    _zoneListener.dispose();
    _periodicRefreshTimer?.cancel();
    _taskCompletionViewState.dispose();
    _bulkSelectionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accounts = widget.allAccounts;
    ref.listen<String?>(taskNotificationActivationPayloadProvider, (
      previous,
      next,
    ) {
      if (next == null || next == previous) {
        return;
      }
      _openNotificationPayload(next);
      ref.read(taskNotificationActivationPayloadProvider.notifier).clear();
    });
    ref.listen<String?>(taskNotificationFeedbackProvider, (previous, next) {
      if (next == null || next == previous || !mounted) {
        return;
      }
      _showPlainSnackBar(context, next);
      ref.read(taskNotificationFeedbackProvider.notifier).clear();
    });
    ref.listen<AsyncValue<List<Task>>>(cachedTaskChangesProvider, (
      previous,
      next,
    ) {
      if (!mounted || !next.hasValue || next.value == previous?.value) {
        return;
      }
      _todayChipSnapshotCollectionIds = null;
    });

    final homeData = ref.watch(_homeDataProvider);
    final dateTimePreferences =
        ref.watch(dateTimePreferencesControllerProvider).value ??
        const AppDateTimePreferences();
    final materialLocalizations = MaterialLocalizations.of(context);
    final dateTimeFormatter = AppDateTimeFormatter(
      dateTimePreferences,
      systemUses24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      systemDateFormatter: materialLocalizations.formatShortDate,
    );
    final calendarColorPreferences =
        ref.watch(calendarColorPreferencesControllerProvider).value ??
        const CalendarColorPreferences();
    final listVisibilityPreferences =
        ref.watch(listVisibilityPreferencesControllerProvider).value ??
        const ListVisibilityPreferences();
    final listVisibilityController = ref.read(
      listVisibilityPreferencesControllerProvider.notifier,
    );
    final syncPreferences =
        ref.watch(syncPreferencesControllerProvider).value ??
        const SyncPreferences();
    final syncState = ref.watch(syncStatusProvider);
    final notificationPreferencesAsync = ref.watch(
      notificationPreferencesControllerProvider,
    );
    final todayViewPreferences =
        ref.watch(todayViewPreferencesControllerProvider).value ??
        const TodayViewPreferences();
    final todayViewController = ref.read(
      todayViewPreferencesControllerProvider.notifier,
    );
    final taskCreationPreferences =
        ref.watch(taskCreationPreferencesControllerProvider).value ??
        const TaskCreationPreferences();
    _configurePeriodicRefresh(syncPreferences.refreshInterval);
    _scheduleInitialSync();
    final colorScheme = Theme.of(context).colorScheme;
    _logThemeSnapshot(
      colorScheme: colorScheme,
      themeMode: Theme.of(context).brightness,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        _logWindowSize(
          context,
          Size(constraints.maxWidth, constraints.maxHeight),
        );
        final isCompact = _isCompactWidth(width);
        final hasDetailPane = _hasDetailPaneForWidth(width);

        return homeData.when(
          skipLoadingOnReload: true,
          data: (data) {
            if (notificationPreferencesAsync case AsyncData(:final value)) {
              _rehydrateNotifications(data.tasks, value, dateTimeFormatter);
            }
            _scheduleSyncStateFromTasks(data);
            final reviews = data.tasksToReview(accounts);
            final hiddenCollectionIds =
                listVisibilityPreferences.hiddenCollectionIds;
            final filteredCollections = data.collections
                .where(
                  (collection) =>
                      !hiddenCollectionIds.contains(collection.collectionId),
                )
                .toList(growable: false);
            final filteredTasks = data.tasks
                .where(
                  (task) =>
                      task.syncStatus != TaskSyncStatus.pendingDelete &&
                      !hiddenCollectionIds.contains(task.collectionId),
                )
                .toList(growable: false);
            final hiddenCollections = data.collections
                .where(
                  (collection) =>
                      hiddenCollectionIds.contains(collection.collectionId),
                )
                .toList(growable: false);
            final todayChipCollectionIds = _todayChipCollectionIds(
              filteredCollections,
              filteredTasks,
              dateTimeFormatter,
            );
            final rawSavedTodayListFilter = _sanitizeTodayListFilter(
              todayViewPreferences.listFilter,
              filteredCollections,
            );
            final savedTodayListFilter = _normalizeTodayListFilter(
              rawSavedTodayListFilter,
              filteredCollections,
              collapseCollectionIds: {
                ...todayChipCollectionIds,
                ...rawSavedTodayListFilter,
              },
            );
            if (rawSavedTodayListFilter.isNotEmpty &&
                savedTodayListFilter.isEmpty) {
              unawaited(
                Future<void>(() async {
                  if (!mounted) {
                    return;
                  }
                  await todayViewController.setListFilter(const <String>{});
                }),
              );
            }
            final activeTodayListFilter = _sanitizeTodayListFilter(
              _todayActiveFilterOverride ?? savedTodayListFilter,
              filteredCollections,
            );
            final isPeekingAllTodayLists =
                _isPeekingAllTodayLists &&
                savedTodayListFilter.isNotEmpty &&
                activeTodayListFilter.isEmpty;
            final effectiveTodayViewPreferences = todayViewPreferences.copyWith(
              listFilter: activeTodayListFilter,
            );
            final effectiveListsSelection = _effectiveListsSelection(
              filteredCollections,
              hasDetailPane: hasDetailPane,
            );
            final ambiguousNewTaskCollectionId = taskCreationPreferences
                .targetCollectionId(
                  filteredCollections.map(
                    (collection) => collection.collectionId,
                  ),
                );
            final quickAddTimes = QuickAddTimes(
              morning: QuickAddTime(
                taskCreationPreferences.morningTime.hour,
                taskCreationPreferences.morningTime.minute,
              ),
              afternoon: QuickAddTime(
                taskCreationPreferences.afternoonTime.hour,
                taskCreationPreferences.afternoonTime.minute,
              ),
              evening: QuickAddTime(
                taskCreationPreferences.eveningTime.hour,
                taskCreationPreferences.eveningTime.minute,
              ),
            );
            // The home FAB, and a phone's pushed list page, which seeds its
            // own list.
            void openNewTask([String? collectionId]) => _openTaskEditor(
              filteredCollections,
              dateTimeFormatter: dateTimeFormatter,
              interpretTitle: buildQuickAddInterpreter(
                formatter: dateTimeFormatter,
                times: quickAddTimes,
                defaultsToToday: false,
              ),
              initialCollectionId:
                  collectionId ??
                  _initialCollectionIdForNewTask(
                    effectiveListsSelection,
                    ambiguousNewTaskCollectionId,
                  ),
            );
            final content = _HomeDestinationView(
              homeDataProvider: _homeDataProvider,
              accounts: accounts,
              collections: filteredCollections,
              hiddenCollections: hiddenCollections,
              tasks: filteredTasks,
              destination: _destination,
              selectedTaskId: _selectedTaskId,
              todayViewPreferences: effectiveTodayViewPreferences,
              savedTodayListFilter: savedTodayListFilter,
              isPeekingAllTodayLists: isPeekingAllTodayLists,
              todayChipCollectionIds: todayChipCollectionIds,
              selectedListId: effectiveListsSelection.selectedListId,
              selectedSmartListType:
                  effectiveListsSelection.selectedSmartListType,
              expandedCompletedListIds: _expandedCompletedListIds,
              listSortModes: _listSortModes,
              expandedCompletedSmartLists: _expandedCompletedSmartLists,
              smartListSortModes: _smartListSortModes,
              pendingTaskCompletionStates: _pendingTaskCompletionStates,
              departingTaskIds: _departingTaskIds,
              taskCompletionViewState: _taskCompletionViewState,
              hasDetailPane: hasDetailPane,
              selectedSettingsSection: _settingsSection,
              isSettingsSectionOpen: _isSettingsSectionOpen,
              dateTimeFormatter: dateTimeFormatter,
              calendarColorPreferences: calendarColorPreferences,
              quickAddCollectionId: ambiguousNewTaskCollectionId,
              quickAddInterpreter: buildQuickAddInterpreter(
                formatter: dateTimeFormatter,
                times: quickAddTimes,
                defaultsToToday: _destination == _HomeDestination.today,
              ),
              onQuickAdd: (submission, collectionId) => _createQuickTask(
                submission.title,
                collectionId,
                filteredCollections,
                dueAt: submission.dueAt,
                dueIsDateOnly: submission.dueIsDateOnly,
              ),
              onAddTask: openNewTask,
              bulkSelectionController: _bulkSelectionController,
              onBulkSchedule: (tasks) => _bulkScheduleTasks(
                tasks,
                dateTimeFormatter: dateTimeFormatter,
              ),
              onBulkMove: (tasks) => _bulkMoveTasks(tasks, filteredCollections),
              onBulkPriority: _bulkPrioritizeTasks,
              onBulkMarkComplete: _bulkCompleteTasks,
              onBulkMarkIncomplete: _bulkIncompleteTasks,
              onBulkDelete: _deleteSelectedTasks,
              onTaskSelected: (task) {
                setState(() {
                  _selectedTaskId = task.localId;
                });
              },
              onTaskSelectionCleared: () {
                setState(() {
                  _selectedTaskId = null;
                });
              },
              onTodayTaskRescheduled: (task, group, targetIndex) =>
                  _rescheduleTodayTask(
                    task,
                    group,
                    targetIndex: targetIndex,
                    visibleTasks: filteredTasks,
                    dateTimeFormatter: dateTimeFormatter,
                    taskCreationPreferences: taskCreationPreferences,
                  ),
              onTaskListEdited: (task) =>
                  _openTaskListPicker(filteredCollections, task: task),
              onTaskDueEdited: (task) => _openTaskDuePicker(
                task,
                dateTimeFormatter: dateTimeFormatter,
              ),
              onTaskRepeatEdited: (task) => _openTaskRepeatPicker(
                task,
                dateTimeFormatter: dateTimeFormatter,
              ),
              onTaskReminderEdited: (task) => _openTaskReminderPicker(
                task,
                dateTimeFormatter: dateTimeFormatter,
              ),
              onTaskPriorityEdited: _openTaskPriorityPicker,
              onTaskDuplicated: _duplicateTask,
              onTaskTitleEdited: _updateTaskTitle,
              onTaskNotesEdited: _updateTaskNotes,
              onTaskCompletionToggled: _toggleTaskCompletion,
              onTaskDeleted: _deleteTask,
              onSync: () => _syncNow(source: 'task retry'),
              isSyncing: _isSyncing,
              onTodayChipFilterToggled: (collectionId) =>
                  _toggleTodayListFilter(
                    collectionId,
                    filteredCollections,
                    todayChipCollectionIds,
                  ),
              onTodayMenuListFilterToggled: (collectionId) =>
                  _toggleTodayMenuListFilter(
                    collectionId,
                    filteredCollections,
                    todayChipCollectionIds,
                  ),
              onTodayListFilterCleared: _clearTodayListFilter,
              onTodayAllSelected: () =>
                  _selectAllTodayLists(savedTodayListFilter),
              onTodayShowCompletedChanged: todayViewController.setShowCompleted,
              onTodaySortModeChanged: todayViewController.setSortMode,
              onBrowseLists: () => _selectDestination(_HomeDestination.lists),
              onListSelected: (collection) {
                _bulkSelectionController.clear();
                setState(() {
                  _selectedListId = collection.collectionId;
                  _lastSelectedListId = collection.collectionId;
                  _selectedSmartListType = null;
                  _selectedTaskId = null;
                  _listsSelectionClearedForOverview = false;
                });
              },
              onListSelectionCleared: () {
                setState(() {
                  _selectedListId = null;
                  _selectedTaskId = null;
                  _listsSelectionClearedForOverview = true;
                });
              },
              onSmartListSelected: (smartListType) {
                _bulkSelectionController.clear();
                setState(() {
                  _selectedSmartListType = smartListType;
                  _selectedListId = null;
                  _selectedTaskId = null;
                  _listsSelectionClearedForOverview = false;
                });
              },
              onSmartListSelectionCleared: () {
                setState(() {
                  _selectedSmartListType = null;
                  _selectedTaskId = null;
                  _listsSelectionClearedForOverview = true;
                });
              },
              onListEdited: _openListEditor,
              onListHidden: (collection) {
                setState(() {
                  _selectedTaskId = null;
                  _todayChipSnapshotCollectionIds = null;
                  if (_selectedListId == collection.collectionId) {
                    _selectedListId = null;
                  }
                });
                unawaited(
                  listVisibilityController.hide(collection.collectionId),
                );
              },
              onListUnhidden: (collectionId) {
                setState(() {
                  _todayChipSnapshotCollectionIds = null;
                });
                unawaited(listVisibilityController.unhide(collectionId));
              },
              onListShowCompletedChanged: (collectionId, value) {
                setState(() {
                  if (value) {
                    _expandedCompletedListIds.add(collectionId);
                  } else {
                    _expandedCompletedListIds.remove(collectionId);
                  }
                });
              },
              onSmartListShowCompletedChanged: (smartListType, value) {
                setState(() {
                  if (value) {
                    _expandedCompletedSmartLists.add(smartListType);
                  } else {
                    _expandedCompletedSmartLists.remove(smartListType);
                  }
                });
              },
              onListSortModeChanged: (collectionId, sortMode) {
                setState(() {
                  if (sortMode == _ListSortMode.dueTime) {
                    _listSortModes.remove(collectionId);
                  } else {
                    _listSortModes[collectionId] = sortMode;
                  }
                });
              },
              onSmartListSortModeChanged: (smartListType, sortMode) {
                setState(() {
                  if (sortMode == _ListSortMode.dueTime) {
                    _smartListSortModes.remove(smartListType);
                  } else {
                    _smartListSortModes[smartListType] = sortMode;
                  }
                });
              },
              onSettingsSectionSelected: (section) {
                setState(() {
                  _settingsSection = section;
                  _isSettingsSectionOpen = true;
                });
              },
              onSettingsSectionBack: () {
                setState(() {
                  _isSettingsSectionOpen = false;
                });
              },
              onAddAccount: _openAddAccountDialog,
              onAccountEnabledChanged: _setAccountEnabled,
              onRenameAccount: _renameAccount,
              onReconnectAccount: _reconnectAccount,
              onRemoveAccount: _removeAccount,
              accountSyncStatuses: _accountSyncStatuses,
              syncState: syncState,
              syncPreferences: syncPreferences,
            );

            return _HomeScaffold(
              isCompact: isCompact,
              bulkSelectionController: _bulkSelectionController,
              selectedDestination: _destination,
              onDestinationSelected: _selectDestination,
              syncState: syncState,
              review: reviews.isEmpty
                  ? null
                  : (
                      count: reviews.length,
                      open: () =>
                          _reviewTasks(reviews, data, dateTimeFormatter),
                    ),
              onSyncNow: _syncFromMenu,
              onOpenSyncSettings: _openSyncDetails,
              onAddPressed: openNewTask,
              child: content,
            );
          },
          error: (error, stackTrace) => _HomeScaffold(
            isCompact: isCompact,
            selectedDestination: _destination,
            onDestinationSelected: _selectDestination,
            syncState: syncState,
            onSyncNow: _syncFromMenu,
            onOpenSyncSettings: _openSyncDetails,
            onAddPressed: _showAddTaskUnavailable,
            child: const _HomeError(
              message: 'Could not load your tasks. Try syncing again.',
            ),
          ),
          loading: () => _HomeScaffold(
            isCompact: isCompact,
            selectedDestination: _destination,
            onDestinationSelected: _selectDestination,
            syncState: syncState,
            onSyncNow: _syncFromMenu,
            onOpenSyncSettings: _openSyncDetails,
            onAddPressed: _showAddTaskUnavailable,
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: colorScheme.primary,
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _reviewTasks(
    List<Task> tasks,
    CachedHomeData data,
    AppDateTimeFormatter formatter,
  ) async {
    final selected = tasks.length == 1
        ? tasks.single
        : await showDialog<Task>(
            context: context,
            builder: (context) => AlertDialog(
              scrollable: true,
              title: const Text('Tasks to review'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final task in tasks)
                    ListTile(
                      title: Text(task.title),
                      subtitle: Text([
                        if (_accountForTask(task) case final account?)
                          account.displayName,
                        for (final list in data.collections)
                          if (list.collectionId == task.collectionId &&
                              list.accountId == task.accountId)
                            list.displayName,
                      ].join(' · ')),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(OrlinRadii.md),
                      ),
                      trailing: const Icon(Symbols.chevron_right),
                      onTap: () => Navigator.pop(context, task),
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Decide later'),
                ),
              ],
            ),
          );
    if (!mounted || selected == null) return;
    await _compareTaskVersions(
      context: context,
      ref: ref,
      server: selected,
      dateTimeFormatter: formatter,
      onRetrySync: () => _syncNow(source: 'task retry'),
    );
  }

  void _scheduleSyncStateFromTasks(CachedHomeData data) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isSyncing) {
        return;
      }
      final current = ref.read(syncStatusProvider);
      if (current is FailedSyncState) {
        return;
      }
      _lastSyncedAt ??= _latestTaskSyncedAt(data.tasks);
      final warning = _queuedSyncWarning(data);
      if (warning != null) {
        ref
            .read(syncStatusProvider.notifier)
            .setState(
              FailedSyncState(
                reason: warning,
                isPersistent: false,
                lastSyncedAt: _lastSyncedAt,
              ),
            );
        return;
      }
      _setSettledSyncState(_queuedSyncTaskCount(data.tasks));
    });
  }

  int _queuedSyncTaskCount(List<Task> tasks) {
    return tasks.where((task) => _hasQueuedSyncChange(task.syncStatus)).length;
  }

  String? _queuedSyncWarning(CachedHomeData data) {
    bool enabled(String id) => widget.allAccounts.any(
      (account) => account.isEnabled && account.accountId == id,
    );
    if (data.tasks.any(
          (task) => task.storageBlocked && enabled(task.accountId),
        ) ||
        data.collections.any(
          (list) =>
              list.metadataSyncStatus ==
                  TaskCollectionMetadataSyncStatus.storageBlocked &&
              enabled(list.accountId),
        )) {
      return TaskSyncSummary.storageWarning;
    }
    for (final list in data.collections) {
      if (list.metadataSyncStatus ==
              TaskCollectionMetadataSyncStatus.writeRejected &&
          enabled(list.accountId)) {
        return TaskSyncSummary.listWarning(list.displayName);
      }
    }
    for (final task in data.tasks) {
      if (!enabled(task.accountId)) continue;
      if (task.writeRejection case final rejection?) return rejection.message;
      if (task.deletePaused) return TaskSyncSummary.deleteWarning;
    }
    return null;
  }

  Future<CachedHomeData> _loadQueuedSyncState() async {
    final repository = await ref.read(taskRepositoryProvider.future);
    final pending = switch (await repository.loadPendingSyncTasks()) {
      Success(value: final tasks) => tasks,
      Failure(:final error) => throw error,
    };
    final lists = switch (await repository.loadPendingSyncCollections()) {
      Success(value: final collections) => collections,
      Failure(:final error) => throw error,
    };
    // A successful push for one account must not hide blocked operations
    // from another, including deletions which have no visible task row.
    return CachedHomeData(collections: lists, tasks: pending);
  }

  DateTime? _latestTaskSyncedAt(List<Task> tasks) {
    DateTime? latest;
    for (final task in tasks) {
      final syncedAt = task.lastSyncedAt;
      if (syncedAt == null) {
        continue;
      }
      if (latest == null || syncedAt.isAfter(latest)) {
        latest = syncedAt;
      }
    }
    return latest;
  }

  void _setSettledSyncState(int queuedCount) {
    final nextState = queuedCount > 0
        ? OfflineSyncState(
            queuedCount: queuedCount,
            lastSyncedAt: _lastSyncedAt,
          )
        : _lastSyncedAt == null
        ? const NeverSyncedSyncState()
        : SyncedSyncState(lastSyncedAt: _lastSyncedAt!);
    final current = ref.read(syncStatusProvider);
    if (_sameSyncState(current, nextState)) {
      return;
    }
    ref.read(syncStatusProvider.notifier).setState(nextState);
  }

  Set<String> _sanitizeTodayListFilter(
    Set<String> filter,
    List<TaskCollection> collections,
  ) {
    final availableCollectionIds = {
      for (final collection in collections) collection.collectionId,
    };
    return Set.unmodifiable(filter.where(availableCollectionIds.contains));
  }

  Set<String> _normalizeTodayListFilter(
    Set<String> filter,
    List<TaskCollection> collections, {
    required Set<String> collapseCollectionIds,
  }) {
    final sanitized = _sanitizeTodayListFilter(filter, collections);
    final collapseIds = {
      for (final collection in collections)
        if (collapseCollectionIds.contains(collection.collectionId))
          collection.collectionId,
    };
    if (collapseIds.isNotEmpty && sanitized.containsAll(collapseIds)) {
      return const <String>{};
    }
    return sanitized;
  }

  Future<void> _toggleTodayListFilter(
    String collectionId,
    List<TaskCollection> collections,
    List<String> chipCollectionIds,
  ) async {
    final preferences =
        ref.read(todayViewPreferencesControllerProvider).value ??
        const TodayViewPreferences();
    final savedFilter = _sanitizeTodayListFilter(
      preferences.listFilter,
      collections,
    );
    final nextFilter = {
      ..._sanitizeTodayListFilter(
        _todayActiveFilterOverride ?? savedFilter,
        collections,
      ),
    };
    if (!nextFilter.add(collectionId)) {
      nextFilter.remove(collectionId);
    }
    final normalizedFilter = _normalizeTodayListFilter(
      nextFilter,
      collections,
      collapseCollectionIds: {
        ...chipCollectionIds,
        ...savedFilter,
        ...nextFilter,
      },
    );
    setState(() {
      _todayActiveFilterOverride = normalizedFilter;
      _isPeekingAllTodayLists = false;
    });
    await ref
        .read(todayViewPreferencesControllerProvider.notifier)
        .setListFilter(normalizedFilter);
  }

  Future<void> _toggleTodayMenuListFilter(
    String collectionId,
    List<TaskCollection> collections,
    List<String> chipCollectionIds,
  ) async {
    final preferences =
        ref.read(todayViewPreferencesControllerProvider).value ??
        const TodayViewPreferences();
    final savedFilter = _sanitizeTodayListFilter(
      preferences.listFilter,
      collections,
    );
    final activeFilter = _sanitizeTodayListFilter(
      _todayActiveFilterOverride ?? savedFilter,
      collections,
    );
    final menuCollectionIds = <String>{...chipCollectionIds, ...activeFilter};
    if (menuCollectionIds.isEmpty ||
        !menuCollectionIds.contains(collectionId)) {
      return;
    }

    final nextFilter = activeFilter.isEmpty
        ? Set<String>.of(menuCollectionIds)
        : Set<String>.of(activeFilter);
    if (!nextFilter.add(collectionId)) {
      nextFilter.remove(collectionId);
    }
    final normalizedFilter =
        nextFilter.isEmpty || nextFilter.containsAll(menuCollectionIds)
        ? const <String>{}
        : _normalizeTodayListFilter(
            nextFilter,
            collections,
            collapseCollectionIds: menuCollectionIds,
          );
    setState(() {
      _todayActiveFilterOverride = normalizedFilter;
      _isPeekingAllTodayLists = false;
    });
    await ref
        .read(todayViewPreferencesControllerProvider.notifier)
        .setListFilter(normalizedFilter);
  }

  Future<void> _clearTodayListFilter() async {
    setState(() {
      _todayActiveFilterOverride = null;
      _isPeekingAllTodayLists = false;
    });
    await ref
        .read(todayViewPreferencesControllerProvider.notifier)
        .clearListFilter();
  }

  void _selectAllTodayLists(Set<String> savedFilter) {
    if (savedFilter.isEmpty) {
      setState(() {
        _todayActiveFilterOverride = null;
        _isPeekingAllTodayLists = false;
      });
      return;
    }
    if (_isPeekingAllTodayLists && _todayActiveFilterOverride != null) {
      setState(() {
        _todayActiveFilterOverride = null;
        _isPeekingAllTodayLists = false;
      });
      return;
    }
    setState(() {
      _todayActiveFilterOverride = const <String>{};
      _isPeekingAllTodayLists = true;
    });
  }

  List<String> _todayChipCollectionIds(
    List<TaskCollection> collections,
    List<Task> tasks,
    AppDateTimeFormatter dateTimeFormatter,
  ) {
    if (_todayChipSnapshotCollectionIds != null) {
      return _todayChipSnapshotCollectionIds!;
    }

    final now = DateTime.now();
    final today = dateTimeFormatter.displayDateTime(now);
    final todayCollectionIds = {
      for (final task in tasks)
        if (_taskBelongsOnToday(task, today, dateTimeFormatter))
          task.collectionId,
    };
    final snapshot = collections
        .where(
          (collection) => todayCollectionIds.contains(collection.collectionId),
        )
        .map((collection) => collection.collectionId)
        .toList(growable: false);

    _todayChipSnapshotCollectionIds = snapshot;
    return snapshot;
  }

  bool _taskBelongsOnToday(
    Task task,
    DateTime today,
    AppDateTimeFormatter dateTimeFormatter,
  ) {
    final due = task.displayDue(dateTimeFormatter);
    return _isTaskOverdue(dateTimeFormatter, task, DateTime.now()) ||
        (due != null && dateTimeFormatter.isSameDisplayDay(due, today)) ||
        (task.reminderAt != null &&
            dateTimeFormatter.isSameDisplayDay(task.reminderAt!, today));
  }

  Future<void> _openAddAccountDialog() async {
    ref.invalidate(accountSetupControllerProvider);
    await Future<void>.delayed(Duration.zero);
    if (!mounted) {
      return;
    }

    final isCompact = _isCompactWidth(MediaQuery.sizeOf(context).width);
    final connected = isCompact
        ? await showModalBottomSheet<bool>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            backgroundColor: Colors.transparent,
            sheetAnimationStyle: OrlinMotion.sheetAnimation,
            builder: (context) => const _AddAccountSheet(),
          )
        : await showDialog<bool>(
            context: context,
            builder: (context) => const _AddAccountDialog(),
          );

    if (connected != true || !mounted) {
      return;
    }

    ref.invalidate(configuredAccountsProvider);
    _invalidateHomeData();
    final accountsResult = await ref.read(configuredAccountsProvider.future);
    if (accountsResult case Success(value: final accounts)) {
      await _syncNow(source: 'account setup', accounts: accounts);
    }
  }

  void _configurePeriodicRefresh(AppRefreshInterval interval) {
    if (_activeRefreshInterval == interval) {
      return;
    }

    _periodicRefreshTimer?.cancel();
    _activeRefreshInterval = interval;
    final duration = interval.duration;
    if (duration == null) {
      _log.info('Periodic refresh disabled');
      return;
    }

    _log.info('Periodic refresh scheduled interval=${interval.label}');
    _periodicRefreshTimer = Timer.periodic(duration, (_) {
      if (!mounted) {
        return;
      }
      _syncNow(source: 'periodic', showSnackBar: false);
    });
  }

  void _scheduleInitialSync() {
    if (!widget.syncOnStartup || _initialSyncScheduled) {
      return;
    }
    _initialSyncScheduled = true;
    _log.info('Startup refresh scheduled offset=0 min');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(_syncNow(source: 'startup', showSnackBar: false));
    });
  }

  ({String? selectedListId, _SmartListType? selectedSmartListType})
  _effectiveListsSelection(
    List<TaskCollection> collections, {
    required bool hasDetailPane,
  }) {
    if (_destination != _HomeDestination.lists) {
      return (
        selectedListId: _selectedListId,
        selectedSmartListType: _selectedSmartListType,
      );
    }
    if (!hasDetailPane || _listsSelectionClearedForOverview) {
      return (selectedListId: null, selectedSmartListType: null);
    }

    final collectionIds = {
      for (final collection in collections) collection.collectionId,
    };
    final selectedListId = _selectedListId;
    if (selectedListId != null && collectionIds.contains(selectedListId)) {
      return (selectedListId: selectedListId, selectedSmartListType: null);
    }

    final selectedSmartListType = _selectedSmartListType;
    if (selectedSmartListType != null) {
      return (
        selectedListId: null,
        selectedSmartListType: selectedSmartListType,
      );
    }

    final lastSelectedListId = _lastSelectedListId;
    if (lastSelectedListId != null &&
        collectionIds.contains(lastSelectedListId)) {
      return (selectedListId: lastSelectedListId, selectedSmartListType: null);
    }

    return (
      selectedListId: null,
      selectedSmartListType: _SmartListType.overdue,
    );
  }

  Future<void> _openTaskEditor(
    List<TaskCollection> collections, {
    required AppDateTimeFormatter dateTimeFormatter,
    required QuickAddInterpreter interpretTitle,
    Task? task,
    String? initialCollectionId,
  }) async {
    if (collections.isEmpty) {
      _showPlainSnackBar(context, 'No visible task list is available.');
      return;
    }

    final muteToTheme =
        (ref.read(calendarColorPreferencesControllerProvider).value ??
                const CalendarColorPreferences())
            .muteToTheme;
    final result = await _showPickerSurface<_TaskEditorResult>(
      context: context,
      builder: (context) {
        return _TaskEditorDialog(
          collections: collections,
          muteToTheme: muteToTheme,
          initialTask: task,
          initialCollectionId: initialCollectionId,
          dateTimeFormatter: dateTimeFormatter,
          interpretTitle: interpretTitle,
        );
      },
    );

    if (result == null) {
      return;
    }

    final repository = await ref.read(taskRepositoryProvider.future);
    final now = DateTime.now().toUtc();
    final accountId = _accountIdForCollection(collections, result.collectionId);
    final saveResult = task == null
        ? await repository.createTask(
            Task(
              localId: newTaskLocalId(),
              accountId: accountId,
              collectionId: result.collectionId,
              uid: newTaskUid(),
              title: result.title,
              description: result.description,
              status: TaskStatus.needsAction,
              dueAt: result.dueAt,
              dueIsDateOnly: result.dueIsDateOnly,
              reminderAt: result.reminderAt,
              recurrenceRule: result.recurrenceRule,
              repeatStartDate: result.repeatStartDate,
              priority: result.priority,
              createdAt: now,
              updatedAt: now,
              syncStatus: TaskSyncStatus.pendingCreate,
            ),
          )
        : await repository.updateTask(
            task.copyWith(
              collectionId: result.collectionId,
              title: result.title,
              description: result.description,
              clearDescription: result.description == null,
              dueAt: result.dueAt,
              dueIsDateOnly: result.dueIsDateOnly,
              clearDueAt: result.dueAt == null,
              reminderAt: result.reminderAt,
              clearReminderAt: result.reminderAt == null,
              recurrenceRule: result.recurrenceRule,
              repeatStartDate: result.repeatStartDate,
              clearRecurrenceRule: result.recurrenceRule == null,
              priority: result.priority,
              clearPriority: result.priority == null,
              updatedAt: now,
              clearLastSyncedAt: true,
              syncStatus: task.syncStatusAfterEdit,
            ),
          );

    switch (saveResult) {
      case Success(value: final savedTask):
        await ref
            .read(taskCreationPreferencesControllerProvider.notifier)
            .setLastUsedCollectionId(savedTask.collectionId);
        setState(() {
          // Creating a task returns to its list. Opening task detail here adds a
          // second, unrequested navigation step as the dialog closes.
          _selectedTaskId = task == null ? null : savedTask.localId;
          _selectedListId = savedTask.collectionId;
          _selectedSmartListType = null;
          _lastSelectedListId = savedTask.collectionId;
          _listsSelectionClearedForOverview = false;
        });
        await _clearTodayListFilter();
        _invalidateHomeData();
        final syncAccount = _accountForTask(savedTask);
        if (syncAccount != null) {
          await _pushPendingChanges(
            source: task == null ? 'create' : 'update',
            account: syncAccount,
          );
        }
      case Failure(:final error):
        if (!mounted) {
          return;
        }
        _showPlainSnackBar(context, error.message);
    }
  }

  String? _initialCollectionIdForNewTask(
    ({String? selectedListId, _SmartListType? selectedSmartListType})
    listsSelection,
    String? ambiguousCollectionId,
  ) {
    if (_destination == _HomeDestination.lists &&
        listsSelection.selectedListId != null) {
      return listsSelection.selectedListId;
    }
    return ambiguousCollectionId;
  }

  Future<bool> _createQuickTask(
    String title,
    String collectionId,
    List<TaskCollection> collections, {
    DateTime? dueAt,
    bool dueIsDateOnly = false,
  }) async {
    final trimmedTitle = title.trim();
    if (trimmedTitle.isEmpty) return false;
    final repository = await ref.read(taskRepositoryProvider.future);
    final now = DateTime.now().toUtc();
    final accountId = _accountIdForCollection(collections, collectionId);
    final result = await repository.createTask(
      Task(
        localId: newTaskLocalId(),
        accountId: accountId,
        collectionId: collectionId,
        uid: newTaskUid(),
        title: trimmedTitle,
        status: TaskStatus.needsAction,
        dueAt: dueAt,
        dueIsDateOnly: dueIsDateOnly,
        createdAt: now,
        updatedAt: now,
        syncStatus: TaskSyncStatus.pendingCreate,
      ),
    );
    return switch (result) {
      Success(value: final savedTask) => await _finishQuickTaskCreate(
        savedTask,
      ),
      Failure(:final error) => _showQuickTaskError(error.message),
    };
  }

  Future<bool> _finishQuickTaskCreate(Task task) {
    unawaited(
      ref
          .read(taskCreationPreferencesControllerProvider.notifier)
          .setLastUsedCollectionId(task.collectionId),
    );
    final account = _accountForTask(task);
    if (account != null) {
      unawaited(_pushPendingChanges(source: 'quick-create', account: account));
    }
    return Future.value(true);
  }

  bool _showQuickTaskError(String message) {
    if (mounted) {
      _showPlainSnackBar(context, message);
    }
    return false;
  }

  Future<void> _bulkScheduleTasks(
    List<Task> tasks, {
    required AppDateTimeFormatter dateTimeFormatter,
  }) async {
    if (tasks.isEmpty) return;
    final result = await _showPickerSurface<_ScheduleChoice>(
      context: context,
      builder: (context) => _SchedulePickerDialog(
        title: 'Schedule ${tasks.length} tasks',
        taskTitle: '${tasks.length} selected',
        initialValue: null,
        initialIsDateOnly: false,
        allowDateOnly: true,
        allowClear: true,
        dateTimeFormatter: dateTimeFormatter,
      ),
    );
    if (!mounted || result == null) return;
    final targets = result.dueAt == null
        ? tasks.where((task) => task.dueAt != null).toList()
        : tasks;
    if (targets.isEmpty) return;
    if (result.dueAt == null &&
        targets.any((task) => task.recurrenceRule != null)) {
      final confirmed = await _confirmRemoveRepeat(
        context,
        count: targets.length,
      );
      if (!confirmed || !mounted) return;
    }
    await _bulkUpdateTasks(
      targets,
      source: 'bulk-schedule',
      transform: (task) => _taskWithDue(
        task,
        result.dueAt,
        dateOnly: result.dateOnly,
        dateTimeFormatter: dateTimeFormatter,
      ),
    );
  }

  Future<void> _bulkMoveTasks(
    List<Task> tasks,
    List<TaskCollection> collections,
  ) async {
    if (tasks.isEmpty) return;
    final accountIds = tasks.map((task) => task.accountId).toSet();
    if (accountIds.length != 1) {
      _showQuickTaskError('Select tasks from one account to move them.');
      return;
    }
    final available = collections
        .where((collection) => collection.accountId == accountIds.single)
        .toList(growable: false);
    final result = await _showPickerSurface<String>(
      context: context,
      builder: (context) => _TaskListPickerDialog(
        taskTitle: '${tasks.length} selected',
        collections: available,
        collectionColorIndices: {
          for (final (index, collection) in collections.indexed)
            collection.collectionId: index,
        },
        initialCollectionId: tasks.first.collectionId,
      ),
    );
    if (!mounted || result == null) return;
    await _bulkUpdateTasks(
      tasks,
      source: 'bulk-move',
      transform: (task) => task.copyWith(collectionId: result),
    );
    await ref
        .read(taskCreationPreferencesControllerProvider.notifier)
        .setLastUsedCollectionId(result);
  }

  Future<void> _bulkPrioritizeTasks(List<Task> tasks) async {
    if (tasks.isEmpty) return;
    final result = await _showPickerSurface<int>(
      context: context,
      builder: (context) => _PriorityPickerDialog(
        taskTitle: '${tasks.length} selected',
        initialValue: null,
      ),
    );
    if (!mounted || result == null || result == _dialogCancelledPriority) {
      return;
    }
    await _bulkUpdateTasks(
      tasks,
      source: 'bulk-priority',
      transform: (task) => task.copyWith(
        priority: result == _dialogClearedPriority ? null : result,
        clearPriority: result == _dialogClearedPriority,
      ),
    );
  }

  Future<void> _bulkCompleteTasks(List<Task> tasks) async {
    // Together, not one after another: each row animates for ~0.5s, so N rows
    // in sequence took N x 0.5s before the selection cleared.
    final results = await Future.wait([
      for (final task in tasks.where((task) => !task.isCompleted))
        _toggleTaskCompletion(task, isCompleted: true),
    ]);
    if (results.every((saved) => saved)) {
      _bulkSelectionController.clear();
    }
  }

  Future<void> _bulkIncompleteTasks(List<Task> tasks) async {
    final results = await Future.wait([
      for (final task in tasks.where((task) => task.isCompleted))
        _toggleTaskCompletion(task, isCompleted: false),
    ]);
    if (results.every((saved) => saved)) {
      _bulkSelectionController.clear();
    }
  }

  Future<void> _bulkUpdateTasks(
    List<Task> tasks, {
    required String source,
    required Task Function(Task task) transform,
  }) async {
    final repository = await ref.read(taskRepositoryProvider.future);
    final changedTasks = <Task>[];
    for (final task in tasks) {
      final now = DateTime.now().toUtc();
      changedTasks.add(
        transform(task).copyWith(
          updatedAt: now,
          clearLastSyncedAt: true,
          syncStatus: task.syncStatusAfterEdit,
        ),
      );
    }

    if (repository case final TaskBatchWriter batchWriter) {
      final result = await batchWriter.updateTasks(changedTasks);
      switch (result) {
        case Success():
          break;
        case Failure(:final error):
          _showQuickTaskError(error.message);
          return;
      }
    } else {
      for (final task in changedTasks) {
        final result = await repository.updateTask(task);
        if (result case Failure(:final error)) {
          _showQuickTaskError(error.message);
          return;
        }
      }
    }

    _bulkSelectionController.clear();
    final changedAccounts = changedTasks.map((task) => task.accountId).toSet();
    for (final accountId in changedAccounts) {
      final account = widget.allAccounts
          .where((account) => account.accountId == accountId)
          .firstOrNull;
      if (account != null) {
        unawaited(_pushPendingChanges(source: source, account: account));
      }
    }
  }

  String _accountIdForCollection(
    List<TaskCollection> collections,
    String collectionId,
  ) {
    for (final collection in collections) {
      if (collection.collectionId == collectionId) {
        return collection.accountId;
      }
    }
    return widget.allAccounts.first.accountId;
  }

  Future<void> _openTaskListPicker(
    List<TaskCollection> collections, {
    required Task task,
  }) async {
    final availableCollections = collections
        .where((collection) => collection.accountId == task.accountId)
        .toList(growable: false);
    if (availableCollections.isEmpty) {
      _showPlainSnackBar(context, 'No visible task list is available.');
      return;
    }

    final result = await _showPickerSurface<String>(
      context: context,
      builder: (context) => _TaskListPickerDialog(
        taskTitle: task.title,
        collections: availableCollections,
        collectionColorIndices: {
          for (final (index, collection) in collections.indexed)
            collection.collectionId: index,
        },
        initialCollectionId: task.collectionId,
      ),
    );
    if (!mounted || result == null || result == task.collectionId) {
      return;
    }

    await _updateTaskFromDetail(
      task.copyWith(collectionId: result),
      source: 'update-list',
    );
  }

  Future<void> _openListEditor(TaskCollection collection) async {
    final calendarColorPreferences =
        ref.read(calendarColorPreferencesControllerProvider).value ??
        const CalendarColorPreferences();
    final result = _isCompactWidth(MediaQuery.sizeOf(context).width)
        ? await showModalBottomSheet<_EditListResult>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            sheetAnimationStyle: OrlinMotion.sheetAnimation,
            builder: (context) => _EditListBottomSheet(
              collection: collection,
              muteToTheme: calendarColorPreferences.muteToTheme,
            ),
          )
        : await showDialog<_EditListResult>(
            context: context,
            builder: (context) => _EditListDialog(
              collection: collection,
              muteToTheme: calendarColorPreferences.muteToTheme,
            ),
          );
    if (!mounted || result == null) {
      return;
    }

    final colorScheme = Theme.of(context).colorScheme;
    final repository = await ref.read(taskRepositoryProvider.future);
    final updatedCollection = collection.copyWith(
      displayName: result.displayName,
      calendarColorHex: calendarColorHexForSelection(
        colorScheme: colorScheme,
        selection: result.colorSelection,
      ),
      colorSelection: result.colorSelection,
      metadataSyncStatus: TaskCollectionMetadataSyncStatus.pendingUpdate,
      clearLastSyncedAt: true,
    );
    final saveResult = await repository.saveTaskCollection(updatedCollection);
    switch (saveResult) {
      case Success(value: final savedCollection):
        setState(() {
          _selectedListId = savedCollection.collectionId;
          _lastSelectedListId = savedCollection.collectionId;
          _selectedSmartListType = null;
        });
        _invalidateHomeData();
        final account = _accountForCollection(savedCollection);
        if (account != null) {
          await _pushPendingChanges(
            source: 'update-list-metadata',
            account: account,
          );
        }
      case Failure(:final error):
        if (!mounted) {
          return;
        }
        _showPlainSnackBar(context, error.message);
    }
  }

  Future<void> _openTaskDuePicker(
    Task task, {
    required AppDateTimeFormatter dateTimeFormatter,
  }) async {
    final schedule = ref.read(importedTaskScheduleProvider(task));
    final end = schedule?.derivedDue;
    final result = await _showPickerSurface<_ScheduleChoice>(
      context: context,
      builder: (context) => _SchedulePickerDialog(
        title: 'Schedule',
        taskTitle: task.title,
        initialValue: task.dueAt ?? end,
        initialIsDateOnly: end == null ? task.dueIsDateOnly : schedule!.dateOnly,
        allowDateOnly: true,
        allowClear: end == null,
        dateTimeFormatter: dateTimeFormatter,
      ),
    );
    if (!mounted || result == null) {
      return;
    }

    // Save without changing the minute shown in the picker must preserve
    // the original duration, including seconds the picker cannot display.
    if (end != null &&
        result.dateOnly == schedule!.dateOnly &&
        result.dueAt == end.copyWith(second: 0, millisecond: 0, microsecond: 0)) {
      return;
    }
    if (result.dueAt == null) {
      if (task.dueAt == null) return;
      if (task.recurrenceRule != null) {
        final confirmed = await _confirmRemoveRepeat(context);
        if (!confirmed || !mounted) return;
      }
    }
    final today = dateTimeFormatter.displayDateTime(DateTime.now());
    final wasOnToday = _taskBelongsOnToday(task, today, dateTimeFormatter);
    final rescheduled = _taskWithDue(
      task,
      result.dueAt,
      dateOnly: result.dateOnly,
      dateTimeFormatter: dateTimeFormatter,
    );
    final reminderMoved = rescheduled.reminderAt != task.reminderAt;
    await _updateTaskFromDetail(
      rescheduled,
      source: 'update-due',
      expectedSchedule: task,
      onSaved: (savedTask) {
        final leftToday =
            _destination == _HomeDestination.today &&
            wasOnToday &&
            !_taskBelongsOnToday(savedTask, today, dateTimeFormatter);
        if (!leftToday && !reminderMoved) {
          return;
        }
        if (end != null) {
          // Undo can only restore editable fields. A completed PUT has
          // already replaced the imported duration with a deadline.
          _showPlainSnackBar(context, 'Due date set. Duration replaced.');
          return;
        }
        _showDueChangedSnackBar(
          task: savedTask,
          previousTask: task,
          previousReminderAt: reminderMoved ? task.reminderAt : null,
          reminderMoved: reminderMoved,
          dateTimeFormatter: dateTimeFormatter,
        );
      },
    );
  }

  Future<bool> _rescheduleTodayTask(
    Task task,
    TodayGroup group, {
    required int targetIndex,
    required List<Task> visibleTasks,
    required AppDateTimeFormatter dateTimeFormatter,
    required TaskCreationPreferences taskCreationPreferences,
  }) async {
    if (group == TodayGroup.overdue ||
        group == TodayGroup.anytime ||
        group == TodayGroup.completed) {
      return false;
    }

    final now = DateTime.now();
    final currentGroup = _todayGroupForTask(
      task,
      now: now,
      dateTimeFormatter: dateTimeFormatter,
    );
    final dueAt = currentGroup == group
        ? task.dueAt
        : _todayDueTimeForQuickSet(
            group: group,
            now: now,
            preferences: taskCreationPreferences,
            dateTimeFormatter: dateTimeFormatter,
          );
    if (dueAt == null) {
      return false;
    }

    // Before the cut-off the afternoon and evening tasks are shown (and
    // classified) as one "later" group, so they are the new neighbours of a task
    // dropped into either band.
    bool isNeighbour(TodayGroup candidateGroup) =>
        candidateGroup == group ||
        (candidateGroup == TodayGroup.later &&
            (group == TodayGroup.afternoon || group == TodayGroup.evening));
    final targetTasks = [
      for (final candidate in visibleTasks)
        if (candidate.localId != task.localId &&
            isNeighbour(
              _todayGroupForTask(
                candidate,
                now: now,
                dateTimeFormatter: dateTimeFormatter,
              ),
            ))
          candidate,
    ];
    final insertionIndex = targetIndex.clamp(0, targetTasks.length);
    targetTasks.insert(insertionIndex, task);
    final repository = await ref.read(taskRepositoryProvider.future);

    // One write (and so one reload of the lists) instead of two: the moved task
    // takes its new due time and order, and a sibling is only rewritten when
    // its order actually changes.
    final movedGroup = currentGroup != group;
    final saveTime = DateTime.now().toUtc();
    final latest = await _latestTaskSnapshot(repository, task.localId) ?? task;
    final changes = <Task>[
      for (final (index, candidate) in targetTasks.indexed)
        if (candidate.localId == task.localId)
          latest.copyWith(
            manualOrder: index,
            dueAt: movedGroup ? dueAt : latest.dueAt,
            // A move into a time band sets a timed due (a quick-set time).
            dueIsDateOnly: movedGroup ? false : latest.dueIsDateOnly,
            reminderAt: movedGroup
                ? _reminderFollowingDue(
                    reminderAt: latest.reminderAt,
                    oldDueAt: latest.dueAt,
                    oldDueIsDateOnly: latest.dueIsDateOnly,
                    newDueAt: dueAt,
                    newDueIsDateOnly: false,
                    dateTimeFormatter: dateTimeFormatter,
                  )
                : latest.reminderAt,
            updatedAt: movedGroup ? saveTime : latest.updatedAt,
            clearLastSyncedAt: movedGroup,
            syncStatus: movedGroup
                ? latest.syncStatusAfterEdit
                : latest.syncStatus,
          )
        else if (candidate.manualOrder != index)
          candidate.copyWith(manualOrder: index),
    ];
    final writeResult = repository is TaskBatchWriter
        ? await (repository as TaskBatchWriter).updateTasks(changes)
        : await _updateTasksIndividually(repository, changes);
    if (writeResult case Failure(:final error)) {
      if (mounted) {
        _showPlainSnackBar(context, error.message);
      }
      return false;
    }

    _invalidateHomeData();
    if (movedGroup) {
      final syncAccount = _accountForTask(latest);
      if (syncAccount != null) {
        unawaited(
          _pushPendingChanges(
            source: 'today-column-reschedule',
            account: syncAccount,
          ),
        );
      }
    }
    return true;
  }

  Future<Result<List<Task>>> _updateTasksIndividually(
    TaskRepository repository,
    List<Task> tasks,
  ) async {
    final saved = <Task>[];
    for (final task in tasks) {
      final result = await repository.updateTask(task);
      switch (result) {
        case Success(value: final value):
          saved.add(value);
        case Failure(:final error):
          return Failure(error);
      }
    }
    return Success(saved);
  }

  Future<void> _openTaskRepeatPicker(
    Task task, {
    required AppDateTimeFormatter dateTimeFormatter,
  }) async {
    final result = await _showPickerSurface<_RepeatChoice>(
      context: context,
      builder: (context) => _RepeatPickerDialog(
        taskTitle: task.title,
        sourceTask: task,
        initialValue: task.recurrenceRule,
        dueWeekday: _dueWeekday(
          task.dueAt,
          task.dueIsDateOnly,
          dateTimeFormatter,
        ),
        dateTimeFormatter: dateTimeFormatter,
      ),
    );
    if (!mounted || result == null) {
      return;
    }

    await _updateTaskFromDetail(
      task.copyWith(
        recurrenceRule: result.rule,
        dueAt: result.newDue,
        dueIsDateOnly: result.newDue == null ? null : true,
        clearRecurrenceRule: result.rule == null,
      ),
      source: 'update-repeat',
      expectedSchedule: task,
    );
  }

  Future<void> _openTaskReminderPicker(
    Task task, {
    required AppDateTimeFormatter dateTimeFormatter,
  }) async {
    final result = await _showPickerSurface<DateTime?>(
      context: context,
      builder: (context) => _ReminderPickerDialog(
        taskTitle: task.title,
        dueAt: task.dueAt,
        dueIsDateOnly: task.dueIsDateOnly,
        initialValue: task.reminderAt,
        dateTimeFormatter: dateTimeFormatter,
      ),
    );
    if (!mounted || result == null) {
      return;
    }

    await _updateTaskFromDetail(
      task.copyWith(
        reminderAt: result == _dialogClearedDateTime ? null : result,
        clearReminderAt: result == _dialogClearedDateTime,
      ),
      source: 'update-reminder',
    );
  }

  Future<void> _openTaskPriorityPicker(Task task) async {
    final result = await _showPickerSurface<int>(
      context: context,
      builder: (context) => _PriorityPickerDialog(
        taskTitle: task.title,
        initialValue: task.priority,
      ),
    );
    if (!mounted || result == null || result == _dialogCancelledPriority) {
      return;
    }

    await _updateTaskFromDetail(
      task.copyWith(
        priority: result == _dialogClearedPriority ? null : result,
        clearPriority: result == _dialogClearedPriority,
      ),
      source: 'update-priority',
    );
  }

  Future<void> _updateTaskFromDetail(
    Task task, {
    required String source,
    Task? expectedSchedule,
    ValueChanged<Task>? onSaved,
  }) async {
    final repository = await ref.read(taskRepositoryProvider.future);
    final latestTask = await _latestTaskSnapshot(repository, task.localId);
    if (!mounted) return;
    // A delayed edit or Schedule Undo must never recreate a deleted task.
    if (latestTask == null) {
      _showQuickTaskError('Could not find this task. Check your list.');
      return;
    }
    // Due edits and Undo also write the reminder from the original snapshot.
    final writesReminder = source == 'update-due' || source == 'undo-due';
    if (expectedSchedule != null &&
        (latestTask.recurrenceRule != expectedSchedule.recurrenceRule ||
            latestTask.dueAt != expectedSchedule.dueAt ||
            latestTask.dueIsDateOnly != expectedSchedule.dueIsDateOnly ||
            ref.read(importedTaskScheduleProvider(latestTask)) !=
                ref.read(importedTaskScheduleProvider(expectedSchedule)) ||
            (writesReminder &&
                latestTask.reminderAt != expectedSchedule.reminderAt) ||
            latestTask.repeatStartDate != expectedSchedule.repeatStartDate)) {
      _showQuickTaskError('The schedule changed. Open the task to review it.');
      return;
    }
    final taskToSave = _mergeDetailEdit(
      latest: latestTask,
      edited: task,
      source: source,
    );
    final now = DateTime.now().toUtc();
    final result = await repository.updateTask(
      taskToSave.copyWith(
        updatedAt: now,
        clearLastSyncedAt: true,
        syncStatus: taskToSave.syncStatusAfterEdit,
      ),
    );

    switch (result) {
      case Success(value: final savedTask):
        if (!mounted) return;
        // Saving the field that just lost focus can finish after the user
        // switched rows or entered selection. Keep their current context.
        if (_selectedTaskId == task.localId) {
          setState(() {
            _selectedTaskId = savedTask.localId;
            if (_selectedSmartListType == null) {
              _selectedListId = savedTask.collectionId;
              _lastSelectedListId = savedTask.collectionId;
            }
          });
          if (source == 'update-list') await _clearTodayListFilter();
        }
        if (!mounted) return;
        _invalidateHomeData();
        onSaved?.call(savedTask);
        final syncAccount = _accountForTask(savedTask);
        if (syncAccount != null) {
          await _pushPendingChanges(source: source, account: syncAccount);
        }
      case Failure(:final error):
        if (!mounted) {
          return;
        }
        _showPlainSnackBar(context, error.message);
    }
  }

  void _showDueChangedSnackBar({
    required Task task,
    required Task previousTask,
    required AppDateTimeFormatter dateTimeFormatter,
    DateTime? previousReminderAt,
    bool reminderMoved = false,
  }) {
    final dueAt = task.displayDue(dateTimeFormatter);
    if (dueAt == null || !mounted) {
      return;
    }
    final colorScheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: OrlinMotion.snackbar,
          persist: false,
          behavior: SnackBarBehavior.floating,
          margin: _floatingSnackBarMargin(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(OrlinRadii.xs),
          ),
          backgroundColor: colorScheme.inverseSurface,
          showCloseIcon: true,
          closeIconColor: colorScheme.onInverseSurface,
          content: Text(
            'Due ${dateTimeFormatter.formatHumanDate(dueAt)}.'
            '${reminderMoved ? ' Reminder moved with it.' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: colorScheme.onInverseSurface),
          ),
          action: SnackBarAction(
            label: 'Undo',
            textColor: colorScheme.inversePrimary,
            onPressed: () {
              unawaited(
                _updateTaskFromDetail(
                  task.copyWith(
                    dueAt: previousTask.dueAt,
                    dueIsDateOnly: previousTask.dueIsDateOnly,
                    clearDueAt: previousTask.dueAt == null,
                    repeatStartDate: previousTask.repeatStartDate,
                    reminderAt: reminderMoved ? previousReminderAt : null,
                    clearReminderAt:
                        reminderMoved && previousReminderAt == null,
                  ),
                  source: 'undo-due',
                  expectedSchedule: task,
                ),
              );
            },
          ),
        ),
      );
  }

  Future<Task?> _latestTaskSnapshot(
    TaskRepository repository,
    String localId,
  ) async {
    final tasksResult = await repository.loadTasks();
    return switch (tasksResult) {
      Success(value: final tasks) => _taskByLocalId(tasks, localId),
      Failure() => null,
    };
  }

  Task? _taskByLocalId(List<Task> tasks, String localId) {
    for (final task in tasks) {
      if (task.localId == localId) {
        return task;
      }
    }
    return null;
  }

  Future<void> _updateTaskTitle(Task task, String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty || trimmed == task.title) {
      return;
    }
    await _updateTaskFromDetail(task.copyWith(title: trimmed), source: 'title');
  }

  Future<void> _updateTaskNotes(Task task, String notes) async {
    final trimmed = notes.trim();
    if (trimmed == (task.description ?? '')) {
      return;
    }
    await _updateTaskFromDetail(
      task.copyWith(
        description: trimmed.isEmpty ? null : trimmed,
        clearDescription: trimmed.isEmpty,
      ),
      source: 'notes',
    );
  }

  Future<void> _duplicateTask(Task task) async {
    final repository = await ref.read(taskRepositoryProvider.future);
    final now = DateTime.now().toUtc();
    final copy = Task(
      localId: newTaskLocalId(),
      accountId: task.accountId,
      collectionId: task.collectionId,
      uid: newTaskUid(),
      title: '${task.title} copy',
      description: task.description,
      status: TaskStatus.needsAction,
      dueAt: task.dueAt,
      dueIsDateOnly: task.dueIsDateOnly,
      reminderAt: task.reminderAt,
      recurrenceRule: task.recurrenceRule,
      repeatStartDate: task.repeatStartDate,
      priority: task.priority,
      createdAt: now,
      updatedAt: now,
      syncStatus: TaskSyncStatus.pendingCreate,
    );
    final result = await repository.createTask(copy);

    switch (result) {
      case Success(value: final savedTask):
        setState(() {
          _selectedTaskId = savedTask.localId;
          _selectedListId = savedTask.collectionId;
          _lastSelectedListId = savedTask.collectionId;
        });
        await _clearTodayListFilter();
        _invalidateHomeData();
        final syncAccount = _accountForTask(savedTask);
        if (syncAccount != null) {
          await _pushPendingChanges(source: 'duplicate', account: syncAccount);
        }
      case Failure(:final error):
        if (!mounted) {
          return;
        }
        _showPlainSnackBar(context, error.message);
    }
  }

  void _openNotificationPayload(String payload) {
    if (payload == todayOverdueNotificationPayload) {
      _bulkSelectionController.clear();
      setState(() {
        _destination = _HomeDestination.today;
        _selectedTaskId = null;
      });
      return;
    }

    const taskPayloadPrefix = 'task:';
    if (!payload.startsWith(taskPayloadPrefix)) {
      return;
    }
    final localId = payload.substring(taskPayloadPrefix.length);
    if (localId.isEmpty) {
      return;
    }
    _bulkSelectionController.clear();
    setState(() {
      _destination = _HomeDestination.today;
      _selectedTaskId = localId;
    });
  }

  void _rehydrateNotifications(
    List<Task> tasks,
    NotificationPreferences preferences,
    AppDateTimeFormatter dateTimeFormatter,
  ) {
    if (_notificationsRehydrated) {
      return;
    }
    _notificationsRehydrated = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(
        _rehydrateCachedNotifications(tasks, preferences, dateTimeFormatter),
      );
    });
  }

  Future<void> _rehydrateCachedNotifications(
    List<Task> tasks,
    NotificationPreferences preferences,
    AppDateTimeFormatter dateTimeFormatter,
  ) async {
    try {
      final notificationService = ref.read(taskNotificationServiceProvider);
      _log.info('Startup notification summary reconciliation started');
      final overdueCount = _overdueTaskCount(
        tasks,
        dateTimeFormatter,
        notificationService.clock.now(),
      );
      if (preferences.remindersEnabled) {
        final prepared = await notificationService.prepareForReminders(
          cachedTasks: tasks,
        );
        if (prepared case Failure()) {
          return;
        }
        if (overdueCount > 0) {
          await notificationService.showOverdueSummary(
            overdueCount: overdueCount,
            showUserFeedback: false,
          );
        } else {
          await notificationService.cancelOverdueSummary();
        }
      } else {
        await notificationService.cancelAllPending(showUserFeedback: false);
        await notificationService.cancelOverdueSummary();
      }
      _log.info('Startup notification summary reconciliation completed');
    } on Object catch (error) {
      _log.warning(
        'Startup notification rehydration failed type=${error.runtimeType}',
      );
    }
  }

  int _overdueTaskCount(
    List<Task> tasks,
    AppDateTimeFormatter dateTimeFormatter,
    DateTime now,
  ) {
    return tasks.where((task) {
      return task.dueAt != null &&
          !task.isCompleted &&
          task.syncStatus != TaskSyncStatus.pendingDelete &&
          _isTaskOverdue(dateTimeFormatter, task, now);
    }).length;
  }

  CalDavAccount? _accountForTask(Task task) {
    for (final account in widget.allAccounts) {
      if (account.accountId == task.accountId) {
        return account;
      }
    }
    return null;
  }

  CalDavAccount? _accountForCollection(TaskCollection collection) {
    for (final account in widget.allAccounts) {
      if (account.accountId == collection.accountId) {
        return account;
      }
    }
    return null;
  }

  void _invalidateHomeData() {
    ref.invalidate(cachedAccountsHomeDataProvider(widget.allAccounts));
    for (final account in widget.allAccounts) {
      ref.invalidate(cachedHomeDataProvider(account.accountId));
    }
  }

  void _logThemeSnapshot({
    required ColorScheme colorScheme,
    required Brightness themeMode,
  }) {
    if (_loggedThemeSnapshot) {
      return;
    }
    _loggedThemeSnapshot = true;
    _log.info(
      'Theme snapshot brightness=${themeMode.name} '
      'surface=${_colorHex(colorScheme.surface)} '
      'surfaceContainerLow=${_colorHex(colorScheme.surfaceContainerLow)} '
      'surfaceContainer=${_colorHex(colorScheme.surfaceContainer)} '
      'onSurface=${_colorHex(colorScheme.onSurface)} '
      'onSurfaceVariant=${_colorHex(colorScheme.onSurfaceVariant)}',
    );
  }

  void _logWindowSize(BuildContext context, Size size) {
    if (!size.width.isFinite || !size.height.isFinite) {
      return;
    }
    if (_lastLoggedWindowSize == size) {
      return;
    }
    _lastLoggedWindowSize = size;
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final physicalSize = size * devicePixelRatio;
    _log.info(
      'Window size changed '
      'width=${size.width.toStringAsFixed(0)}dp '
      'height=${size.height.toStringAsFixed(0)}dp '
      'devicePixelRatio=${devicePixelRatio.toStringAsFixed(2)} '
      'physicalWidth=${physicalSize.width.toStringAsFixed(0)}px '
      'physicalHeight=${physicalSize.height.toStringAsFixed(0)}px',
    );
  }

  String _colorHex(Color color) {
    return '#${color.toARGB32().toRadixString(16).padLeft(8, '0')}';
  }

  Future<void> _setAccountEnabled(CalDavAccount account, bool isEnabled) async {
    final repository = await ref.read(accountRepositoryProvider.future);
    final result = await repository.setAccountEnabled(
      accountId: account.accountId,
      isEnabled: isEnabled,
    );
    if (!mounted) {
      return;
    }

    switch (result) {
      case Success():
        ref.invalidate(configuredAccountsProvider);
        _invalidateHomeData();
        if (isEnabled) {
          await _syncNow(
            source: 'account enabled',
            accounts: [
              CalDavAccount(
                accountId: account.accountId,
                displayName: account.displayName,
                serverUrl: account.serverUrl,
                principalUrl: account.principalUrl,
                homeSetUrl: account.homeSetUrl,
                createdAt: account.createdAt,
                updatedAt: account.updatedAt,
                isEnabled: true,
              ),
            ],
          );
        }
        if (!mounted) {
          return;
        }
        _showPlainSnackBar(
          context,
          isEnabled
              ? '${account.displayName} enabled.'
              : '${account.displayName} paused.',
        );
      case Failure(:final error):
        _showPlainSnackBar(context, error.message);
    }
  }

  Future<Result<void>> _renameAccount({
    required CalDavAccount account,
    required String displayName,
  }) async {
    final trimmedDisplayName = displayName.trim();
    if (trimmedDisplayName.isEmpty) {
      return const Failure(
        AppError(
          code: AppErrorCode.validationFailed,
          message: 'Enter an account name.',
        ),
      );
    }

    final repository = await ref.read(accountRepositoryProvider.future);
    final result = await repository.updateAccountDisplayName(
      accountId: account.accountId,
      displayName: trimmedDisplayName,
    );
    if (result case Failure()) {
      return result;
    }

    _log.info('Renamed account');
    ref.invalidate(configuredAccountsProvider);
    _invalidateHomeData();
    return const Success(null);
  }

  Future<Result<void>> _reconnectAccount({
    required CalDavAccount account,
    required String password,
  }) async {
    final credentialStore = ref.read(secureCredentialStoreProvider);
    final usernameResult = await credentialStore.read(
      accountId: account.accountId,
      kind: CredentialKind.username,
    );
    if (usernameResult case Failure(:final error)) {
      return Failure(error);
    }
    final username = (usernameResult as Success<String?>).value;
    if (username == null || username.trim().isEmpty) {
      return const Failure(
        AppError(
          code: AppErrorCode.authenticationFailed,
          message: 'Reconnect your account to restore sync.',
        ),
      );
    }

    final problem = calDavCredentialError(username, password);
    if (problem != null) return Failure(problem);

    final calDavService = ref.read(calDavDiscoveryServiceProvider);
    final validation = await calDavService.validateAccount(
      serverUrl: account.serverUrl,
      username: username.trim(),
      password: password,
    );
    if (validation case Failure(:final error)) {
      _log.warning('Reconnect validation failed code=${error.code.name}');
      return Failure(error);
    }

    final discovery = (validation as Success<CalDavDiscoveryResult>).value;
    final now = DateTime.now().toUtc();
    final updatedAccount = CalDavAccount(
      accountId: account.accountId,
      displayName: account.displayName,
      serverUrl: discovery.serverUrl,
      principalUrl: discovery.principalUrl,
      homeSetUrl: discovery.homeSetUrl ?? account.homeSetUrl,
      createdAt: account.createdAt,
      updatedAt: now,
      isEnabled: true,
    );
    final repository = await ref.read(accountRepositoryProvider.future);
    final accountUpdate = await repository.updateAccountConnection(
      updatedAccount,
    );
    if (accountUpdate case Failure(:final error)) {
      return Failure(error);
    }

    final usernameWrite = await credentialStore.write(
      accountId: account.accountId,
      kind: CredentialKind.username,
      value: username.trim(),
    );
    if (usernameWrite case Failure(:final error)) {
      return Failure(error);
    }
    final passwordWrite = await credentialStore.write(
      accountId: account.accountId,
      kind: CredentialKind.password,
      value: password,
    );
    if (passwordWrite case Failure(:final error)) {
      return Failure(error);
    }

    _log.info('Reconnect saved credentials');
    ref.invalidate(configuredAccountsProvider);
    _invalidateHomeData();
    await _syncNow(source: 'reconnect', accounts: [updatedAccount]);
    return const Success(null);
  }

  Future<Result<void>> _removeAccount(CalDavAccount account) async {
    final repository = await ref.read(accountRepositoryProvider.future);
    final credentialStore = ref.read(secureCredentialStoreProvider);
    final credentialsResult = await credentialStore.deleteAccountCredentials(
      account.accountId,
    );
    if (credentialsResult case Failure(:final error)) {
      return Failure(error);
    }
    final clearResult = await repository.clearAccount(account.accountId);
    if (clearResult case Failure(:final error)) {
      return Failure(error);
    }

    _log.info('Removed account');
    setState(() {
      _selectedListId = null;
      _selectedTaskId = null;
      _todayChipSnapshotCollectionIds = null;
      _accountSyncStatuses.remove(account.accountId);
    });
    await _clearTodayListFilter();
    ref.invalidate(configuredAccountsProvider);
    _invalidateHomeData();
    return const Success(null);
  }

  Future<bool> _toggleTaskCompletion(Task task, {bool? isCompleted}) async {
    if (_pendingTaskCompletionStates.containsKey(task.localId)) {
      return false;
    }

    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final transitionDuration = disableAnimations
        ? Duration.zero
        : OrlinMotion.complete;
    final isCompleting = isCompleted ?? !task.isCompleted;
    _taskCompletionViewState.setValue(task.localId, isCompleting);
    setState(() {
      _pendingTaskCompletionStates[task.localId] = isCompleting;
    });
    if (transitionDuration > Duration.zero) {
      await Future<void>.delayed(transitionDuration);
    }
    if (!mounted) {
      return false;
    }
    setState(() {
      _departingTaskIds.add(task.localId);
    });
    if (transitionDuration > Duration.zero) {
      await Future<void>.delayed(transitionDuration);
    }
    if (!mounted) {
      return false;
    }

    final repository = await ref.read(taskRepositoryProvider.future);
    final now = DateTime.now().toUtc();
    final result = await setTaskCompletion(
      repository,
      task,
      completed: isCompleting,
      now: now,
    );

    switch (result) {
      case Success(value: final savedTask):
        final syncAccount = _accountForTask(savedTask);
        if (!mounted) return true;
        if (savedTask.isCompleted != isCompleting) {
          _taskCompletionViewState.clear(task.localId);
        }
        if (_selectedTaskId == task.localId) {
          setState(() => _selectedTaskId = savedTask.localId);
        }
        _invalidateHomeData();
        if (!disableAnimations) {
          await Future<void>.delayed(OrlinMotion.state);
        }
        if (!mounted) {
          return true;
        }
        setState(() {
          _pendingTaskCompletionStates.remove(task.localId);
          _departingTaskIds.remove(task.localId);
        });
        if (syncAccount != null) {
          // The change is already saved on this device. Push in the background:
          // awaiting the network here made a bulk action wait one round trip
          // per task. Concurrent calls coalesce in _pushPendingChanges.
          unawaited(
            _pushPendingChanges(
              source: isCompleting ? 'complete' : 'uncomplete',
              account: syncAccount,
            ),
          );
        }
        return true;
      case Failure(:final error):
        if (!mounted) {
          return false;
        }
        _taskCompletionViewState.clear(task.localId);
        setState(() {
          _pendingTaskCompletionStates.remove(task.localId);
          _departingTaskIds.remove(task.localId);
        });
        _showPlainSnackBar(context, error.message);
        return false;
    }
  }

  Future<bool> _confirmTaskDeletion(List<Task> tasks) {
    final count = tasks.length;
    final label = count == 1 ? 'Delete task' : 'Delete $count tasks';
    final subject = count == 1
        ? '"${tasks.single.title}"'
        : 'These $count tasks';
    final repeats = tasks.any((task) => task.recurrenceRule != null);
    return _showDestructiveConfirm(
      context,
      title: '$label?',
      body:
          '$subject will be deleted from this device and your server. '
          '${repeats ? 'Deleting a repeating task removes the whole series. ' : ''}'
          "This can't be undone.",
      confirmLabel: label,
    );
  }

  Future<void> _deleteSelectedTasks(List<Task> tasks) async {
    if (_deletingSelection || tasks.isEmpty) return;
    _deletingSelection = true;
    try {
      if (!await _confirmTaskDeletion(tasks) || !mounted) return;
      final Object repository = await ref.read(taskRepositoryProvider.future);
      if (!mounted) return;
      if (repository is! TaskBatchDeleter) {
        _showQuickTaskError('Could not delete the selected tasks safely.');
        return;
      }
      final result = await repository.deleteTasks(tasks);
      if (!mounted) return;
      if (result case Failure(:final error)) {
        _showQuickTaskError(error.message);
        return;
      }
      _bulkSelectionController.deselectAll(tasks.map((task) => task.localId));
      _invalidateHomeData();
    } finally {
      _deletingSelection = false;
    }
    final accountIds = tasks.map((task) => task.accountId).toSet();
    for (final account in widget.allAccounts) {
      if (!mounted) return;
      if (accountIds.contains(account.accountId)) {
        await _pushPendingChanges(source: 'bulk-delete', account: account);
      }
    }
  }

  Future<void> _deleteTask(Task task) async {
    final confirmed = await _confirmTaskDeletion([task]);
    if (!confirmed || !mounted) {
      return;
    }

    final repository = await ref.read(taskRepositoryProvider.future);
    final result = await repository.deleteTask(task.localId);
    switch (result) {
      case Success():
        setState(() {
          if (_selectedTaskId == task.localId) {
            _selectedTaskId = null;
          }
        });
        _invalidateHomeData();
        final syncAccount = _accountForTask(task);
        if (syncAccount != null) {
          await _pushPendingChanges(source: 'delete', account: syncAccount);
        }
      case Failure(:final error):
        if (!mounted) {
          return;
        }
        _showPlainSnackBar(context, error.message);
    }
  }

  Future<void> _syncFromMenu() {
    final retry = ref.read(syncStatusProvider) is FailedSyncState;
    return _syncNow(source: retry ? 'retry' : 'manual');
  }

  Future<void> _syncNow({
    required String source,
    bool showSnackBar = true,
    List<CalDavAccount>? accounts,
  }) async {
    if (_isSyncing) {
      // Preserve explicit Retry through a busy sync. A queued automatic
      // refresh must never borrow the running request's retry permission.
      if (_isUserInitiatedSyncSource(source)) {
        _queuedSyncSource = source;
      } else {
        _queuedSyncSource ??= 'queued';
      }
      _log.info(
        'Sync request queued because sync is already running source=$source',
      );
      return;
    }
    if (!_checkDeviceZone()) return;
    _log.info('Sync requested source=$source');

    setState(() {
      _isSyncing = true;
    });
    ref
        .read(syncStatusProvider.notifier)
        .setState(SyncingSyncState(lastSyncedAt: _lastSyncedAt));

    final syncService = await ref.read(taskSyncServiceProvider.future);
    final syncAccounts = accounts ?? widget.allAccounts;
    final syncResults =
        <({CalDavAccount account, Result<TaskSyncSummary> result})>[];
    for (final account in syncAccounts.where((account) => account.isEnabled)) {
      try {
        syncResults.add((
          account: account,
          result: await syncService.syncAccount(
            account,
            userInitiated: _isUserInitiatedSyncSource(source),
          ),
        ));
      } on Object catch (error) {
        _log.severe('Sync failed unexpectedly type=${error.runtimeType}');
        syncResults.add((
          account: account,
          result: Failure(
            AppError(
              code: AppErrorCode.unknown,
              message: 'Sync failed unexpectedly. Try again in a moment.',
              cause: error,
            ),
          ),
        ));
      }
    }
    await _showSyncResults(
      source: source,
      showSnackBar: showSnackBar,
      syncResults: syncResults,
    );
  }

  Future<void> _pushPendingChanges({
    required String source,
    required CalDavAccount account,
  }) async {
    if (_isSyncing) {
      _queuedSyncSource ??= 'queued';
      _log.info(
        'Push request queued because sync is already running source=$source',
      );
      return;
    }
    if (!_checkDeviceZone()) return;
    _log.info('Push requested source=$source');

    setState(() {
      _isSyncing = true;
    });
    ref
        .read(syncStatusProvider.notifier)
        .setState(SyncingSyncState(lastSyncedAt: _lastSyncedAt));

    final syncService = await ref.read(taskSyncServiceProvider.future);
    late final Result<TaskSyncSummary> result;
    try {
      result = await syncService.pushAccountChanges(account);
    } on Object catch (error) {
      _log.severe('Push failed unexpectedly type=${error.runtimeType}');
      result = Failure(
        AppError(
          code: AppErrorCode.unknown,
          message: 'Sync failed unexpectedly. Try again in a moment.',
          cause: error,
        ),
      );
    }
    await _showSyncResults(
      source: source,
      showSnackBar: true,
      syncResults: [(account: account, result: result)],
    );
  }

  Future<void> _showSyncResults({
    required String source,
    required bool showSnackBar,
    required List<({CalDavAccount account, Result<TaskSyncSummary> result})>
    syncResults,
  }) async {
    final summaries = <TaskSyncSummary>[];
    var firstErrorMessage = '';
    AppErrorCode? firstErrorCode;
    final failedAccounts = <CalDavAccount>[];
    final statusEntries = <_AccountSyncStatus>[];
    final now = DateTime.now().toUtc();

    for (final item in syncResults) {
      switch (item.result) {
        case Success(value: final summary):
          summaries.add(summary);
          statusEntries.add(
            _AccountSyncStatus(
              label: summary.hasWarnings ? 'Warning' : 'Synced',
              message: summary.hasWarnings
                  ? _syncWarningMessage(summary)
                  : _syncSummaryMessage(summary),
              updatedAt: now,
            ),
          );
          _log.info(
            'Account sync result pushed=${summary.pushedChanges} '
            'lists=${summary.refreshedLists} tasks=${summary.refreshedTasks} '
            'warnings=${summary.warnings.length}',
          );
        case Failure(:final error):
          failedAccounts.add(item.account);
          firstErrorCode ??= error.code;
          firstErrorMessage = firstErrorMessage.isEmpty
              ? error.message
              : firstErrorMessage;
          statusEntries.add(
            _AccountSyncStatus(
              label: 'Failed',
              message: error.message,
              updatedAt: now,
            ),
          );
          _log.warning('Account sync failed code=${error.code.name}');
      }
    }

    if (!mounted) {
      return;
    }

    setState(() {
      _isSyncing = false;
      for (var index = 0; index < syncResults.length; index += 1) {
        _accountSyncStatuses[syncResults[index].account.accountId] =
            statusEntries[index];
      }
    });
    if (_zoneCheckQueued) {
      _zoneCheckQueued = false;
      _checkDeviceZone(resume: true);
    }
    unawaited(_reconcileCompletionViewState());
    if (failedAccounts.isNotEmpty) {
      final isPersistent = _isPersistentSyncFailure(firstErrorCode);
      ref
          .read(syncStatusProvider.notifier)
          .setState(
            FailedSyncState(
              reason: firstErrorMessage.isEmpty
                  ? 'Sync failed. Check your server connection.'
                  : firstErrorMessage,
              isPersistent: isPersistent,
              lastSyncedAt: _lastSyncedAt,
            ),
          );
      if (showSnackBar && !isPersistent) {
        _showTransientSyncFailureSnackBar(switch (firstErrorCode) {
          AppErrorCode.insufficientStorage ||
          AppErrorCode.accessDenied ||
          AppErrorCode.writeRejected ||
          AppErrorCode.localCacheError ||
          AppErrorCode.serverUnavailable => firstErrorMessage,
          AppErrorCode.taskCollectionNotFound =>
            'CalDAV returned no task lists. Your saved lists have been kept.',
          _ => 'Sync failed. Check your server connection.',
        });
      }
    } else {
      _lastSyncedAt = now;
      var queuedCount = 0;
      String? queueWarning = summaries.any((s) => s.storageBlockedCount > 0)
          ? TaskSyncSummary.storageWarning
          : null;
      try {
        final queue = await _loadQueuedSyncState();
        if (!mounted) return;
        queuedCount = queue.tasks.length + queue.collections.length;
        queueWarning ??= _queuedSyncWarning(queue);
      } on Object catch (error) {
        _log.warning(
          'Could not refresh queued sync count after sync '
          'type=${error.runtimeType}',
        );
      }
      if (!mounted) {
        return;
      }
      if (queueWarning != null ||
          summaries.any((summary) => summary.hasWarnings)) {
        ref
            .read(syncStatusProvider.notifier)
            .setState(
              FailedSyncState(
                reason:
                    queueWarning ??
                    _syncWarningMessage(
                      summaries.firstWhere((summary) => summary.hasWarnings),
                    ),
                isPersistent: false,
                conflictsOnly:
                    queueWarning == null &&
                    summaries.every(
                      (s) => s.rejected.isEmpty && s.rejectedListName == null,
                    ),
                lastSyncedAt: _lastSyncedAt,
              ),
            );
      } else {
        _setSettledSyncState(queuedCount);
        if (showSnackBar && _isUserInitiatedSyncSource(source)) {
          _showSyncSuccessSnackBar();
        }
      }
    }

    // Only an explicit Sync now with a complete result across accounts
    // should offer to move or discard a confirmed missing list.
    if (source == 'manual' && failedAccounts.isEmpty) {
      for (final item in syncResults) {
        if (item.result case Success(value: final summary)
            when summary.removedLists.isNotEmpty && mounted) {
          await _resolveRemovedLists(item.account, summary.removedLists);
        }
      }
    }

    final queued = _queuedSyncSource;
    if (queued != null) {
      _queuedSyncSource = null;
      await _syncNow(
        source: queued,
        showSnackBar: queued != 'queued' || source != 'queued',
      );
    }
  }

  Future<void> _reconcileCompletionViewState() async {
    if (!_taskCompletionViewState.hasOverrides) {
      return;
    }
    final repository = await ref.read(taskRepositoryProvider.future);
    final result = await repository.loadTasks();
    if (!mounted || result is! Success<List<Task>>) {
      return;
    }
    _taskCompletionViewState.dropStale({
      for (final task in result.value) task.localId: task.isCompleted,
    }, pendingTaskIds: _pendingTaskCompletionStates.keys.toSet());
  }

  /// Asks, for each list the server has dropped, what to do with the tasks
  /// still stored for it. Nothing happens until the person answers; "Decide
  /// later" leaves the list exactly as it was.
  Future<void> _resolveRemovedLists(
    CalDavAccount account,
    List<RemovedTaskList> removedLists,
  ) async {
    final repository = await ref.read(taskRepositoryProvider.future);
    final collectionsResult = await repository.loadTaskCollections(
      account.accountId,
    );
    if (collectionsResult is! Success<List<TaskCollection>>) {
      return;
    }
    final removedIds = {
      for (final removed in removedLists) removed.collection.collectionId,
    };
    final otherLists = [
      for (final collection in collectionsResult.value)
        if (!removedIds.contains(collection.collectionId)) collection,
    ];

    final pending = [
      for (final removed in removedLists)
        if (_askedAboutRemovedListIds.add(removed.collection.collectionId))
          removed,
    ];
    for (final (index, removed) in pending.indexed) {
      if (!mounted) {
        return;
      }
      if (index > 0 && !MediaQuery.disableAnimationsOf(context)) {
        // Let the previous dialog visibly close (and its result register)
        // before the next opens, so it does not look like the same one.
        await Future<void>.delayed(OrlinMotion.sheet);
        if (!mounted) {
          return;
        }
      }
      final choice = await _showPickerSurface<_RemovedListChoice>(
        context: context,
        builder: (context) => _RemovedListDialog(
          removed: removed,
          otherLists: otherLists,
          position: index + 1,
          total: pending.length,
        ),
      );
      if (choice == null || !mounted) {
        continue;
      }
      await _applyRemovedListChoice(account, removed, choice);
    }
  }

  Future<void> _applyRemovedListChoice(
    CalDavAccount account,
    RemovedTaskList removed,
    _RemovedListChoice choice,
  ) async {
    final name = removed.collection.displayName;
    final service = await ref.read(taskListRemovalServiceProvider.future);
    if (!mounted) {
      return;
    }
    final Result<int> result;
    final String doneMessage;
    if (choice.delete) {
      // An empty list loses nothing, so it needs no "can't be undone" warning.
      if (removed.taskCount > 0) {
        final confirmed = await _showDestructiveConfirm(
          context,
          title: 'Delete "$name"?',
          body:
              '"$name" and its ${removed.taskCount} '
              '${removed.taskCount == 1 ? 'task' : 'tasks'} will be deleted '
              "from this device. The list is already gone from your server, so "
              "they can't be recovered.",
          confirmLabel: 'Delete list',
        );
        if (!confirmed || !mounted) {
          // Asked again next time: nothing was decided.
          _askedAboutRemovedListIds.remove(removed.collection.collectionId);
          return;
        }
      }
      result = await service.discard(removed.collection);
      doneMessage = removed.taskCount == 0
          ? 'Removed "$name" from this device.'
          : 'Deleted "$name" from this device.';
    } else {
      final target = choice.target!;
      result = await service.moveTasks(
        removed: removed.collection,
        target: target,
      );
      final count = result is Success<int> ? result.value : 0;
      doneMessage =
          'Moved $count ${count == 1 ? 'task' : 'tasks'} to '
          '"${target.displayName}".';
    }
    if (!mounted) {
      return;
    }
    switch (result) {
      case Success():
        setState(() {
          if (_selectedListId == removed.collection.collectionId) {
            _selectedListId = choice.target?.collectionId;
          }
          if (_lastSelectedListId == removed.collection.collectionId) {
            _lastSelectedListId = choice.target?.collectionId;
          }
        });
        _invalidateHomeData();
        _showPlainSnackBar(context, doneMessage);
        if (!choice.delete) {
          // The moved tasks are new to the server: send them now.
          unawaited(
            _pushPendingChanges(source: 'move-removed-list', account: account),
          );
        }
      case Failure(:final error):
        _askedAboutRemovedListIds.remove(removed.collection.collectionId);
        _showPlainSnackBar(context, error.message);
    }
  }

  String _syncWarningMessage(TaskSyncSummary summary) {
    if (summary.storageBlockedCount > 0) return TaskSyncSummary.storageWarning;
    if (summary.rejectedListName case final name?) {
      return TaskSyncSummary.listWarning(name);
    }
    if (summary.warnings.isEmpty) {
      final first = summary.rejected.first;
      final more = summary.rejected.length - 1;
      return '"${first.taskTitle}" · ${first.message}'
          '${more <= 0 ? '' : ' +$more more.'}';
    }
    final firstWarning = summary.warnings.first;
    final moreCount = summary.warnings.length - 1;
    final moreText = moreCount <= 0 ? '' : ' +$moreCount more.';
    return switch (firstWarning.action) {
      TaskSyncStatus.pendingCreate =>
        'Sync completed with warnings. "${firstWarning.taskTitle}" was '
            'already on the server, so orlin loaded the server copy.$moreText',
      TaskSyncStatus.pendingUpdate =>
        'Sync completed with warnings. "${firstWarning.taskTitle}" changed '
            'on the server, so orlin loaded the latest version.$moreText',
      TaskSyncStatus.pendingDelete =>
        'Sync completed with warnings. "${firstWarning.taskTitle}" changed '
            'on the server before it could be deleted.$moreText',
      _ => 'Sync completed with warnings. Server changes were loaded.$moreText',
    };
  }

  void _showSyncSuccessSnackBar() {
    final home = ref.read(_homeDataProvider).value;
    final reviewCount = home?.tasksToReview(widget.allAccounts).length ?? 0;
    final colorScheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: _floatingSnackBarMargin(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.xs),
        ),
        backgroundColor: colorScheme.inverseSurface,
        showCloseIcon: true,
        closeIconColor: colorScheme.onInverseSurface,
        content: Text(
          reviewCount == 0 ? 'Synced.' : _reviewCountLabel(reviewCount),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colorScheme.onInverseSurface),
        ),
      ),
    );
  }

  void _showTransientSyncFailureSnackBar(String message) {
    final colorScheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: OrlinMotion.snackbar,
        persist: false,
        behavior: SnackBarBehavior.floating,
        margin: _floatingSnackBarMargin(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.xs),
        ),
        backgroundColor: colorScheme.inverseSurface,
        showCloseIcon: true,
        closeIconColor: colorScheme.onInverseSurface,
        content: Text(
          message,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colorScheme.onInverseSurface),
        ),
        action: SnackBarAction(
          label: 'Retry',
          textColor: colorScheme.inversePrimary,
          onPressed: () => _syncNow(source: 'retry', showSnackBar: true),
        ),
      ),
    );
  }

  EdgeInsets _floatingSnackBarMargin(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final regionWidth = !_hasDetailPaneForWidth(width)
        ? width
        : switch (_destination) {
            _HomeDestination.today => width - _desktopNavigationRailWidth,
            _HomeDestination.lists => _desktopTaskListPaneWidth,
            _HomeDestination.settings => _desktopSettingsListPaneWidth,
          };
    return _snackBarMargin(context, regionWidth: regionWidth);
  }

  bool _isUserInitiatedSyncSource(String source) {
    return source == 'manual' || source == 'retry' || source == 'task retry';
  }

  bool _isPersistentSyncFailure(AppErrorCode? code) {
    return switch (code) {
      AppErrorCode.authenticationFailed ||
      AppErrorCode.unsupportedServer => true,
      _ => false,
    };
  }

  void _selectDestination(_HomeDestination destination) {
    _bulkSelectionController.clear();
    setState(() {
      if (destination != _destination) {
        _selectedTaskId = null;
      }
      _destination = destination;
      if (destination == _HomeDestination.today) {
        _todayChipSnapshotCollectionIds = null;
        _todayActiveFilterOverride = null;
        _isPeekingAllTodayLists = false;
      }
      if (destination == _HomeDestination.lists) {
        _selectedTaskId = null;
        _listsSelectionClearedForOverview = false;
      }
      if (destination == _HomeDestination.settings) {
        _isSettingsSectionOpen = false;
      }
    });
  }

  void _openSyncDetails() {
    setState(() {
      _selectedTaskId = null;
      _destination = _HomeDestination.settings;
      _settingsSection = _SettingsSection.accounts;
      _isSettingsSectionOpen = true;
    });
  }

  void _showAddTaskUnavailable() {
    _showPlainSnackBar(context, 'Task data is still loading.');
  }
}

class _CompactHeaderSyncScope extends InheritedWidget {
  const _CompactHeaderSyncScope({
    required this.syncAction,
    required super.child,
  });

  final Widget syncAction;

  static _CompactHeaderSyncScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CompactHeaderSyncScope>();

  @override
  bool updateShouldNotify(_CompactHeaderSyncScope oldWidget) =>
      oldWidget.syncAction != syncAction;
}

typedef _SyncReview = ({int count, VoidCallback open});

class _HomeScaffold extends StatelessWidget {
  const _HomeScaffold({
    required this.isCompact,
    required this.selectedDestination,
    required this.onDestinationSelected,
    required this.syncState,
    this.review,
    required this.onSyncNow,
    required this.onOpenSyncSettings,
    required this.onAddPressed,
    this.bulkSelectionController,
    required this.child,
  });

  final bool isCompact;
  final _HomeDestination selectedDestination;
  final ValueChanged<_HomeDestination> onDestinationSelected;
  final SyncState syncState;
  final _SyncReview? review;
  final VoidCallback onSyncNow;
  final VoidCallback onOpenSyncSettings;
  final VoidCallback onAddPressed;
  final _BulkSelectionController? bulkSelectionController;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: _StatusBarAwareSafeArea(
        child: isCompact
            ? _CompactHeaderSyncScope(
                syncAction: KeyedSubtree(
                  key: const ValueKey('compact-header-sync-glance'),
                  child: _SyncGlance(
                    syncState: syncState,
                    review: review,
                    tooltipBelow: true,
                    onSyncNow: onSyncNow,
                    onOpenSyncSettings: onOpenSyncSettings,
                  ),
                ),
                child: child,
              )
            : Row(
                children: [
                  _NavigationRail(
                    selectedDestination: selectedDestination,
                    onDestinationSelected: onDestinationSelected,
                    syncState: syncState,
                    review: review,
                    onSyncNow: onSyncNow,
                    onOpenSyncSettings: onOpenSyncSettings,
                    onAddPressed: onAddPressed,
                    bulkSelectionController: bulkSelectionController,
                  ),
                  Expanded(child: child),
                ],
              ),
      ),
      bottomNavigationBar: isCompact
          ? _CompactNavigationBar(
              selectedDestination: selectedDestination,
              onDestinationSelected: onDestinationSelected,
            )
          : null,
      // Settings has nothing to add, so the add-task FAB stays on Today and
      // Lists (DESIGN.md §FAB). The rail keeps its add button: it is part of
      // the rail, and removing it would move the destinations.
      floatingActionButton:
          isCompact && selectedDestination != _HomeDestination.settings
          ? _AddTaskFab(
              onPressed: onAddPressed,
              selectionController: bulkSelectionController,
            )
          : null,
    );
  }
}

/// The add-task FAB. Hidden while bulk selection is active — there is nothing
/// to add mid-bulk-edit (DESIGN.md §bulk selection). On the rail the slot is
/// kept so the destinations below do not jump.
class _AddTaskFab extends StatelessWidget {
  const _AddTaskFab({
    super.key,
    required this.onPressed,
    this.selectionController,
    this.reserveSpace = false,
  });

  final VoidCallback onPressed;
  final _BulkSelectionController? selectionController;
  final bool reserveSpace;

  @override
  Widget build(BuildContext context) {
    final fab = FloatingActionButton(
      tooltip: 'Add task',
      onPressed: onPressed,
      child: const Icon(Symbols.add),
    );
    final controller = selectionController;
    if (controller == null) {
      return fab;
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isActive) {
          return fab;
        }
        return reserveSpace
            ? Visibility(
                visible: false,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: fab,
              )
            : const SizedBox.shrink();
      },
    );
  }
}

class _TaskEditorResult {
  const _TaskEditorResult({
    required this.title,
    required this.collectionId,
    required this.description,
    required this.dueAt,
    required this.dueIsDateOnly,
    required this.reminderAt,
    required this.recurrenceRule,
    required this.repeatStartDate,
    required this.priority,
  });

  final String title;
  final String collectionId;
  final String? description;
  final DateTime? dueAt;
  final bool dueIsDateOnly;
  final DateTime? reminderAt;
  final String? recurrenceRule;
  final DateTime? repeatStartDate;
  final int? priority;
}

class _TaskEditorDialog extends StatefulWidget {
  const _TaskEditorDialog({
    required this.collections,
    required this.dateTimeFormatter,
    required this.interpretTitle,
    this.muteToTheme = false,
    this.initialTask,
    this.initialCollectionId,
  });

  final List<TaskCollection> collections;

  /// Whether list colours are muted to the theme (Settings → Appearance), so
  /// the List field's dots match the rows, chips and Lists screen.
  final bool muteToTheme;
  final AppDateTimeFormatter dateTimeFormatter;
  final QuickAddInterpreter interpretTitle;
  final Task? initialTask;
  final String? initialCollectionId;

  @override
  State<_TaskEditorDialog> createState() => _TaskEditorDialogState();
}

class _TaskEditorDialogState extends State<_TaskEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _dueDateController;
  late final TextEditingController _reminderController;
  late final TextEditingController _notesController;
  late String _collectionId;
  String? _recurrenceRule;
  int? _priority;
  bool _readDueFromTitle = true;
  QuickAddReading? _typedDue;

  bool get _isEditing => widget.initialTask != null;
  DateTime? get _dueAt =>
      _typedDue?.dueAt ?? _parseDateOrDateTime(_dueDateController.text);
  bool get _dueIsDateOnly =>
      _typedDue?.dueIsDateOnly ?? _isDateOnlyText(_dueDateController.text);

  Color _collectionColor(ColorScheme colorScheme, String collectionId) {
    final index = widget.collections.indexWhere(
      (collection) => collection.collectionId == collectionId,
    );
    if (index < 0) {
      return colorScheme.primary;
    }
    return _collectionAccentColorForCollection(
      colorScheme: colorScheme,
      collection: widget.collections[index],
      fallbackIndex: index,
      muteToTheme: widget.muteToTheme,
    );
  }

  @override
  void initState() {
    super.initState();
    final task = widget.initialTask;
    _titleController = TextEditingController(text: task?.title ?? '');
    _dueDateController = TextEditingController(
      text: task?.dueAt == null ? '' : _dueText(task!),
    );
    _reminderController = TextEditingController(
      text: task?.reminderAt == null ? '' : _dateTimeText(task!.reminderAt!),
    );
    _notesController = TextEditingController(text: task?.description ?? '');
    _collectionId =
        task?.collectionId ??
        _validInitialCollectionId() ??
        widget.collections.first.collectionId;
    _recurrenceRule = task?.recurrenceRule;
    _priority = task?.priority;
  }

  String? _validInitialCollectionId() {
    final initialCollectionId = widget.initialCollectionId;
    if (initialCollectionId == null) {
      return null;
    }
    for (final collection in widget.collections) {
      if (collection.collectionId == initialCollectionId) {
        return initialCollectionId;
      }
    }
    return null;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _dueDateController.dispose();
    _reminderController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  InputDecoration _taskEditorFieldDecoration(
    BuildContext context, {
    String? hintText,
    String? labelText,
    Widget? prefixIcon,
    bool alignLabelWithHint = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    const borderRadius = BorderRadius.vertical(
      top: Radius.circular(OrlinRadii.xs),
    );
    final restingBorder = UnderlineInputBorder(
      borderRadius: borderRadius,
      borderSide: BorderSide(color: colorScheme.outline),
    );
    return InputDecoration(
      hintText: hintText,
      labelText: labelText,
      prefixIcon: prefixIcon,
      alignLabelWithHint: alignLabelWithHint,
      filled: true,
      fillColor: colorScheme.surfaceContainerHighest,
      border: restingBorder,
      enabledBorder: restingBorder,
      focusedBorder: UnderlineInputBorder(
        borderRadius: borderRadius,
        borderSide: BorderSide(color: colorScheme.primary, width: 2),
      ),
      errorBorder: UnderlineInputBorder(
        borderRadius: borderRadius,
        borderSide: BorderSide(color: colorScheme.error),
      ),
      focusedErrorBorder: UnderlineInputBorder(
        borderRadius: borderRadius,
        borderSide: BorderSide(color: colorScheme.error, width: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final actions = Row(
      children: [
        const Spacer(),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _titleController.text.trim().isEmpty
              ? null
              : _save,
          child: const Text('Save'),
        ),
      ],
    );

    return _PickerSurface(
      maxWidth: 600,
      actions: actions,
      child: Padding(
        padding: _pickerContentPadding,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Same header as the pickers: a role-tinted leading glyph and
              // titleLarge. Cancel is the dismiss — no close X.
              Row(
                children: [
                  Icon(
                    _isEditing ? Symbols.edit : Symbols.add_task,
                    color: colorScheme.primary,
                    weight: 400,
                    fill: 0,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _isEditing ? 'Edit task' : 'New task',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _titleController,
                autofocus: true,
                onChanged: _titleChanged,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _save(),
                style: Theme.of(context).textTheme.headlineMedium,
                decoration: _taskEditorFieldDecoration(
                  context,
                  hintText: 'Task title',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Enter a task title.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 22),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _TaskEditorFieldChip(
                    icon: Symbols.event,
                    label: _dueDateLabel(),
                    isSelected: _dueDateController.text.isNotEmpty,
                    onPressed: _showDueDialog,
                  ),
                  if (_typedDue?.dueLabel case final label?)
                    QuickAddDueChip(label: label, onDismissed: _keepTitleText),
                  _TaskEditorFieldChip(
                    icon: Symbols.loop,
                    label: _recurrenceLabel(_recurrenceRule),
                    isSelected: _recurrenceRule != null,
                    onPressed: _showRecurrenceMenu,
                  ),
                  _TaskEditorFieldChip(
                    icon: Symbols.notifications,
                    label: _reminderLabel(),
                    isSelected: _reminderController.text.trim().isNotEmpty,
                    onPressed: _showReminderDialog,
                  ),
                  _TaskEditorFieldChip(
                    icon: Symbols.flag,
                    label: _priority == null
                        ? 'Priority'
                        : _priorityLabels[_priority] ?? 'Priority $_priority',
                    isSelected: _priority != null,
                    onPressed: _showPriorityMenu,
                  ),
                ],
              ),
              const SizedBox(height: 24),
              DropdownButtonFormField<String>(
                initialValue: _collectionId,
                decoration: _taskEditorFieldDecoration(
                  context,
                  // A list is identified by its colour dot everywhere else
                  // (rows, chips, Lists), so the field leads with the
                  // selected list's dot rather than a generic glyph.
                  prefixIcon: Center(
                    widthFactor: 1,
                    child: _IdentityDot(
                      key: const ValueKey('task-editor-list-dot'),
                      color: _collectionColor(colorScheme, _collectionId),
                    ),
                  ),
                  labelText: 'List',
                ),
                items: [
                  for (final collection in widget.collections)
                    DropdownMenuItem(
                      value: collection.collectionId,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _IdentityDot(
                            color: _collectionColor(
                              colorScheme,
                              collection.collectionId,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              collection.displayName,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                selectedItemBuilder: (context) => [
                  for (final collection in widget.collections)
                    Text(collection.displayName),
                ],
                onChanged: (value) {
                  if (value == null) {
                    return;
                  }
                  setState(() {
                    _collectionId = value;
                  });
                },
              ),
              const SizedBox(height: 22),
              TextFormField(
                controller: _notesController,
                minLines: 3,
                maxLines: 5,
                textInputAction: TextInputAction.newline,
                decoration: _taskEditorFieldDecoration(
                  context,
                  labelText: 'Add notes',
                  alignLabelWithHint: true,
                ),
              ),
              Offstage(
                child: Column(
                  children: [
                    TextFormField(
                      controller: _dueDateController,
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return null;
                        }
                        if (_parseDateOrDateTime(value) == null) {
                          return 'Choose a valid date.';
                        }
                        return null;
                      },
                    ),
                    TextFormField(
                      controller: _reminderController,
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return null;
                        }
                        if (_parseDateTime(value) == null) {
                          return 'Choose a valid reminder time.';
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _titleChanged(String title) {
    setState(() {
      if (title.trim().isEmpty) _readDueFromTitle = true;
      if (_isEditing || !_readDueFromTitle || _dueDateController.text.isNotEmpty) {
        _typedDue = null;
        return;
      }
      final reading = widget.interpretTitle(title);
      _typedDue = reading.dueAt == null ? null : reading;
    });
  }

  void _keepTitleText() {
    setState(() {
      _readDueFromTitle = false;
      _typedDue = null;
    });
  }

  Future<void> _showDueDialog() async {
    final result = await _showPickerSurface<_ScheduleChoice>(
      context: context,
      builder: (context) => _SchedulePickerDialog(
        title: 'Schedule',
        taskTitle: _typedDue?.title ?? _titleController.text.trim(),
        initialValue: _dueAt,
        initialIsDateOnly: _dueIsDateOnly,
        allowDateOnly: true,
        allowClear: true,
        dateTimeFormatter: widget.dateTimeFormatter,
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    final previousDueAt = _dueAt;
    final previousDueIsDateOnly = _dueIsDateOnly;
    final previousReminderAt = _parseDateTime(_reminderController.text);
    final newDueAt = result.dueAt;
    if (newDueAt == null && _recurrenceRule != null) {
      if (previousDueAt == null) return;
      final confirmed = await _confirmRemoveRepeat(context);
      if (!confirmed || !mounted) return;
    }
    setState(() {
      if (newDueAt == null) _recurrenceRule = null;
      _readDueFromTitle = false;
      _typedDue = null;
      _dueDateController.text = newDueAt == null
          ? ''
          : result.dateOnly
          ? _calendarDayText(newDueAt)
          : _dateTimeText(newDueAt);
      final movedReminder = _reminderFollowingDue(
        reminderAt: previousReminderAt,
        oldDueAt: previousDueAt,
        oldDueIsDateOnly: previousDueIsDateOnly,
        newDueAt: newDueAt,
        newDueIsDateOnly: result.dateOnly,
        dateTimeFormatter: widget.dateTimeFormatter,
      );
      if (movedReminder != null && movedReminder != previousReminderAt) {
        _reminderController.text = _dateTimeText(movedReminder);
      }
    });
  }

  Future<void> _showReminderDialog() async {
    final result = await _showPickerSurface<DateTime?>(
      context: context,
      builder: (context) => _ReminderPickerDialog(
        taskTitle: _typedDue?.title ?? _titleController.text.trim(),
        dueAt: _dueAt,
        dueIsDateOnly: _dueIsDateOnly,
        initialValue: _parseDateTime(_reminderController.text),
        dateTimeFormatter: widget.dateTimeFormatter,
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    setState(() {
      _reminderController.text = result == _dialogClearedDateTime
          ? ''
          : _dateTimeText(result);
    });
  }

  Future<void> _showRecurrenceMenu() async {
    final result = await _showPickerSurface<_RepeatChoice>(
      context: context,
      builder: (context) => _RepeatPickerDialog(
        taskTitle: _typedDue?.title ?? _titleController.text.trim(),
        sourceTask: widget.initialTask,
        initialValue: _recurrenceRule,
        dueWeekday: _dueWeekday(
          _dueAt,
          _dueIsDateOnly,
          widget.dateTimeFormatter,
        ),
        dateTimeFormatter: widget.dateTimeFormatter,
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    setState(() {
      _recurrenceRule = result.rule;
      if (result.rule == null) return;
      // Commit a recognised date to the draft when Repeat depends on it.
      // Otherwise editing the title could silently remove the deadline.
      final typed = _typedDue;
      if (typed != null) {
        _titleController.text = typed.title;
        _dueDateController.text = typed.dueIsDateOnly
            ? _calendarDayText(typed.dueAt!)
            : _dateTimeText(typed.dueAt!);
        _typedDue = null;
      } else if (result.newDue case final due?) {
        _dueDateController.text = _calendarDayText(due);
      }
      _readDueFromTitle = false;
    });
  }

  Future<void> _showPriorityMenu() async {
    final result = await _showPickerSurface<int>(
      context: context,
      builder: (context) => _PriorityPickerDialog(
        taskTitle: _titleController.text.trim(),
        initialValue: _priority,
      ),
    );
    if (!mounted || result == null || result == _dialogCancelledPriority) {
      return;
    }
    setState(() {
      _priority = result == _dialogClearedPriority ? null : result;
    });
  }

  void _save() {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final description = _notesController.text == widget.initialTask?.description
        ? _notesController.text
        : _notesController.text.trim();
    Navigator.of(context).pop(
      _TaskEditorResult(
        title: _typedDue?.title ?? _titleController.text.trim(),
        collectionId: _collectionId,
        description: description.isEmpty ? null : description,
        dueAt: _dueAt,
        dueIsDateOnly: _dueIsDateOnly,
        reminderAt: _parseDateTime(_reminderController.text),
        recurrenceRule: _recurrenceRule,
        repeatStartDate: _dueAt == null && _recurrenceRule != null
            ? widget.initialTask?.repeatStartDate
            : null,
        priority: _priority,
      ),
    );
  }

  DateTime? _parseDateOrDateTime(String value) {
    return _parseDateTime(value) ?? _parseDate(value);
  }

  DateTime? _parseDate(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(trimmed);
    if (match == null) {
      return null;
    }

    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final date = DateTime.utc(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      return null;
    }
    return date;
  }

  DateTime? _parseDateTime(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})\s+(\d{2}):(\d{2})$')
        .firstMatch(trimmed);
    if (match == null) {
      return null;
    }

    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final date = DateTime(year, month, day, hour, minute).toUtc();
    final local = date.toLocal();
    if (local.year != year ||
        local.month != month ||
        local.day != day ||
        local.hour != hour ||
        local.minute != minute) {
      return null;
    }
    return date;
  }

  String _dateText(DateTime dateTime) {
    final local = dateTime.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  String _dateTimeText(DateTime dateTime) {
    final local = dateTime.toLocal();
    return '${_dateText(local)} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  String _dueText(Task task) {
    final dueAt = task.dueAt!;
    return task.dueIsDateOnly ? _calendarDayText(dueAt) : _dateTimeText(dueAt);
  }

  /// A date-only due is a zone-less calendar day, so it is written from its own
  /// year, month and day, never converted to local time.
  String _calendarDayText(DateTime day) {
    final utc = day.toUtc();
    return '${utc.year.toString().padLeft(4, '0')}-'
        '${utc.month.toString().padLeft(2, '0')}-'
        '${utc.day.toString().padLeft(2, '0')}';
  }

  /// The due field holds either `yyyy-MM-dd` (a date) or `yyyy-MM-dd HH:mm`.
  bool _isDateOnlyText(String value) => _parseDate(value) != null;

  String _dueDateLabel() {
    final dueAt = _parseDateOrDateTime(_dueDateController.text);
    if (dueAt == null) {
      return 'Due';
    }
    if (_isDateOnlyText(_dueDateController.text)) {
      return widget.dateTimeFormatter.formatNumericDate(
        widget.dateTimeFormatter.dueInstant(dueAt, dateOnly: true),
      );
    }
    return widget.dateTimeFormatter.formatNumericDateTime(dueAt);
  }

  String _reminderLabel() {
    final reminderAt = _parseDateTime(_reminderController.text);
    if (reminderAt == null) {
      return 'Remind';
    }
    // The same wording as the task detail card: "At due time" or "15 minutes
    // before" when the reminder is a tidy lead from a timed due, else its own
    // date and time.
    final lead = reminderLead(
      reminderAt: reminderAt,
      dueAt: _dueIsDateOnly ? null : _dueAt,
    );
    final leadLabel = lead == null ? null : reminderLeadLabel(lead);
    return leadLabel ??
        widget.dateTimeFormatter.formatNumericDateTime(reminderAt);
  }

  String _recurrenceLabel(String? recurrenceRule) {
    return recurrenceRule == null
        ? 'Repeat'
        : _recurrenceSummary(
            recurrenceRule,
            sourceTask: widget.initialTask,
            fallback: 'Repeat',
            dateTimeFormatter: widget.dateTimeFormatter,
          );
  }
}

class _TaskEditorFieldChip extends StatelessWidget {
  const _TaskEditorFieldChip({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 18, weight: 400, opticalSize: 24),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        backgroundColor: isSelected
            ? colorScheme.secondaryContainer
            : colorScheme.surfaceContainerLow,
        foregroundColor: isSelected
            ? colorScheme.onSecondaryContainer
            : colorScheme.onSurfaceVariant,
        side: BorderSide(
          color: isSelected
              ? colorScheme.secondaryContainer
              : colorScheme.outlineVariant,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.sm),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
    );
  }
}

/// Where a reminder goes when the due date moves (see
/// [reminderAfterDueChange]), in the zone the person sees.
DateTime? _reminderFollowingDue({
  required DateTime? reminderAt,
  required DateTime? oldDueAt,
  required bool oldDueIsDateOnly,
  required DateTime? newDueAt,
  required bool newDueIsDateOnly,
  required AppDateTimeFormatter dateTimeFormatter,
}) {
  return reminderAfterDueChange(
    reminderAt: reminderAt,
    oldDueAt: oldDueAt == null
        ? null
        : dateTimeFormatter.dueInstant(oldDueAt, dateOnly: oldDueIsDateOnly),
    newDueAt: newDueAt == null
        ? null
        : dateTimeFormatter.dueInstant(newDueAt, dateOnly: newDueIsDateOnly),
    toDisplay: dateTimeFormatter.displayDateTime,
    oldDueIsDateOnly: oldDueIsDateOnly,
    newDueIsDateOnly: newDueIsDateOnly,
  );
}

int? _dueWeekday(DateTime? due, bool dateOnly, AppDateTimeFormatter formatter) {
  if (due == null) return null;
  return dateOnly ? due.toUtc().weekday : formatter.displayDateTime(due).weekday;
}

/// Applies one detail edit to the latest stored copy of the task.
///
/// The edited task may have been built from an older snapshot (an open detail
/// page, an Undo snackbar). Only the fields the edit [source] owns are taken
/// from it; everything else — the other fields, the ETag and the sync
/// metadata — comes from [latest]. A stale snapshot therefore can never revert
/// an earlier edit or send an outdated `If-Match` to the server.
Task _mergeDetailEdit({
  required Task latest,
  required Task edited,
  required String source,
}) {
  return switch (source) {
    'title' => latest.copyWith(title: edited.title),
    'notes' => latest.copyWith(
      description: edited.description,
      clearDescription: edited.description == null,
    ),
    'update-list' => latest.copyWith(collectionId: edited.collectionId),
    'update-due' || 'undo-due' => latest.copyWith(
      dueAt: edited.dueAt,
      dueIsDateOnly: edited.dueIsDateOnly,
      clearDueAt: edited.dueAt == null,
      clearRecurrenceRule: source == 'update-due' && edited.dueAt == null,
      repeatStartDate: edited.repeatStartDate,
      reminderAt: edited.reminderAt,
      clearReminderAt: edited.reminderAt == null,
    ),
    'update-repeat' => latest.copyWith(
      recurrenceRule: edited.recurrenceRule,
      dueAt: edited.dueAt,
      dueIsDateOnly: edited.dueIsDateOnly,
      clearRecurrenceRule: edited.recurrenceRule == null,
    ),
    'update-reminder' => latest.copyWith(
      reminderAt: edited.reminderAt,
      clearReminderAt: edited.reminderAt == null,
    ),
    'update-priority' => latest.copyWith(
      priority: edited.priority,
      clearPriority: edited.priority == null,
    ),
    _ => _unknownDetailEdit(latest: latest, edited: edited, source: source),
  };
}

/// Fallback for an edit source [_mergeDetailEdit] does not know: keep the
/// edited fields but always send the latest sync metadata.
Task _unknownDetailEdit({
  required Task latest,
  required Task edited,
  required String source,
}) {
  assert(false, 'Add "$source" to _mergeDetailEdit.');
  return edited.copyWith(
    remoteUri: latest.remoteUri,
    remoteCollectionId: latest.remoteCollectionId,
    etag: latest.etag,
    clearEtag: latest.etag == null,
    lastSyncedAt: latest.lastSyncedAt,
    clearLastSyncedAt: latest.lastSyncedAt == null,
    syncStatus: latest.syncStatus,
    sourceCalendarData: latest.sourceCalendarData,
    sourceTodoIndex: latest.sourceTodoIndex,
    clearSourceCalendarData: latest.sourceCalendarData == null,
  );
}

/// Clear on a dated repeat is offered only after confirming both removals.
Task _taskWithDue(
  Task task,
  DateTime? dueAt, {
  required bool dateOnly,
  required AppDateTimeFormatter dateTimeFormatter,
}) {
  return task.copyWith(
    dueAt: dueAt,
    dueIsDateOnly: dueAt != null && dateOnly,
    clearDueAt: dueAt == null,
    clearRecurrenceRule: dueAt == null,
    reminderAt: _reminderFollowingDue(
      reminderAt: task.reminderAt,
      oldDueAt: task.dueAt,
      oldDueIsDateOnly: task.dueIsDateOnly,
      newDueAt: dueAt,
      newDueIsDateOnly: dueAt != null && dateOnly,
      dateTimeFormatter: dateTimeFormatter,
    ),
  );
}

Future<bool> _confirmRemoveRepeat(BuildContext context, {int count = 1}) {
  const reason = 'Apple Reminders may skip repeats without a due date.';
  return _showDestructiveConfirm(
    context,
    title: count == 1
        ? 'Remove due date and repeat?'
        : 'Remove due dates and repeats?',
    body: count == 1
        ? '$reason The task stays on your list and stops repeating on all '
              'your devices after sync.'
        : '$reason After sync, $count tasks will lose their due dates and any '
              'repeats on all your devices. The tasks stay on your lists.',
    confirmLabel: 'Remove both',
  );
}

/// Marks a picker as shown in a bottom sheet (compact) rather than a dialog.
class _PickerSheetScope extends InheritedWidget {
  const _PickerSheetScope({required super.child});

  static bool isSheet(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_PickerSheetScope>() != null;

  @override
  bool updateShouldNotify(_PickerSheetScope oldWidget) => false;
}

/// Pickers and New task are a `Dialog` on medium and wider windows and a modal
/// bottom sheet on compact (DESIGN.md §pickers).
Future<T?> _showPickerSurface<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  if (!_isCompactWidth(MediaQuery.sizeOf(context).width)) {
    return showDialog<T>(context: context, builder: builder);
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    sheetAnimationStyle: OrlinMotion.sheetAnimation,
    builder: (context) => _PickerSheetScope(child: builder(context)),
  );
}

/// A picker's content padding: the surface's 24dp margin on three sides; the
/// pinned actions below supply the gap above them.
const _pickerContentPadding = EdgeInsets.fromLTRB(24, 24, 24, 0);

/// The surface behind a picker: the standard `Dialog` or, inside
/// [_showPickerSurface]'s sheet, a `surfaceContainerLow` bottom sheet with the
/// drag handle that lifts above the keyboard.
///
/// The content scrolls when it must (a short window, a rotated phone, a large
/// text size) while [actions] stay pinned at the bottom, so Save is always on
/// screen; a divider marks the edge while more content waits below
/// (DESIGN.md §pickers).
class _PickerSurface extends StatefulWidget {
  const _PickerSurface({
    required this.child,
    required this.actions,
    required this.maxWidth,
  });

  final Widget child;
  final Widget actions;
  final double maxWidth;

  @override
  State<_PickerSurface> createState() => _PickerSurfaceState();
}

class _PickerSurfaceState extends State<_PickerSurface> {
  bool _contentBelow = false;

  bool _updateContentBelow(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) {
      return false;
    }
    final contentBelow = metrics.extentAfter > 0;
    if (contentBelow != _contentBelow) {
      setState(() => _contentBelow = contentBelow);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isSheet = _PickerSheetScope.isSheet(context);
    final body = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.maxWidth),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isSheet) const _SheetDragHandle(),
          Flexible(
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (notification) =>
                  notification.depth == 0 &&
                  _updateContentBelow(notification.metrics),
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) =>
                    notification.depth == 0 &&
                    _updateContentBelow(notification.metrics),
                child: SingleChildScrollView(
                  key: const ValueKey('picker-content-scroll'),
                  child: widget.child,
                ),
              ),
            ),
          ),
          // The divider shows only while content waits below; its 1dp is
          // always reserved, so showing it never changes what fits.
          if (_contentBelow)
            Divider(
              key: const ValueKey('picker-actions-divider'),
              height: 1,
              thickness: 1,
              color: colorScheme.outlineVariant,
            )
          else
            const SizedBox(height: 1),
          Padding(
            key: const ValueKey('picker-actions'),
            padding: const EdgeInsets.fromLTRB(24, 23, 24, 24),
            child: widget.actions,
          ),
        ],
      ),
    );
    if (!isSheet) {
      return Dialog(insetPadding: const EdgeInsets.all(24), child: body);
    }
    return AnimatedPadding(
      duration: OrlinMotion.state,
      curve: OrlinMotion.curve,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Material(
        key: const ValueKey('picker-sheet'),
        color: colorScheme.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(OrlinRadii.xl),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(top: false, child: body),
      ),
    );
  }
}

class _SchedulePickerDialog extends ConsumerStatefulWidget {
  const _SchedulePickerDialog({
    required this.title,
    required this.taskTitle,
    required this.initialValue,
    required this.initialIsDateOnly,
    required this.allowDateOnly,
    required this.allowClear,
    required this.dateTimeFormatter,
  });

  final String title;
  final String taskTitle;
  final DateTime? initialValue;

  /// Whether [initialValue] is a calendar day (see `Task.dueIsDateOnly`).
  final bool initialIsDateOnly;
  final bool allowDateOnly;
  final bool allowClear;
  final AppDateTimeFormatter dateTimeFormatter;

  @override
  ConsumerState<_SchedulePickerDialog> createState() =>
      _SchedulePickerDialogState();
}

class _SchedulePickerDialogState extends ConsumerState<_SchedulePickerDialog> {
  static const _timeStepMinutes = 5;

  /// The calendar and time sit side by side once the content is this wide
  /// (a 280dp calendar beside the 244dp time column); narrower, they stack.
  static const _scheduleSideBySideMinWidth = 560.0;

  late DateTime _visibleMonth;
  late DateTime _selectedDate;
  late int _hour;
  late int _minute;
  late bool _hasTime;

  @override
  void initState() {
    super.initState();
    final initialIsDateOnly =
        widget.initialValue != null && widget.initialIsDateOnly;
    // A date-only value is a zone-less day: read its own year, month and day,
    // never its local conversion (which is the previous day west of UTC).
    final initialValue = widget.initialValue;
    final initial = initialValue == null
        ? _nextTimeStep(DateTime.now(), stepMinutes: _timeStepMinutes)
        : initialIsDateOnly
        ? DateTime(
            initialValue.toUtc().year,
            initialValue.toUtc().month,
            initialValue.toUtc().day,
          )
        : initialValue.toLocal();
    _selectedDate = DateTime(initial.year, initial.month, initial.day);
    _visibleMonth = DateTime(initial.year, initial.month);
    _hour = initialIsDateOnly ? 9 : initial.hour;
    _minute = initialIsDateOnly ? 0 : initial.minute;
    _hasTime = !widget.allowDateOnly || !initialIsDateOnly;
  }

  bool get _isDateOnly => widget.allowDateOnly && !_hasTime;

  _ScheduleChoice get _selectedChoice {
    if (_isDateOnly) {
      return _ScheduleChoice.due(
        DateTime.utc(
          _selectedDate.year,
          _selectedDate.month,
          _selectedDate.day,
        ),
        dateOnly: true,
      );
    }
    return _ScheduleChoice.due(
      DateTime(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day,
        _hour,
        _minute,
      ).toUtc(),
      dateOnly: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final saveAndCancel = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selectedChoice),
          child: const Text('Save'),
        ),
      ],
    );
    // Clear date sits apart on the leading edge; where the three buttons do
    // not fit on one line (a large text size), they stack at the end.
    final actions = OverflowBar(
      alignment: widget.allowClear
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.end,
      overflowAlignment: OverflowBarAlignment.end,
      overflowSpacing: 8,
      children: [
        if (widget.allowClear)
          TextButton.icon(
            onPressed: () =>
                Navigator.of(context).pop(const _ScheduleChoice.cleared()),
            icon: const Icon(Symbols.event_busy),
            label: const Text('Clear date'),
          ),
        saveAndCancel,
      ],
    );

    return _PickerSurface(
      maxWidth: 744,
      actions: actions,
      child: _UnfocusOnPointerDown(
        child: Padding(
          padding: _pickerContentPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _PickerHeader(
                icon: Symbols.event,
                title: widget.title,
                subtitle: widget.taskTitle,
              ),
              const SizedBox(height: 16),
              // Laid out by the surface's own width, not the window's, so a
              // picker opened before the phone rotates still fits after it.
              LayoutBuilder(
                builder: (context, constraints) =>
                    constraints.maxWidth < _scheduleSideBySideMinWidth
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _calendar(context),
                          const SizedBox(height: 24),
                          _timeControls(context),
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _calendar(context)),
                          const SizedBox(width: 36),
                          SizedBox(
                            width: 244,
                            child: _timeControls(context),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _calendar(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final first = DateTime(_visibleMonth.year, _visibleMonth.month);
    final last = DateTime(_visibleMonth.year, _visibleMonth.month + 1, 0);
    final localizations = MaterialLocalizations.of(context);
    final firstDayOfWeekIndex = localizations.firstDayOfWeekIndex;
    final leading =
        ((first.weekday % DateTime.daysPerWeek) - firstDayOfWeekIndex) %
        DateTime.daysPerWeek;
    final weekdayLabels = List.generate(
      DateTime.daysPerWeek,
      (index) =>
          localizations.narrowWeekdays[(firstDayOfWeekIndex + index) %
              DateTime.daysPerWeek],
      growable: false,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _monthTitle(_visibleMonth),
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: 'Previous month',
              onPressed: () => setState(() {
                _visibleMonth = DateTime(
                  _visibleMonth.year,
                  _visibleMonth.month - 1,
                );
              }),
              icon: const Icon(Symbols.chevron_left),
            ),
            IconButton(
              tooltip: 'Next month',
              onPressed: () => setState(() {
                _visibleMonth = DateTime(
                  _visibleMonth.year,
                  _visibleMonth.month + 1,
                );
              }),
              icon: const Icon(Symbols.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 18),
        GridView.count(
          crossAxisCount: 7,
          childAspectRatio: 1.15,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final (index, label) in weekdayLabels.indexed)
              Center(
                child: Text(
                  key: ValueKey('schedule-weekday-$index'),
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (var i = 0; i < leading; i++) const SizedBox.shrink(),
            for (var day = 1; day <= last.day; day++)
              _CalendarDayButton(
                key: ValueKey('schedule-day-$day'),
                day: DateTime(_visibleMonth.year, _visibleMonth.month, day),
                selected: DateUtils.isSameDay(
                  DateTime(_visibleMonth.year, _visibleMonth.month, day),
                  _selectedDate,
                ),
                today: DateUtils.isSameDay(
                  DateTime(_visibleMonth.year, _visibleMonth.month, day),
                  DateTime.now(),
                ),
                onPressed: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  setState(() {
                    _selectedDate = DateTime(
                      _visibleMonth.year,
                      _visibleMonth.month,
                      day,
                    );
                  });
                },
              ),
          ],
        ),
      ],
    );
  }

  Widget _timeControls(BuildContext context) {
    final theme = Theme.of(context);
    final quickSet =
        ref.watch(taskCreationPreferencesControllerProvider).value ??
        const TaskCreationPreferences();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.allowDateOnly) ...[
          // The switch drops M3's 4dp side padding so its track ends on the
          // content edge with the Quick set rows; it stays 48dp tall, and the
          // 4dp gap below makes label → time boxes match the other sections.
          MergeSemantics(
            child: Row(
              children: [
                Expanded(
                  child: Text('Time', style: theme.textTheme.labelSmall),
                ),
                Switch(
                  key: const ValueKey('schedule-time-switch'),
                  padding: EdgeInsets.zero,
                  value: _hasTime,
                  onChanged: (value) => setState(() => _hasTime = value),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          if (!_hasTime)
            _AllDayTimePanel(onTap: () => setState(() => _hasTime = true)),
          if (!_hasTime) const SizedBox.shrink(),
        ] else ...[
          Text('Time', style: theme.textTheme.labelSmall),
          const SizedBox(height: 10),
        ],
        if (!widget.allowDateOnly || _hasTime) ...[
          Row(
            children: [
              _TimeBox(
                key: const ValueKey('time-box-hour'),
                indicatorKey: const ValueKey('time-box-hour-indicator'),
                value: _pickerHourLabel(
                  widget.dateTimeFormatter,
                  _selectedDateTimeForDisplay,
                ),
                onIncrement: () => setState(() {
                  _hasTime = true;
                  _hour = (_hour + 1) % 24;
                }),
                onDecrement: () => setState(() {
                  _hasTime = true;
                  _hour = (_hour + 23) % 24;
                }),
                onTypedValue: (value) => setState(() {
                  _hasTime = true;
                  _hour = value.clamp(0, 23);
                }),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(':', style: theme.textTheme.headlineMedium),
              ),
              _TimeBox(
                key: const ValueKey('time-box-minute'),
                indicatorKey: const ValueKey('time-box-minute-indicator'),
                value: _pickerMinuteLabel(
                  widget.dateTimeFormatter,
                  _selectedDateTimeForDisplay,
                ),
                onIncrement: () => setState(() {
                  _hasTime = true;
                  _minute = _nextFiveMinuteMark(_minute);
                }),
                onDecrement: () => setState(() {
                  _hasTime = true;
                  _minute = _previousFiveMinuteMark(_minute);
                }),
                onTypedValue: (value) => setState(() {
                  _hasTime = true;
                  _minute = value.clamp(0, 59);
                }),
              ),
              if (_pickerPeriodLabel(
                    widget.dateTimeFormatter,
                    _selectedDateTimeForDisplay,
                  )
                  case final period?)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: _PeriodPill(label: period),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Text('Quick set', style: theme.textTheme.labelSmall),
          const SizedBox(height: 10),
          _QuickTimeButton(
            icon: Symbols.wb_twilight,
            label: 'Morning',
            time: _quickTimeLabel(
              widget.dateTimeFormatter,
              quickSet.morningTime.hour,
              quickSet.morningTime.minute,
            ),
            onPressed: () => _setTime(
              quickSet.morningTime.hour,
              quickSet.morningTime.minute,
            ),
          ),
          const SizedBox(height: 8),
          _QuickTimeButton(
            icon: Symbols.wb_sunny,
            label: 'Afternoon',
            time: _quickTimeLabel(
              widget.dateTimeFormatter,
              quickSet.afternoonTime.hour,
              quickSet.afternoonTime.minute,
            ),
            onPressed: () => _setTime(
              quickSet.afternoonTime.hour,
              quickSet.afternoonTime.minute,
            ),
          ),
          const SizedBox(height: 8),
          _QuickTimeButton(
            icon: Symbols.bedtime,
            label: 'Evening',
            time: _quickTimeLabel(
              widget.dateTimeFormatter,
              quickSet.eveningTime.hour,
              quickSet.eveningTime.minute,
            ),
            onPressed: () => _setTime(
              quickSet.eveningTime.hour,
              quickSet.eveningTime.minute,
            ),
          ),
        ],
      ],
    );
  }

  /// Quick-set means "that part of today": a date already in the past (an
  /// overdue task) moves to today, since an overdue time is never what a
  /// Morning / Afternoon / Evening choice is asking for. A future date stays.
  void _setTime(int hour, int minute) {
    final today = DateUtils.dateOnly(DateTime.now());
    setState(() {
      if (_selectedDate.isBefore(today)) {
        _selectedDate = today;
        _visibleMonth = DateTime(today.year, today.month);
      }
      _hasTime = true;
      _hour = hour;
      _minute = minute;
    });
  }

  DateTime get _selectedDateTimeForDisplay {
    return DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
      _hour,
      _minute,
    ).toUtc();
  }

  DateTime _nextTimeStep(DateTime value, {required int stepMinutes}) {
    final local = value.toLocal();
    final hasSubMinuteValue =
        local.second != 0 || local.millisecond != 0 || local.microsecond != 0;
    final minuteRemainder = local.minute % stepMinutes;
    final minutesToAdd = minuteRemainder == 0
        ? hasSubMinuteValue
              ? stepMinutes
              : 0
        : stepMinutes - minuteRemainder;
    return DateTime(
      local.year,
      local.month,
      local.day,
      local.hour,
      local.minute,
    ).add(Duration(minutes: minutesToAdd));
  }
}

/// Chooses a reminder the way people think of it — "15 minutes before it is
/// due" — from one dropdown, with a date and time shown only for a custom
/// reminder. Pops the chosen reminder, the [_dialogClearedDateTime] sentinel for
/// "No reminder", or null on cancel. Saving a "before" choice remembers it as the
/// suggestion for the next reminder.
class _ReminderPickerDialog extends ConsumerStatefulWidget {
  const _ReminderPickerDialog({
    required this.taskTitle,
    required this.dueAt,
    required this.dueIsDateOnly,
    required this.initialValue,
    required this.dateTimeFormatter,
  });

  final String taskTitle;
  final DateTime? dueAt;

  /// Whether [dueAt] is a calendar day (see `Task.dueIsDateOnly`).
  final bool dueIsDateOnly;
  final DateTime? initialValue;
  final AppDateTimeFormatter dateTimeFormatter;

  @override
  ConsumerState<_ReminderPickerDialog> createState() =>
      _ReminderPickerDialogState();
}

class _ReminderPickerDialogState extends ConsumerState<_ReminderPickerDialog> {
  /// The dropdown value: [_none], [_custom], or a lead in whole minutes.
  static const _none = -1;
  static const _custom = -2;

  int _choice = _none;
  late DateTime _customDate;
  late int _hour;
  late int _minute;

  /// The due as an instant the pickers can start from. A date-only due is
  /// midnight of its own day in the display zone, not its UTC conversion.
  DateTime? get _dueForSeed {
    final dueAt = widget.dueAt;
    return dueAt == null
        ? null
        : widget.dateTimeFormatter.dueInstant(
            dueAt,
            dateOnly: widget.dueIsDateOnly,
          );
  }

  /// Leads only make sense against a due time of day.
  bool get _canUseLead {
    final dueAt = widget.dueAt;
    return dueAt != null && !widget.dueIsDateOnly;
  }

  @override
  void initState() {
    super.initState();
    final initial = widget.initialValue;
    if (initial != null) {
      final lead = _canUseLead
          ? reminderLead(reminderAt: initial, dueAt: widget.dueAt)
          : null;
      if (lead != null && reminderLeadPresets.contains(lead)) {
        _choice = lead.inMinutes;
      } else {
        _choice = _custom;
      }
    } else if (_canUseLead) {
      final remembered = ref
          .read(taskCreationPreferencesControllerProvider)
          .value
          ?.lastReminderLead;
      if (remembered != null && reminderLeadPresets.contains(remembered)) {
        _choice = remembered.inMinutes;
      }
    }
    _seedCustom(initial ?? _dueForSeed ?? DateTime.now());
  }

  void _seedCustom(DateTime from) {
    final local = from.toLocal();
    _customDate = DateTime(local.year, local.month, local.day);
    _hour = local.hour;
    _minute = local.minute;
  }

  DateTime get _customDateTime {
    return DateTime(
      _customDate.year,
      _customDate.month,
      _customDate.day,
      _hour,
      _minute,
    ).toUtc();
  }

  DateTime? get _result {
    return switch (_choice) {
      _none => null,
      _custom => _customDateTime,
      final minutes => widget.dueAt!.subtract(Duration(minutes: minutes)),
    };
  }

  void _select(int choice) {
    setState(() {
      if (choice == _custom) {
        // Start from the time the current choice works out to.
        _seedCustom(
          _result ?? widget.initialValue ?? _dueForSeed ?? DateTime.now(),
        );
      }
      _choice = choice;
    });
  }

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final selected = await showDatePicker(
      context: context,
      initialDate: _customDate,
      firstDate: DateTime(today.year - 1),
      lastDate: DateTime(today.year + 20, 12, 31),
    );
    if (selected != null && mounted) {
      setState(() => _customDate = DateUtils.dateOnly(selected));
    }
  }

  void _save() {
    final result = _result;
    if (result != null && _choice >= 0) {
      unawaited(
        ref
            .read(taskCreationPreferencesControllerProvider.notifier)
            .setLastReminderLead(Duration(minutes: _choice)),
      );
    }
    Navigator.of(context).pop(result ?? _dialogClearedDateTime);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final formatter = widget.dateTimeFormatter;
    final dueAt = widget.dueAt;
    final result = _result;

    final actions = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 8),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );

    return _PickerSurface(
      maxWidth: 420,
      actions: actions,
      child: _UnfocusOnPointerDown(
        child: Padding(
          key: const ValueKey('reminder-dialog-content'),
          padding: _pickerContentPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PickerHeader(
                icon: Symbols.notifications,
                title: 'Reminder',
                subtitle: widget.taskTitle,
              ),
              const SizedBox(height: 16),
              // An M3 exposed dropdown: the menu opens below the field, as wide
              // as the field, on the same surface and corner as the app's menus.
              DropdownMenu<int>(
                key: const ValueKey('reminder-dropdown'),
                initialSelection: _choice,
                expandedInsets: EdgeInsets.zero,
                requestFocusOnTap: false,
                label: const Text('Remind me'),
                menuHeight: 320,
                menuStyle: MenuStyle(
                  backgroundColor: WidgetStatePropertyAll(
                    theme.colorScheme.surfaceContainer,
                  ),
                  elevation: const WidgetStatePropertyAll(0),
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(OrlinRadii.md),
                    ),
                  ),
                ),
                dropdownMenuEntries: [
                  const DropdownMenuEntry(value: _none, label: 'No reminder'),
                  if (_canUseLead)
                    for (final lead in reminderLeadPresets)
                      DropdownMenuEntry(
                        value: lead.inMinutes,
                        label: reminderLeadLabel(lead)!,
                      ),
                  const DropdownMenuEntry(
                    value: _custom,
                    label: 'Custom date and time',
                  ),
                ],
                onSelected: (value) {
                  if (value != null) {
                    _select(value);
                  }
                },
              ),
              const SizedBox(height: 12),
              if (!_canUseLead)
                Text(
                  key: const ValueKey('reminder-needs-due-time'),
                  dueAt == null
                      ? 'Add a due date and time to set a reminder before it.'
                      : 'Add a due time to set a reminder before it.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              else if (_choice >= 0 && result != null)
                Text(
                  key: const ValueKey('reminder-resulting-time'),
                  'Reminds you ${formatter.formatHumanDateTime(result)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (_choice == _custom) _customControls(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _customControls(BuildContext context) {
    final theme = Theme.of(context);
    final formatter = widget.dateTimeFormatter;
    final selected = _customDateTime;

    return Column(
      key: const ValueKey('reminder-custom-controls'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Date', style: theme.textTheme.labelSmall),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('reminder-custom-date'),
            onPressed: _pickDate,
            icon: const Icon(Symbols.event),
            label: Text(
              MaterialLocalizations.of(context).formatMediumDate(_customDate),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text('Time', style: theme.textTheme.labelSmall),
        const SizedBox(height: 10),
        Row(
          children: [
            _TimeBox(
              key: const ValueKey('time-box-hour'),
              indicatorKey: const ValueKey('time-box-hour-indicator'),
              value: _pickerHourLabel(formatter, selected),
              onIncrement: () => setState(() {
                _hour = (_hour + 1) % 24;
              }),
              onDecrement: () => setState(() {
                _hour = (_hour + 23) % 24;
              }),
              onTypedValue: (value) => setState(() {
                _hour = value.clamp(0, 23);
              }),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(':', style: theme.textTheme.headlineMedium),
            ),
            _TimeBox(
              key: const ValueKey('time-box-minute'),
              indicatorKey: const ValueKey('time-box-minute-indicator'),
              value: _pickerMinuteLabel(formatter, selected),
              onIncrement: () => setState(() {
                _minute = _nextFiveMinuteMark(_minute);
              }),
              onDecrement: () => setState(() {
                _minute = _previousFiveMinuteMark(_minute);
              }),
              onTypedValue: (value) => setState(() {
                _minute = value.clamp(0, 59);
              }),
            ),
            if (_pickerPeriodLabel(formatter, selected) case final period?)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: _PeriodPill(label: period),
              ),
          ],
        ),
      ],
    );
  }
}

/// What the person chose for a list the server no longer has.
class _RemovedListChoice {
  const _RemovedListChoice.move(TaskCollection this.target) : delete = false;
  const _RemovedListChoice.delete() : target = null, delete = true;

  /// Where the tasks go (null when deleting).
  final TaskCollection? target;
  final bool delete;
}

/// Said when the server stops listing a list this device still holds. It states
/// what is stored and what each choice does, and nothing changes until the
/// person picks; dismissing leaves everything as it is. Pops a
/// [_RemovedListChoice], or null for "Decide later".
class _RemovedListDialog extends StatefulWidget {
  const _RemovedListDialog({
    required this.removed,
    required this.otherLists,
    this.position = 1,
    this.total = 1,
  });

  final RemovedTaskList removed;

  /// Which list this is of how many being asked about in a row ("1 of 2"), so
  /// a second dialog right after the first is not mistaken for the same one.
  final int position;
  final int total;

  /// The account's lists that still exist, which the tasks can move to.
  final List<TaskCollection> otherLists;

  @override
  State<_RemovedListDialog> createState() => _RemovedListDialogState();
}

class _RemovedListDialogState extends State<_RemovedListDialog> {
  bool get _isEmpty => widget.removed.taskCount == 0;
  late bool _delete =
      widget.removed.taskCount == 0 || widget.otherLists.isEmpty;
  late TaskCollection? _target = widget.otherLists.firstOrNull;

  String get _summary {
    final removed = widget.removed;
    if (_isEmpty) {
      // Nothing to lose, so no options and no warning — just say what is
      // happening to the list.
      return '"${removed.collection.displayName}" is no longer on your '
          'server and has no tasks. Remove it from this device?';
    }
    final tasks = removed.taskCount == 1
        ? '1 task'
        : '${removed.taskCount} tasks';
    final unsynced = switch (removed.unsyncedCount) {
      0 => '',
      1 => ', 1 of them with a change that has not synced',
      final count => ', $count of them with changes that have not synced',
    };
    return '"${removed.collection.displayName}" is no longer on your '
        'server, so it cannot sync. It still has '
        '$tasks on this device$unsynced. Nothing is deleted until you choose.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final canMove = widget.otherLists.isNotEmpty;

    final actions = OverflowBar(
      alignment: MainAxisAlignment.end,
      spacing: 8,
      overflowSpacing: 8,
      children: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Decide later'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            _delete
                ? const _RemovedListChoice.delete()
                : _RemovedListChoice.move(_target!),
          ),
          child: Text(
            !_delete
                ? 'Move tasks'
                : _isEmpty
                ? 'Remove list'
                : 'Delete…',
          ),
        ),
      ],
    );

    return _PickerSurface(
      maxWidth: 440,
      actions: actions,
      child: Padding(
        key: const ValueKey('removed-list-dialog'),
        padding: _pickerContentPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PickerHeader(
              icon: Symbols.cloud_off,
              title: 'List removed',
              // The paragraph names the list, so the subtitle is only used to
              // count lists when several are asked about one after another.
              subtitle: widget.total > 1
                  ? '${widget.position} of ${widget.total}'
                  : '',
            ),
            const SizedBox(height: 16),
            Text(_summary, style: theme.textTheme.bodyMedium),
            if (!_isEmpty) const SizedBox(height: 16),
            if (!_isEmpty && canMove) ...[
              _DialogOptionRow(
                key: const ValueKey('removed-list-option-move'),
                onTap: () => setState(() => _delete = false),
                leading: _SelectionIndicator(selected: !_delete),
                child: Text(
                  'Move the tasks to another list',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (!_delete)
                Padding(
                  padding: const EdgeInsets.fromLTRB(60, 4, 12, 8),
                  child: DropdownMenu<String>(
                    key: const ValueKey('removed-list-target'),
                    initialSelection: _target?.collectionId,
                    expandedInsets: EdgeInsets.zero,
                    requestFocusOnTap: false,
                    label: const Text('Move to'),
                    menuHeight: 280,
                    menuStyle: MenuStyle(
                      backgroundColor: WidgetStatePropertyAll(
                        colorScheme.surfaceContainer,
                      ),
                      elevation: const WidgetStatePropertyAll(0),
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(OrlinRadii.md),
                        ),
                      ),
                    ),
                    dropdownMenuEntries: [
                      for (final list in widget.otherLists)
                        DropdownMenuEntry(
                          value: list.collectionId,
                          label: list.displayName,
                        ),
                    ],
                    onSelected: (id) {
                      if (id == null) {
                        return;
                      }
                      setState(() {
                        _target = widget.otherLists.firstWhere(
                          (list) => list.collectionId == id,
                        );
                      });
                    },
                  ),
                ),
            ] else if (!_isEmpty)
              Padding(
                key: const ValueKey('removed-list-no-other-list'),
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'There is no other list to move them to.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (!_isEmpty)
              _DialogOptionRow(
                key: const ValueKey('removed-list-option-delete'),
                onTap: () => setState(() => _delete = true),
                leading: _SelectionIndicator(selected: _delete),
                child: Text(
                  'Delete the list and its tasks from this device',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RepeatPickerDialog extends StatefulWidget {
  const _RepeatPickerDialog({
    required this.taskTitle,
    required this.dateTimeFormatter,
    required this.sourceTask,
    this.initialValue,
    this.dueWeekday,
  });

  final String taskTitle;
  final Task? sourceTask;
  final String? initialValue;

  /// Formats the end date, so it reads like every other date in the app.
  final AppDateTimeFormatter dateTimeFormatter;

  /// Null when Repeat needs to propose a new deadline.
  final int? dueWeekday;

  @override
  State<_RepeatPickerDialog> createState() => _RepeatPickerDialogState();
}

enum _RepeatEnd { never, onDate, after }

class _RepeatPickerDialogState extends State<_RepeatPickerDialog> {
  static const _custom = 'custom';
  static const _frequencies = <(String, String)>[
    ('DAILY', 'Daily'),
    ('WEEKLY', 'Weekly'),
    ('MONTHLY', 'Monthly'),
    ('YEARLY', 'Yearly'),
  ];

  late final _initialParts = editableRepeatParts(widget.initialValue);
  String? _frequency;
  late final TextEditingController _intervalController;
  late final TextEditingController _occurrenceController;
  final Set<String> _weekdays = {};
  _RepeatEnd _repeatEnd = _RepeatEnd.never;
  DateTime? _endDate;
  late DateTime? _proposedDue = widget.dueWeekday == null
      ? proposedRepeatDue(
          widget.dateTimeFormatter.displayDateTime(DateTime.now()),
          existingStart: widget.sourceTask?.repeatStartDate,
        )
      : null;

  DateTime? get _newDue {
    final day = _proposedDue;
    if (day == null || _frequency == null) return null;
    return _frequency == 'WEEKLY' ? firstRepeatDay(day, _weekdays) : day;
  }

  @override
  void initState() {
    super.initState();
    final parts = _initialParts ?? const <String, String>{};
    _frequency = _initialParts == null ? _custom : parts['FREQ'];
    _intervalController = TextEditingController(
      text: positiveRepeatNumber(parts['INTERVAL'])?.toString() ?? '1',
    );
    _occurrenceController = TextEditingController(
      text: positiveRepeatNumber(parts['COUNT'])?.toString() ?? '10',
    );
    final byDay = parts['BYDAY'];
    if (byDay != null) {
      _weekdays.addAll(byDay.split(','));
    }
    if (_weekdays.isEmpty) {
      final weekday =
          repeatStartWeekday(widget.sourceTask) ??
          _proposedDue?.weekday ??
          widget.dueWeekday;
      _weekdays.add(
        weekday != null && weekday >= 1 && weekday <= 7
            ? repeatWeekdays[weekday - 1]
            : 'MO',
      );
    }
    final until = parts['UNTIL'];
    if (until != null) {
      _endDate = repeatEndDay(until, task: widget.sourceTask);
      if (_endDate != null) {
        _repeatEnd = _RepeatEnd.onDate;
      }
    } else if (parts.containsKey('COUNT')) {
      _repeatEnd = _RepeatEnd.after;
    }
  }

  @override
  void dispose() {
    _intervalController.dispose();
    _occurrenceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final actions = OverflowBar(
      alignment: MainAxisAlignment.end,
      overflowAlignment: OverflowBarAlignment.end,
      spacing: 8,
      overflowSpacing: 8,
      children: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isValid ? _save : null,
          child: const Text('Save'),
        ),
      ],
    );

    return _PickerSurface(
      maxWidth: 560,
      actions: actions,
      child: Padding(
        key: const ValueKey('repeat-dialog-content'),
        padding: _pickerContentPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PickerHeader(
              icon: Symbols.loop,
              title: 'Repeat',
              subtitle: widget.taskTitle,
            ),
            const SizedBox(height: 16),
            if (_initialParts == null)
              _RepeatOption(
                label: 'Custom repeat',
                subtitle:
                    'Orlin can’t edit this schedule. Choose another '
                    'option to replace it.',
                value: _custom,
                groupValue: _frequency ?? _dialogClearedString,
                onChanged: (value) => setState(() => _frequency = value),
              ),
            _RepeatOption(
              label: 'Does not repeat',
              value: _dialogClearedString,
              groupValue: _frequency == null
                  ? _dialogClearedString
                  : _frequency!,
              onChanged: (_) => setState(() => _frequency = null),
            ),
            for (final frequency in _frequencies) ...[
              _RepeatOption(
                label: frequency.$2,
                value: frequency.$1,
                groupValue: _frequency ?? _dialogClearedString,
                onChanged: (value) => setState(() => _frequency = value),
              ),
              if (_frequency == frequency.$1)
                _RepeatDetails(
                  frequency: frequency.$1,
                  intervalController: _intervalController,
                  occurrenceController: _occurrenceController,
                  selectedWeekdays: _weekdays,
                  repeatEnd: _repeatEnd,
                  newDue: _newDue,
                  onDueDatePressed: _pickDueDate,
                  endDate: _endDate,
                  dateTimeFormatter: widget.dateTimeFormatter,
                  onIntervalChanged: (_) => setState(() {}),
                  onOccurrenceChanged: (_) => setState(() {}),
                  onWeekdayToggled: _toggleWeekday,
                  onRepeatEndChanged: (value) =>
                      setState(() => _repeatEnd = value),
                  onEndDatePressed: _pickEndDate,
                ),
            ],
          ],
        ),
      ),
    );
  }

  bool get _isValid {
    if (_frequency == null || _frequency == _custom) {
      return true;
    }
    if (positiveRepeatNumber(_intervalController.text) == null) {
      return false;
    }
    return switch (_repeatEnd) {
      _RepeatEnd.never => true,
      _RepeatEnd.onDate =>
        _endDate != null && (_newDue == null || !_newDue!.isAfter(_endDate!)),
      _RepeatEnd.after =>
        positiveRepeatNumber(_occurrenceController.text) != null,
    };
  }

  Future<void> _save() async {
    if (_frequency == _custom) {
      // Keep the original rule and start, without proposing a deadline or
      // queuing an update. This also handles switching back to Custom repeat.
      Navigator.of(context).pop();
      return;
    }
    if (_initialParts == null) {
      final remove = _frequency == null;
      final confirmed = await _showDestructiveConfirm(
        context,
        title: remove ? 'Remove custom repeat?' : 'Replace custom repeat?',
        body: remove
            ? 'This task will stop repeating on all your devices after sync. '
                  'Orlin can’t recreate the original schedule.'
            : 'The new repeat will apply to all your devices after sync. '
                  'Orlin can’t recreate the original schedule.',
        confirmLabel: remove ? 'Remove' : 'Replace',
      );
      if (!mounted || !confirmed) return;
    }
    Navigator.of(context)
        .pop<_RepeatChoice>((rule: _buildRule(), newDue: _newDue));
  }

  void _toggleWeekday(String weekday) {
    setState(() {
      if (!_weekdays.add(weekday) && _weekdays.length > 1) {
        _weekdays.remove(weekday);
      }
    });
  }

  Future<void> _pickDueDate() async {
    final first = _newDue!;
    final selected = await showDatePicker(
      context: context,
      initialDate: first,
      firstDate: DateTime(first.year - 20),
      lastDate: DateTime(first.year + 20, 12, 31),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _proposedDue = DateTime.utc(selected.year, selected.month, selected.day);
      if (_weekdays.length == 1) {
        _weekdays
          ..clear()
          ..add(repeatWeekdays[selected.weekday - 1]);
      }
    });
  }

  Future<void> _pickEndDate() async {
    final now = DateUtils.dateOnly(
      _newDue ?? widget.dateTimeFormatter.displayDateTime(DateTime.now()),
    );
    final initial = DateUtils.dateOnly(_endDate ?? now);
    final selected = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: now,
      lastDate: DateTime(math.max(now.year + 20, initial.year), 12, 31),
    );
    if (selected != null && mounted) {
      setState(() {
        _endDate = DateTime.utc(selected.year, selected.month, selected.day);
      });
    }
  }

  String? _buildRule() {
    final frequency = _frequency;
    if (frequency == null) {
      return null;
    }
    final parts = <String>['FREQ=$frequency'];
    final interval = positiveRepeatNumber(_intervalController.text)!;
    if (interval > 1) {
      parts.add('INTERVAL=$interval');
    }
    if (frequency == 'WEEKLY') {
      final orderedDays = repeatWeekdays.where(_weekdays.contains).join(',');
      parts.add('BYDAY=$orderedDays');
    }
    if (frequency == 'MONTHLY' && _initialParts?['BYMONTHDAY'] == '-1') {
      parts.add('BYMONTHDAY=-1');
    }
    switch (_repeatEnd) {
      case _RepeatEnd.never:
        break;
      case _RepeatEnd.onDate:
        final date = _endDate!;
        // An imported cutoff can be earlier than the end of the day.
        final until = _initialParts?['UNTIL'];
        if (until != null &&
            repeatEndDay(until, task: widget.sourceTask) == date) {
          parts.add('UNTIL=$until');
          break;
        }
        // Sync interprets this inclusive date in the series' start zone.
        parts.add(
          'UNTIL=${date.year.toString().padLeft(4, '0')}'
          '${date.month.toString().padLeft(2, '0')}'
          '${date.day.toString().padLeft(2, '0')}',
        );
        break;
      case _RepeatEnd.after:
        parts.add('COUNT=${positiveRepeatNumber(_occurrenceController.text)!}');
        break;
    }
    return parts.join(';');
  }
}

String _formatRepeatEnd(DateTime day, AppDateTimeFormatter formatter) =>
    formatter.formatNumericDate(formatter.dueInstant(day, dateOnly: true));

const _weekdayAbbreviations = <String, String>{
  'MO': 'Mon',
  'TU': 'Tue',
  'WE': 'Wed',
  'TH': 'Thu',
  'FR': 'Fri',
  'SA': 'Sat',
  'SU': 'Sun',
};

/// A repeat in words, with what the rule says beyond its frequency: the
/// weekdays of a weekly repeat and how it ends, e.g.
/// `Every week on Thu until 25/12/2026`. This is also what a screen reader
/// announces for the repeat chip, so it is the whole rule, not a shortened one.
String _recurrenceSummary(
  String recurrenceRule, {
  required Task? sourceTask,
  required String fallback,
  required AppDateTimeFormatter dateTimeFormatter,
  bool sentence = false,
}) {
  final parts = editableRepeatParts(recurrenceRule);
  if (parts == null) {
    return sentence ? 'Repeats on a custom schedule' : 'Custom repeat';
  }
  final interval = positiveRepeatNumber(parts['INTERVAL']) ?? 1;
  final unit = switch (parts['FREQ']) {
    'DAILY' => interval == 1 ? 'day' : 'days',
    'WEEKLY' => interval == 1 ? 'week' : 'weeks',
    'MONTHLY' => interval == 1 ? 'month' : 'months',
    'YEARLY' => interval == 1 ? 'year' : 'years',
    _ => null,
  };
  if (unit == null) {
    return fallback;
  }
  final base = interval == 1 ? 'Every $unit' : 'Every $interval $unit';
  final buffer = StringBuffer(
    sentence ? 'Repeats ${base.toLowerCase()}' : base,
  );

  if (parts['FREQ'] == 'WEEKLY') {
    final days = (parts['BYDAY'] ?? '')
        .split(',')
        .where(_weekdayAbbreviations.containsKey)
        .toSet();
    if (days.length == _weekdayAbbreviations.length) {
      buffer.write(' on every day');
    } else if (days.isNotEmpty) {
      final names = [
        for (final entry in _weekdayAbbreviations.entries)
          if (days.contains(entry.key)) entry.value,
      ];
      buffer.write(' on ${names.join(', ')}');
    }
  }

  final until = parts['UNTIL'];
  final lastDay = until == null ? null : repeatEndDay(until, task: sourceTask);
  final count = positiveRepeatNumber(parts['COUNT']);
  if (lastDay != null) {
    buffer.write(' until ${_formatRepeatEnd(lastDay, dateTimeFormatter)}');
  } else if (count != null) {
    buffer.write(' for $count ${count == 1 ? 'occurrence' : 'occurrences'}');
  }
  return buffer.toString();
}

class _PriorityPickerDialog extends StatefulWidget {
  const _PriorityPickerDialog({required this.taskTitle, this.initialValue});

  final String taskTitle;
  final int? initialValue;

  @override
  State<_PriorityPickerDialog> createState() => _PriorityPickerDialogState();
}

class _PriorityPickerDialogState extends State<_PriorityPickerDialog> {
  late int _selection;

  @override
  void initState() {
    super.initState();
    _selection = widget.initialValue ?? _dialogClearedPriority;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final orlinColors = _orlinColorsFor(context);

    final actions = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(_dialogCancelledPriority),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selection),
          child: const Text('Save'),
        ),
      ],
    );

    return _PickerSurface(
      maxWidth: 500,
      actions: actions,
      child: Padding(
        padding: _pickerContentPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _PickerHeader(
              icon: Symbols.flag,
              title: 'Priority',
              subtitle: widget.taskTitle,
            ),
            const SizedBox(height: 16),
            _PriorityOption(
              value: _dialogClearedPriority,
              title: 'None',
              subtitle: 'No priority',
              iconBackgroundColor: colorScheme.surfaceContainerHigh,
              iconColor: colorScheme.onSurfaceVariant,
              showIcon: false,
              selectedValue: _selection,
              onSelected: _setSelection,
            ),
            _PriorityOption(
              value: 9,
              title: 'Low',
              subtitle: 'Nice to finish',
              iconBackgroundColor: colorScheme.primaryContainer,
              iconColor: _priorityFlagAccentColor(
                priority: 9,
                colorScheme: colorScheme,
                orlinColors: orlinColors,
              )!,
              selectedValue: _selection,
              onSelected: _setSelection,
            ),
            _PriorityOption(
              value: 5,
              title: 'Medium',
              subtitle: 'Should do soon',
              iconBackgroundColor: orlinColors.warningContainer,
              iconColor: _priorityFlagAccentColor(
                priority: 5,
                colorScheme: colorScheme,
                orlinColors: orlinColors,
              )!,
              selectedValue: _selection,
              onSelected: _setSelection,
            ),
            _PriorityOption(
              value: 1,
              title: 'High',
              subtitle: 'Do this first',
              iconBackgroundColor: colorScheme.errorContainer,
              iconColor: _priorityFlagAccentColor(
                priority: 1,
                colorScheme: colorScheme,
                orlinColors: orlinColors,
              )!,
              selectedValue: _selection,
              onSelected: _setSelection,
            ),
          ],
        ),
      ),
    );
  }

  void _setSelection(int value) => setState(() => _selection = value);
}

class _TaskListPickerDialog extends ConsumerStatefulWidget {
  const _TaskListPickerDialog({
    required this.taskTitle,
    required this.collections,
    required this.collectionColorIndices,
    required this.initialCollectionId,
  });

  final String taskTitle;
  final List<TaskCollection> collections;
  // Keep sidebar fallback colours when the picker is limited to one account.
  final Map<String, int> collectionColorIndices;
  final String initialCollectionId;

  @override
  ConsumerState<_TaskListPickerDialog> createState() =>
      _TaskListPickerDialogState();
}

class _TaskListPickerDialogState extends ConsumerState<_TaskListPickerDialog> {
  late String _selection;

  @override
  void initState() {
    super.initState();
    _selection =
        widget.collections.any(
          (collection) => collection.collectionId == widget.initialCollectionId,
        )
        ? widget.initialCollectionId
        : widget.collections.first.collectionId;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final colorPreferences =
        ref.watch(calendarColorPreferencesControllerProvider).value ??
        const CalendarColorPreferences();

    final actions = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selection),
          child: const Text('Save'),
        ),
      ],
    );

    return _PickerSurface(
      maxWidth: 500,
      actions: actions,
      child: Padding(
        padding: _pickerContentPadding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _PickerHeader(
              icon: Symbols.list_alt,
              title: 'List',
              subtitle: widget.taskTitle,
            ),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: widget.collections.length,
                itemBuilder: (context, index) {
                  final collection = widget.collections[index];
                  return _TaskListOption(
                    collection: collection,
                    tileColors: tileColorsForCollection(
                      colorScheme: colorScheme,
                      collection: collection,
                      fallbackIndex: widget
                          .collectionColorIndices[collection.collectionId]!,
                      muteToTheme: colorPreferences.muteToTheme,
                    ),
                    selected: collection.collectionId == _selection,
                    onSelected: () => setState(() {
                      _selection = collection.collectionId;
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditListResult {
  const _EditListResult({
    required this.displayName,
    required this.colorSelection,
  });

  final String displayName;
  final TaskCollectionColorSelection colorSelection;
}

class _EditListDialog extends StatelessWidget {
  const _EditListDialog({required this.collection, required this.muteToTheme});

  final TaskCollection collection;
  final bool muteToTheme;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(OrlinRadii.xl),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: _EditListContent(
          collection: collection,
          muteToTheme: muteToTheme,
        ),
      ),
    );
  }
}

class _EditListBottomSheet extends StatelessWidget {
  const _EditListBottomSheet({
    required this.collection,
    required this.muteToTheme,
  });

  final TaskCollection collection;
  final bool muteToTheme;

  @override
  Widget build(BuildContext context) {
    final viewInsets = MediaQuery.viewInsetsOf(context);
    return AnimatedPadding(
      duration: OrlinMotion.state,
      curve: OrlinMotion.curve,
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(OrlinRadii.xl),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _SheetDragHandle(),
              Flexible(
                child: _EditListContent(
                  collection: collection,
                  muteToTheme: muteToTheme,
                  isSheet: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditListContent extends StatefulWidget {
  const _EditListContent({
    required this.collection,
    required this.muteToTheme,
    this.isSheet = false,
  });

  final TaskCollection collection;
  final bool muteToTheme;
  final bool isSheet;

  @override
  State<_EditListContent> createState() => _EditListContentState();
}

class _EditListContentState extends State<_EditListContent> {
  static const _maxNameLength = 80;

  late final TextEditingController _nameController;
  late final FocusNode _nameFocusNode;
  late TaskCollectionColorSelection _selection;
  late double _customHue;
  var _name = '';

  @override
  void initState() {
    super.initState();
    final initialSelection =
        widget.collection.colorSelection ??
        selectionForCalendarColor(widget.collection.calendarColorHex);
    _selection = initialSelection;
    _customHue = initialSelection is TaskCollectionCustomColor
        ? initialSelection.hue
        : 145;
    _name = widget.collection.displayName;
    _nameController = TextEditingController(text: _name);
    _nameFocusNode = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _nameFocusNode.requestFocus();
      _nameController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _nameController.text.length,
      );
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nameFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final trimmedName = _name.trim();
    final canSave = trimmedName.isNotEmpty;
    final colors = tileColorsForSelection(
      colorScheme: colorScheme,
      selection: _selection,
      muteToTheme: widget.muteToTheme,
    );

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, 24, 24, widget.isSheet ? 18 : 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Symbols.edit,
                size: 28,
                color: colorScheme.primary,
                fill: 0,
                weight: 400,
                opticalSize: 24,
              ),
              const SizedBox(width: 14),
              Text('Edit list', style: textTheme.titleLarge),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _CollectionIconTile(
                  icon: Symbols.list_alt,
                  iconColor: colors.accent,
                  tileColor: colors.container,
                  dimension: 46,
                  iconSize: 24,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: TextField(
                  key: const ValueKey('edit-list-name-field'),
                  controller: _nameController,
                  focusNode: _nameFocusNode,
                  maxLength: _maxNameLength,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _saveIfPossible(),
                  onChanged: (value) => setState(() => _name = value),
                  decoration: InputDecoration(
                    labelText: 'Name',
                    filled: true,
                    fillColor: colorScheme.surfaceContainerHighest,
                    counterText: '',
                    border: const UnderlineInputBorder(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(4),
                      ),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(4),
                      ),
                      borderSide: BorderSide(color: colorScheme.primary),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          Text(
            'COLOUR',
            style: textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 12),
          _EditListSwatchGrid(
            selection: _selection,
            customHue: _customHue,
            muteToTheme: widget.muteToTheme,
            onSelected: (selection) {
              setState(() {
                _selection = selection;
                if (selection is TaskCollectionCustomColor) {
                  _customHue = selection.hue;
                }
              });
            },
          ),
          if (_selection is TaskCollectionCustomColor) ...[
            const SizedBox(height: 18),
            _HueSlider(
              value: _customHue,
              onChanged: (value) {
                setState(() {
                  _customHue = value;
                  _selection = TaskCollectionCustomColor(value);
                });
              },
            ),
            Text(
              'Toned to match your theme',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 28),
          Row(
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              const Spacer(),
              FilledButton(
                key: const ValueKey('edit-list-save-button'),
                onPressed: canSave ? _saveIfPossible : null,
                child: const Text('Save'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _saveIfPossible() {
    final trimmedName = _name.trim();
    if (trimmedName.isEmpty) {
      return;
    }
    Navigator.pop(
      context,
      _EditListResult(displayName: trimmedName, colorSelection: _selection),
    );
  }
}

class _EditListSwatchGrid extends StatelessWidget {
  const _EditListSwatchGrid({
    required this.selection,
    required this.customHue,
    required this.muteToTheme,
    required this.onSelected,
  });

  final TaskCollectionColorSelection selection;
  final double customHue;
  final bool muteToTheme;
  final ValueChanged<TaskCollectionColorSelection> onSelected;

  @override
  Widget build(BuildContext context) {
    final swatches = [
      for (final key in taskCollectionPaletteKeys)
        TaskCollectionPaletteColor(key),
      TaskCollectionCustomColor(customHue),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        const columns = 5;
        const spacing = 10.0;
        final maxGridWidth = constraints.maxWidth.clamp(0, 310).toDouble();
        final tileSize = (maxGridWidth - spacing * (columns - 1)) / columns;

        return SizedBox(
          width: maxGridWidth,
          child: Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              for (final swatch in swatches)
                _EditListSwatch(
                  selection: swatch,
                  isSelected: _sameSelection(selection, swatch),
                  muteToTheme: muteToTheme,
                  size: tileSize,
                  onPressed: () => onSelected(swatch),
                ),
            ],
          ),
        );
      },
    );
  }

  bool _sameSelection(
    TaskCollectionColorSelection a,
    TaskCollectionColorSelection b,
  ) {
    return switch ((a, b)) {
      (
        TaskCollectionPaletteColor(paletteKey: final aKey),
        TaskCollectionPaletteColor(paletteKey: final bKey),
      ) =>
        aKey == bKey,
      (TaskCollectionCustomColor(), TaskCollectionCustomColor()) => true,
      _ => false,
    };
  }
}

class _EditListSwatch extends StatelessWidget {
  const _EditListSwatch({
    required this.selection,
    required this.isSelected,
    required this.muteToTheme,
    required this.size,
    required this.onPressed,
  });

  final TaskCollectionColorSelection selection;
  final bool isSelected;
  final bool muteToTheme;
  final double size;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isCustom = selection is TaskCollectionCustomColor;
    final colors = tileColorsForSelection(
      colorScheme: colorScheme,
      selection: selection,
      muteToTheme: muteToTheme,
    );
    final label = isCustom
        ? 'Custom colour'
        : '${taskCollectionColorName(selection)} list colour';

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: InkWell(
        key: ValueKey('edit-list-swatch-${taskCollectionColorName(selection)}'),
        onTap: onPressed,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(OrlinRadii.md),
            border: Border.all(
              color: isSelected ? colorScheme.primary : Colors.transparent,
              width: 2,
            ),
          ),
          padding: const EdgeInsets.all(4),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.container,
              borderRadius: BorderRadius.circular(OrlinRadii.sm),
              gradient: isCustom
                  ? SweepGradient(
                      colors: [
                        colorScheme.error,
                        colorScheme.tertiary,
                        colorScheme.primary,
                        colorScheme.error,
                      ],
                    )
                  : null,
            ),
            child: Center(
              child: DecoratedBox(
                decoration: isCustom
                    ? BoxDecoration(
                        color: colorScheme.surfaceContainer,
                        shape: BoxShape.circle,
                      )
                    : const BoxDecoration(),
                child: Padding(
                  padding: EdgeInsets.all(isCustom ? 6 : 0),
                  child: Icon(
                    isCustom ? Symbols.colorize : Symbols.list_alt,
                    size: 22,
                    color: isCustom ? colorScheme.primary : colors.accent,
                    fill: 0,
                    weight: 400,
                    opticalSize: 24,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HueSlider extends StatelessWidget {
  const _HueSlider({required this.value, required this.onChanged});

  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 8,
        trackShape: const _HueSliderTrackShape(),
        activeTrackColor: Colors.transparent,
        inactiveTrackColor: Colors.transparent,
        thumbColor: colorScheme.onSurface,
        overlayColor: colorScheme.primary.withValues(alpha: 0.14),
        valueIndicatorColor: colorScheme.surfaceContainerHighest,
        valueIndicatorTextStyle: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: colorScheme.onSurface),
      ),
      child: Slider(
        key: const ValueKey('edit-list-custom-hue-slider'),
        value: value,
        min: 0,
        max: 360,
        divisions: 360,
        label: '${value.round()}',
        onChanged: onChanged,
      ),
    );
  }
}

class _HueSliderTrackShape extends SliderTrackShape {
  const _HueSliderTrackShape();

  static const _hueStops = <Color>[
    Color(0xFFFF6B7A),
    Color(0xFFFFB14A),
    Color(0xFFF5EA4A),
    Color(0xFF88E068),
    Color(0xFF55D6B3),
    Color(0xFF579DFF),
    Color(0xFFB05CFF),
    Color(0xFFFF5EA8),
    Color(0xFFFF6B7A),
  ];

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight ?? 8;
    final thumbWidth =
        sliderTheme.thumbShape?.getPreferredSize(isEnabled, isDiscrete).width ??
        0;
    final trackLeft = offset.dx + thumbWidth / 2;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight) / 2;
    final trackWidth = parentBox.size.width - thumbWidth;
    return Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight);
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final paint = Paint()
      ..shader = const LinearGradient(colors: _hueStops)
          .createShader(trackRect);
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect, Radius.circular(trackRect.height / 2)),
      paint,
    );
  }
}

class _TaskListOption extends StatelessWidget {
  const _TaskListOption({
    required this.collection,
    required this.tileColors,
    required this.selected,
    required this.onSelected,
  });

  final TaskCollection collection;
  final TaskCollectionTileColors tileColors;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // A plain option row on the dialog's content grid: radio, the list's
    // colour tile, then the name (DS OptionRow). The tile keeps its list colour
    // when selected.
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: _DialogOptionRow(
        key: ValueKey('list-option-${collection.collectionId}'),
        onTap: onSelected,
        leading: _SelectionIndicator(
          selected: selected,
          unselectedColor: _pickerUnselectedIndicatorColor(colorScheme),
        ),
        child: Row(
          children: [
            _CollectionIconTile(
              icon: Symbols.list_alt,
              iconColor: tileColors.accent,
              tileColor: tileColors.container,
              dimension: 32,
              iconSize: 18,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                collection.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: colorScheme.onSurface),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PickerHeader extends StatelessWidget {
  const _PickerHeader({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      key: const ValueKey('picker-header'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            icon,
            key: const ValueKey('picker-header-icon'),
            color: colorScheme.primary,
            weight: 400,
            fill: 0,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _CalendarDayButton extends StatelessWidget {
  const _CalendarDayButton({
    required this.day,
    required this.selected,
    required this.today,
    required this.onPressed,
    super.key,
  });

  final DateTime day;
  final bool selected;
  final bool today;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final showToday = today && !selected;

    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: selected ? colorScheme.primary : null,
        foregroundColor: selected
            ? colorScheme.onPrimary
            : showToday
            ? colorScheme.primary
            : colorScheme.onSurface,
        fixedSize: const Size.square(40),
        minimumSize: const Size.square(40),
        padding: EdgeInsets.zero,
        side: showToday ? BorderSide(color: colorScheme.primary) : null,
        shape: const CircleBorder(),
      ),
      child: Center(
        child: Text(
          '${day.day}',
          maxLines: 1,
          overflow: TextOverflow.visible,
          softWrap: false,
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}

class _TimeBox extends StatefulWidget {
  const _TimeBox({
    super.key,
    required this.indicatorKey,
    required this.value,
    required this.onIncrement,
    required this.onDecrement,
    required this.onTypedValue,
  });

  final Key indicatorKey;
  final String value;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final ValueChanged<int> onTypedValue;

  @override
  State<_TimeBox> createState() => _TimeBoxState();
}

class _TimeBoxState extends State<_TimeBox> {
  late final FocusNode _focusNode;
  String _typedDigits = '';

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      widget.onIncrement();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      widget.onDecrement();
      return KeyEventResult.handled;
    }
    final typedDigit = _digitForKeyEvent(event);
    if (typedDigit != null) {
      _typedDigits = (_typedDigits + typedDigit);
      if (_typedDigits.length > 2) {
        _typedDigits = typedDigit;
      }
      widget.onTypedValue(int.parse(_typedDigits));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final focused = _focusNode.hasFocus;

    return Focus(
      focusNode: _focusNode,
      onFocusChange: (_) => setState(() {}),
      onKeyEvent: _handleKeyEvent,
      child: Material(
        color: focused
            ? colorScheme.primaryContainer
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
        child: InkWell(
          canRequestFocus: false,
          onTap: () {
            _typedDigits = '';
            _focusNode.requestFocus();
            widget.onIncrement();
          },
          overlayColor: _stateLayer(colorScheme.onSurface),
          borderRadius: BorderRadius.circular(OrlinRadii.md),
          child: SizedBox(
            width: 70,
            height: 70,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  widget.value,
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    color: focused
                        ? colorScheme.onPrimaryContainer
                        : colorScheme.onSurface,
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 0,
                  child: Container(
                    key: widget.indicatorKey,
                    height: 2,
                    color: focused ? colorScheme.primary : Colors.transparent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String? _digitForKeyEvent(KeyEvent event) {
    final character = event.character;
    if (character != null && RegExp(r'^\d$').hasMatch(character)) {
      return character;
    }
    return switch (event.logicalKey) {
      LogicalKeyboardKey.digit0 || LogicalKeyboardKey.numpad0 => '0',
      LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1 => '1',
      LogicalKeyboardKey.digit2 || LogicalKeyboardKey.numpad2 => '2',
      LogicalKeyboardKey.digit3 || LogicalKeyboardKey.numpad3 => '3',
      LogicalKeyboardKey.digit4 || LogicalKeyboardKey.numpad4 => '4',
      LogicalKeyboardKey.digit5 || LogicalKeyboardKey.numpad5 => '5',
      LogicalKeyboardKey.digit6 || LogicalKeyboardKey.numpad6 => '6',
      LogicalKeyboardKey.digit7 || LogicalKeyboardKey.numpad7 => '7',
      LogicalKeyboardKey.digit8 || LogicalKeyboardKey.numpad8 => '8',
      LogicalKeyboardKey.digit9 || LogicalKeyboardKey.numpad9 => '9',
      _ => null,
    };
  }
}

class _UnfocusOnPointerDown extends StatelessWidget {
  const _UnfocusOnPointerDown({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      child: child,
    );
  }
}

class _AllDayTimePanel extends StatelessWidget {
  const _AllDayTimePanel({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(OrlinRadii.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Icon(Symbols.event, color: colorScheme.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('All day', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      'Turn on to pick a time',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PeriodPill extends StatelessWidget {
  const _PeriodPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: colorScheme.surfaceContainerLow,
        shape: const StadiumBorder(),
      ),
      child: Text(label, style: Theme.of(context).textTheme.labelLarge),
    );
  }
}

class _QuickTimeButton extends StatelessWidget {
  const _QuickTimeButton({
    required this.icon,
    required this.label,
    required this.time,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final String time;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        minimumSize: const Size.fromHeight(44),
        side: BorderSide(color: colorScheme.outlineVariant),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.sm),
        ),
      ).copyWith(overlayColor: _stateLayer(colorScheme.onSurface)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Icon(icon, size: 20, weight: 400),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: colorScheme.onSurface),
            ),
          ),
          Text(
            time,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _RepeatOption extends StatelessWidget {
  const _RepeatOption({
    required this.label,
    required this.value,
    required this.groupValue,
    required this.onChanged,
    this.subtitle,
  });

  final String label;
  final String? subtitle;
  final String value;
  final String groupValue;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final selected = value == groupValue;
    final theme = Theme.of(context);
    final title = Text(label, style: theme.textTheme.titleMedium);

    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: _DialogOptionRow(
        key: ValueKey('repeat-option-$value'),
        onTap: () => onChanged(value),
        leading: _SelectionIndicator(selected: selected),
        leadingTargetKey: ValueKey('repeat-option-$value-leading-target'),
        child: subtitle == null
            ? title
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title,
                    Text(
                      subtitle!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _DialogOptionRow extends StatefulWidget {
  const _DialogOptionRow({
    super.key,
    required this.onTap,
    required this.leading,
    required this.child,
    this.leadingTargetKey,
  });

  final VoidCallback onTap;
  final Widget leading;
  final Widget child;
  final Key? leadingTargetKey;

  @override
  State<_DialogOptionRow> createState() => _DialogOptionRowState();
}

class _DialogOptionRowState extends State<_DialogOptionRow> {
  late final WidgetStatesController _statesController;

  @override
  void initState() {
    super.initState();
    _statesController = WidgetStatesController()
      ..addListener(_handleStateChange);
  }

  @override
  void dispose() {
    _statesController
      ..removeListener(_handleStateChange)
      ..dispose();
    super.dispose();
  }

  void _handleStateChange() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(OrlinRadii.md);
    final shape = RoundedRectangleBorder(borderRadius: borderRadius);
    final layerColor =
        _stateLayer(colorScheme.onSurface).resolve(_statesController.value) ??
        Colors.transparent;

    return Material(
      color: Colors.transparent,
      borderRadius: borderRadius,
      clipBehavior: Clip.antiAlias,
      child: Ink(
        key: const ValueKey('dialog-option-state-layer'),
        decoration: ShapeDecoration(color: layerColor, shape: shape),
        child: InkWell(
          statesController: _statesController,
          onTap: widget.onTap,
          customBorder: shape,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          splashColor: colorScheme.onSurface.withValues(alpha: 0.10),
          splashFactory: _splashFactoryFor(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  SizedBox.square(
                    key: widget.leadingTargetKey,
                    dimension: 40,
                    child: Center(child: widget.leading),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: widget.child),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RepeatDetails extends StatelessWidget {
  const _RepeatDetails({
    required this.frequency,
    required this.intervalController,
    required this.occurrenceController,
    required this.selectedWeekdays,
    required this.repeatEnd,
    required this.newDue,
    required this.onDueDatePressed,
    required this.endDate,
    required this.dateTimeFormatter,
    required this.onIntervalChanged,
    required this.onOccurrenceChanged,
    required this.onWeekdayToggled,
    required this.onRepeatEndChanged,
    required this.onEndDatePressed,
  });

  final String frequency;
  final TextEditingController intervalController;
  final TextEditingController occurrenceController;
  final Set<String> selectedWeekdays;
  final _RepeatEnd repeatEnd;
  final DateTime? newDue;
  final VoidCallback onDueDatePressed;
  final DateTime? endDate;
  final AppDateTimeFormatter dateTimeFormatter;
  final ValueChanged<String> onIntervalChanged;
  final ValueChanged<String> onOccurrenceChanged;
  final ValueChanged<String> onWeekdayToggled;
  final ValueChanged<_RepeatEnd> onRepeatEndChanged;
  final VoidCallback onEndDatePressed;

  static const _weekdays = <({String code, int index, String name})>[
    (code: 'SU', index: 0, name: 'Sunday'),
    (code: 'MO', index: 1, name: 'Monday'),
    (code: 'TU', index: 2, name: 'Tuesday'),
    (code: 'WE', index: 3, name: 'Wednesday'),
    (code: 'TH', index: 4, name: 'Thursday'),
    (code: 'FR', index: 5, name: 'Friday'),
    (code: 'SA', index: 6, name: 'Saturday'),
  ];

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final orderedWeekdays = List.generate(
      DateTime.daysPerWeek,
      (offset) =>
          _weekdays[(localizations.firstDayOfWeekIndex + offset) %
              DateTime.daysPerWeek],
    );
    final interval = positiveRepeatNumber(intervalController.text) ?? 1;
    final largeText = MediaQuery.textScalerOf(context).scale(16) > 16;
    final unit = switch (frequency) {
      'DAILY' => interval == 1 ? 'day' : 'days',
      'WEEKLY' => interval == 1 ? 'week' : 'weeks',
      'MONTHLY' => interval == 1 ? 'month' : 'months',
      _ => interval == 1 ? 'year' : 'years',
    };

    return Padding(
      padding: const EdgeInsets.only(left: 40, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Every'),
              _RepeatNumberField(
                key: const ValueKey('repeat-interval-field'),
                controller: intervalController,
                semanticLabel: 'Repeat interval',
                onChanged: onIntervalChanged,
              ),
              Text(unit),
            ],
          ),
          if (newDue case final date?) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('repeat-due-date'),
              icon: const Icon(Symbols.calendar_today),
              label: Text('Due ${dateTimeFormatter.formatRepeatDate(date)}'),
              onPressed: onDueDatePressed,
            ),
          ],
          if (frequency == 'WEEKLY') ...[
            const SizedBox(height: 16),
            Text(
              'On these days',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final weekday in orderedWeekdays)
                  _WeekdayPill(
                    key: ValueKey('repeat-weekday-${weekday.code}'),
                    label: localizations.narrowWeekdays[weekday.index],
                    fullName: weekday.name,
                    selected: selectedWeekdays.contains(weekday.code),
                    onPressed: () => onWeekdayToggled(weekday.code),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Ends'),
              SizedBox(
                width: largeText ? double.infinity : 190,
                child: DropdownButtonFormField<_RepeatEnd>(
                  key: ValueKey('repeat-ends-${repeatEnd.name}'),
                  initialValue: repeatEnd,
                  isExpanded: true,
                  isDense: !largeText,
                  itemHeight: null,
                  decoration: const InputDecoration(
                    filled: false,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: _RepeatEnd.never,
                      child: Text('Never'),
                    ),
                    DropdownMenuItem(
                      value: _RepeatEnd.onDate,
                      child: Text('On a date'),
                    ),
                    DropdownMenuItem(
                      value: _RepeatEnd.after,
                      child: Text('After'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      onRepeatEndChanged(value);
                    }
                  },
                ),
              ),
              if (repeatEnd == _RepeatEnd.onDate)
                OutlinedButton(
                  key: const ValueKey('repeat-end-date-button'),
                  onPressed: onEndDatePressed,
                  child: Text(
                    endDate == null
                        ? 'Choose date'
                        : _formatRepeatEnd(endDate!, dateTimeFormatter),
                  ),
                ),
              if (repeatEnd == _RepeatEnd.after) ...[
                _RepeatNumberField(
                  key: const ValueKey('repeat-occurrence-field'),
                  controller: occurrenceController,
                  semanticLabel: 'Number of occurrences',
                  onChanged: onOccurrenceChanged,
                ),
                Text(
                  (positiveRepeatNumber(occurrenceController.text) ?? 0) == 1
                      ? 'occurrence'
                      : 'occurrences',
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _WeekdayPill extends StatelessWidget {
  const _WeekdayPill({
    super.key,
    required this.label,
    required this.fullName,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final String fullName;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: fullName,
      preferBelow: true,
      verticalOffset: 32,
      child: Semantics(
        label: fullName,
        button: true,
        selected: selected,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: 48,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              customBorder: const CircleBorder(),
              child: Center(
                child: AnimatedContainer(
                  key: ValueKey('repeat-weekday-$fullName-container'),
                  duration: OrlinMotion.state,
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: selected
                        ? colorScheme.primaryContainer
                        : Colors.transparent,
                    shape: BoxShape.circle,
                    border: selected
                        ? null
                        : Border.all(color: colorScheme.outline),
                  ),
                  child: Center(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: selected
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RepeatNumberField extends StatelessWidget {
  const _RepeatNumberField({
    super.key,
    required this.controller,
    required this.semanticLabel,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String semanticLabel;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticLabel,
      textField: true,
      child: SizedBox(
        width: 76,
        child: TextField(
          controller: controller,
          onChanged: onChanged,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textAlign: TextAlign.center,
          decoration: const InputDecoration(
            filled: false,
            hintText: '1',
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
      ),
    );
  }
}

class _PriorityOption extends StatelessWidget {
  const _PriorityOption({
    required this.value,
    required this.title,
    required this.subtitle,
    required this.iconBackgroundColor,
    required this.iconColor,
    required this.selectedValue,
    required this.onSelected,
    this.showIcon = true,
  });

  final int value;
  final String title;
  final String subtitle;
  final Color iconBackgroundColor;
  final Color iconColor;
  final int selectedValue;
  final ValueChanged<int> onSelected;
  final bool showIcon;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final selected = value == selectedValue;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        key: ValueKey('priority-option-$value'),
        // The picker never recolours the row by priority: a neutral
        // `surfaceContainer` box, and selection is a 2px `primary` border
        // (DESIGN.md §priority).
        color: colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.md),
          side: selected
              ? BorderSide(color: colorScheme.primary, width: 2)
              : BorderSide.none,
        ),
        child: InkWell(
          onTap: () => onSelected(value),
          borderRadius: BorderRadius.circular(OrlinRadii.md),
          overlayColor: _stateLayer(colorScheme.onSurface),
          splashFactory: _splashFactoryFor(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 40dp control target, fully inside the row's 12dp inset.
                SizedBox.square(
                  dimension: 40,
                  child: Center(
                    child: _SelectionIndicator(
                      selected: selected,
                      unselectedColor: _pickerUnselectedIndicatorColor(
                        colorScheme,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                DecoratedBox(
                  key: ValueKey('priority-option-icon-$value'),
                  decoration: BoxDecoration(
                    color: iconBackgroundColor,
                    borderRadius: BorderRadius.circular(OrlinRadii.md),
                  ),
                  child: SizedBox.square(
                    dimension: 40,
                    child: Center(
                      child: showIcon
                          ? Icon(
                              Symbols.flag,
                              color: iconColor,
                              size: 20,
                              weight: 400,
                              fill: 1,
                              opticalSize: 24,
                            )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: colorScheme.onSurface),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Color _pickerUnselectedIndicatorColor(ColorScheme colorScheme) {
  if (colorScheme.brightness == Brightness.dark) {
    return colorScheme.outline;
  }
  return colorScheme.onSurfaceVariant;
}

class _SelectionIndicator extends StatelessWidget {
  const _SelectionIndicator({required this.selected, this.unselectedColor});

  final bool selected;
  final Color? unselectedColor;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected
              ? colorScheme.primary
              : unselectedColor ?? colorScheme.outline,
          width: 2,
        ),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
            )
          : null,
    );
  }
}

String _monthTitle(DateTime date) {
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${months[date.month - 1]} ${date.year}';
}

String _pickerHourLabel(AppDateTimeFormatter formatter, DateTime dateTime) {
  final value = formatter.displayDateTime(dateTime);
  if (formatter.uses24HourFormat) {
    return value.hour.toString().padLeft(2, '0');
  }
  final hour = value.hour == 0
      ? 12
      : value.hour > 12
      ? value.hour - 12
      : value.hour;
  return hour.toString().padLeft(2, '0');
}

String _pickerMinuteLabel(AppDateTimeFormatter formatter, DateTime dateTime) {
  final value = formatter.displayDateTime(dateTime);
  return value.minute.toString().padLeft(2, '0');
}

int _nextFiveMinuteMark(int minute) {
  return (((minute ~/ 5) + 1) * 5) % 60;
}

int _previousFiveMinuteMark(int minute) {
  return (((minute - 1) ~/ 5) * 5) % 60;
}

String? _pickerPeriodLabel(AppDateTimeFormatter formatter, DateTime dateTime) {
  if (formatter.uses24HourFormat) {
    return null;
  }
  final value = formatter.displayDateTime(dateTime);
  return value.hour >= 12 ? 'PM' : 'AM';
}

String _quickTimeLabel(AppDateTimeFormatter formatter, int hour, int minute) {
  final value = switch (formatter.preferences.timeZone) {
    AppTimeZonePreference.system => DateTime(2000, 1, 1, hour, minute),
    AppTimeZonePreference.utc => DateTime.utc(2000, 1, 1, hour, minute),
  };
  return formatter.formatTime(value);
}

class _HomeDestinationView extends StatelessWidget {
  const _HomeDestinationView({
    required this.homeDataProvider,
    required this.accounts,
    required this.collections,
    required this.hiddenCollections,
    required this.tasks,
    required this.destination,
    required this.selectedTaskId,
    required this.todayViewPreferences,
    required this.savedTodayListFilter,
    required this.isPeekingAllTodayLists,
    required this.todayChipCollectionIds,
    required this.selectedListId,
    required this.selectedSmartListType,
    required this.expandedCompletedListIds,
    required this.listSortModes,
    required this.expandedCompletedSmartLists,
    required this.smartListSortModes,
    required this.pendingTaskCompletionStates,
    required this.departingTaskIds,
    required this.taskCompletionViewState,
    required this.hasDetailPane,
    required this.selectedSettingsSection,
    required this.isSettingsSectionOpen,
    required this.dateTimeFormatter,
    required this.calendarColorPreferences,
    required this.quickAddCollectionId,
    required this.onQuickAdd,
    required this.quickAddInterpreter,
    required this.onAddTask,
    required this.bulkSelectionController,
    required this.onBulkSchedule,
    required this.onBulkMove,
    required this.onBulkPriority,
    required this.onBulkMarkComplete,
    required this.onBulkMarkIncomplete,
    required this.onBulkDelete,
    required this.onTaskSelected,
    required this.onTaskSelectionCleared,
    required this.onTodayTaskRescheduled,
    required this.onTaskListEdited,
    required this.onTaskDueEdited,
    required this.onTaskRepeatEdited,
    required this.onTaskReminderEdited,
    required this.onTaskPriorityEdited,
    required this.onTaskDuplicated,
    required this.onTaskTitleEdited,
    required this.onTaskNotesEdited,
    required this.onTaskCompletionToggled,
    required this.onTaskDeleted,
    required this.onSync,
    required this.isSyncing,
    required this.onTodayChipFilterToggled,
    required this.onTodayMenuListFilterToggled,
    required this.onTodayListFilterCleared,
    required this.onTodayAllSelected,
    required this.onTodayShowCompletedChanged,
    required this.onTodaySortModeChanged,
    required this.onBrowseLists,
    required this.onListSelected,
    required this.onListSelectionCleared,
    required this.onSmartListSelected,
    required this.onSmartListSelectionCleared,
    required this.onListEdited,
    required this.onListHidden,
    required this.onListUnhidden,
    required this.onListShowCompletedChanged,
    required this.onListSortModeChanged,
    required this.onSmartListShowCompletedChanged,
    required this.onSmartListSortModeChanged,
    required this.onSettingsSectionSelected,
    required this.onSettingsSectionBack,
    required this.onAddAccount,
    required this.onAccountEnabledChanged,
    required this.onRenameAccount,
    required this.onReconnectAccount,
    required this.onRemoveAccount,
    required this.accountSyncStatuses,
    required this.syncState,
    required this.syncPreferences,
  });

  final FutureProvider<CachedHomeData> homeDataProvider;
  final List<CalDavAccount> accounts;
  final List<TaskCollection> collections;
  final List<TaskCollection> hiddenCollections;
  final List<Task> tasks;
  final _HomeDestination destination;
  final String? selectedTaskId;
  final TodayViewPreferences todayViewPreferences;
  final Set<String> savedTodayListFilter;
  final bool isPeekingAllTodayLists;
  final List<String> todayChipCollectionIds;
  final String? selectedListId;
  final _SmartListType? selectedSmartListType;
  final Set<String> expandedCompletedListIds;
  final Map<String, _ListSortMode> listSortModes;
  final Set<_SmartListType> expandedCompletedSmartLists;
  final Map<_SmartListType, _ListSortMode> smartListSortModes;
  final Map<String, bool> pendingTaskCompletionStates;
  final Set<String> departingTaskIds;
  final _TaskCompletionViewState taskCompletionViewState;
  final bool hasDetailPane;
  final _SettingsSection selectedSettingsSection;
  final bool isSettingsSectionOpen;
  final AppDateTimeFormatter dateTimeFormatter;
  final CalendarColorPreferences calendarColorPreferences;
  final String? quickAddCollectionId;
  final Future<bool> Function(
    QuickAddSubmission submission,
    String collectionId,
  )
  onQuickAdd;
  final QuickAddInterpreter quickAddInterpreter;

  /// Opens New task, seeded with a list when one is given.
  final void Function([String? collectionId]) onAddTask;
  final _BulkSelectionController bulkSelectionController;
  final Future<void> Function(List<Task> tasks) onBulkSchedule;
  final Future<void> Function(List<Task> tasks) onBulkMove;
  final Future<void> Function(List<Task> tasks) onBulkPriority;
  final Future<void> Function(List<Task> tasks) onBulkMarkComplete;
  final Future<void> Function(List<Task> tasks) onBulkMarkIncomplete;
  final Future<void> Function(List<Task> tasks) onBulkDelete;
  final ValueChanged<Task> onTaskSelected;
  final VoidCallback onTaskSelectionCleared;
  final Future<bool> Function(Task task, TodayGroup group, int targetIndex)
  onTodayTaskRescheduled;
  final ValueChanged<Task> onTaskListEdited;
  final ValueChanged<Task> onTaskDueEdited;
  final ValueChanged<Task> onTaskRepeatEdited;
  final ValueChanged<Task> onTaskReminderEdited;
  final ValueChanged<Task> onTaskPriorityEdited;
  final ValueChanged<Task> onTaskDuplicated;
  final Future<void> Function(Task task, String title) onTaskTitleEdited;
  final Future<void> Function(Task task, String notes) onTaskNotesEdited;
  final Future<bool> Function(Task task, {bool? isCompleted})
  onTaskCompletionToggled;
  final ValueChanged<Task> onTaskDeleted;
  final VoidCallback onSync;
  final bool isSyncing;
  final ValueChanged<String> onTodayChipFilterToggled;
  final ValueChanged<String> onTodayMenuListFilterToggled;
  final VoidCallback onTodayListFilterCleared;
  final VoidCallback onTodayAllSelected;
  final ValueChanged<bool> onTodayShowCompletedChanged;
  final ValueChanged<TodaySortMode> onTodaySortModeChanged;
  final VoidCallback onBrowseLists;
  final ValueChanged<TaskCollection> onListSelected;
  final VoidCallback onListSelectionCleared;
  final ValueChanged<_SmartListType> onSmartListSelected;
  final VoidCallback onSmartListSelectionCleared;
  final ValueChanged<TaskCollection> onListEdited;
  final ValueChanged<TaskCollection> onListHidden;
  final ValueChanged<String> onListUnhidden;
  final void Function(String collectionId, bool value)
  onListShowCompletedChanged;
  final void Function(String collectionId, _ListSortMode sortMode)
  onListSortModeChanged;
  final void Function(_SmartListType smartListType, bool value)
  onSmartListShowCompletedChanged;
  final void Function(_SmartListType smartListType, _ListSortMode sortMode)
  onSmartListSortModeChanged;
  final ValueChanged<_SettingsSection> onSettingsSectionSelected;
  final VoidCallback onSettingsSectionBack;
  final VoidCallback onAddAccount;
  final void Function(CalDavAccount account, bool isEnabled)
  onAccountEnabledChanged;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String displayName,
  })
  onRenameAccount;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String password,
  })
  onReconnectAccount;
  final Future<Result<void>> Function(CalDavAccount account) onRemoveAccount;
  final Map<String, _AccountSyncStatus> accountSyncStatuses;
  final SyncState syncState;
  final SyncPreferences syncPreferences;

  @override
  Widget build(BuildContext context) {
    return _BulkSelectionScope(
      controller: bulkSelectionController,
      onSchedule: onBulkSchedule,
      onMove: onBulkMove,
      onPriority: onBulkPriority,
      onMarkComplete: onBulkMarkComplete,
      onMarkIncomplete: onBulkMarkIncomplete,
      onDelete: onBulkDelete,
      child: switch (destination) {
        _HomeDestination.today => _TodayHome(
          accounts: accounts,
          collections: collections,
          tasks: tasks,
          selectedTaskId: selectedTaskId,
          preferences: todayViewPreferences,
          isPeekingAllLists: isPeekingAllTodayLists,
          chipCollectionIds: todayChipCollectionIds,
          pendingTaskCompletionStates: pendingTaskCompletionStates,
          departingTaskIds: departingTaskIds,
          taskCompletionViewState: taskCompletionViewState,
          hasDetailPane: hasDetailPane,
          dateTimeFormatter: dateTimeFormatter,
          calendarColorPreferences: calendarColorPreferences,
          quickAddCollectionId: quickAddCollectionId,
          onQuickAdd: onQuickAdd,
          onTaskSelected: onTaskSelected,
          onTaskSelectionCleared: onTaskSelectionCleared,
          onTaskRescheduled: onTodayTaskRescheduled,
          onTaskListEdited: onTaskListEdited,
          onTaskDueEdited: onTaskDueEdited,
          onTaskRepeatEdited: onTaskRepeatEdited,
          onTaskReminderEdited: onTaskReminderEdited,
          onTaskPriorityEdited: onTaskPriorityEdited,
          onTaskDuplicated: onTaskDuplicated,
          onTaskTitleEdited: onTaskTitleEdited,
          onTaskNotesEdited: onTaskNotesEdited,
          onTaskCompletionToggled: onTaskCompletionToggled,
          onTaskDeleted: onTaskDeleted,
          onSync: onSync,
          isSyncing: isSyncing,
          onChipFilterToggled: onTodayChipFilterToggled,
          onMenuListFilterToggled: onTodayMenuListFilterToggled,
          onListFilterCleared: onTodayListFilterCleared,
          onAllListsSelected: onTodayAllSelected,
          onShowCompletedChanged: onTodayShowCompletedChanged,
          onSortModeChanged: onTodaySortModeChanged,
          onBrowseLists: onBrowseLists,
        ),
        _HomeDestination.lists => _ListsHome(
          homeDataProvider: homeDataProvider,
          accounts: accounts,
          collections: collections,
          tasks: tasks,
          selectedTaskId: selectedTaskId,
          selectedCollectionId: selectedListId,
          selectedSmartListType: selectedSmartListType,
          expandedCompletedListIds: expandedCompletedListIds,
          listSortModes: listSortModes,
          expandedCompletedSmartLists: expandedCompletedSmartLists,
          smartListSortModes: smartListSortModes,
          pendingTaskCompletionStates: pendingTaskCompletionStates,
          departingTaskIds: departingTaskIds,
          taskCompletionViewState: taskCompletionViewState,
          hasDetailPane: hasDetailPane,
          dateTimeFormatter: dateTimeFormatter,
          calendarColorPreferences: calendarColorPreferences,
          quickAddCollectionId: quickAddCollectionId,
          onQuickAdd: onQuickAdd,
          quickAddInterpreter: quickAddInterpreter,
          onAddTask: onAddTask,
          onTaskSelected: onTaskSelected,
          onTaskSelectionCleared: onTaskSelectionCleared,
          onTaskListEdited: onTaskListEdited,
          onTaskDueEdited: onTaskDueEdited,
          onTaskRepeatEdited: onTaskRepeatEdited,
          onTaskReminderEdited: onTaskReminderEdited,
          onTaskPriorityEdited: onTaskPriorityEdited,
          onTaskDuplicated: onTaskDuplicated,
          onTaskTitleEdited: onTaskTitleEdited,
          onTaskNotesEdited: onTaskNotesEdited,
          onTaskCompletionToggled: onTaskCompletionToggled,
          onTaskDeleted: onTaskDeleted,
          onSync: onSync,
          isSyncing: isSyncing,
          onCollectionSelected: onListSelected,
          onCollectionSelectionCleared: onListSelectionCleared,
          onSmartListSelected: onSmartListSelected,
          onSmartListSelectionCleared: onSmartListSelectionCleared,
          onListEdited: onListEdited,
          onListHidden: onListHidden,
          onShowCompletedChanged: onListShowCompletedChanged,
          onSortModeChanged: onListSortModeChanged,
          onSmartListShowCompletedChanged: onSmartListShowCompletedChanged,
          onSmartListSortModeChanged: onSmartListSortModeChanged,
        ),
        _HomeDestination.settings => _SettingsHome(
          accounts: accounts,
          collections: collections,
          hiddenCollections: hiddenCollections,
          tasks: tasks,
          selectedSection: selectedSettingsSection,
          hasDetailPane: hasDetailPane,
          isSectionOpen: isSettingsSectionOpen,
          dateTimeFormatter: dateTimeFormatter,
          onSectionSelected: onSettingsSectionSelected,
          onSectionBack: onSettingsSectionBack,
          onAddAccount: onAddAccount,
          onAccountEnabledChanged: onAccountEnabledChanged,
          onRenameAccount: onRenameAccount,
          onReconnectAccount: onReconnectAccount,
          onRemoveAccount: onRemoveAccount,
          onListUnhidden: onListUnhidden,
          accountSyncStatuses: accountSyncStatuses,
          syncState: syncState,
          syncPreferences: syncPreferences,
        ),
      },
    );
  }
}

class _TaskDetailDrawerHost extends StatefulWidget {
  const _TaskDetailDrawerHost({
    required this.child,
    required this.detail,
    required this.onClose,
  });

  final Widget child;
  final Widget? detail;
  final VoidCallback onClose;

  @override
  State<_TaskDetailDrawerHost> createState() => _TaskDetailDrawerHostState();
}

class _TaskDetailDrawerHostState extends State<_TaskDetailDrawerHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  final FocusNode _drawerFocusNode = FocusNode(
    debugLabel: 'task detail drawer',
    skipTraversal: true,
  );
  Widget? _retainedDetail;

  bool get _isOpen => widget.detail != null;

  /// Opening the sheet moves keyboard focus into it so Esc works straight
  /// away. It is a plain node, not a scope: Tab still travels the whole window.
  void _focusDrawerAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isOpen) {
        _drawerFocusNode.requestFocus();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _retainedDetail = widget.detail;
    _controller = AnimationController(
      vsync: this,
      duration: OrlinMotion.screen,
      value: _isOpen ? 1 : 0,
    );
    if (_isOpen) {
      _focusDrawerAfterFrame();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = _isOpen ? 1 : 0;
      if (!_isOpen) {
        _retainedDetail = null;
      }
    }
  }

  @override
  void didUpdateWidget(covariant _TaskDetailDrawerHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.detail != null) {
      _retainedDetail = widget.detail;
      if (oldWidget.detail == null) {
        _focusDrawerAfterFrame();
      }
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = _isOpen ? 1 : 0;
      if (!_isOpen) {
        _retainedDetail = null;
      }
      return;
    }
    if (_isOpen) {
      unawaited(_controller.forward());
      return;
    }
    unawaited(
      _controller.reverse().whenComplete(() {
        if (mounted && widget.detail == null) {
          setState(() => _retainedDetail = null);
        }
      }),
    );
  }

  @override
  void dispose() {
    _drawerFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final drawerWidth = math.min(
          constraints.maxWidth,
          (constraints.maxWidth * 0.46).clamp(420.0, 640.0),
        );
        return AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final progress = OrlinMotion.screenCurve.transform(
              _controller.value,
            );
            final effectiveWidth = math.max(
              0.0,
              constraints.maxWidth - (drawerWidth * progress),
            );
            final retainedDetail = _retainedDetail;
            // A standard (coplanar) M3 side sheet: the content beside it is
            // resized, not covered — no scrim, no focus trap, and everything
            // in the list stays live. Esc (when no field claims it) and the
            // close button dismiss it.
            return Focus(
              // Esc bubbles here from anywhere inside the host (list or
              // drawer) when nothing closer — a text field — claims it.
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (node, event) {
                if (retainedDetail != null &&
                    event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  widget.onClose();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: effectiveWidth,
                    child: widget.child,
                  ),
                  if (retainedDetail != null)
                    Positioned(
                      top: 0,
                      right: -drawerWidth * (1 - progress),
                      bottom: 0,
                      width: drawerWidth,
                      child: Focus(
                        focusNode: _drawerFocusNode,
                        descendantsAreFocusable: _isOpen,
                        child: KeyedSubtree(
                          key: const ValueKey('today-detail-drawer'),
                          // surfaceContainerLow, 16dp radius on the leading edge,
                          // no divider and no shadow.
                          child: Material(
                            key: const ValueKey('today-detail-drawer-surface'),
                            color: colorScheme.surfaceContainerLow,
                            elevation: 0,
                            clipBehavior: Clip.antiAlias,
                            shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.horizontal(
                                left: Radius.circular(OrlinRadii.lg),
                              ),
                            ),
                            child: Padding(
                              // One inset on every edge: the 24dp content margin (the leading close
                              // button's 48dp target is pulled out by 12, so its glyph lands on it).
                              padding: const EdgeInsets.fromLTRB(
                                kAppHorizontalContentMargin,
                                0,
                                kAppHorizontalContentMargin,
                                kAppHorizontalContentMargin,
                              ),
                              child: ContentWidthConstraint(
                                contentKey: const ValueKey(
                                  'today-detail-content',
                                ),
                                child: IgnorePointer(
                                  ignoring: !_isOpen,
                                  child: retainedDetail,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _TodayHome extends StatelessWidget {
  const _TodayHome({
    required this.accounts,
    required this.collections,
    required this.tasks,
    required this.selectedTaskId,
    required this.preferences,
    required this.isPeekingAllLists,
    required this.chipCollectionIds,
    required this.pendingTaskCompletionStates,
    required this.departingTaskIds,
    required this.taskCompletionViewState,
    required this.hasDetailPane,
    required this.dateTimeFormatter,
    required this.calendarColorPreferences,
    required this.quickAddCollectionId,
    required this.onQuickAdd,
    required this.onTaskSelected,
    required this.onTaskSelectionCleared,
    required this.onTaskRescheduled,
    required this.onTaskListEdited,
    required this.onTaskDueEdited,
    required this.onTaskRepeatEdited,
    required this.onTaskReminderEdited,
    required this.onTaskPriorityEdited,
    required this.onTaskDuplicated,
    required this.onTaskTitleEdited,
    required this.onTaskNotesEdited,
    required this.onTaskCompletionToggled,
    required this.onTaskDeleted,
    required this.onSync,
    required this.isSyncing,
    required this.onChipFilterToggled,
    required this.onMenuListFilterToggled,
    required this.onListFilterCleared,
    required this.onAllListsSelected,
    required this.onShowCompletedChanged,
    required this.onSortModeChanged,
    required this.onBrowseLists,
  });

  final List<CalDavAccount> accounts;
  final List<TaskCollection> collections;
  final List<Task> tasks;
  final String? selectedTaskId;
  final TodayViewPreferences preferences;
  final bool isPeekingAllLists;
  final List<String> chipCollectionIds;
  final Map<String, bool> pendingTaskCompletionStates;
  final Set<String> departingTaskIds;
  final _TaskCompletionViewState taskCompletionViewState;
  final bool hasDetailPane;
  final AppDateTimeFormatter dateTimeFormatter;
  final CalendarColorPreferences calendarColorPreferences;
  final String? quickAddCollectionId;
  final Future<bool> Function(
    QuickAddSubmission submission,
    String collectionId,
  )
  onQuickAdd;
  final ValueChanged<Task> onTaskSelected;
  final VoidCallback onTaskSelectionCleared;
  final Future<bool> Function(Task task, TodayGroup group, int targetIndex)
  onTaskRescheduled;
  final ValueChanged<Task> onTaskListEdited;
  final ValueChanged<Task> onTaskDueEdited;
  final ValueChanged<Task> onTaskRepeatEdited;
  final ValueChanged<Task> onTaskReminderEdited;
  final ValueChanged<Task> onTaskPriorityEdited;
  final ValueChanged<Task> onTaskDuplicated;
  final Future<void> Function(Task task, String title) onTaskTitleEdited;
  final Future<void> Function(Task task, String notes) onTaskNotesEdited;
  final Future<bool> Function(Task task, {bool? isCompleted})
  onTaskCompletionToggled;
  final ValueChanged<Task> onTaskDeleted;
  final VoidCallback onSync;
  final bool isSyncing;
  final ValueChanged<String> onChipFilterToggled;
  final ValueChanged<String> onMenuListFilterToggled;
  final VoidCallback onListFilterCleared;
  final VoidCallback onAllListsSelected;
  final ValueChanged<bool> onShowCompletedChanged;
  final ValueChanged<TodaySortMode> onSortModeChanged;
  final VoidCallback onBrowseLists;

  @override
  Widget build(BuildContext context) {
    return _TodayMinuteTickBuilder(builder: _buildForTime);
  }

  Widget _buildForTime(BuildContext context, DateTime now) {
    final colorScheme = Theme.of(context).colorScheme;
    final today = dateTimeFormatter.displayDateTime(now);
    final availableCollectionIds = {
      for (final collection in collections) collection.collectionId,
    };
    final listFilter = Set<String>.unmodifiable(
      preferences.listFilter.where(availableCollectionIds.contains),
    );
    final snapshotCollectionIds = chipCollectionIds.toSet();
    final visibleTasks = listFilter.isEmpty
        ? tasks
        : tasks
              .where((task) => listFilter.contains(task.collectionId))
              .toList();
    final chipTasks = tasks
        .where((task) => preferences.showCompleted || !task.isCompleted)
        .where((task) => _belongsOnToday(task, today, now: now))
        .toList(growable: false);
    final activeTasks = visibleTasks
        .where((task) => !task.isCompleted)
        .toList();
    final groupedTasks = {
      for (final group in TodayGroup.values) group: <Task>[],
    };
    for (final task in visibleTasks.where(
      (task) => _belongsOnToday(task, today, now: now),
    )) {
      final group = todayGroupForTask(
        task: task,
        now: now,
        displayDateTime: dateTimeFormatter.displayDateTime,
        isOverdue: (candidate, value) =>
            _isTaskOverdue(dateTimeFormatter, candidate, value),
      );
      groupedTasks[group]!.add(task);
    }
    for (final entry in groupedTasks.entries) {
      entry.value.sort((a, b) {
        if (preferences.sortMode != TodaySortMode.dueTime) {
          return _compareTodayTasks(a, b, preferences.sortMode);
        }
        return compareTodayGroupTasks(a, b, group: entry.key);
      });
    }
    final overdueTasks = groupedTasks[TodayGroup.overdue]!;
    final morningTasks = groupedTasks[TodayGroup.morning]!;
    final laterTasks = groupedTasks[TodayGroup.later]!;
    final afternoonTasks = groupedTasks[TodayGroup.afternoon]!;
    final eveningTasks = groupedTasks[TodayGroup.evening]!;
    final anytimeTasks = groupedTasks[TodayGroup.anytime]!;
    final completedTasks = groupedTasks[TodayGroup.completed]!;
    final visibleGroupCount = <List<Task>>[
      overdueTasks,
      morningTasks,
      laterTasks,
      afternoonTasks,
      eveningTasks,
      anytimeTasks,
      if (preferences.showCompleted) completedTasks,
    ].where((tasks) => tasks.isNotEmpty).length;
    final hasIncompleteUndatedTasks = activeTasks.any(
      (task) => task.dueAt == null && task.reminderAt == null,
    );
    final todayViewTasks = [
      ...overdueTasks,
      ...morningTasks,
      ...laterTasks,
      ...afternoonTasks,
      ...eveningTasks,
      ...anytimeTasks,
    ];
    final displayTasks = preferences.showCompleted
        ? [...todayViewTasks, ...completedTasks]
        : todayViewTasks;
    final taskCountLabel = preferences.showCompleted
        ? '${todayViewTasks.length} active · ${completedTasks.length} done'
        : '${todayViewTasks.length} task'
              '${todayViewTasks.length == 1 ? '' : 's'}';
    final collectionNames = {
      for (final collection in collections)
        collection.collectionId: collection.displayName,
    };
    final collectionColors = {
      for (final indexed in collections.indexed)
        indexed.$2.collectionId: _collectionAccentColorForCollection(
          colorScheme: colorScheme,
          collection: indexed.$2,
          fallbackIndex: indexed.$1,
          muteToTheme: calendarColorPreferences.muteToTheme,
        ),
    };
    // Selection represents explicit user intent and may temporarily outlive the
    // filtered Today row (for example, after scheduling it for tomorrow).
    final selectedTask = _selectedTask(tasks, selectedTaskId);
    TodayGroup? selectedTaskGroup;
    if (selectedTask != null) {
      for (final entry in groupedTasks.entries) {
        if (entry.value.any((task) => task.localId == selectedTask.localId)) {
          selectedTaskGroup = entry.key;
          break;
        }
      }
    }
    final selectedCollections = collections
        .where((collection) => listFilter.contains(collection.collectionId))
        .toList(growable: false);
    final chipData = _todayCollectionChipData(
      collections: collections,
      snapshotCollectionIds: snapshotCollectionIds,
      selectedCollectionIds: listFilter,
      visibleTasks: chipTasks,
      collectionColors: collectionColors,
    );
    final todayMenuCollections = _todayMenuCollections(
      collections: collections,
      snapshotCollectionIds: snapshotCollectionIds,
      selectedCollectionIds: listFilter,
    );
    final showListFilterInMenu = todayMenuCollections.length > 3;
    final isEmptyFilteredResult = listFilter.isNotEmpty && displayTasks.isEmpty;
    final todayViewOptionsButton = _TodayViewOptionsButton(
      preferences: preferences.copyWith(listFilter: listFilter),
      active:
          preferences.showCompleted ||
          preferences.sortMode != TodaySortMode.dueTime ||
          listFilter.isNotEmpty,
      canClearListFilter: listFilter.isNotEmpty || isPeekingAllLists,
      collections: todayMenuCollections,
      collectionColors: collectionColors,
      showListFilterSection: showListFilterInMenu,
      onListFilterToggled: onMenuListFilterToggled,
      onListFilterCleared: onListFilterCleared,
      onShowCompletedChanged: onShowCompletedChanged,
      onSortModeChanged: onSortModeChanged,
    );
    final todayTitle = Text(
      'Today',
      style: Theme.of(context).textTheme.headlineMedium,
    );
    final todaySupporting = _TodayHeaderSummary(
      dateLabel: '${_weekday(today)}, ${_month(today)} ${today.day}',
      taskCountLabel: taskCountLabel,
      isPeekingAllLists: isPeekingAllLists,
    );
    final todayHeader = _SelectionAwareHeader(
      tasks: displayTasks,
      normalHeader: _PageHeader(
        title: todayTitle,
        supporting: todaySupporting,
        trailingActions: [todayViewOptionsButton],
      ),
    );

    final taskGroups = _TodayAnimatedTaskGroups(
      overdueTasks: overdueTasks,
      morningTasks: morningTasks,
      laterTasks: laterTasks,
      afternoonTasks: afternoonTasks,
      eveningTasks: eveningTasks,
      anytimeTasks: anytimeTasks,
      completedTasks: completedTasks,
      showCompleted: preferences.showCompleted,
      isEmptyFilteredResult: isEmptyFilteredResult,
      selectedCollections: selectedCollections,
      hasIncompleteUndatedTasks: hasIncompleteUndatedTasks,
      collectionNames: collectionNames,
      collectionColors: collectionColors,
      showCollectionIdentity: selectedCollections.length != 1,
      selectedTaskId: selectedTask?.localId,
      anchorGroup: hasDetailPane ? selectedTaskGroup : null,
      pendingTaskCompletionStates: pendingTaskCompletionStates,
      departingTaskIds: departingTaskIds,
      dateTimeFormatter: dateTimeFormatter,
      onTaskSelected: (task) => _selectTask(context, task),
      onTaskCompletionToggled: onTaskCompletionToggled,
      onClearFilter: onListFilterCleared,
      onBrowseLists: onBrowseLists,
    );
    final chipRow = _TodayCollectionChipRow(
      chips: chipData,
      onAllSelected: onAllListsSelected,
      onCollectionToggled: onChipFilterToggled,
    );
    final listBottomPadding = _pageBottomPadding(context);

    final Widget listPane;
    if (!hasDetailPane) {
      // Compact and medium windows: the title row (title, sync and view
      // options, where every tab puts its title) stays pinned; the date line
      // and chips scroll away with the tasks, so a long day keeps the screen
      // for tasks.
      listPane = Material(
        key: const ValueKey('today-list-pane'),
        color: colorScheme.surface,
        child: _CollapsingTopAppBarPage(
          appBarKey: const ValueKey('today-app-bar'),
          collapsedTitleKey: const ValueKey('today-collapsed-title'),
          title: 'Today',
          inlineTitle: todayTitle,
          trailingActions: [todayViewOptionsButton],
          selectionTasks: displayTasks,
          // Rows reach past the margin so their checkboxes sit on the
          // title's keyline; everything else keeps the margin.
          body: _TaskRowBleedScope(
            bleed: kSinglePaneTaskRowBleed,
            child: ListView(
              key: const PageStorageKey<String>('today-task-list-scroll'),
              padding: EdgeInsets.fromLTRB(
                kAppHorizontalContentMargin - kSinglePaneTaskRowBleed,
                0,
                kAppHorizontalContentMargin - kSinglePaneTaskRowBleed,
                listBottomPadding,
              ),
              children: [
                // The title is pinned in the bar; the date line scrolls.
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: kSinglePaneTaskRowBleed,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: _pageHeaderSupportingRowHeight,
                    ),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: todaySupporting,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: kSinglePaneTaskRowBleed,
                  ),
                  child: chipRow,
                ),
                const SizedBox(height: 24),
                taskGroups,
              ],
            ),
          ),
        ),
      );
    } else {
      listPane = Material(
        key: const ValueKey('today-list-pane'),
        color: colorScheme.surface,
        // No border on the trailing edge: the side sheet is separated by its
        // tonal fill and rounded leading corners, never a divider.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kAppHorizontalContentMargin,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  todayHeader,
                  const SizedBox(height: 16),
                  chipRow,
                  const SizedBox(height: 24),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                key: const PageStorageKey<String>('today-task-list-scroll'),
                padding: EdgeInsets.fromLTRB(
                  kAppHorizontalContentMargin,
                  0,
                  kAppHorizontalContentMargin,
                  listBottomPadding,
                ),
                children: [taskGroups],
              ),
            ),
          ],
        ),
      );
    }

    if (!hasDetailPane) {
      return listPane;
    }

    final expandedHeader = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        todayHeader,
        const SizedBox(height: 16),
        _TodayCollectionChipRow(
          chips: chipData,
          onAllSelected: onAllListsSelected,
          onCollectionToggled: onChipFilterToggled,
        ),
      ],
    );

    return Material(
      key: const ValueKey('today-column-layout'),
      color: colorScheme.surface,
      child: _TaskDetailDrawerHost(
        onClose: onTaskSelectionCleared,
        detail: selectedTask == null
            ? null
            : KeyedSubtree(
                key: ValueKey('today-task-detail-${selectedTask.localId}'),
                child: _TaskDetailPane(
                  task: selectedTask,
                  completionViewState: taskCompletionViewState,
                  collectionName:
                      collectionNames[selectedTask.collectionId] ?? 'Tasks',
                  collectionColor:
                      collectionColors[selectedTask.collectionId] ??
                      colorScheme.primary,
                  dateTimeFormatter: dateTimeFormatter,
                  onEditList: () => onTaskListEdited(selectedTask),
                  onEditDue: () => onTaskDueEdited(selectedTask),
                  onEditRepeat: () => onTaskRepeatEdited(selectedTask),
                  onEditReminder: () => onTaskReminderEdited(selectedTask),
                  onEditPriority: () => onTaskPriorityEdited(selectedTask),
                  onDuplicate: () => onTaskDuplicated(selectedTask),
                  onTitleChanged: (title) =>
                      onTaskTitleEdited(selectedTask, title),
                  onNotesChanged: (notes) =>
                      onTaskNotesEdited(selectedTask, notes),
                  onToggleCompleted: (isCompleted) => onTaskCompletionToggled(
                    selectedTask,
                    isCompleted: isCompleted,
                  ),
                  onDelete: () => onTaskDeleted(selectedTask),
                  onRetrySync: onSync,
                  isSyncing: isSyncing,
                  onClose: onTaskSelectionCleared,
                ),
              ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final availableColumnWidth = math.max(
              0.0,
              constraints.maxWidth - (2 * kAppHorizontalContentMargin),
            );
            final dividerWidth = math.max(0, visibleGroupCount - 1).toDouble();
            // The 320dp minimum is the width of a column's cell (gutters
            // included), so the same window shows the same layout as before the
            // gutter moved from 10 to 12.
            final columnsAreLegible =
                visibleGroupCount == 0 ||
                (availableColumnWidth - dividerWidth) / visibleGroupCount >=
                    kTodayColumnMinimumWidth;
            if (!_hasDetailPaneForWidth(constraints.maxWidth) ||
                !columnsAreLegible) {
              return listPane;
            }
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    kAppHorizontalContentMargin,
                    0,
                    kAppHorizontalContentMargin,
                    24,
                  ),
                  child: expandedHeader,
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: kAppHorizontalContentMargin,
                    ),
                    child: _TodayTaskColumns(
                      overdueTasks: overdueTasks,
                      morningTasks: morningTasks,
                      laterTasks: laterTasks,
                      afternoonTasks: afternoonTasks,
                      eveningTasks: eveningTasks,
                      anytimeTasks: anytimeTasks,
                      completedTasks: completedTasks,
                      showCompleted: preferences.showCompleted,
                      isEmptyFilteredResult: isEmptyFilteredResult,
                      selectedCollections: selectedCollections,
                      hasIncompleteUndatedTasks: hasIncompleteUndatedTasks,
                      collectionNames: collectionNames,
                      collectionColors: collectionColors,
                      showCollectionIdentity: selectedCollections.length != 1,
                      selectedTaskId: selectedTask?.localId,
                      pendingTaskCompletionStates: pendingTaskCompletionStates,
                      departingTaskIds: departingTaskIds,
                      dateTimeFormatter: dateTimeFormatter,
                      onTaskSelected: (task) => _selectTask(context, task),
                      onTaskCompletionToggled: onTaskCompletionToggled,
                      onTaskRescheduled: onTaskRescheduled,
                      onClearFilter: onListFilterCleared,
                      onBrowseLists: onBrowseLists,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<_TodayCollectionChipData> _todayCollectionChipData({
    required List<TaskCollection> collections,
    required Set<String> snapshotCollectionIds,
    required Set<String> selectedCollectionIds,
    required List<Task> visibleTasks,
    required Map<String, Color> collectionColors,
  }) {
    final visibleTaskCounts = <String, int>{};
    for (final task in visibleTasks) {
      visibleTaskCounts.update(
        task.collectionId,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }

    int chipSortBucket(_TodayCollectionChipData chip) {
      if (chip.isSelected && chip.visibleTaskCount > 0) {
        return 0;
      }
      if (!chip.isSelected && chip.hasTasksToday) {
        return 1;
      }
      return 2;
    }

    final indexedChips = <({int index, _TodayCollectionChipData chip})>[];
    for (final (index, collection) in collections.indexed) {
      if (!snapshotCollectionIds.contains(collection.collectionId) &&
          !selectedCollectionIds.contains(collection.collectionId)) {
        continue;
      }
      indexedChips.add((
        index: index,
        chip: _TodayCollectionChipData(
          collection: collection,
          color: collectionColors[collection.collectionId],
          isSelected: selectedCollectionIds.contains(collection.collectionId),
          hasTasksToday: snapshotCollectionIds.contains(
            collection.collectionId,
          ),
          visibleTaskCount: visibleTaskCounts[collection.collectionId] ?? 0,
        ),
      ));
    }

    indexedChips.sort((left, right) {
      final bucketCompare = chipSortBucket(left.chip)
          .compareTo(chipSortBucket(right.chip));
      if (bucketCompare != 0) {
        return bucketCompare;
      }
      return left.index.compareTo(right.index);
    });

    return [for (final entry in indexedChips) entry.chip];
  }

  List<TaskCollection> _todayMenuCollections({
    required List<TaskCollection> collections,
    required Set<String> snapshotCollectionIds,
    required Set<String> selectedCollectionIds,
  }) {
    final menuCollections = [
      for (final collection in collections)
        if (snapshotCollectionIds.contains(collection.collectionId) ||
            selectedCollectionIds.contains(collection.collectionId))
          collection,
    ];
    menuCollections.sort((left, right) {
      final nameCompare = left.displayName.toLowerCase().compareTo(
        right.displayName.toLowerCase(),
      );
      if (nameCompare != 0) {
        return nameCompare;
      }
      return left.collectionId.compareTo(right.collectionId);
    });
    return menuCollections;
  }

  Task? _selectedTask(List<Task> tasks, String? selectedTaskId) {
    if (selectedTaskId == null || tasks.isEmpty) {
      return null;
    }
    for (final task in tasks) {
      if (task.localId == selectedTaskId) {
        return task;
      }
    }
    return null;
  }

  void _selectTask(BuildContext context, Task task) {
    onTaskSelected(task);
    if (hasDetailPane) {
      return;
    }
    _openCompactTaskDetail(
      context: context,
      task: task,
      completionViewState: taskCompletionViewState,
      collectionNameFor: _collectionNameFor,
      collectionColorFor: _collectionColorFor,
      dateTimeFormatter: dateTimeFormatter,
      onEditList: onTaskListEdited,
      onEditDue: onTaskDueEdited,
      onEditRepeat: onTaskRepeatEdited,
      onEditReminder: onTaskReminderEdited,
      onEditPriority: onTaskPriorityEdited,
      onDuplicate: onTaskDuplicated,
      onTitleChanged: onTaskTitleEdited,
      onNotesChanged: onTaskNotesEdited,
      onToggleCompleted: onTaskCompletionToggled,
      onDelete: onTaskDeleted,
      onRetrySync: onSync,
      isSyncing: isSyncing,
    );
  }

  String _collectionNameFor(Task task) {
    for (final collection in collections) {
      if (collection.collectionId == task.collectionId) {
        return collection.displayName;
      }
    }
    return 'Tasks';
  }

  Color _collectionColorFor(BuildContext context, Task task) {
    TaskCollection? collection;
    for (final candidate in collections) {
      if (candidate.collectionId == task.collectionId) {
        collection = candidate;
        break;
      }
    }
    if (collection == null) {
      return tileColorsForSelection(
        colorScheme: Theme.of(context).colorScheme,
        selection: const TaskCollectionPaletteColor('green'),
      ).accent;
    }
    return _collectionAccentColorForCollection(
      colorScheme: Theme.of(context).colorScheme,
      collection: collection,
      fallbackIndex: collections.indexOf(collection),
      muteToTheme: calendarColorPreferences.muteToTheme,
    );
  }

  bool _isOverdue(Task task, DateTime now) {
    return _isTaskOverdue(dateTimeFormatter, task, now);
  }

  bool _isToday(DateTime? dateTime, DateTime today) {
    if (dateTime == null) {
      return false;
    }
    return dateTimeFormatter.isSameDisplayDay(dateTime, today);
  }

  bool _belongsOnToday(Task task, DateTime today, {required DateTime now}) {
    return _isOverdue(task, now) ||
        _isToday(task.displayDue(dateTimeFormatter), today) ||
        _isToday(task.reminderAt, today);
  }

  int _compareTodayAttention(Task a, Task b) {
    final aTime = _todayAttentionTime(a);
    final bTime = _todayAttentionTime(b);
    if (aTime == null && bTime == null) {
      return a.title.compareTo(b.title);
    }
    if (aTime == null) {
      return 1;
    }
    if (bTime == null) {
      return -1;
    }
    final timeComparison = aTime.compareTo(bTime);
    if (timeComparison != 0) {
      return timeComparison;
    }
    return a.title.compareTo(b.title);
  }

  int _compareTodayTasks(Task a, Task b, TodaySortMode sortMode) {
    return switch (sortMode) {
      TodaySortMode.dueTime => _compareTodayAttention(a, b),
      TodaySortMode.priority => _compareTodayPriority(a, b),
      TodaySortMode.manual => _compareTodayManual(a, b),
    };
  }

  int _compareTodayPriority(Task a, Task b) {
    final priorityComparison = _priorityRank(a).compareTo(_priorityRank(b));
    if (priorityComparison != 0) {
      return priorityComparison;
    }
    return _compareTodayAttention(a, b);
  }

  int _compareTodayManual(Task a, Task b) {
    final createdComparison = a.createdAt.compareTo(b.createdAt);
    if (createdComparison != 0) {
      return createdComparison;
    }
    final titleComparison = a.title.compareTo(b.title);
    if (titleComparison != 0) {
      return titleComparison;
    }
    return a.localId.compareTo(b.localId);
  }

  int _priorityRank(Task task) {
    final priority = task.priority;
    if (priority == null || priority <= 0) {
      return 4;
    }
    if (priority <= 4) {
      return 1;
    }
    if (priority == 5) {
      return 2;
    }
    if (priority <= 9) {
      return 3;
    }
    return 4;
  }

  DateTime? _todayAttentionTime(Task task) {
    final dueAt = task.dueAt;
    if (dueAt != null && !task.dueIsDateOnly) {
      return dueAt;
    }
    return task.reminderAt;
  }

  String _weekday(DateTime dateTime) {
    return switch (dateTime.weekday) {
      DateTime.monday => 'Monday',
      DateTime.tuesday => 'Tuesday',
      DateTime.wednesday => 'Wednesday',
      DateTime.thursday => 'Thursday',
      DateTime.friday => 'Friday',
      DateTime.saturday => 'Saturday',
      _ => 'Sunday',
    };
  }

  String _month(DateTime dateTime) {
    return switch (dateTime.month) {
      DateTime.january => 'January',
      DateTime.february => 'February',
      DateTime.march => 'March',
      DateTime.april => 'April',
      DateTime.may => 'May',
      DateTime.june => 'June',
      DateTime.july => 'July',
      DateTime.august => 'August',
      DateTime.september => 'September',
      DateTime.october => 'October',
      DateTime.november => 'November',
      _ => 'December',
    };
  }
}

class _TodayMinuteTickBuilder extends StatefulWidget {
  const _TodayMinuteTickBuilder({required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<_TodayMinuteTickBuilder> createState() =>
      _TodayMinuteTickBuilderState();
}

class _TodayMinuteTickBuilderState extends State<_TodayMinuteTickBuilder> {
  Timer? _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) {
        return;
      }
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _now);
}

class _TodayTaskColumns extends StatelessWidget {
  const _TodayTaskColumns({
    required this.overdueTasks,
    required this.morningTasks,
    required this.laterTasks,
    required this.afternoonTasks,
    required this.eveningTasks,
    required this.anytimeTasks,
    required this.completedTasks,
    required this.showCompleted,
    required this.isEmptyFilteredResult,
    required this.selectedCollections,
    required this.hasIncompleteUndatedTasks,
    required this.collectionNames,
    required this.collectionColors,
    required this.showCollectionIdentity,
    required this.selectedTaskId,
    required this.pendingTaskCompletionStates,
    required this.departingTaskIds,
    required this.dateTimeFormatter,
    required this.onTaskSelected,
    required this.onTaskCompletionToggled,
    required this.onTaskRescheduled,
    required this.onClearFilter,
    required this.onBrowseLists,
  });

  final List<Task> overdueTasks;
  final List<Task> morningTasks;
  final List<Task> laterTasks;
  final List<Task> afternoonTasks;
  final List<Task> eveningTasks;
  final List<Task> anytimeTasks;
  final List<Task> completedTasks;
  final bool showCompleted;
  final bool isEmptyFilteredResult;
  final List<TaskCollection> selectedCollections;
  final bool hasIncompleteUndatedTasks;
  final Map<String, String> collectionNames;
  final Map<String, Color> collectionColors;
  final bool showCollectionIdentity;
  final String? selectedTaskId;
  final Map<String, bool> pendingTaskCompletionStates;
  final Set<String> departingTaskIds;
  final AppDateTimeFormatter dateTimeFormatter;
  final ValueChanged<Task> onTaskSelected;
  final Future<bool> Function(Task task, {bool? isCompleted})
  onTaskCompletionToggled;
  final Future<bool> Function(Task task, TodayGroup group, int targetIndex)
  onTaskRescheduled;
  final VoidCallback onClearFilter;
  final VoidCallback onBrowseLists;

  @override
  Widget build(BuildContext context) {
    final hasActiveTasks =
        overdueTasks.isNotEmpty ||
        morningTasks.isNotEmpty ||
        laterTasks.isNotEmpty ||
        afternoonTasks.isNotEmpty ||
        eveningTasks.isNotEmpty ||
        anytimeTasks.isNotEmpty;
    if (!hasActiveTasks) {
      return SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 32),
        child: isEmptyFilteredResult
            ? _TodayFilterEmptyState(
                selectedCollections: selectedCollections,
                onClearFilter: onClearFilter,
              )
            : _TodayEmptyState(
                showBrowseLists: !showCompleted && hasIncompleteUndatedTasks,
                onBrowseLists: onBrowseLists,
              ),
      );
    }

    final groups = <(TodayGroup, List<Task>)>[
      (TodayGroup.overdue, overdueTasks),
      (TodayGroup.morning, morningTasks),
      (TodayGroup.later, laterTasks),
      (TodayGroup.afternoon, afternoonTasks),
      (TodayGroup.evening, eveningTasks),
      (TodayGroup.anytime, anytimeTasks),
      if (showCompleted) (TodayGroup.completed, completedTasks),
    ].where((entry) => entry.$2.isNotEmpty).toList(growable: false);
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      key: const ValueKey('today-task-columns'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, entry) in groups.indexed) ...[
          if (index > 0)
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: colorScheme.outlineVariant,
            ),
          Expanded(
            child: _TodayTaskColumn(
              key: ValueKey('today-column-${entry.$1.name}'),
              isFirstColumn: index == 0,
              isLastColumn: index == groups.length - 1,
              group: entry.$1,
              tasks: entry.$2,
              collectionNames: collectionNames,
              collectionColors: collectionColors,
              showCollectionIdentity: showCollectionIdentity,
              selectedTaskId: selectedTaskId,
              pendingTaskCompletionStates: pendingTaskCompletionStates,
              departingTaskIds: departingTaskIds,
              dateTimeFormatter: dateTimeFormatter,
              onTaskSelected: onTaskSelected,
              onTaskCompletionToggled: onTaskCompletionToggled,
              onTaskRescheduled: onTaskRescheduled,
            ),
          ),
        ],
      ],
    );
  }
}

/// The reason a Today column rejects a dragged row. It is drawn from the theme's
/// snackbar so it cannot drift from the app's other transient messages: an
/// `inverseSurface` pill (light on the dark theme), `inverseOnSurface`
/// `bodyMedium` text, extra-small radius, level-3 elevation, no icon.
class _DropRejectedNotice extends StatelessWidget {
  const _DropRejectedNotice({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snackBar = theme.snackBarTheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        color: snackBar.backgroundColor ?? theme.colorScheme.inverseSurface,
        elevation: 6, // M3 level 3, as the snackbar
        shadowColor: theme.colorScheme.shadow,
        surfaceTintColor: Colors.transparent,
        shape:
            snackBar.shape ??
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(OrlinRadii.xs),
            ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                message,
                style:
                    snackBar.contentTextStyle ??
                    theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onInverseSurface,
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TodayTaskColumn extends StatefulWidget {
  const _TodayTaskColumn({
    required this.isFirstColumn,
    required this.isLastColumn,
    required this.group,
    required this.tasks,
    required this.collectionNames,
    required this.collectionColors,
    required this.showCollectionIdentity,
    required this.selectedTaskId,
    required this.pendingTaskCompletionStates,
    required this.departingTaskIds,
    required this.dateTimeFormatter,
    required this.onTaskSelected,
    required this.onTaskCompletionToggled,
    required this.onTaskRescheduled,
    super.key,
  });

  final bool isFirstColumn;
  final bool isLastColumn;
  final TodayGroup group;
  final List<Task> tasks;
  final Map<String, String> collectionNames;
  final Map<String, Color> collectionColors;
  final bool showCollectionIdentity;
  final String? selectedTaskId;
  final Map<String, bool> pendingTaskCompletionStates;
  final Set<String> departingTaskIds;
  final AppDateTimeFormatter dateTimeFormatter;
  final ValueChanged<Task> onTaskSelected;
  final Future<bool> Function(Task task, {bool? isCompleted})
  onTaskCompletionToggled;
  final Future<bool> Function(Task task, TodayGroup group, int targetIndex)
  onTaskRescheduled;

  @override
  State<_TodayTaskColumn> createState() => _TodayTaskColumnState();
}

class _TodayTaskColumnState extends State<_TodayTaskColumn> {
  static const double _headerExtent = 32;
  static const double _columnGutter = kTodayColumnGutter;
  final ScrollController _scrollController = ScrollController();
  final Map<String, GlobalKey> _taskRowKeys = <String, GlobalKey>{};
  final GlobalKey _listViewportKey = GlobalKey();
  final GlobalKey _headerKey = GlobalKey();
  bool _hasRejectedDrag = false;
  bool _revealCheckScheduled = false;

  /// Why this column cannot take a drop (null when it can).
  String? get _invalidDropReason => switch (widget.group) {
    TodayGroup.overdue =>
      'Overdue is set by the due time. Drop on a time column instead.',
    TodayGroup.anytime =>
      'Anytime holds tasks with no time. Use Schedule to clear one.',
    TodayGroup.completed => "Tick a task's checkbox to complete it.",
    _ => null,
  };

  bool get _acceptsDrop => switch (widget.group) {
    TodayGroup.morning ||
    TodayGroup.later ||
    TodayGroup.afternoon ||
    TodayGroup.evening => true,
    TodayGroup.overdue || TodayGroup.anytime || TodayGroup.completed => false,
  };

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScrollChanged);
    _scheduleSelectedTaskReveal();
  }

  @override
  void didUpdateWidget(covariant _TodayTaskColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedTaskId != widget.selectedTaskId) {
      _scheduleSelectedTaskReveal();
    }
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_handleScrollChanged)
      ..dispose();
    super.dispose();
  }

  void _handleScrollChanged() {
    if (widget.selectedTaskId != null) {
      _scheduleSelectedTaskReveal();
    }
  }

  void _scheduleSelectedTaskReveal() {
    if (_revealCheckScheduled) {
      return;
    }
    _revealCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealCheckScheduled = false;
      if (mounted) {
        _revealSelectedTask();
      }
    });
  }

  void _revealSelectedTask() {
    final selectedTaskId = widget.selectedTaskId;
    final rowContext = selectedTaskId == null
        ? null
        : _taskRowKeys[selectedTaskId]?.currentContext;
    final viewportContext = _listViewportKey.currentContext;
    if (!_scrollController.hasClients ||
        rowContext == null ||
        viewportContext == null) {
      return;
    }

    final rowBox = rowContext.findRenderObject();
    final viewportBox = viewportContext.findRenderObject();
    if (rowBox is! RenderBox ||
        viewportBox is! RenderBox ||
        !rowBox.attached ||
        !viewportBox.attached) {
      return;
    }

    final rowTop = rowBox.localToGlobal(Offset.zero, ancestor: viewportBox).dy;
    final rowBottom = rowTop + rowBox.size.height;
    final viewportHeight = viewportBox.size.height;
    final revealDelta = rowTop < 0
        ? rowTop
        : rowBottom > viewportHeight
        ? rowBottom - viewportHeight
        : 0.0;
    if (revealDelta.abs() < 0.5) {
      return;
    }

    final position = _scrollController.position;
    final targetOffset = (position.pixels + revealDelta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((targetOffset - position.pixels).abs() >= 0.5) {
      _scrollController.jumpTo(targetOffset);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final contentPadding = EdgeInsets.only(
      left: widget.isFirstColumn ? 0 : _columnGutter,
      right: widget.isLastColumn ? 0 : _columnGutter,
    );
    final currentTaskIds = widget.tasks.map((task) => task.localId).toSet();
    _taskRowKeys.removeWhere((taskId, _) => !currentTaskIds.contains(taskId));
    for (final task in widget.tasks) {
      _taskRowKeys.putIfAbsent(
        task.localId,
        () => GlobalKey(debugLabel: 'today-row-${task.localId}'),
      );
    }
    return DragTarget<Task>(
      onWillAcceptWithDetails: (_) {
        setState(() => _hasRejectedDrag = !_acceptsDrop);
        return _acceptsDrop;
      },
      onLeave: (_) {
        if (_hasRejectedDrag) {
          setState(() => _hasRejectedDrag = false);
        }
      },
      onAcceptWithDetails: (details) {
        setState(() => _hasRejectedDrag = false);
        // Later is Afternoon and Evening folded together, so a drop into it
        // from another column does not say which time to use: ask.
        if (widget.group == TodayGroup.later &&
            !currentTaskIds.contains(details.data.localId)) {
          unawaited(_askForLaterTime(details.data));
          return;
        }
        unawaited(
          widget.onTaskRescheduled(
            details.data,
            widget.group,
            _dropIndexForOffset(details.offset, details.data),
          ),
        );
      },
      builder: (context, candidateData, rejectedData) {
        final isValidTarget = candidateData.isNotEmpty;
        final isInvalidTarget = rejectedData.isNotEmpty || _hasRejectedDrag;
        final invalidReason = isInvalidTarget ? _invalidDropReason : null;
        return MouseRegion(
          cursor: isInvalidTarget
              ? SystemMouseCursors.forbidden
              : MouseCursor.defer,
          child: AnimatedContainer(
            key: ValueKey('today-column-drop-surface-${widget.group.name}'),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : OrlinMotion.state,
            decoration: BoxDecoration(
              color: isValidTarget
                  ? colorScheme.primary.withValues(alpha: 0.08)
                  : Colors.transparent,
              border: isInvalidTarget
                  ? Border.all(color: colorScheme.error, width: 2)
                  : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KeyedSubtree(
                  key: _headerKey,
                  child: ColoredBox(
                    key: ValueKey(
                      'today-column-header-surface-${widget.group.name}',
                    ),
                    color: colorScheme.surface,
                    child: Padding(
                      padding: contentPadding,
                      child: SizedBox(
                        height: _headerExtent,
                        child: _TaskGroupHeader(
                          key: ValueKey(
                            'today-column-header-${widget.group.name}',
                          ),
                          title: _todayColumnTitle(
                            widget.group,
                            widget.tasks.length,
                          ),
                          isWarning: widget.group == TodayGroup.overdue,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // While a drag is over the column, the area is the target:
                      // rows underneath must not also light up with hover.
                      IgnorePointer(
                        ignoring: isValidTarget || isInvalidTarget,
                        child: KeyedSubtree(
                          key: _listViewportKey,
                          child: ListView(
                            key: PageStorageKey<String>(
                              'today-column-v2-${widget.group.name}-scroll',
                            ),
                            controller: _scrollController,
                            padding: EdgeInsets.fromLTRB(
                              contentPadding.left,
                              0,
                              contentPadding.right,
                              32,
                            ),
                            children: [
                              _TaskGroup(
                                title: '',
                                isWarning: widget.group == TodayGroup.overdue,
                                tasks: widget.tasks,
                                taskRowKeys: _taskRowKeys,
                                collectionNames: widget.collectionNames,
                                collectionColors: widget.collectionColors,
                                showCollectionName:
                                    widget.showCollectionIdentity &&
                                    widget.group != TodayGroup.completed,
                                showIdentityDot: widget.showCollectionIdentity,
                                selectedTaskId: widget.selectedTaskId,
                                pendingTaskCompletionStates:
                                    widget.pendingTaskCompletionStates,
                                departingTaskIds: widget.departingTaskIds,
                                completionDepartingTaskIds:
                                    widget.departingTaskIds,
                                dateTimeFormatter: widget.dateTimeFormatter,
                                dueDateDisplay:
                                    widget.group == TodayGroup.overdue
                                    ? _DueDateDisplay.overdue
                                    : _DueDateDisplay.timeOnly,
                                onTaskSelected: widget.onTaskSelected,
                                onTaskCompletionToggled:
                                    widget.onTaskCompletionToggled,
                                enableDragging: true,
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Why the column won't take the drop, shown over the top of
                      // the list (no layout shift) while a row hovers it.
                      if (invalidReason != null)
                        Positioned(
                          top: 8,
                          // On the row inset grid (where the label and row text
                          // start), not flush with the column edge or its outline.
                          left: contentPadding.left + kTaskRowHorizontalPadding,
                          right:
                              contentPadding.right + kTaskRowHorizontalPadding,
                          child: IgnorePointer(
                            child: _DropRejectedNotice(
                              key: ValueKey(
                                'today-column-drop-notice-${widget.group.name}',
                              ),
                              message: invalidReason,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Asks Afternoon or Evening in a menu hanging from the column's header,
  /// left-aligned with its label (DESIGN.md §menus: a menu drops directly below
  /// its anchor, edge-aligned), so it is always in the same, predictable place
  /// rather than wherever the pointer let go. A popup route, so a click anywhere
  /// else (or Escape) cancels the move; its reveal is the shared menu one.
  Future<void> _askForLaterTime(Task task) async {
    final overlay = Navigator.of(context).overlay?.context.findRenderObject();
    final header = _headerKey.currentContext?.findRenderObject();
    if (overlay is! RenderBox || header is! RenderBox || !header.attached) {
      return;
    }
    final anchor = header.localToGlobal(
      // The label's left edge: the column's inset plus the row inset it uses.
      Offset(
        (widget.isFirstColumn ? 0 : _columnGutter) + kTaskRowHorizontalPadding,
        header.size.height,
      ),
    );
    // Grow right of the label when there is room for the widest menu, left of
    // it otherwise (Flutter picks the side from how the anchor's left and right
    // insets compare).
    final growsRight = overlay.size.width - anchor.dx >= 280 + 8;
    final group = await showMenu<TodayGroup>(
      context: context,
      position: growsRight
          ? RelativeRect.fromLTRB(anchor.dx, anchor.dy, anchor.dx + 1, 0)
          : RelativeRect.fromLTRB(
              anchor.dx,
              anchor.dy,
              overlay.size.width - anchor.dx,
              0,
            ),
      popUpAnimationStyle: AnimationStyle.noAnimation,
      // The menu draws its own surface, like every other app menu.
      color: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      menuPadding: EdgeInsets.zero,
      items: [
        PopupMenuItem<TodayGroup>(
          enabled: false,
          padding: EdgeInsets.zero,
          child: _laterTimeMenu(),
        ),
      ],
    );
    if (group == null || !mounted) {
      return;
    }
    // Same time as the chosen band's other tasks, so it joins them at the end.
    unawaited(widget.onTaskRescheduled(task, group, widget.tasks.length));
  }

  Widget _laterTimeMenu() {
    return Consumer(
      builder: (context, ref, _) {
        final quickSet =
            ref.watch(taskCreationPreferencesControllerProvider).value ??
            const TaskCreationPreferences();
        String time(TimeOfDay value) =>
            _quickTimeLabel(widget.dateTimeFormatter, value.hour, value.minute);
        return _AppMenu(
          key: const ValueKey('later-time-menu'),
          minWidth: 220,
          maxWidth: 280,
          children: [
            const _AppMenuSection(label: 'Set time'),
            _AppMenuActionItem(
              icon: Symbols.wb_sunny,
              label: 'Afternoon',
              trailingText: time(quickSet.afternoonTime),
              onPressed: () => Navigator.of(context).pop(TodayGroup.afternoon),
            ),
            _AppMenuActionItem(
              icon: Symbols.bedtime,
              label: 'Evening',
              trailingText: time(quickSet.eveningTime),
              onPressed: () => Navigator.of(context).pop(TodayGroup.evening),
            ),
          ],
        );
      },
    );
  }

  int _dropIndexForOffset(Offset globalOffset, Task draggedTask) {
    var insertionIndex = 0;
    for (final task in widget.tasks) {
      if (task.localId == draggedTask.localId) continue;
      final rowContext = _taskRowKeys[task.localId]?.currentContext;
      final rowBox = rowContext?.findRenderObject();
      if (rowBox is RenderBox && rowBox.attached) {
        final rowTop = rowBox.localToGlobal(Offset.zero).dy;
        if (globalOffset.dy < rowTop + rowBox.size.height / 2) {
          return insertionIndex;
        }
      }
      insertionIndex += 1;
    }
    return insertionIndex;
  }
}

String _todayColumnTitle(TodayGroup group, int taskCount) {
  final label = switch (group) {
    TodayGroup.overdue => 'Overdue',
    TodayGroup.morning => 'Morning',
    TodayGroup.later => 'Later',
    TodayGroup.afternoon => 'Afternoon',
    TodayGroup.evening => 'Evening',
    TodayGroup.anytime => 'Anytime',
    TodayGroup.completed => 'Completed',
  };
  return '$label · $taskCount';
}

class _TodayAnimatedTaskGroups extends StatefulWidget {
  const _TodayAnimatedTaskGroups({
    required this.overdueTasks,
    required this.morningTasks,
    required this.laterTasks,
    required this.afternoonTasks,
    required this.eveningTasks,
    required this.anytimeTasks,
    required this.completedTasks,
    required this.showCompleted,
    required this.isEmptyFilteredResult,
    required this.selectedCollections,
    required this.hasIncompleteUndatedTasks,
    required this.collectionNames,
    required this.collectionColors,
    required this.showCollectionIdentity,
    required this.selectedTaskId,
    this.anchorGroup,
    required this.pendingTaskCompletionStates,
    required this.departingTaskIds,
    required this.dateTimeFormatter,
    required this.onTaskSelected,
    required this.onTaskCompletionToggled,
    required this.onClearFilter,
    required this.onBrowseLists,
  });

  final List<Task> overdueTasks;
  final List<Task> morningTasks;
  final List<Task> laterTasks;
  final List<Task> afternoonTasks;
  final List<Task> eveningTasks;
  final List<Task> anytimeTasks;
  final List<Task> completedTasks;
  final bool showCompleted;
  final bool isEmptyFilteredResult;
  final List<TaskCollection> selectedCollections;
  final bool hasIncompleteUndatedTasks;
  final Map<String, String> collectionNames;
  final Map<String, Color> collectionColors;
  final bool showCollectionIdentity;
  final String? selectedTaskId;
  final TodayGroup? anchorGroup;
  final Map<String, bool> pendingTaskCompletionStates;
  final Set<String> departingTaskIds;
  final AppDateTimeFormatter dateTimeFormatter;
  final ValueChanged<Task> onTaskSelected;
  final Future<bool> Function(Task task, {bool? isCompleted})
  onTaskCompletionToggled;
  final VoidCallback onClearFilter;
  final VoidCallback onBrowseLists;

  @override
  State<_TodayAnimatedTaskGroups> createState() =>
      _TodayAnimatedTaskGroupsState();
}

class _TodayAnimatedTaskGroupsState extends State<_TodayAnimatedTaskGroups> {
  final Map<TodayGroup, GlobalKey> _groupHeaderKeys = {
    for (final group in TodayGroup.values)
      group: GlobalKey(debugLabel: 'today-stacked-group-header-${group.name}'),
  };
  Timer? _departureTimer;
  Task? _departingTask;
  TodayGroup? _departingGroup;
  int _departingIndex = 0;

  @override
  void initState() {
    super.initState();
    _scheduleSelectedGroupAnchor();
  }

  @override
  void didUpdateWidget(covariant _TodayAnimatedTaskGroups oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anchorGroup != widget.anchorGroup) {
      _scheduleSelectedGroupAnchor();
    }
    if (oldWidget.selectedTaskId != widget.selectedTaskId) {
      _clearDeparture();
      return;
    }

    final selectedTaskId = widget.selectedTaskId;
    if (selectedTaskId == null ||
        widget.pendingTaskCompletionStates.containsKey(selectedTaskId) ||
        _departingTask != null) {
      return;
    }
    final currentTaskIds = {
      ...widget.overdueTasks.map((task) => task.localId),
      ...widget.morningTasks.map((task) => task.localId),
      ...widget.laterTasks.map((task) => task.localId),
      ...widget.afternoonTasks.map((task) => task.localId),
      ...widget.eveningTasks.map((task) => task.localId),
      ...widget.anytimeTasks.map((task) => task.localId),
      if (widget.showCompleted)
        ...widget.completedTasks.map((task) => task.localId),
    };
    if (currentTaskIds.contains(selectedTaskId) ||
        MediaQuery.disableAnimationsOf(context)) {
      return;
    }

    final previousLocation = _findPreviousTask(oldWidget, selectedTaskId);
    if (previousLocation == null) {
      return;
    }
    _departingTask = previousLocation.task;
    _departingGroup = previousLocation.group;
    _departingIndex = previousLocation.index;
    _departureTimer = Timer(OrlinMotion.state, () {
      if (!mounted) {
        return;
      }
      setState(_clearDeparture);
    });
  }

  ({Task task, TodayGroup group, int index})? _findPreviousTask(
    _TodayAnimatedTaskGroups source,
    String taskId,
  ) {
    final groups = <(TodayGroup, List<Task>)>[
      (TodayGroup.overdue, source.overdueTasks),
      (TodayGroup.morning, source.morningTasks),
      (TodayGroup.later, source.laterTasks),
      (TodayGroup.afternoon, source.afternoonTasks),
      (TodayGroup.evening, source.eveningTasks),
      (TodayGroup.anytime, source.anytimeTasks),
      if (source.showCompleted) (TodayGroup.completed, source.completedTasks),
    ];
    for (final (group, tasks) in groups) {
      final index = tasks.indexWhere((task) => task.localId == taskId);
      if (index >= 0) {
        return (task: tasks[index], group: group, index: index);
      }
    }
    return null;
  }

  void _clearDeparture() {
    _departureTimer?.cancel();
    _departureTimer = null;
    _departingTask = null;
    _departingGroup = null;
    _departingIndex = 0;
  }

  void _scheduleSelectedGroupAnchor() {
    final anchorGroup = widget.anchorGroup;
    if (anchorGroup == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.anchorGroup != anchorGroup) {
        return;
      }
      final anchorContext = _groupHeaderKeys[anchorGroup]?.currentContext;
      if (anchorContext == null) {
        return;
      }
      unawaited(
        Scrollable.ensureVisible(
          anchorContext,
          alignment: 0,
          duration: Duration.zero,
        ),
      );
    });
  }

  @override
  void dispose() {
    _departureTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final overdueTasks = List<Task>.of(widget.overdueTasks);
    final morningTasks = List<Task>.of(widget.morningTasks);
    final laterTasks = List<Task>.of(widget.laterTasks);
    final afternoonTasks = List<Task>.of(widget.afternoonTasks);
    final eveningTasks = List<Task>.of(widget.eveningTasks);
    final anytimeTasks = List<Task>.of(widget.anytimeTasks);
    final completedTasks = List<Task>.of(widget.completedTasks);
    final tasksByGroup = <TodayGroup, List<Task>>{
      TodayGroup.overdue: overdueTasks,
      TodayGroup.morning: morningTasks,
      TodayGroup.later: laterTasks,
      TodayGroup.afternoon: afternoonTasks,
      TodayGroup.evening: eveningTasks,
      TodayGroup.anytime: anytimeTasks,
      TodayGroup.completed: completedTasks,
    };
    final departingTask = _departingTask;
    if (departingTask != null) {
      final target = tasksByGroup[_departingGroup!]!;
      target.insert(math.min(_departingIndex, target.length), departingTask);
    }
    final departingTaskIds = {
      ...widget.departingTaskIds,
      if (departingTask != null) departingTask.localId,
    };
    final hasActiveTasks =
        overdueTasks.isNotEmpty ||
        morningTasks.isNotEmpty ||
        laterTasks.isNotEmpty ||
        afternoonTasks.isNotEmpty ||
        eveningTasks.isNotEmpty ||
        anytimeTasks.isNotEmpty;
    final showCompleted = widget.showCompleted && hasActiveTasks;

    return SizedBox(
      key: const ValueKey('today-stacked-task-groups'),
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final group in TodayGroup.values)
            if (tasksByGroup[group]!.isNotEmpty &&
                (group != TodayGroup.completed || showCompleted))
              _TaskGroup(
                title: _todayGroupTitle(group, tasksByGroup[group]!.length),
                headerKey: ValueKey('today-stacked-group-header-${group.name}'),
                headerAnchorKey: _groupHeaderKeys[group],
                isWarning: group == TodayGroup.overdue,
                tasks: tasksByGroup[group]!,
                collectionNames: widget.collectionNames,
                collectionColors: widget.collectionColors,
                showCollectionName:
                    widget.showCollectionIdentity &&
                    group != TodayGroup.completed,
                showIdentityDot: widget.showCollectionIdentity,
                selectedTaskId: widget.selectedTaskId,
                pendingTaskCompletionStates: widget.pendingTaskCompletionStates,
                departingTaskIds: departingTaskIds,
                completionDepartingTaskIds: widget.departingTaskIds,
                dateTimeFormatter: widget.dateTimeFormatter,
                dueDateDisplay: group == TodayGroup.overdue
                    ? _DueDateDisplay.overdue
                    : _DueDateDisplay.timeOnly,
                onTaskSelected: widget.onTaskSelected,
                onTaskCompletionToggled: widget.onTaskCompletionToggled,
              ),
          if (!hasActiveTasks)
            widget.isEmptyFilteredResult
                ? _TodayFilterEmptyState(
                    selectedCollections: widget.selectedCollections,
                    onClearFilter: widget.onClearFilter,
                  )
                : _TodayEmptyState(
                    showBrowseLists:
                        !widget.showCompleted &&
                        widget.hasIncompleteUndatedTasks,
                    onBrowseLists: widget.onBrowseLists,
                  ),
        ],
      ),
    );
  }

  String _todayGroupTitle(TodayGroup group, int taskCount) {
    return _todayColumnTitle(group, taskCount);
  }
}

class _TodayEmptyState extends StatelessWidget {
  const _TodayEmptyState({
    required this.showBrowseLists,
    required this.onBrowseLists,
  });

  final bool showBrowseLists;
  final VoidCallback onBrowseLists;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(top: 80),
      child: Column(
        children: [
          Text(
            "No tasks. Add one when you're ready.",
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyLarge
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
          if (showBrowseLists) ...[
            const SizedBox(height: 10),
            TextButton(
              onPressed: onBrowseLists,
              child: const Text('Browse your lists'),
            ),
          ],
        ],
      ),
    );
  }
}

class _TodayFilterEmptyState extends StatelessWidget {
  const _TodayFilterEmptyState({
    required this.selectedCollections,
    required this.onClearFilter,
  });

  final List<TaskCollection> selectedCollections;
  final VoidCallback onClearFilter;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final title = selectedCollections.length == 1
        ? 'No ${selectedCollections.single.displayName} tasks due today.'
        : 'No tasks due today for this filter.';

    return Padding(
      padding: const EdgeInsets.only(top: 78),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Symbols.filter_alt_off,
                size: 32,
                color: colorScheme.onSurfaceVariant,
                fill: 0,
                weight: 400,
                grade: 0,
                opticalSize: 24,
              ),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: textTheme.bodyLarge?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: onClearFilter,
                icon: const Icon(
                  Symbols.filter_alt_off,
                  fill: 0,
                  weight: 400,
                  grade: 0,
                  opticalSize: 24,
                ),
                label: const Text('Clear filter'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListsHome extends StatelessWidget {
  const _ListsHome({
    required this.homeDataProvider,
    required this.accounts,
    required this.collections,
    required this.tasks,
    required this.selectedTaskId,
    required this.selectedCollectionId,
    required this.selectedSmartListType,
    required this.expandedCompletedListIds,
    required this.listSortModes,
    required this.expandedCompletedSmartLists,
    required this.smartListSortModes,
    required this.pendingTaskCompletionStates,
    required this.departingTaskIds,
    required this.taskCompletionViewState,
    required this.hasDetailPane,
    required this.dateTimeFormatter,
    required this.calendarColorPreferences,
    required this.quickAddCollectionId,
    required this.onQuickAdd,
    required this.quickAddInterpreter,
    required this.onAddTask,
    required this.onTaskSelected,
    required this.onTaskSelectionCleared,
    required this.onTaskListEdited,
    required this.onTaskDueEdited,
    required this.onTaskRepeatEdited,
    required this.onTaskReminderEdited,
    required this.onTaskPriorityEdited,
    required this.onTaskDuplicated,
    required this.onTaskTitleEdited,
    required this.onTaskNotesEdited,
    required this.onTaskCompletionToggled,
    required this.onTaskDeleted,
    required this.onSync,
    required this.isSyncing,
    required this.onCollectionSelected,
    required this.onCollectionSelectionCleared,
    required this.onSmartListSelected,
    required this.onSmartListSelectionCleared,
    required this.onListEdited,
    required this.onListHidden,
    required this.onShowCompletedChanged,
    required this.onSortModeChanged,
    required this.onSmartListShowCompletedChanged,
    required this.onSmartListSortModeChanged,
  });

  final FutureProvider<CachedHomeData> homeDataProvider;
  final List<CalDavAccount> accounts;
  final List<TaskCollection> collections;
  final List<Task> tasks;
  final String? selectedTaskId;
  final String? selectedCollectionId;
  final _SmartListType? selectedSmartListType;
  final Set<String> expandedCompletedListIds;
  final Map<String, _ListSortMode> listSortModes;
  final Set<_SmartListType> expandedCompletedSmartLists;
  final Map<_SmartListType, _ListSortMode> smartListSortModes;
  final Map<String, bool> pendingTaskCompletionStates;
  final Set<String> departingTaskIds;
  final _TaskCompletionViewState taskCompletionViewState;
  final bool hasDetailPane;
  final AppDateTimeFormatter dateTimeFormatter;
  final CalendarColorPreferences calendarColorPreferences;
  final String? quickAddCollectionId;
  final Future<bool> Function(
    QuickAddSubmission submission,
    String collectionId,
  )
  onQuickAdd;
  final QuickAddInterpreter quickAddInterpreter;
  final void Function([String? collectionId]) onAddTask;
  final ValueChanged<Task> onTaskSelected;
  final VoidCallback onTaskSelectionCleared;
  final ValueChanged<Task> onTaskListEdited;
  final ValueChanged<Task> onTaskDueEdited;
  final ValueChanged<Task> onTaskRepeatEdited;
  final ValueChanged<Task> onTaskReminderEdited;
  final ValueChanged<Task> onTaskPriorityEdited;
  final ValueChanged<Task> onTaskDuplicated;
  final Future<void> Function(Task task, String title) onTaskTitleEdited;
  final Future<void> Function(Task task, String notes) onTaskNotesEdited;
  final Future<bool> Function(Task task, {bool? isCompleted})
  onTaskCompletionToggled;
  final ValueChanged<Task> onTaskDeleted;
  final VoidCallback onSync;
  final bool isSyncing;
  final ValueChanged<TaskCollection> onCollectionSelected;
  final VoidCallback onCollectionSelectionCleared;
  final ValueChanged<_SmartListType> onSmartListSelected;
  final VoidCallback onSmartListSelectionCleared;
  final ValueChanged<TaskCollection> onListEdited;
  final ValueChanged<TaskCollection> onListHidden;
  final void Function(String collectionId, bool value) onShowCompletedChanged;
  final void Function(String collectionId, _ListSortMode sortMode)
  onSortModeChanged;
  final void Function(_SmartListType smartListType, bool value)
  onSmartListShowCompletedChanged;
  final void Function(_SmartListType smartListType, _ListSortMode sortMode)
  onSmartListSortModeChanged;

  static const _fewListGridThreshold = 5;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final collectionNames = {
      for (final collection in collections)
        collection.collectionId: collection.displayName,
    };
    final collectionColors = {
      for (final indexed in collections.indexed)
        indexed.$2.collectionId: _collectionAccentColorForCollection(
          colorScheme: colorScheme,
          collection: indexed.$2,
          fallbackIndex: indexed.$1,
          muteToTheme: calendarColorPreferences.muteToTheme,
        ),
    };
    final selectedCollection = _selectedCollection();
    final previewTasks = selectedCollection == null
        ? const <Task>[]
        : _sortedListTasks(
            tasks
                .where(
                  (task) =>
                      task.collectionId == selectedCollection.collectionId &&
                      task.syncStatus != TaskSyncStatus.pendingDelete,
                )
                .toList(),
          );
    final selectedSmartListTasks = selectedSmartListType == null
        ? const <Task>[]
        : _sortedSmartListTasks(
            tasks
                .where(
                  (task) =>
                      task.syncStatus != TaskSyncStatus.pendingDelete &&
                      _taskBelongsToSmartList(
                        task,
                        selectedSmartListType!,
                        dateTimeFormatter,
                      ),
                )
                .toList(),
            smartListSortModes[selectedSmartListType!] ?? _ListSortMode.dueTime,
          );
    final taskSelectionSource = selectedSmartListType == null
        ? previewTasks
        : selectedSmartListTasks;
    final activeSelectedSmartListTasks = selectedSmartListTasks
        .where((task) => !task.isCompleted)
        .toList();
    final selectedTask = selectedTaskId == null
        ? null
        : _selectedTask(taskSelectionSource, selectedTaskId);
    final selectedTaskDetail = selectedTask == null
        ? null
        : KeyedSubtree(
            key: ValueKey('lists-task-detail-${selectedTask.localId}'),
            child: _TaskDetailPane(
              task: selectedTask,
              completionViewState: taskCompletionViewState,
              collectionName:
                  collectionNames[selectedTask.collectionId] ?? 'Tasks',
              collectionColor:
                  collectionColors[selectedTask.collectionId] ??
                  colorScheme.primary,
              dateTimeFormatter: dateTimeFormatter,
              onEditList: () => onTaskListEdited(selectedTask),
              onEditDue: () => onTaskDueEdited(selectedTask),
              onEditRepeat: () => onTaskRepeatEdited(selectedTask),
              onEditReminder: () => onTaskReminderEdited(selectedTask),
              onEditPriority: () => onTaskPriorityEdited(selectedTask),
              onDuplicate: () => onTaskDuplicated(selectedTask),
              onTitleChanged: (title) => onTaskTitleEdited(selectedTask, title),
              onNotesChanged: (notes) => onTaskNotesEdited(selectedTask, notes),
              onToggleCompleted: (isCompleted) => onTaskCompletionToggled(
                selectedTask,
                isCompleted: isCompleted,
              ),
              onDelete: () => onTaskDeleted(selectedTask),
              onRetrySync: onSync,
              isSyncing: isSyncing,
              onClose: onTaskSelectionCleared,
            ),
          );
    final usesOverviewGrid = collections.length <= _fewListGridThreshold;
    void handleCollectionSelected(TaskCollection collection) {
      if (hasDetailPane) {
        onCollectionSelected(collection);
        return;
      }
      _openSinglePaneCollectionDetail(context, collection);
    }

    void handleSmartListSelected(_SmartListType smartListType) {
      if (hasDetailPane) {
        onSmartListSelected(smartListType);
        return;
      }
      _openSinglePaneSmartListDetail(context, smartListType);
    }

    if (usesOverviewGrid) {
      if (selectedCollection != null || selectedSmartListType != null) {
        return _TaskDetailDrawerHost(
          onClose: onTaskSelectionCleared,
          detail: selectedTaskDetail,
          child: Material(
            color: colorScheme.surface,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                kAppHorizontalContentMargin,
                0,
                kAppHorizontalContentMargin,
                44,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: selectedSmartListType == null
                        ? _ListDetailPane(
                            collection: selectedCollection!,
                            tasks: previewTasks,
                            pendingTaskCompletionStates:
                                pendingTaskCompletionStates,
                            departingTaskIds: departingTaskIds,
                            collectionNames: collectionNames,
                            collectionColors: collectionColors,
                            showCompleted: expandedCompletedListIds.contains(
                              selectedCollection.collectionId,
                            ),
                            selectedTaskId: selectedTask?.localId,
                            sortMode:
                                listSortModes[selectedCollection
                                    .collectionId] ??
                                _ListSortMode.dueTime,
                            dateTimeFormatter: dateTimeFormatter,
                            onTaskSelected: onTaskSelected,
                            onTaskCompletionToggled: onTaskCompletionToggled,
                            onListEdited: () =>
                                onListEdited(selectedCollection),
                            onListHidden: () =>
                                onListHidden(selectedCollection),
                            onShowCompletedChanged: (value) =>
                                onShowCompletedChanged(
                                  selectedCollection.collectionId,
                                  value,
                                ),
                            onSortModeChanged: (sortMode) => onSortModeChanged(
                              selectedCollection.collectionId,
                              sortMode,
                            ),
                            onQuickAdd: (submission) => onQuickAdd(
                              submission,
                              selectedCollection.collectionId,
                            ),
                            quickAddInterpreter: quickAddInterpreter,
                            leading: IconButton(
                              tooltip: 'Back',
                              onPressed: onCollectionSelectionCleared,
                              icon: const Icon(Symbols.arrow_back),
                            ),
                          )
                        : _SmartListDetailPane(
                            smartListType: selectedSmartListType!,
                            tasks: selectedSmartListTasks,
                            pendingTaskCompletionStates:
                                pendingTaskCompletionStates,
                            departingTaskIds: departingTaskIds,
                            collectionNames: collectionNames,
                            collectionColors: collectionColors,
                            selectedTaskId: selectedTask?.localId,
                            sortMode:
                                smartListSortModes[selectedSmartListType] ??
                                _ListSortMode.dueTime,
                            dateTimeFormatter: dateTimeFormatter,
                            onTaskSelected: onTaskSelected,
                            onTaskCompletionToggled: onTaskCompletionToggled,
                            onShowCompletedChanged: (value) =>
                                onSmartListShowCompletedChanged(
                                  selectedSmartListType!,
                                  value,
                                ),
                            onSortModeChanged: (sortMode) =>
                                onSmartListSortModeChanged(
                                  selectedSmartListType!,
                                  sortMode,
                                ),
                            onQuickAdd: quickAddCollectionId == null
                                ? null
                                : (submission) => onQuickAdd(
                                    submission,
                                    quickAddCollectionId!,
                                  ),
                            quickAddInterpreter: quickAddInterpreter,
                            leading: IconButton(
                              tooltip: 'Back',
                              onPressed: onSmartListSelectionCleared,
                              icon: const Icon(Symbols.arrow_back),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      return _FewListsOverview(
        accounts: accounts,
        collections: collections,
        tasks: tasks,
        dateTimeFormatter: dateTimeFormatter,
        calendarColorPreferences: calendarColorPreferences,
        onCollectionSelected: handleCollectionSelected,
        selectedSmartListType: selectedSmartListType,
        onSmartListSelected: handleSmartListSelected,
        activeTaskCountFor: _activeTaskCountFor,
        todayTaskCountFor: _todayTaskCountFor,
      );
    }

    final listPane = Material(
      key: const ValueKey('lists-list-pane'),
      color: colorScheme.surface,
      // No border on the trailing edge: the side sheet is separated by its
      // tonal fill and rounded leading corners, never a divider.
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          hasDetailPane ? 32 : kAppHorizontalContentMargin,
          0,
          kAppHorizontalContentMargin,
          _pageBottomPadding(context),
        ),
        children: [
          _PageHeader(
            title: Text(
              'Your lists',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            supporting: Text(
              '${collections.length} '
              'list${collections.length == 1 ? '' : 's'}',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 24),
          const _ListsSectionLabel(label: 'SMART LISTS'),
          const SizedBox(height: 10),
          _SmartListsRows(
            tasks: tasks,
            dateTimeFormatter: dateTimeFormatter,
            selectedSmartListType: selectedSmartListType,
            onSmartListSelected: handleSmartListSelected,
            isFramed: false,
          ),
          const SizedBox(height: 18),
          Divider(
            color: Theme.of(context).colorScheme.outlineVariant,
            height: 1,
          ),
          const SizedBox(height: 12),
          const _ListsSectionLabel(label: 'YOUR LISTS'),
          const SizedBox(height: 10),
          if (collections.isEmpty)
            Text(
              'No task lists yet. Sync to load your lists.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            )
          else
            ...collections.indexed.map((indexed) {
              final collection = indexed.$2;
              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: _CollectionCard(
                  collection: collection,
                  taskCount: _activeTaskCountFor(collection),
                  isSelected:
                      selectedCollection?.collectionId ==
                      collection.collectionId,
                  muteToTheme: calendarColorPreferences.muteToTheme,
                  fallbackIndex: indexed.$1,
                  onPressed: () => handleCollectionSelected(collection),
                ),
              );
            }),
          const SizedBox(height: 10),
          const _NewListRow(),
          if (!hasDetailPane && selectedCollection != null) ...[
            const SizedBox(height: 16),
            Text(
              'Tasks in ${selectedCollection.displayName}',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            if (previewTasks.isEmpty)
              Text(
                'No tasks in this list yet.',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: colorScheme.onSurfaceVariant),
              )
            else
              ...previewTasks
                  .take(6)
                  .map(
                    (task) => _TaskRow(
                      task: task,
                      collectionName:
                          collectionNames[task.collectionId] ?? 'Tasks',
                      collectionColor:
                          collectionColors[task.collectionId] ??
                          colorScheme.primary,
                      showCollectionName: false,
                      dateTimeFormatter: dateTimeFormatter,
                      dueDateDisplay: _DueDateDisplay.relativeDateAndTime,
                      isSelected: task.localId == selectedTask?.localId,
                      onPressed: () => _selectTask(context, task),
                      onToggleCompleted: () => onTaskCompletionToggled(task),
                    ),
                  ),
          ],
          if (!hasDetailPane && selectedSmartListType != null) ...[
            const SizedBox(height: 16),
            Text(
              'Tasks in ${_smartListTitle(selectedSmartListType!)}',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            if (activeSelectedSmartListTasks.isEmpty)
              Text(
                _smartListEmptyMessage(selectedSmartListType!),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: colorScheme.onSurfaceVariant),
              )
            else
              ...activeSelectedSmartListTasks
                  .take(6)
                  .map(
                    (task) => _TaskRow(
                      task: task,
                      collectionName:
                          collectionNames[task.collectionId] ?? 'Tasks',
                      collectionColor:
                          collectionColors[task.collectionId] ??
                          colorScheme.primary,
                      showCollectionName: true,
                      dateTimeFormatter: dateTimeFormatter,
                      dueDateDisplay:
                          selectedSmartListType == _SmartListType.overdue
                          ? _DueDateDisplay.overdue
                          : _DueDateDisplay.relativeDateAndTime,
                      isSelected: task.localId == selectedTask?.localId,
                      onPressed: () => _selectTask(context, task),
                      onToggleCompleted: () => onTaskCompletionToggled(task),
                    ),
                  ),
          ],
        ],
      ),
    );

    if (!hasDetailPane) {
      return listPane;
    }

    Widget buildDetailPane({
      required double leadingPadding,
      required bool showBack,
    }) {
      final leading = showBack
          ? IconButton(
              key: const ValueKey('lists-collapsed-detail-back'),
              tooltip: 'Back to lists',
              onPressed: selectedSmartListType == null
                  ? onCollectionSelectionCleared
                  : onSmartListSelectionCleared,
              icon: const Icon(Symbols.arrow_back),
            )
          : null;
      return Material(
        color: colorScheme.surface,
        child: selectedCollection == null && selectedSmartListType == null
            ? const _EmptyDetailPane(
                message: 'Select a list · Choose a list to see its tasks.',
              )
            : Padding(
                padding: EdgeInsets.fromLTRB(
                  leadingPadding,
                  0,
                  kAppHorizontalContentMargin,
                  44,
                ),
                child: ContentWidthConstraint(
                  contentKey: const ValueKey('lists-detail-content'),
                  child: selectedSmartListType == null
                      ? _ListDetailPane(
                          collection: selectedCollection!,
                          tasks: previewTasks,
                          pendingTaskCompletionStates:
                              pendingTaskCompletionStates,
                          departingTaskIds: departingTaskIds,
                          collectionNames: collectionNames,
                          collectionColors: collectionColors,
                          showCompleted: expandedCompletedListIds.contains(
                            selectedCollection.collectionId,
                          ),
                          selectedTaskId: selectedTask?.localId,
                          sortMode:
                              listSortModes[selectedCollection.collectionId] ??
                              _ListSortMode.dueTime,
                          dateTimeFormatter: dateTimeFormatter,
                          onTaskSelected: onTaskSelected,
                          onTaskCompletionToggled: onTaskCompletionToggled,
                          onListEdited: () => onListEdited(selectedCollection),
                          onListHidden: () => onListHidden(selectedCollection),
                          onShowCompletedChanged: (value) =>
                              onShowCompletedChanged(
                                selectedCollection.collectionId,
                                value,
                              ),
                          onSortModeChanged: (sortMode) => onSortModeChanged(
                            selectedCollection.collectionId,
                            sortMode,
                          ),
                          onQuickAdd: (submission) => onQuickAdd(
                            submission,
                            selectedCollection.collectionId,
                          ),
                          quickAddInterpreter: quickAddInterpreter,
                          leading: leading,
                        )
                      : _SmartListDetailPane(
                          smartListType: selectedSmartListType!,
                          tasks: selectedSmartListTasks,
                          pendingTaskCompletionStates:
                              pendingTaskCompletionStates,
                          departingTaskIds: departingTaskIds,
                          collectionNames: collectionNames,
                          collectionColors: collectionColors,
                          selectedTaskId: selectedTask?.localId,
                          sortMode:
                              smartListSortModes[selectedSmartListType] ??
                              _ListSortMode.dueTime,
                          dateTimeFormatter: dateTimeFormatter,
                          onTaskSelected: onTaskSelected,
                          onTaskCompletionToggled: onTaskCompletionToggled,
                          onShowCompletedChanged: (value) =>
                              onSmartListShowCompletedChanged(
                                selectedSmartListType!,
                                value,
                              ),
                          onSortModeChanged: (sortMode) =>
                              onSmartListSortModeChanged(
                                selectedSmartListType!,
                                sortMode,
                              ),
                          onQuickAdd: quickAddCollectionId == null
                              ? null
                              : (submission) => onQuickAdd(
                                  submission,
                                  quickAddCollectionId!,
                                ),
                          quickAddInterpreter: quickAddInterpreter,
                          leading: leading,
                        ),
                ),
              ),
      );
    }

    return _TaskDetailDrawerHost(
      onClose: onTaskSelectionCleared,
      detail: selectedTaskDetail,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!_hasDetailPaneForWidth(constraints.maxWidth)) {
            return buildDetailPane(
              leadingPadding: kAppHorizontalContentMargin,
              showBack: true,
            );
          }
          return Row(
            children: [
              SizedBox(width: _desktopTaskListPaneWidth, child: listPane),
              Expanded(
                child: buildDetailPane(leadingPadding: 56, showBack: false),
              ),
            ],
          );
        },
      ),
    );
  }

  Task? _selectedTask(List<Task> tasks, String? selectedTaskId) {
    if (tasks.isEmpty) {
      return null;
    }
    for (final task in tasks) {
      if (task.localId == selectedTaskId) {
        return task;
      }
    }
    return null;
  }

  // A pushed list sits above the home selection scope. Share its actions
  // and follow local edits so deleted rows disappear even while offline.
  Future<void> _pushListPage(
    BuildContext context,
    Widget Function(BuildContext, StateSetter, List<Task>) buildPage,
  ) async {
    final scope = _BulkSelectionScope.maybeOf(context);
    final visibleLists = collections.map((list) => list.collectionId).toSet();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _preserveBulkSelectionScope(
          scope,
          Consumer(
            builder: (context, ref, _) {
              final live = ref.watch(homeDataProvider).value?.tasks;
              final current =
                  live
                      ?.where(
                        (task) =>
                            visibleLists.contains(task.collectionId) &&
                            task.syncStatus != TaskSyncStatus.pendingDelete,
                      )
                      .toList(growable: false) ??
                  tasks;
              return StatefulBuilder(
                builder: (context, setState) =>
                    buildPage(context, setState, current),
              );
            },
          ),
        ),
      ),
    );
    if (context.mounted) scope?.controller.clear();
  }

  Future<void> _openSinglePaneCollectionDetail(
    BuildContext context,
    TaskCollection collection,
  ) {
    var showCompleted = expandedCompletedListIds.contains(
      collection.collectionId,
    );
    var sortMode =
        listSortModes[collection.collectionId] ?? _ListSortMode.dueTime;

    return _pushListPage(context, (context, setRouteState, current) {
      final colorScheme = Theme.of(context).colorScheme;
      final collectionNames = {
        for (final collection in collections)
          collection.collectionId: collection.displayName,
      };
      final collectionColors = {
        for (final indexed in collections.indexed)
          indexed.$2.collectionId: _collectionAccentColorForCollection(
            colorScheme: colorScheme,
            collection: indexed.$2,
            fallbackIndex: indexed.$1,
            muteToTheme: calendarColorPreferences.muteToTheme,
          ),
      };
      final listTasks = _sortedListTasks(
        current
            .where((task) => task.collectionId == collection.collectionId)
            .toList(),
      );

      return Scaffold(
        // The page covers the home FAB, so it brings its own, adding to
        // this list (DESIGN.md §FAB).
        floatingActionButton: _AddTaskFab(
          key: const ValueKey('list-detail-add-task'),
          selectionController: _BulkSelectionScope.maybeOf(context)?.controller,
          onPressed: () => onAddTask(collection.collectionId),
        ),
        body: _StatusBarAwareSafeArea(
          child: Padding(
            // The pane pins its own top app bar and supplies its own
            // side margins, so the bar's colour spans the screen.
            padding: const EdgeInsets.only(bottom: 32),
            child: _ListDetailPane(
              pinnedAppBar: true,
              collection: collection,
              tasks: listTasks,
              pendingTaskCompletionStates: pendingTaskCompletionStates,
              departingTaskIds: departingTaskIds,
              collectionNames: collectionNames,
              collectionColors: collectionColors,
              showCompleted: showCompleted,
              sortMode: sortMode,
              dateTimeFormatter: dateTimeFormatter,
              onTaskSelected: (task) => _selectTask(context, task),
              onTaskCompletionToggled: onTaskCompletionToggled,
              onListEdited: () => onListEdited(collection),
              onListHidden: () {
                onListHidden(collection);
                Navigator.of(context).pop();
              },
              onShowCompletedChanged: (value) {
                setRouteState(() => showCompleted = value);
                onShowCompletedChanged(collection.collectionId, value);
              },
              onSortModeChanged: (value) {
                setRouteState(() => sortMode = value);
                onSortModeChanged(collection.collectionId, value);
              },
              leading: IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Symbols.arrow_back),
              ),
            ),
          ),
        ),
      );
    });
  }

  Future<void> _openSinglePaneSmartListDetail(
    BuildContext context,
    _SmartListType smartListType,
  ) {
    var sortMode = smartListSortModes[smartListType] ?? _ListSortMode.dueTime;

    return _pushListPage(context, (context, setRouteState, current) {
      final colorScheme = Theme.of(context).colorScheme;
      final collectionNames = {
        for (final collection in collections)
          collection.collectionId: collection.displayName,
      };
      final collectionColors = {
        for (final indexed in collections.indexed)
          indexed.$2.collectionId: _collectionAccentColorForCollection(
            colorScheme: colorScheme,
            collection: indexed.$2,
            fallbackIndex: indexed.$1,
            muteToTheme: calendarColorPreferences.muteToTheme,
          ),
      };
      final smartListTasks = _sortedSmartListTasks(
        current
            .where(
              (task) => _taskBelongsToSmartList(
                task,
                smartListType,
                dateTimeFormatter,
              ),
            )
            .toList(),
        sortMode,
      );

      return Scaffold(
        // The page covers the home FAB, so it brings its own.
        floatingActionButton: _AddTaskFab(
          key: const ValueKey('smart-list-detail-add-task'),
          selectionController: _BulkSelectionScope.maybeOf(context)?.controller,
          onPressed: onAddTask,
        ),
        body: _StatusBarAwareSafeArea(
          child: Padding(
            // The pane pins its own top app bar and supplies its own
            // side margins, so the bar's colour spans the screen.
            padding: const EdgeInsets.only(bottom: 32),
            child: _SmartListDetailPane(
              pinnedAppBar: true,
              smartListType: smartListType,
              tasks: smartListTasks,
              pendingTaskCompletionStates: pendingTaskCompletionStates,
              departingTaskIds: departingTaskIds,
              collectionNames: collectionNames,
              collectionColors: collectionColors,
              sortMode: sortMode,
              dateTimeFormatter: dateTimeFormatter,
              onTaskSelected: (task) => _selectTask(context, task),
              onTaskCompletionToggled: onTaskCompletionToggled,
              onShowCompletedChanged: (value) =>
                  onSmartListShowCompletedChanged(smartListType, value),
              onSortModeChanged: (value) {
                setRouteState(() => sortMode = value);
                onSmartListSortModeChanged(smartListType, value);
              },
              leading: IconButton(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Symbols.arrow_back),
              ),
            ),
          ),
        ),
      );
    });
  }

  void _selectTask(BuildContext context, Task task) {
    onTaskSelected(task);
    if (hasDetailPane) {
      return;
    }
    _openCompactTaskDetail(
      context: context,
      task: task,
      completionViewState: taskCompletionViewState,
      collectionNameFor: _collectionNameFor,
      collectionColorFor: _collectionColorFor,
      dateTimeFormatter: dateTimeFormatter,
      onEditList: onTaskListEdited,
      onEditDue: onTaskDueEdited,
      onEditRepeat: onTaskRepeatEdited,
      onEditReminder: onTaskReminderEdited,
      onEditPriority: onTaskPriorityEdited,
      onDuplicate: onTaskDuplicated,
      onTitleChanged: onTaskTitleEdited,
      onNotesChanged: onTaskNotesEdited,
      onToggleCompleted: onTaskCompletionToggled,
      onDelete: onTaskDeleted,
      onRetrySync: onSync,
      isSyncing: isSyncing,
    );
  }

  String _collectionNameFor(Task task) {
    for (final collection in collections) {
      if (collection.collectionId == task.collectionId) {
        return collection.displayName;
      }
    }
    return 'Tasks';
  }

  Color _collectionColorFor(BuildContext context, Task task) {
    TaskCollection? collection;
    for (final candidate in collections) {
      if (candidate.collectionId == task.collectionId) {
        collection = candidate;
        break;
      }
    }
    if (collection == null) {
      return tileColorsForSelection(
        colorScheme: Theme.of(context).colorScheme,
        selection: const TaskCollectionPaletteColor('green'),
      ).accent;
    }
    return _collectionAccentColorForCollection(
      colorScheme: Theme.of(context).colorScheme,
      collection: collection,
      fallbackIndex: collections.indexOf(collection),
      muteToTheme: calendarColorPreferences.muteToTheme,
    );
  }

  List<Task> _sortedListTasks(List<Task> source) {
    final sorted = [...source];
    sorted.sort((a, b) {
      if (a.isCompleted != b.isCompleted) {
        return a.isCompleted ? 1 : -1;
      }
      final aDue = _dueSortKey(a);
      final bDue = _dueSortKey(b);
      if (aDue == null && bDue != null) {
        return 1;
      }
      if (aDue != null && bDue == null) {
        return -1;
      }
      if (aDue != null && bDue != null) {
        final dueComparison = aDue.compareTo(bDue);
        if (dueComparison != 0) {
          return dueComparison;
        }
      }
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return sorted;
  }

  List<Task> _sortedSmartListTasks(List<Task> source, _ListSortMode sortMode) {
    final sorted = [...source];
    sorted.sort((a, b) {
      if (a.isCompleted != b.isCompleted) {
        return a.isCompleted ? 1 : -1;
      }
      return switch (sortMode) {
        _ListSortMode.dueTime => _compareSmartListDueTime(a, b),
        _ListSortMode.priority => _compareSmartListPriority(a, b),
        _ListSortMode.manual => _compareSmartListManual(a, b),
      };
    });
    return sorted;
  }

  int _compareSmartListDueTime(Task a, Task b) {
    final aDue = _dueSortKey(a);
    final bDue = _dueSortKey(b);
    if (aDue == null && bDue != null) {
      return 1;
    }
    if (aDue != null && bDue == null) {
      return -1;
    }
    if (aDue != null && bDue != null) {
      final dueComparison = aDue.compareTo(bDue);
      if (dueComparison != 0) {
        return dueComparison;
      }
    }
    final titleComparison = a.title.compareTo(b.title);
    if (titleComparison != 0) {
      return titleComparison;
    }
    return a.localId.compareTo(b.localId);
  }

  int _compareSmartListPriority(Task a, Task b) {
    final priorityComparison = _listPriorityRank(a)
        .compareTo(_listPriorityRank(b));
    if (priorityComparison != 0) {
      return priorityComparison;
    }
    return _compareSmartListDueTime(a, b);
  }

  int _compareSmartListManual(Task a, Task b) {
    final createdComparison = a.createdAt.compareTo(b.createdAt);
    if (createdComparison != 0) {
      return createdComparison;
    }
    final titleComparison = a.title.compareTo(b.title);
    if (titleComparison != 0) {
      return titleComparison;
    }
    return a.localId.compareTo(b.localId);
  }

  int _listPriorityRank(Task task) {
    final priority = task.priority;
    if (priority == null || priority <= 0) {
      return 4;
    }
    if (priority <= 4) {
      return 1;
    }
    if (priority == 5) {
      return 2;
    }
    if (priority <= 9) {
      return 3;
    }
    return 4;
  }

  TaskCollection? _selectedCollection() {
    if (collections.isEmpty || selectedCollectionId == null) {
      return null;
    }
    for (final collection in collections) {
      if (collection.collectionId == selectedCollectionId) {
        return collection;
      }
    }
    return null;
  }

  int _activeTaskCountFor(TaskCollection collection) {
    return tasks
        .where(
          (task) =>
              task.collectionId == collection.collectionId &&
              !task.isCompleted &&
              task.syncStatus != TaskSyncStatus.pendingDelete,
        )
        .length;
  }

  int _todayTaskCountFor(TaskCollection collection) {
    final today = DateTime.now();
    return tasks
        .where(
          (task) =>
              task.collectionId == collection.collectionId &&
              !task.isCompleted &&
              task.syncStatus != TaskSyncStatus.pendingDelete &&
              _listTaskBelongsOnToday(task, today, dateTimeFormatter),
        )
        .length;
  }

  bool _listTaskBelongsOnToday(
    Task task,
    DateTime today,
    AppDateTimeFormatter dateTimeFormatter,
  ) {
    final due = task.displayDue(dateTimeFormatter);
    return _isTaskOverdue(dateTimeFormatter, task, DateTime.now()) ||
        (due != null && dateTimeFormatter.isSameDisplayDay(due, today)) ||
        (task.reminderAt != null &&
            dateTimeFormatter.isSameDisplayDay(task.reminderAt!, today));
  }
}

class _FewListsOverview extends StatelessWidget {
  const _FewListsOverview({
    required this.accounts,
    required this.collections,
    required this.tasks,
    required this.dateTimeFormatter,
    required this.calendarColorPreferences,
    required this.onCollectionSelected,
    required this.selectedSmartListType,
    required this.onSmartListSelected,
    required this.activeTaskCountFor,
    required this.todayTaskCountFor,
  });

  final List<CalDavAccount> accounts;
  final List<TaskCollection> collections;
  final List<Task> tasks;
  final AppDateTimeFormatter dateTimeFormatter;
  final CalendarColorPreferences calendarColorPreferences;
  final ValueChanged<TaskCollection> onCollectionSelected;
  final _SmartListType? selectedSmartListType;
  final ValueChanged<_SmartListType> onSmartListSelected;
  final int Function(TaskCollection collection) activeTaskCountFor;
  final int Function(TaskCollection collection) todayTaskCountFor;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      key: const ValueKey('lists-card-grid-overview'),
      color: colorScheme.surface,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          kAppHorizontalContentMargin,
          0,
          kAppHorizontalContentMargin,
          48,
        ),
        children: [
          _PageHeader(
            title: Text(
              'Your lists',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            supporting: Text(
              '${collections.length} '
              'list${collections.length == 1 ? '' : 's'}',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 30),
          _CollectionCardGrid(
            collections: collections,
            calendarColorPreferences: calendarColorPreferences,
            activeTaskCountFor: activeTaskCountFor,
            todayTaskCountFor: todayTaskCountFor,
            onCollectionSelected: onCollectionSelected,
          ),
          const SizedBox(height: 30),
          Text(
            'SMART LISTS',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          _SmartListsRows(
            tasks: tasks,
            dateTimeFormatter: dateTimeFormatter,
            selectedSmartListType: selectedSmartListType,
            onSmartListSelected: onSmartListSelected,
          ),
        ],
      ),
    );
  }
}

class _ListsSectionLabel extends StatelessWidget {
  const _ListsSectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 10),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

class _CollectionCardGrid extends StatelessWidget {
  const _CollectionCardGrid({
    required this.collections,
    required this.calendarColorPreferences,
    required this.activeTaskCountFor,
    required this.todayTaskCountFor,
    required this.onCollectionSelected,
  });

  final List<TaskCollection> collections;
  final CalendarColorPreferences calendarColorPreferences;
  final int Function(TaskCollection collection) activeTaskCountFor;
  final int Function(TaskCollection collection) todayTaskCountFor;
  final ValueChanged<TaskCollection> onCollectionSelected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final columns = availableWidth < 720 ? 2 : 4;
        const spacing = 18.0;
        final itemWidth = (availableWidth - spacing * (columns - 1)) / columns;
        final cards = [
          for (final indexed in collections.indexed)
            SizedBox(
              width: itemWidth,
              child: _LargeCollectionCard(
                collection: indexed.$2,
                taskCount: activeTaskCountFor(indexed.$2),
                todayCount: todayTaskCountFor(indexed.$2),
                muteToTheme: calendarColorPreferences.muteToTheme,
                fallbackIndex: indexed.$1,
                onPressed: () => onCollectionSelected(indexed.$2),
              ),
            ),
          SizedBox(width: itemWidth, child: const _NewListCard()),
        ];

        return Wrap(spacing: spacing, runSpacing: spacing, children: cards);
      },
    );
  }
}

/// Height of a Lists grid card: 170dp at the default text size, growing with the
/// text scale so the title and subtitle are never clipped (the New list card
/// uses the same value, so a row of cards stays level). 40 is the base height of
/// the two text lines, the only part of the card that scales.
double _collectionCardHeight(BuildContext context) {
  const textLinesHeight = 40.0;
  final scaled = MediaQuery.textScalerOf(context).scale(textLinesHeight);
  return 170 + math.max(0.0, scaled - textLinesHeight);
}

class _LargeCollectionCard extends StatelessWidget {
  const _LargeCollectionCard({
    required this.collection,
    required this.taskCount,
    required this.todayCount,
    required this.muteToTheme,
    required this.fallbackIndex,
    required this.onPressed,
  });

  final TaskCollection collection;
  final int taskCount;
  final int todayCount;
  final bool muteToTheme;
  final int fallbackIndex;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final tileColors = tileColorsForCollection(
      colorScheme: colorScheme,
      collection: collection,
      fallbackIndex: fallbackIndex,
      muteToTheme: muteToTheme,
    );
    final accentColor = tileColors.accent;

    return SizedBox(
      key: ValueKey('collection-grid-card-${collection.collectionId}'),
      height: _collectionCardHeight(context),
      child: Material(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(OrlinRadii.md),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _CollectionIconTile(
                      icon: Symbols.list_alt,
                      iconColor: accentColor,
                      tileColor: tileColors.container,
                    ),
                    const Spacer(),
                    Icon(
                      Symbols.more_vert,
                      size: 20,
                      color: colorScheme.onSurfaceVariant,
                      weight: 400,
                      opticalSize: 24,
                    ),
                  ],
                ),
                const Spacer(),
                Text(
                  collection.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  _collectionCardSubtitle(
                    taskCount: taskCount,
                    todayCount: todayCount,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CollectionIconTile extends StatelessWidget {
  const _CollectionIconTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.tileColor,
    this.dimension = 46,
    this.iconSize = 24,
    this.fill = 0,
  });

  final IconData icon;
  final Color iconColor;
  final Color tileColor;
  final double dimension;
  final double iconSize;
  final double fill;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: dimension,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tileColor,
          borderRadius: BorderRadius.circular(OrlinRadii.md),
        ),
        child: Center(
          child: Icon(
            icon,
            color: iconColor,
            size: iconSize,
            fill: fill,
            weight: 400,
            opticalSize: 24,
          ),
        ),
      ),
    );
  }
}

class _NewListCard extends StatelessWidget {
  const _NewListCard();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      key: const ValueKey('new-list-card'),
      height: _collectionCardHeight(context),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(OrlinRadii.md),
          border: Border.all(
            color: colorScheme.outlineVariant,
            style: BorderStyle.solid,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              _showPlainSnackBar(
                context,
                'List creation is not available yet.',
              );
            },
            borderRadius: BorderRadius.circular(OrlinRadii.md),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Symbols.add,
                    size: 28,
                    color: colorScheme.primary,
                    weight: 400,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'New list',
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(color: colorScheme.primary),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NewListRow extends StatelessWidget {
  const _NewListRow();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(OrlinRadii.md),
      child: InkWell(
        onTap: () {
          _showPlainSnackBar(context, 'List creation is not available yet.');
        },
        borderRadius: BorderRadius.circular(OrlinRadii.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              SizedBox.square(
                key: const ValueKey('new-list-leading-tile'),
                dimension: 32,
                child: CustomPaint(
                  painter: _DashedRoundedRectPainter(
                    color: colorScheme.outlineVariant,
                    radius: OrlinRadii.sm,
                  ),
                  child: Center(
                    child: Icon(
                      Symbols.add,
                      size: 18,
                      color: colorScheme.primary,
                      weight: 400,
                      opticalSize: 24,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Text(
                'New list',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: colorScheme.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _collectionCardSubtitle({
  required int taskCount,
  required int todayCount,
}) {
  final taskLabel = '$taskCount task${taskCount == 1 ? '' : 's'}';
  final todayLabel = todayCount > 0 ? ' · $todayCount today' : '';
  return '$taskLabel$todayLabel';
}

class _SmartListsRows extends StatelessWidget {
  const _SmartListsRows({
    required this.tasks,
    required this.dateTimeFormatter,
    required this.selectedSmartListType,
    required this.onSmartListSelected,
    this.isFramed = true,
  });

  final List<Task> tasks;
  final AppDateTimeFormatter dateTimeFormatter;
  final _SmartListType? selectedSmartListType;
  final ValueChanged<_SmartListType> onSmartListSelected;
  final bool isFramed;

  @override
  Widget build(BuildContext context) {
    final activeTasks = tasks
        .where(
          (task) =>
              !task.isCompleted &&
              task.syncStatus != TaskSyncStatus.pendingDelete,
        )
        .toList();
    final overdueCount = _smartListCount(
      activeTasks,
      _SmartListType.overdue,
      dateTimeFormatter,
    );
    final upcomingCount = _smartListCount(
      activeTasks,
      _SmartListType.upcoming,
      dateTimeFormatter,
    );
    final flaggedCount = _smartListCount(
      activeTasks,
      _SmartListType.flagged,
      dateTimeFormatter,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth < 720 ? 1 : 3;
        const spacing = 18.0;
        final rowWidth =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: isFramed ? 12 : 7,
          children: [
            SizedBox(
              width: rowWidth,
              child: _SmartListRow(
                smartListType: _SmartListType.overdue,
                icon: Symbols.error,
                label: 'Overdue',
                count: overdueCount,
                role: _SmartListRole.error,
                isSelected: selectedSmartListType == _SmartListType.overdue,
                isFramed: isFramed,
                onPressed: () => onSmartListSelected(_SmartListType.overdue),
              ),
            ),
            SizedBox(
              width: rowWidth,
              child: _SmartListRow(
                smartListType: _SmartListType.upcoming,
                icon: Symbols.event_upcoming,
                label: 'Upcoming',
                count: upcomingCount,
                role: _SmartListRole.neutral,
                isSelected: selectedSmartListType == _SmartListType.upcoming,
                isFramed: isFramed,
                onPressed: () => onSmartListSelected(_SmartListType.upcoming),
              ),
            ),
            SizedBox(
              width: rowWidth,
              child: _SmartListRow(
                smartListType: _SmartListType.flagged,
                icon: Symbols.flag,
                label: 'Flagged',
                count: flaggedCount,
                role: _SmartListRole.neutral,
                isSelected: selectedSmartListType == _SmartListType.flagged,
                isFramed: isFramed,
                onPressed: () => onSmartListSelected(_SmartListType.flagged),
              ),
            ),
          ],
        );
      },
    );
  }
}

enum _SmartListType { overdue, upcoming, flagged }

int _smartListCount(
  List<Task> tasks,
  _SmartListType smartListType,
  AppDateTimeFormatter dateTimeFormatter,
) {
  return tasks
      .where(
        (task) =>
            !task.isCompleted &&
            _taskBelongsToSmartList(task, smartListType, dateTimeFormatter),
      )
      .length;
}

bool _taskBelongsToSmartList(
  Task task,
  _SmartListType smartListType,
  AppDateTimeFormatter dateTimeFormatter,
) {
  return switch (smartListType) {
    _SmartListType.overdue => _isTaskOverdue(
      dateTimeFormatter,
      task,
      DateTime.now(),
    ),
    _SmartListType.upcoming =>
      task.dueAt != null &&
          dateTimeFormatter.isAfterDisplayDay(
            task.displayDue(dateTimeFormatter)!,
            DateTime.now(),
          ),
    _SmartListType.flagged => task.priority != null && task.priority! > 0,
  };
}

String _smartListTitle(_SmartListType smartListType) {
  return switch (smartListType) {
    _SmartListType.overdue => 'Overdue',
    _SmartListType.upcoming => 'Upcoming',
    _SmartListType.flagged => 'Flagged',
  };
}

String _smartListEmptyMessage(_SmartListType smartListType) {
  return switch (smartListType) {
    _SmartListType.overdue => 'Nothing overdue.',
    _SmartListType.upcoming => 'No upcoming tasks.',
    _SmartListType.flagged => 'No flagged tasks.',
  };
}

enum _SmartListRole { error, neutral }

class _SmartListRow extends StatelessWidget {
  const _SmartListRow({
    required this.smartListType,
    required this.icon,
    required this.label,
    required this.count,
    required this.role,
    required this.isSelected,
    required this.isFramed,
    required this.onPressed,
  });

  final _SmartListType smartListType;
  final IconData icon;
  final String label;
  final int count;
  final _SmartListRole role;
  final bool isSelected;
  final bool isFramed;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final iconColor = switch (role) {
      _SmartListRole.error => colorScheme.error,
      _SmartListRole.neutral =>
        isSelected
            ? colorScheme.onSecondaryContainer
            : colorScheme.onSurfaceVariant,
    };

    return Material(
      key: ValueKey('smart-list-row-${smartListType.name}'),
      color: isSelected
          ? colorScheme.secondaryContainer
          : isFramed
          ? colorScheme.surfaceContainer
          : Colors.transparent,
      borderRadius: BorderRadius.circular(OrlinRadii.md),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
        overlayColor: _stateLayer(colorScheme.onSurface),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isFramed ? 20 : 10,
            vertical: 10,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox.square(
                dimension: 32,
                child: Center(
                  child: Icon(
                    icon,
                    size: 24,
                    color: iconColor,
                    fill: isSelected ? 1 : 0,
                    weight: 400,
                    opticalSize: 24,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: isSelected
                        ? colorScheme.onSecondaryContainer
                        : colorScheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 44,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    '$count',
                    textAlign: TextAlign.right,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: isSelected
                          ? colorScheme.onSecondaryContainer
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard({
    required this.collection,
    required this.taskCount,
    required this.isSelected,
    required this.muteToTheme,
    required this.fallbackIndex,
    required this.onPressed,
  });

  final TaskCollection collection;
  final int taskCount;
  final bool isSelected;
  final bool muteToTheme;
  final int fallbackIndex;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final tileColors = tileColorsForCollection(
      colorScheme: colorScheme,
      collection: collection,
      fallbackIndex: fallbackIndex,
      muteToTheme: muteToTheme,
    );
    final accentColor = tileColors.accent;
    final cardColor = isSelected
        ? colorScheme.secondaryContainer
        : Colors.transparent;

    return Material(
      key: ValueKey('collection-row-card-${collection.collectionId}'),
      color: cardColor,
      borderRadius: BorderRadius.circular(OrlinRadii.md),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
        overlayColor: _stateLayer(colorScheme.onSurface),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              _CollectionIconTile(
                key: ValueKey(
                  'collection-row-leading-tile-${collection.collectionId}',
                ),
                icon: Symbols.list_alt,
                iconColor: accentColor,
                tileColor: tileColors.container,
                dimension: 32,
                iconSize: 18,
                fill: isSelected ? 1 : 0,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      collection.displayName,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: isSelected
                            ? colorScheme.onSecondaryContainer
                            : colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _ListCountPill(
                key: ValueKey(
                  'collection-active-count-${collection.collectionId}',
                ),
                count: taskCount,
                isSelected: isSelected,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListCountPill extends StatelessWidget {
  const _ListCountPill({
    super.key,
    required this.count,
    required this.isSelected,
  });

  final int count;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: 44,
      child: Text(
        '$count',
        textAlign: TextAlign.right,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: isSelected
              ? colorScheme.onSecondaryContainer
              : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

Color _collectionAccentColorForCollection({
  required ColorScheme colorScheme,
  required TaskCollection collection,
  required int fallbackIndex,
  required bool muteToTheme,
}) {
  return tileColorsForCollection(
    colorScheme: colorScheme,
    collection: collection,
    fallbackIndex: fallbackIndex,
    muteToTheme: muteToTheme,
  ).accent;
}

class _SettingsHome extends ConsumerWidget {
  const _SettingsHome({
    required this.accounts,
    required this.collections,
    required this.hiddenCollections,
    required this.tasks,
    required this.selectedSection,
    required this.hasDetailPane,
    required this.isSectionOpen,
    required this.dateTimeFormatter,
    required this.onSectionSelected,
    required this.onSectionBack,
    required this.onAddAccount,
    required this.onAccountEnabledChanged,
    required this.onRenameAccount,
    required this.onReconnectAccount,
    required this.onRemoveAccount,
    required this.onListUnhidden,
    required this.accountSyncStatuses,
    required this.syncState,
    required this.syncPreferences,
  });

  final List<CalDavAccount> accounts;
  final List<TaskCollection> collections;
  final List<TaskCollection> hiddenCollections;
  final List<Task> tasks;
  final _SettingsSection selectedSection;
  final bool hasDetailPane;
  final bool isSectionOpen;
  final AppDateTimeFormatter dateTimeFormatter;
  final ValueChanged<_SettingsSection> onSectionSelected;
  final VoidCallback onSectionBack;
  final VoidCallback onAddAccount;
  final void Function(CalDavAccount account, bool isEnabled)
  onAccountEnabledChanged;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String displayName,
  })
  onRenameAccount;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String password,
  })
  onReconnectAccount;
  final Future<Result<void>> Function(CalDavAccount account) onRemoveAccount;
  final ValueChanged<String> onListUnhidden;
  final Map<String, _AccountSyncStatus> accountSyncStatuses;
  final SyncState syncState;
  final SyncPreferences syncPreferences;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final themeMode =
        ref.watch(themeModeControllerProvider).value ?? ThemeMode.system;
    final themeController = ref.read(themeModeControllerProvider.notifier);
    final dateTimePreferences =
        ref.watch(dateTimePreferencesControllerProvider).value ??
        const AppDateTimePreferences();
    final dateTimeController = ref.read(
      dateTimePreferencesControllerProvider.notifier,
    );
    final calendarColorPreferences =
        ref.watch(calendarColorPreferencesControllerProvider).value ??
        const CalendarColorPreferences();
    final calendarColorController = ref.read(
      calendarColorPreferencesControllerProvider.notifier,
    );
    final taskCreationPreferences =
        ref.watch(taskCreationPreferencesControllerProvider).value ??
        const TaskCreationPreferences();
    final taskCreationController = ref.read(
      taskCreationPreferencesControllerProvider.notifier,
    );
    final selectedContent = switch (selectedSection) {
      _SettingsSection.accounts => _AccountsSettingsContent(
        accounts: accounts,
        collections: collections,
        hiddenCollections: hiddenCollections,
        tasks: tasks,
        dateTimeFormatter: dateTimeFormatter,
        onAddAccount: onAddAccount,
        onAccountEnabledChanged: onAccountEnabledChanged,
        onRenameAccount: onRenameAccount,
        onReconnectAccount: onReconnectAccount,
        onRemoveAccount: onRemoveAccount,
        onListUnhidden: onListUnhidden,
        accountSyncStatuses: accountSyncStatuses,
        syncState: syncState,
        syncPreferences: syncPreferences,
        showAddAccountButton: !hasDetailPane,
        muteListColorsToTheme: calendarColorPreferences.muteToTheme,
      ),
      _SettingsSection.notifications => _NotificationsSettingsContent(
        tasks: tasks,
      ),
      _SettingsSection.appearance => _AppearanceSettingsContent(
        themeMode: themeMode,
        onThemeModeChanged: themeController.setThemeMode,
        dateTimePreferences: dateTimePreferences,
        onTimeZoneChanged: dateTimeController.setTimeZone,
        onTimeFormatChanged: dateTimeController.setTimeFormat,
        calendarColorPreferences: calendarColorPreferences,
        onMuteListColorsToThemeChanged: calendarColorController.setMuteToTheme,
      ),
      _SettingsSection.tasks => _TasksSettingsContent(
        collections: collections,
        preferences: taskCreationPreferences,
        dateTimeFormatter: dateTimeFormatter,
        onDefaultCollectionChanged:
            taskCreationController.setDefaultCollectionId,
        onQuickSetTimesChanged: taskCreationController.setQuickSetTimes,
      ),
      _SettingsSection.about => const _AboutSettingsContent(),
    };
    final selectedTitle = switch (selectedSection) {
      _SettingsSection.accounts => 'Accounts',
      _SettingsSection.appearance => 'Appearance',
      _SettingsSection.tasks => 'Tasks',
      _SettingsSection.notifications => 'Notifications',
      _SettingsSection.about => 'About',
    };
    final selectedSupportingText = switch (selectedSection) {
      _SettingsSection.accounts => 'Connect CalDAV servers to sync your tasks.',
      _SettingsSection.appearance => 'Theme, date and time, and list colours.',
      _SettingsSection.tasks => 'Defaults for how new tasks are created.',
      _SettingsSection.notifications => 'Task reminders on this device.',
      _SettingsSection.about => 'App details and diagnostic logs.',
    };
    // Kept short enough for one line on a phone; a larger text size wraps
    // to a second line rather than cutting the sentence off.
    final selectedSupporting = Text(
      selectedSupportingText,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: colorScheme.onSurfaceVariant),
    );
    final selectedTitleText = Text(
      selectedTitle,
      style: Theme.of(context).textTheme.headlineMedium,
    );
    // A phone's top app bar holds icon actions only, so there Add account is
    // a button in the page, after the accounts (_AccountsSettingsContent).
    final selectedTrailingActions =
        hasDetailPane && selectedSection == _SettingsSection.accounts
        ? [
            FilledButton.icon(
              onPressed: onAddAccount,
              icon: const Icon(Symbols.add),
              label: const Text('Add account'),
            ),
          ]
        : const <Widget>[];
    final selectedPage = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PageHeader(
          title: selectedTitleText,
          supporting: selectedSupporting,
          trailingActions: selectedTrailingActions,
        ),
        const SizedBox(height: 28),
        selectedContent,
      ],
    );

    if (!hasDetailPane) {
      if (!isSectionOpen) {
        return ListView(
          key: const ValueKey('settings-section-index'),
          padding: EdgeInsets.fromLTRB(
            kAppHorizontalContentMargin,
            0,
            kAppHorizontalContentMargin,
            _pageBottomPadding(context),
          ),
          children: [
            _PageHeader(
              title: Text(
                'Settings',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
            const SizedBox(height: 18),
            _SettingsNavItem(
              key: const ValueKey('settings-nav-accounts'),
              icon: Symbols.account_circle,
              label: 'Accounts',
              isSelected: false,
              onPressed: () => onSectionSelected(_SettingsSection.accounts),
            ),
            const SizedBox(height: 7),
            _SettingsNavItem(
              key: const ValueKey('settings-nav-appearance'),
              icon: Symbols.palette,
              label: 'Appearance',
              isSelected: false,
              onPressed: () => onSectionSelected(_SettingsSection.appearance),
            ),
            const SizedBox(height: 7),
            _SettingsNavItem(
              key: const ValueKey('settings-nav-tasks'),
              icon: Symbols.checklist,
              label: 'Tasks',
              isSelected: false,
              onPressed: () => onSectionSelected(_SettingsSection.tasks),
            ),
            const SizedBox(height: 7),
            _SettingsNavItem(
              key: const ValueKey('settings-nav-notifications'),
              icon: Symbols.notifications,
              label: 'Notifications',
              isSelected: false,
              onPressed: () =>
                  onSectionSelected(_SettingsSection.notifications),
            ),
            const SizedBox(height: 7),
            _SettingsNavItem(
              key: const ValueKey('settings-nav-about'),
              icon: Symbols.info,
              label: 'About',
              isSelected: false,
              onPressed: () => onSectionSelected(_SettingsSection.about),
            ),
          ],
        );
      }

      return _CollapsingTopAppBarPage(
        appBarKey: const ValueKey('settings-section-app-bar'),
        collapsedTitleKey: const ValueKey('settings-section-collapsed-title'),
        title: selectedTitle,
        leading: IconButton(
          key: const ValueKey('settings-section-back'),
          tooltip: 'Back to settings',
          onPressed: onSectionBack,
          icon: const Icon(Symbols.arrow_back),
        ),
        trailingActions: selectedTrailingActions,
        body: Align(
          alignment: Alignment.topLeft,
          child: SingleChildScrollView(
            key: const ValueKey('settings-section-page'),
            padding: EdgeInsets.fromLTRB(
              kAppHorizontalContentMargin,
              0,
              kAppHorizontalContentMargin,
              _pageBottomPadding(context),
            ),
            child: ContentWidthConstraint(
              contentKey: const ValueKey('settings-detail-content'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _PageHeader(
                    part: _PageHeaderPart.titleBlock,
                    title: selectedTitleText,
                    supporting: selectedSupporting,
                  ),
                  const SizedBox(height: 28),
                  selectedContent,
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: _desktopSettingsListPaneWidth,
          child: DecoratedBox(
            key: const ValueKey('settings-list-pane'),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              border: Border(
                right: BorderSide(color: colorScheme.outlineVariant),
              ),
            ),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                28,
                0,
                kAppHorizontalContentMargin,
                32,
              ),
              children: [
                _PageHeader(
                  title: Text(
                    'Settings',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(height: 26),
                _SettingsNavItem(
                  key: const ValueKey('settings-nav-accounts'),
                  icon: Symbols.account_circle,
                  label: 'Accounts',
                  isSelected: selectedSection == _SettingsSection.accounts,
                  onPressed: () => onSectionSelected(_SettingsSection.accounts),
                ),
                const SizedBox(height: 7),
                _SettingsNavItem(
                  key: const ValueKey('settings-nav-appearance'),
                  icon: Symbols.palette,
                  label: 'Appearance',
                  isSelected: selectedSection == _SettingsSection.appearance,
                  onPressed: () =>
                      onSectionSelected(_SettingsSection.appearance),
                ),
                const SizedBox(height: 7),
                _SettingsNavItem(
                  key: const ValueKey('settings-nav-tasks'),
                  icon: Symbols.checklist,
                  label: 'Tasks',
                  isSelected: selectedSection == _SettingsSection.tasks,
                  onPressed: () => onSectionSelected(_SettingsSection.tasks),
                ),
                const SizedBox(height: 7),
                _SettingsNavItem(
                  key: const ValueKey('settings-nav-notifications'),
                  icon: Symbols.notifications,
                  label: 'Notifications',
                  isSelected: selectedSection == _SettingsSection.notifications,
                  onPressed: () =>
                      onSectionSelected(_SettingsSection.notifications),
                ),
                const SizedBox(height: 7),
                _SettingsNavItem(
                  key: const ValueKey('settings-nav-about'),
                  icon: Symbols.info,
                  label: 'About',
                  isSelected: selectedSection == _SettingsSection.about,
                  onPressed: () => onSectionSelected(_SettingsSection.about),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ColoredBox(
            color: colorScheme.surface,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                kAppHorizontalContentMargin,
                0,
                kAppHorizontalContentMargin,
                42,
              ),
              child: ContentWidthConstraint(
                contentKey: const ValueKey('settings-detail-content'),
                child: selectedPage,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AccountsSettingsContent extends ConsumerStatefulWidget {
  const _AccountsSettingsContent({
    required this.accounts,
    required this.collections,
    required this.hiddenCollections,
    required this.tasks,
    required this.dateTimeFormatter,
    required this.onAddAccount,
    required this.onAccountEnabledChanged,
    required this.onRenameAccount,
    required this.onReconnectAccount,
    required this.onRemoveAccount,
    required this.onListUnhidden,
    required this.accountSyncStatuses,
    required this.syncState,
    required this.syncPreferences,
    required this.muteListColorsToTheme,
    this.showAddAccountButton = false,
  });

  final List<CalDavAccount> accounts;
  final List<TaskCollection> collections;
  final List<TaskCollection> hiddenCollections;
  final List<Task> tasks;
  final AppDateTimeFormatter dateTimeFormatter;
  final VoidCallback onAddAccount;
  final void Function(CalDavAccount account, bool isEnabled)
  onAccountEnabledChanged;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String displayName,
  })
  onRenameAccount;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String password,
  })
  onReconnectAccount;
  final Future<Result<void>> Function(CalDavAccount account) onRemoveAccount;
  final ValueChanged<String> onListUnhidden;
  final Map<String, _AccountSyncStatus> accountSyncStatuses;
  final SyncState syncState;
  final SyncPreferences syncPreferences;
  final bool muteListColorsToTheme;

  /// Compact windows: Add account sits in the page rather than the header.
  final bool showAddAccountButton;

  @override
  ConsumerState<_AccountsSettingsContent> createState() =>
      _AccountsSettingsContentState();
}

class _AccountsSettingsContentState
    extends ConsumerState<_AccountsSettingsContent> {
  String? _expandedAccountId;
  int _lastAccountCount = 0;

  @override
  void didUpdateWidget(covariant _AccountsSettingsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncExpandedAccount();
  }

  @override
  Widget build(BuildContext context) {
    _syncExpandedAccount();
    final colorScheme = Theme.of(context).colorScheme;
    final syncController = ref.read(syncPreferencesControllerProvider.notifier);
    final accounts = widget.accounts;
    final useAccordion = accounts.length > 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (accounts.isEmpty)
          _SettingsPanel(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SettingsSymbolBlock(
                  symbol: Symbols.add_link,
                  backgroundColor: colorScheme.tertiaryContainer,
                  foregroundColor: colorScheme.onTertiaryContainer,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    'Add a CalDAV account to sync task lists on this device.',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          )
        else ...[
          // The page is about accounts, so they come first; how often they
          // refresh is a setting about them.
          for (final account in accounts) ...[
            _AccountSettingsCard(
              account: account,
              isExpanded:
                  !useAccordion || _expandedAccountId == account.accountId,
              showExpansionControl: useAccordion,
              collectionCount: _collectionsFor(account).length,
              hiddenCollections: widget.hiddenCollections
                  .where(
                    (collection) => collection.accountId == account.accountId,
                  )
                  .toList(growable: false),
              taskCount: _tasksFor(account).length,
              lastSyncedAt: _latestSyncedAt(account),
              dateTimeFormatter: widget.dateTimeFormatter,
              syncStatus: widget.accountSyncStatuses[account.accountId],
              syncState: widget.syncState,
              muteListColorsToTheme: widget.muteListColorsToTheme,
              onExpansionChanged: useAccordion
                  ? (isExpanded) {
                      setState(() {
                        _expandedAccountId = isExpanded
                            ? account.accountId
                            : null;
                      });
                    }
                  : null,
              onEnabledChanged: (isEnabled) {
                widget.onAccountEnabledChanged(account, isEnabled);
              },
              onRename: widget.onRenameAccount,
              onReconnect: widget.onReconnectAccount,
              onRemove: widget.onRemoveAccount,
              onListUnhidden: widget.onListUnhidden,
            ),
            const SizedBox(height: 16),
          ],
        ],
        if (widget.showAddAccountButton) ...[
          if (accounts.isEmpty) const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: accounts.isEmpty
                ? FilledButton.icon(
                    key: const ValueKey('accounts-add-account'),
                    onPressed: widget.onAddAccount,
                    icon: const Icon(Symbols.add),
                    label: const Text('Add account'),
                  )
                : FilledButton.tonalIcon(
                    key: const ValueKey('accounts-add-account'),
                    onPressed: widget.onAddAccount,
                    icon: const Icon(Symbols.add),
                    label: const Text('Add account'),
                  ),
          ),
          if (accounts.isNotEmpty) const SizedBox(height: 24),
        ],
        if (accounts.isNotEmpty)
          _SyncRefreshSettingsPanel(
            refreshInterval: widget.syncPreferences.refreshInterval,
            onRefreshIntervalChanged: syncController.setRefreshInterval,
          ),
      ],
    );
  }

  List<TaskCollection> _collectionsFor(CalDavAccount account) {
    return widget.collections
        .where((collection) => collection.accountId == account.accountId)
        .toList(growable: false);
  }

  List<Task> _tasksFor(CalDavAccount account) {
    return widget.tasks
        .where((task) => task.accountId == account.accountId)
        .toList(growable: false);
  }

  DateTime? _latestSyncedAt(CalDavAccount account) {
    final candidates = <DateTime>[
      for (final collection in _collectionsFor(account))
        if (collection.lastSyncedAt != null) collection.lastSyncedAt!,
      for (final task in _tasksFor(account))
        if (task.lastSyncedAt != null) task.lastSyncedAt!,
    ];

    DateTime? latest;
    for (final candidate in candidates) {
      if (latest == null || candidate.isAfter(latest)) {
        latest = candidate;
      }
    }
    return latest;
  }

  void _syncExpandedAccount() {
    final accounts = widget.accounts;
    if (accounts.length != _lastAccountCount) {
      _lastAccountCount = accounts.length;
      _expandedAccountId = null;
    }
    if (accounts.length < 2) {
      _expandedAccountId = null;
      return;
    }
    final accountIds = {for (final account in accounts) account.accountId};
    if (_expandedAccountId != null &&
        !accountIds.contains(_expandedAccountId)) {
      _expandedAccountId = null;
    }
  }
}

class _AddAccountDialog extends StatelessWidget {
  const _AddAccountDialog();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(OrlinRadii.xl),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: const _AddAccountContent(),
      ),
    );
  }
}

class _AddAccountSheet extends StatelessWidget {
  const _AddAccountSheet();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        left: 12,
        right: 12,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 12,
      ),
      child: Material(
        color: colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.xl),
        ),
        clipBehavior: Clip.antiAlias,
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SheetDragHandle(),
            Flexible(child: _AddAccountContent()),
          ],
        ),
      ),
    );
  }
}

/// The M3 bottom-sheet drag handle: a 32 x 4 pill at 40% `onSurfaceVariant`.
/// Decorative — dismissal stays on the scrim, Esc, Cancel and drag.
class _SheetDragHandle extends StatelessWidget {
  const _SheetDragHandle();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Padding(
        key: const ValueKey('sheet-drag-handle'),
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(2),
            ),
            child: const SizedBox(width: 32, height: 4),
          ),
        ),
      ),
    );
  }
}

class _AddAccountContent extends ConsumerStatefulWidget {
  const _AddAccountContent();

  @override
  ConsumerState<_AddAccountContent> createState() => _AddAccountContentState();
}

class _AddAccountContentState extends ConsumerState<_AddAccountContent> {
  late final TextEditingController _serverUrlController;
  late final TextEditingController _usernameController;
  late final TextEditingController _displayNameController;
  final _passwordController = TextEditingController();
  final _serverFocusNode = FocusNode();
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    final state = ref.read(accountSetupControllerProvider);
    _serverUrlController = TextEditingController(
      text: state.serverUrl.isEmpty ? 'https://' : state.serverUrl,
    );
    _usernameController = TextEditingController(text: state.username);
    _displayNameController = TextEditingController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _serverFocusNode.requestFocus();
      _serverUrlController.selection = TextSelection.collapsed(
        offset: _serverUrlController.text.length,
      );
      ref.read(accountSetupControllerProvider.notifier).displayNameChanged('');
      ref
          .read(accountSetupControllerProvider.notifier)
          .serverUrlChanged(_serverUrlController.text);
    });
  }

  @override
  void dispose() {
    _serverUrlController.dispose();
    _usernameController.dispose();
    _displayNameController.dispose();
    _passwordController.dispose();
    _serverFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountSetupControllerProvider);
    final controller = ref.read(accountSetupControllerProvider.notifier);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isSubmitting = state.isSubmitting;
    final canSubmit = _canSubmit(state) && !isSubmitting;
    final errorMessage = state.errorMessage;

    ref.listen(accountSetupControllerProvider, (previous, next) {
      if (previous?.status != AccountSetupStatus.connected &&
          next.status == AccountSetupStatus.connected &&
          mounted) {
        Navigator.of(context).pop(true);
      }
    });

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Symbols.add_link,
                color: colorScheme.primary,
                weight: 400,
                opticalSize: 24,
              ),
              const SizedBox(width: 12),
              Expanded(child: Text('Add account', style: textTheme.titleLarge)),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Text(
              'Connect a CalDAV server to sync your tasks and lists. Everything '
              'is stored locally on this device.',
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _serverUrlController,
            focusNode: _serverFocusNode,
            enabled: !isSubmitting,
            autocorrect: false,
            autofillHints: const [AutofillHints.url],
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            decoration: _modalFieldDecoration(
              context,
              labelText: 'Server URL',
              errorText: _serverError(errorMessage),
            ),
            onChanged: controller.serverUrlChanged,
            onSubmitted: (_) => FocusScope.of(context).nextFocus(),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _usernameController,
            enabled: !isSubmitting,
            autocorrect: false,
            autofillHints: const [AutofillHints.username],
            textInputAction: TextInputAction.next,
            decoration: _modalFieldDecoration(
              context,
              labelText: 'Email or username',
            ),
            onChanged: controller.usernameChanged,
            onSubmitted: (_) => FocusScope.of(context).nextFocus(),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _passwordController,
            enabled: !isSubmitting,
            autocorrect: false,
            autofillHints: const [AutofillHints.password],
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.next,
            decoration: _modalFieldDecoration(
              context,
              labelText: 'Password',
              helperText:
                  'Use an app-specific password if your provider requires one.',
              errorText: _passwordError(errorMessage),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_passwordError(errorMessage) != null)
                    Icon(
                      Symbols.error,
                      color: colorScheme.error,
                      weight: 400,
                      opticalSize: 24,
                    ),
                  IconButton(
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
                    onPressed: isSubmitting
                        ? null
                        : () {
                            setState(() {
                              _obscurePassword = !_obscurePassword;
                            });
                          },
                  ),
                ],
              ),
            ),
            onSubmitted: (_) => FocusScope.of(context).nextFocus(),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _displayNameController,
            enabled: !isSubmitting,
            autocorrect: false,
            autofillHints: const [AutofillHints.name],
            textInputAction: TextInputAction.done,
            decoration: _modalFieldDecoration(
              context,
              labelText: 'Display name (optional)',
              hintText: _serverHostHint(state.serverUrl),
            ),
            onChanged: controller.displayNameChanged,
            onSubmitted: (_) {
              if (canSubmit) {
                _submit(controller);
              }
            },
          ),
          if (isSubmitting || _nonFieldError(errorMessage) != null) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                Icon(
                  isSubmitting ? Symbols.sync : Symbols.error,
                  size: 18,
                  color: isSubmitting ? colorScheme.primary : colorScheme.error,
                  weight: 400,
                  opticalSize: 24,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isSubmitting
                        ? 'Verifying connection…'
                        : _nonFieldError(errorMessage)!,
                    style: textTheme.bodyMedium?.copyWith(
                      color: isSubmitting
                          ? colorScheme.onSurfaceVariant
                          : colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 32),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: canSubmit ? () => _submit(controller) : null,
                icon: isSubmitting
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colorScheme.onPrimary,
                        ),
                      )
                    : Icon(
                        errorMessage == null ? Symbols.link : Symbols.refresh,
                      ),
                label: Text(
                  isSubmitting
                      ? 'Connecting…'
                      : errorMessage == null
                      ? 'Connect'
                      : 'Try again',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  bool _canSubmit(AccountSetupState state) {
    final serverUrl = _serverUrlController.text.trim();
    final normalized = _normalizeServerInput(serverUrl);
    final parsed = Uri.tryParse(normalized);
    final hasEnteredServer =
        normalized.isNotEmpty && normalized.toLowerCase() != 'https://';
    return parsed != null &&
        hasEnteredServer &&
        parsed.hasScheme &&
        parsed.host.isNotEmpty &&
        _usernameController.text.trim().isNotEmpty &&
        _passwordController.text.trim().isNotEmpty;
  }

  Future<void> _submit(AccountSetupController controller) async {
    controller.serverUrlChanged(
      _normalizeServerInput(_serverUrlController.text),
    );
    controller.usernameChanged(_usernameController.text);
    controller.displayNameChanged(_displayNameController.text);
    await controller.submit(password: _passwordController.text);
  }

  InputDecoration _modalFieldDecoration(
    BuildContext context, {
    required String labelText,
    String? hintText,
    String? helperText,
    String? errorText,
    Widget? suffixIcon,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return InputDecoration(
      labelText: labelText,
      hintText: hintText,
      helperText: helperText,
      errorText: errorText,
      suffixIcon:
          suffixIcon ??
          (errorText == null
              ? null
              : Icon(
                  Symbols.error,
                  color: colorScheme.error,
                  weight: 400,
                  opticalSize: 24,
                )),
      filled: true,
      fillColor: colorScheme.surfaceContainerHighest,
    );
  }

  String _normalizeServerInput(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty ||
        RegExp(r'^[a-zA-Z][a-zA-Z0-9+\-.]*://').hasMatch(trimmed)) {
      return trimmed;
    }
    return 'https://$trimmed';
  }

  String _serverHostHint(String value) {
    final parsed = Uri.tryParse(_normalizeServerInput(value));
    final host = parsed?.host;
    return host == null || host.isEmpty ? 'Server host' : host;
  }

  String? _serverError(String? errorMessage) {
    if (errorMessage == null) {
      return null;
    }
    final lower = errorMessage.toLowerCase();
    if (lower.contains('task lists')) {
      return null;
    }
    if (lower.contains('server') ||
        lower.contains('url') ||
        lower.contains('https') ||
        lower.contains('reach')) {
      return errorMessage;
    }
    return null;
  }

  String? _passwordError(String? errorMessage) {
    if (errorMessage == null) {
      return null;
    }
    final lower = errorMessage.toLowerCase();
    if (lower.contains('password') ||
        lower.contains('sign in') ||
        lower.contains('sign-in')) {
      return errorMessage;
    }
    return null;
  }

  String? _nonFieldError(String? errorMessage) {
    if (errorMessage == null ||
        _serverError(errorMessage) != null ||
        _passwordError(errorMessage) != null) {
      return null;
    }
    return errorMessage;
  }
}

class _SyncRefreshSettingsPanel extends StatelessWidget {
  const _SyncRefreshSettingsPanel({
    required this.refreshInterval,
    required this.onRefreshIntervalChanged,
  });

  final AppRefreshInterval refreshInterval;
  final ValueChanged<AppRefreshInterval> onRefreshIntervalChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _SettingsPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: 32,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Icon(
                    Symbols.sync,
                    color: colorScheme.primary,
                    weight: 400,
                    opticalSize: 24,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Periodic refresh', style: textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(
                      'Refresh enabled accounts at the selected interval '
                      'while the app is open.',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _SegmentsOrMenu<AppRefreshInterval>(
            segmentsKey: const ValueKey('periodic-refresh-segments'),
            menuKey: const ValueKey('periodic-refresh-menu'),
            menuLabel: 'Refresh every',
            values: AppRefreshInterval.values,
            labelOf: (interval) => interval.label,
            selected: refreshInterval,
            onChanged: onRefreshIntervalChanged,
          ),
        ],
      ),
    );
  }
}

/// A single choice drawn as a segmented button where every segment's label
/// fits on one line, and as a menu field where it doesn't (phones, larger
/// text sizes). Labels are never shrunk or wrapped: a `FittedBox` shrinks only
/// the selected label (its check takes the room) and also defeats the system
/// text size, and a wrapped label turns "At due time" into a three-line
/// column (DESIGN.md §settings — segmented buttons).
class _SegmentsOrMenu<T> extends StatelessWidget {
  const _SegmentsOrMenu({
    required this.segmentsKey,
    required this.menuKey,
    required this.menuLabel,
    required this.values,
    required this.labelOf,
    required this.selected,
    required this.onChanged,
  });

  final Key segmentsKey;
  final Key menuKey;
  final String menuLabel;
  final List<T> values;
  final String Function(T value) labelOf;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < _segmentsNaturalWidth(context)) {
          return DropdownButtonFormField<T>(
            key: menuKey,
            initialValue: selected,
            isExpanded: true,
            decoration: InputDecoration(filled: true, labelText: menuLabel),
            items: [
              for (final value in values)
                DropdownMenuItem(
                  value: value,
                  child: Text(labelOf(value), overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) {
              if (value != null) {
                onChanged(value);
              }
            },
          );
        }
        return Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<T>(
            key: segmentsKey,
            segments: [
              for (final value in values)
                ButtonSegment(
                  value: value,
                  label: Text(labelOf(value), maxLines: 1, softWrap: false),
                ),
            ],
            selected: {selected},
            onSelectionChanged: (selection) => onChanged(selection.single),
          ),
        );
      },
    );
  }

  /// Segments are equal width, so the natural width is the widest label
  /// (measured in the real font at the current text scale) plus each
  /// segment's fixed chrome, times the segment count.
  double _segmentsNaturalWidth(BuildContext context) {
    // 12dp padding each side, the 18dp selected check and its 8dp gap, and
    // the 1dp divider, with a few dp of slack for rounding.
    const segmentChrome = 56.0;
    final style = Theme.of(context).textTheme.labelLarge;
    final textScaler = MediaQuery.textScalerOf(context);
    var widestLabel = 0.0;
    for (final value in values) {
      final painter = TextPainter(
        text: TextSpan(text: labelOf(value), style: style),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      widestLabel = math.max(widestLabel, painter.width);
      painter.dispose();
    }
    return values.length * (widestLabel + segmentChrome);
  }
}

class _SettingsSymbolBlock extends StatelessWidget {
  const _SettingsSymbolBlock({
    required this.symbol,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData symbol;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
      ),
      child: SizedBox.square(
        dimension: 48,
        child: Icon(
          symbol,
          color: foregroundColor,
          weight: 400,
          opticalSize: 24,
        ),
      ),
    );
  }
}

/// Where a floating snackbar sits: inside the content area (clear of the 80dp
/// rail at Expanded+), 16 from the edges and 16 above the bottom, at most 480
/// wide — never edge-to-edge (DESIGN.md §snackbar). [regionWidth] is the width
/// of the region (excluding the rail) it should stay within.
EdgeInsets _snackBarMargin(BuildContext context, {double? regionWidth}) {
  final width = MediaQuery.sizeOf(context).width;
  const horizontalInset = 16.0;
  const bottomInset = 16.0;
  const maxWidth = 480.0;
  final hasDetailPane = _hasDetailPaneForWidth(width);
  final left = hasDetailPane
      ? _desktopNavigationRailWidth + horizontalInset
      : horizontalInset;
  final region =
      regionWidth ??
      (hasDetailPane ? width - _desktopNavigationRailWidth : width);
  final availableWidth = math.max(0.0, region - (horizontalInset * 2));
  final snackBarWidth = math.min(maxWidth, availableWidth);
  final right = math.max(horizontalInset, width - left - snackBarWidth);
  return EdgeInsets.fromLTRB(left, 0, right, bottomInset);
}

/// A plain, text-only floating snackbar placed by [_snackBarMargin]. Colours,
/// shape and text style come from the theme's `SnackBarThemeData`.
void _showPlainSnackBar(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      margin: _snackBarMargin(context),
      content: Text(message),
    ),
  );
}

/// The destructive confirm from DESIGN.md §destructive confirm dialog: a
/// centred `error` `delete` hero, the question as the title, a body that states
/// the consequence, then a centred Cancel and a filled `error` confirm that
/// restates the verb. Dismissing (scrim, Esc) is Cancel; confirm is never the
/// focused default.
Future<bool> _showDestructiveConfirm(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final colorScheme = Theme.of(context).colorScheme;
      return AlertDialog(
        scrollable: true,
        icon: Center(
          child: Icon(
            Symbols.delete,
            color: colorScheme.error,
            weight: 400,
            opticalSize: 24,
          ),
        ),
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Text(
            body,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actionsOverflowAlignment: OverflowBarAlignment.center,
        actionsOverflowButtonSpacing: 12,
        buttonPadding: const EdgeInsets.symmetric(horizontal: 6),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colorScheme.error,
              foregroundColor: colorScheme.onError,
            ),
            autofocus: false,
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

void _showSettingsSavedSnackBar(BuildContext context) {
  final colorScheme = Theme.of(context).colorScheme;
  final width = MediaQuery.sizeOf(context).width;
  final margin = _snackBarMargin(
    context,
    regionWidth: _hasDetailPaneForWidth(width)
        ? _desktopSettingsListPaneWidth
        : width,
  );
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        key: const ValueKey('settings-saved-snackbar'),
        duration: OrlinMotion.snackbar,
        persist: false,
        behavior: SnackBarBehavior.floating,
        margin: margin,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.xs),
        ),
        backgroundColor: colorScheme.inverseSurface,
        content: Text(
          'Saved.',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: colorScheme.onInverseSurface),
        ),
      ),
    );
}

class _TasksSettingsContent extends StatefulWidget {
  const _TasksSettingsContent({
    required this.collections,
    required this.preferences,
    required this.dateTimeFormatter,
    required this.onDefaultCollectionChanged,
    required this.onQuickSetTimesChanged,
  });

  final List<TaskCollection> collections;
  final TaskCreationPreferences preferences;
  final AppDateTimeFormatter dateTimeFormatter;
  final Future<void> Function(String? collectionId) onDefaultCollectionChanged;
  final Future<bool> Function({
    required TimeOfDay morning,
    required TimeOfDay afternoon,
    required TimeOfDay evening,
  })
  onQuickSetTimesChanged;

  @override
  State<_TasksSettingsContent> createState() => _TasksSettingsContentState();
}

class _TasksSettingsContentState extends State<_TasksSettingsContent> {
  late TimeOfDay _morning;
  late TimeOfDay _afternoon;
  late TimeOfDay _evening;
  String? _errorText;
  var _isSavingDefault = false;

  @override
  void initState() {
    super.initState();
    _resetDraft();
  }

  @override
  void didUpdateWidget(covariant _TasksSettingsContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferences != widget.preferences) {
      _resetDraft();
    }
  }

  void _resetDraft() {
    _morning = widget.preferences.morningTime;
    _afternoon = widget.preferences.afternoonTime;
    _evening = widget.preferences.eveningTime;
    // Stored times from an older build or another device can be out of
    // range; show that straight away rather than waiting for an edit.
    _errorText = _quickSetDraftIsValid ? null : _quickSetValidationMessage();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final availableIds = widget.collections
        .map((collection) => collection.collectionId)
        .toSet();
    final selectedDefault =
        availableIds.contains(widget.preferences.defaultCollectionId)
        ? widget.preferences.defaultCollectionId
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _SettingsPanelHeading(
                icon: Symbols.checklist,
                title: 'Default list',
                subtitle: "Where new tasks go when you're not viewing a single list.",
              ),
              const SizedBox(height: 20),
              DropdownButtonFormField<String?>(
                key: const ValueKey('tasks-default-list-field'),
                initialValue: selectedDefault,
                isExpanded: true,
                decoration: const InputDecoration(filled: true),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text(
                      'Last used (no default)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  for (final collection in widget.collections)
                    DropdownMenuItem<String?>(
                      value: collection.collectionId,
                      child: Text(
                        collection.displayName,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _isSavingDefault ? null : _saveDefaultCollection,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _SettingsPanelHeading(
                icon: Symbols.schedule,
                title: 'Quick-set times',
                subtitle: 'Shortcut times shown in the Schedule dialog.',
              ),
              const SizedBox(height: 20),
              _TaskQuickSetRow(
                key: const ValueKey('tasks-quick-set-morning'),
                icon: Symbols.wb_twilight,
                label: 'Morning',
                value: _morning,
                formattedValue: _formatTime(_morning),
                hasError: _errorText != null && _morning.hour >= 12,
                onChanged: (value) => _changeQuickSetTime(() => _morning = value),
              ),
              const SizedBox(height: 8),
              _TaskQuickSetRow(
                key: const ValueKey('tasks-quick-set-afternoon'),
                icon: Symbols.wb_sunny,
                label: 'Afternoon',
                value: _afternoon,
                formattedValue: _formatTime(_afternoon),
                hasError:
                    _errorText != null &&
                    (_afternoon.hour < 12 || _afternoon.hour >= 18),
                onChanged: (value) => _changeQuickSetTime(() => _afternoon = value),
              ),
              const SizedBox(height: 8),
              _TaskQuickSetRow(
                key: const ValueKey('tasks-quick-set-evening'),
                icon: Symbols.bedtime,
                label: 'Evening',
                value: _evening,
                formattedValue: _formatTime(_evening),
                hasError: _errorText != null && _evening.hour < 18,
                onChanged: (value) => _changeQuickSetTime(() => _evening = value),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorText!,
                  key: const ValueKey('tasks-quick-set-error'),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colorScheme.error),
                ),
              ],
              const SizedBox(height: 14),
              _SettingsProse(
                'Today still splits the day at ${_formatTime(const TimeOfDay(hour: 12, minute: 0))} '
                'and ${_formatTime(const TimeOfDay(hour: 18, minute: 0))}, '
                'whatever you choose here.',
                contentKey: const ValueKey('tasks-grouping-thresholds-copy'),
                textStyle: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _formatTime(TimeOfDay time) =>
      _quickTimeLabel(widget.dateTimeFormatter, time.hour, time.minute);

  bool get _quickSetDraftIsValid =>
      _morning.hour < 12 &&
      _afternoon.hour >= 12 &&
      _afternoon.hour < 18 &&
      _evening.hour >= 18;

  /// Settings apply as soon as they change, like every other settings page
  /// (DESIGN.md §settings — one save model). A time outside its part of the
  /// day stays on screen, marked as an error and unsaved, until it is fixed.
  Future<void> _changeQuickSetTime(VoidCallback change) async {
    setState(change);
    if (!_quickSetDraftIsValid) {
      setState(() => _errorText = _quickSetValidationMessage());
      return;
    }
    final saved = await widget.onQuickSetTimesChanged(
      morning: _morning,
      afternoon: _afternoon,
      evening: _evening,
    );
    if (!mounted) return;
    setState(() {
      _errorText = saved ? null : _quickSetValidationMessage();
    });
  }

  String _quickSetValidationMessage() {
    final morningInvalid = _morning.hour >= 12;
    final afternoonInvalid = _afternoon.hour < 12 || _afternoon.hour >= 18;
    final eveningInvalid = _evening.hour < 18;
    final invalidCount = [
      morningInvalid,
      afternoonInvalid,
      eveningInvalid,
    ].where((invalid) => invalid).length;

    if (invalidCount == 1) {
      if (morningInvalid) return 'Morning must be before 12:00.';
      if (afternoonInvalid) return 'Afternoon must be from 12:00 to 17:59.';
      return 'Evening must be 18:00 or later.';
    }
    return 'Choose a Morning time before 12:00, an Afternoon time from 12:00 to 17:59, and an Evening time from 18:00.';
  }

  Future<void> _saveDefaultCollection(String? collectionId) async {
    setState(() {
      _isSavingDefault = true;
    });
    await widget.onDefaultCollectionChanged(collectionId);
    if (!mounted) return;
    setState(() {
      _isSavingDefault = false;
    });
  }
}

class _TaskQuickSetRow extends StatelessWidget {
  const _TaskQuickSetRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.formattedValue,
    required this.hasError,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final TimeOfDay value;
  final String formattedValue;
  final bool hasError;
  final ValueChanged<TimeOfDay> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) => Semantics(
        key: ValueKey('tasks-quick-set-${label.toLowerCase()}-error-state'),
        container: true,
        label: hasError ? '$label quick-set time, invalid' : null,
        child: Material(
          color: colorScheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(OrlinRadii.md),
            side: hasError
                ? BorderSide(color: colorScheme.error)
                : BorderSide.none,
          ),
          child: InkWell(
            splashFactory: constraints.maxWidth > 400
                ? NoSplash.splashFactory
                : null,
            overlayColor: _stateLayer(colorScheme.onSurface),
            borderRadius: BorderRadius.circular(OrlinRadii.md),
            onTap: () async {
              await Future<void>.delayed(Duration.zero);
              if (!context.mounted) return;
              final result = await showTimePicker(
                context: context,
                initialTime: value,
              );
              if (result != null) onChanged(result);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(icon, color: colorScheme.onSurfaceVariant, size: 20),
                  const SizedBox(width: 12),
                  Expanded(child: Text(label)),
                  Tooltip(
                    message: 'Edit $label time',
                    child: Row(
                      key: ValueKey(
                        'tasks-quick-set-${label.toLowerCase()}-tooltip-target',
                      ),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          formattedValue,
                          key: ValueKey(
                            'tasks-quick-set-${label.toLowerCase()}-value',
                          ),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: hasError
                                    ? colorScheme.error
                                    : colorScheme.onSurface,
                              ),
                        ),
                        const SizedBox(width: 12),
                        Icon(
                          Symbols.edit,
                          color: hasError
                              ? colorScheme.error
                              : colorScheme.primary,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsProse extends StatelessWidget {
  const _SettingsProse(this.text, {this.contentKey, this.textStyle});

  static const double maxWidth = 560;

  final String text;
  final Key? contentKey;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        key: contentKey,
        constraints: const BoxConstraints(maxWidth: maxWidth),
        child: Text(
          text,
          style: (textStyle ?? Theme.of(context).textTheme.bodyMedium)
              ?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _SettingsPanelHeading extends StatelessWidget {
  const _SettingsPanelHeading({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.subtitleKey,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Key? subtitleKey;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: colorScheme.primary),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              _SettingsProse(
                subtitle,
                contentKey: subtitleKey,
                textStyle: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _NotificationsSettingsContent extends ConsumerWidget {
  const _NotificationsSettingsContent({required this.tasks});

  final List<Task> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final preferences =
        ref.watch(notificationPreferencesControllerProvider).value ??
        const NotificationPreferences();
    final remindersEnabled = preferences.remindersEnabled;
    final controller = ref.read(
      notificationPreferencesControllerProvider.notifier,
    );

    Future<void> reconcileAfterChange() async {
      final service = ref.read(taskNotificationServiceProvider);
      await service.reconcileTasks(tasks);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsPanel(
          key: const ValueKey('notification-task-reminders-card'),
          child: Material(
            color: colorScheme.surfaceContainer,
            child: ListTileTheme(
              data: ListTileTheme.of(context)
                  .copyWith(minLeadingWidth: 24, horizontalTitleGap: 16),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: SizedBox(
                  width: 24,
                  height: 48,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Icon(
                      Symbols.notifications,
                      color: colorScheme.primary,
                      weight: 400,
                      opticalSize: 24,
                    ),
                  ),
                ),
                title: Text(
                  'Task reminders',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                subtitle: _SettingsProse(
                  'Get a notification when a task is due.',
                  textStyle: Theme.of(context).textTheme.bodySmall,
                ),
                value: preferences.remindersEnabled,
                onChanged: (enabled) async {
                  final service = ref.read(taskNotificationServiceProvider);
                  if (enabled) {
                    final permission = await service.requestPermission();
                    if (permission case Failure()) {
                      await controller.setRemindersEnabled(false);
                      await reconcileAfterChange();
                      return;
                    }
                  }
                  await controller.setRemindersEnabled(enabled);
                  if (enabled) {
                    await reconcileAfterChange();
                  } else {
                    await service.cancelAllPending();
                  }
                },
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        _DependentSettingsPanel(
          key: const ValueKey('notification-default-reminder-card'),
          enabled: remindersEnabled,
          heading: const _SettingsPanelHeading(
            icon: Symbols.alarm,
            title: 'Default reminder time',
            subtitle: 'For tasks with a due time and no reminder of their own.',
          ),
          child: _SegmentsOrMenu<DueDateReminderTiming>(
            segmentsKey: const ValueKey(
              'notification-default-reminder-segments',
            ),
            menuKey: const ValueKey('notification-default-reminder-menu'),
            menuLabel: 'Remind me',
            values: DueDateReminderTiming.values,
            labelOf: (timing) => timing.label,
            selected: preferences.dueDateReminderTiming,
            onChanged: (timing) async {
              await controller.setDueDateReminderTiming(timing);
              await reconcileAfterChange();
            },
          ),
        ),
        const SizedBox(height: 16),
        _DependentSettingsPanel(
          key: const ValueKey('notification-platform-behaviour-card'),
          enabled: remindersEnabled,
          heading: _SettingsPanelHeading(
            icon: Symbols.info,
            title: 'About notifications',
            subtitle: _notificationPlatformMessage(),
            subtitleKey: const ValueKey('notification-platform-behaviour-copy'),
          ),
          child: OutlinedButton.icon(
            onPressed: () async {
              await ref
                  .read(taskNotificationServiceProvider)
                  .showTestNotification();
            },
            icon: const Icon(Symbols.notifications_active),
            label: const Text('Send test notification'),
          ),
        ),
      ],
    );
  }
}

/// A settings card whose controls depend on another setting. When disabled only
/// the controls dim to 38% — the header block stays at full opacity so the card
/// still reads as a labelled group (DS `SettingsCard` `is-disabled`).
class _DependentSettingsPanel extends StatelessWidget {
  const _DependentSettingsPanel({
    super.key,
    required this.enabled,
    required this.heading,
    required this.child,
  });

  final bool enabled;
  final Widget heading;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return _SettingsPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading,
          const SizedBox(height: 20),
          Semantics(
            enabled: enabled,
            child: ExcludeFocus(
              excluding: !enabled,
              child: IgnorePointer(
                ignoring: !enabled,
                child: AnimatedOpacity(
                  opacity: enabled ? 1 : 0.38,
                  duration: OrlinMotion.complete,
                  child: child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AppearanceSettingsContent extends StatelessWidget {
  const _AppearanceSettingsContent({
    required this.themeMode,
    required this.onThemeModeChanged,
    required this.dateTimePreferences,
    required this.onTimeZoneChanged,
    required this.onTimeFormatChanged,
    required this.calendarColorPreferences,
    required this.onMuteListColorsToThemeChanged,
  });

  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final AppDateTimePreferences dateTimePreferences;
  final ValueChanged<AppTimeZonePreference> onTimeZoneChanged;
  final ValueChanged<AppTimeFormatPreference> onTimeFormatChanged;
  final CalendarColorPreferences calendarColorPreferences;
  final ValueChanged<bool> onMuteListColorsToThemeChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Symbols.brightness_medium,
                    color: colorScheme.primary,
                    weight: 400,
                    opticalSize: 24,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Theme',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Use your system setting or pin the app to light '
                          'or dark mode.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.system,
                    icon: Icon(Symbols.brightness_auto),
                    label: Text('System'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: Icon(Symbols.light_mode),
                    label: Text('Light'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: Icon(Symbols.dark_mode),
                    label: Text('Dark'),
                  ),
                ],
                selected: {themeMode},
                onSelectionChanged: (selection) {
                  onThemeModeChanged(selection.single);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Symbols.schedule,
                    color: colorScheme.primary,
                    weight: 400,
                    opticalSize: 24,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Date and time',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Choose how dates and times are displayed in the app.',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Text('Time zone', style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 8),
              SegmentedButton<AppTimeZonePreference>(
                segments: const [
                  ButtonSegment(
                    value: AppTimeZonePreference.system,
                    icon: Icon(Symbols.language),
                    label: Text('System'),
                  ),
                  ButtonSegment(
                    value: AppTimeZonePreference.utc,
                    icon: Icon(Symbols.public),
                    label: Text('UTC'),
                  ),
                ],
                selected: {dateTimePreferences.timeZone},
                onSelectionChanged: (selection) {
                  onTimeZoneChanged(selection.single);
                },
              ),
              const SizedBox(height: 20),
              Text(
                'Time format',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 8),
              SegmentedButton<AppTimeFormatPreference>(
                segments: const [
                  ButtonSegment(
                    value: AppTimeFormatPreference.system,
                    label: Text('System'),
                  ),
                  ButtonSegment(
                    value: AppTimeFormatPreference.twelveHour,
                    label: Text('12 hour'),
                  ),
                  ButtonSegment(
                    value: AppTimeFormatPreference.twentyFourHour,
                    label: Text('24 hour'),
                  ),
                ],
                selected: {dateTimePreferences.timeFormat},
                onSelectionChanged: (selection) {
                  onTimeFormatChanged(selection.single);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Symbols.format_paint,
                    color: colorScheme.primary,
                    weight: 400,
                    opticalSize: 24,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Mute list colours to theme',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        _SettingsProse(
                          textStyle: Theme.of(context).textTheme.bodySmall,
                          "Soften each list's colour to match your theme. "
                          'Turn off to show the exact colour saved on your '
                          'server. Your saved colours never change either '
                          'way.',
                          contentKey: const ValueKey(
                            'settings-list-colours-copy',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Switch(
                    value: calendarColorPreferences.muteToTheme,
                    onChanged: onMuteListColorsToThemeChanged,
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Divider(height: 1, color: colorScheme.outlineVariant),
              const SizedBox(height: 20),
              const _ListColourModePreview(),
            ],
          ),
        ),
      ],
    );
  }
}

class _ListColourModePreview extends StatelessWidget {
  const _ListColourModePreview();

  static const _demoRawColor = Color(0xFFE8102E);
  static final _demoCollection = TaskCollection(
    collectionId: 'settings-colour-demo',
    accountId: 'settings-colour-demo',
    displayName: 'Sample list',
    collectionUrl: Uri.parse('https://demo.example.com/settings-colour-demo/'),
    calendarColorHex: '#E8102E',
  );

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final mutedColors = tileColorsForCollection(
      colorScheme: colorScheme,
      collection: _demoCollection,
      fallbackIndex: 0,
      muteToTheme: true,
    );

    return Row(
      children: [
        _ListColourPreviewSwatch(
          rawColor: _demoRawColor,
          rawIconColor: Colors.white,
          mutedColors: mutedColors,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _demoCollection.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              Text(
                'Your saved colour, softened to match your theme',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ListColourPreviewSwatch extends StatelessWidget {
  const _ListColourPreviewSwatch({
    required this.rawColor,
    required this.rawIconColor,
    required this.mutedColors,
  });

  final Color rawColor;
  final Color rawIconColor;
  final TaskCollectionTileColors mutedColors;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SizedBox(
      key: const ValueKey('list-colour-mode-preview-swatch'),
      width: 90,
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: _ListColourPreviewSwatchHalf(
              iconColor: rawIconColor,
              tileColor: rawColor,
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(OrlinRadii.md),
              ),
            ),
          ),
          SizedBox(
            width: 2,
            child: ColoredBox(color: colorScheme.surfaceContainer),
          ),
          Expanded(
            child: _ListColourPreviewSwatchHalf(
              iconColor: mutedColors.accent,
              tileColor: mutedColors.container,
              borderRadius: const BorderRadius.horizontal(
                right: Radius.circular(OrlinRadii.md),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ListColourPreviewSwatchHalf extends StatelessWidget {
  const _ListColourPreviewSwatchHalf({
    required this.iconColor,
    required this.tileColor,
    required this.borderRadius,
  });

  final Color iconColor;
  final Color tileColor;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: tileColor, borderRadius: borderRadius),
      child: Center(
        child: Icon(
          Symbols.list_alt,
          size: 20,
          color: iconColor,
          fill: 0,
          weight: 400,
          opticalSize: 24,
        ),
      ),
    );
  }
}

class _AboutSettingsContent extends ConsumerWidget {
  const _AboutSettingsContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final logStore = ref.watch(appLogStoreProvider);
    final appVersion = ref.watch(appVersionProvider);
    // Loading takes a frame; keep the line's height so nothing jumps.
    final versionLabel = switch (appVersion) {
      AsyncData(value: final version?) => 'Version $version',
      AsyncData() || AsyncError() => 'Version unavailable',
      _ => '',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    container: true,
                    label: 'orlin mark',
                    image: true,
                    child: const OrlinMark(size: 48),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'orlin tasks',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'by Sindorin',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                        Text(
                          versionLabel,
                          key: const ValueKey('about-version'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const _SettingsProse(
                'Logs stay on this device unless you copy them.',
                contentKey: ValueKey('about-logs-privacy-copy'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 24,
                runSpacing: 12,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () => _showLogs(context, logStore),
                        icon: const Icon(Symbols.article),
                        label: const Text('View logs'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _copyLogs(context, logStore),
                        icon: const Icon(Symbols.content_copy),
                        label: const Text('Copy logs'),
                      ),
                    ],
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _clearLogs(context, logStore),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colorScheme.error,
                    ),
                    icon: const Icon(Symbols.delete),
                    label: const Text('Clear logs'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _SettingsPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _SettingsPanelHeading(
                icon: Symbols.gavel,
                title: 'Legal',
                subtitle: 'Privacy information and software licences.',
              ),
              const SizedBox(height: 20),
              _ResponsiveActionRow(
                tooltip: 'Open privacy policy',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Privacy policy'),
                  trailing: const Icon(Symbols.open_in_new),
                  onTap: () async {
                    await Future<void>.delayed(Duration.zero);
                    if (context.mounted) await _showPrivacyPolicy(context);
                  },
                ),
              ),
              Divider(height: 1, color: colorScheme.outlineVariant),
              _ResponsiveActionRow(
                tooltip: 'Copy source repository URL',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Source code'),
                  subtitle: const Text('github.com/jstride/orlin-tasks'),
                  trailing: const Icon(Symbols.content_copy),
                  onTap: () async {
                    await Clipboard.setData(
                      const ClipboardData(
                        text: 'https://github.com/jstride/orlin-tasks',
                      ),
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Source repository URL copied'),
                      ),
                    );
                  },
                ),
              ),
              Divider(height: 1, color: colorScheme.outlineVariant),
              _ResponsiveActionRow(
                tooltip: 'Open open-source licences',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Open-source licences'),
                  trailing: const Icon(Symbols.chevron_right),
                  onTap: () async {
                    await Future<void>.delayed(Duration.zero);
                    if (!context.mounted) return;
                    showLicensePage(
                      context: context,
                      applicationName: 'orlin tasks',
                      applicationVersion: appVersion.value,
                      applicationIcon: const OrlinMark(size: 48),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showPrivacyPolicy(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Privacy policy'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: const Text(
            'orlin tasks does not include analytics, advertising, or behavioural tracking. '
            'Task data is stored on this device and synchronized only with the accounts you configure. '
            'Diagnostic logs stay on this device unless you choose to copy them.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showLogs(BuildContext context, AppLogStore logStore) async {
    final result = await logStore.exportText();
    final text = switch (result) {
      Success(value: final logs) => logs.isEmpty ? 'No logs yet.' : logs,
      Failure(:final error) => error.message,
    };
    if (!context.mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('App logs'),
        content: SizedBox(
          width: 720,
          child: SingleChildScrollView(
            child: SelectableText(
              text,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _copyLogs(BuildContext context, AppLogStore logStore) async {
    final result = await logStore.exportText();
    final text = switch (result) {
      Success(value: final logs) => logs,
      Failure(:final error) => error.message,
    };
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) {
      return;
    }
    _showPlainSnackBar(context, 'Logs copied.');
  }

  Future<void> _clearLogs(BuildContext context, AppLogStore logStore) async {
    final confirmed = await _showDestructiveConfirm(
      context,
      title: 'Clear logs?',
      body:
          'This removes the app logs from this device. '
          "This can't be undone.",
      confirmLabel: 'Clear logs',
    );
    if (!confirmed || !context.mounted) {
      return;
    }
    await logStore.clear();
    if (!context.mounted) {
      return;
    }
    _showPlainSnackBar(context, 'Logs cleared.');
  }
}

class _SettingsNavItem extends StatelessWidget {
  const _SettingsNavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final backgroundColor = isSelected
        ? colorScheme.secondaryContainer
        : Colors.transparent;
    final contentColor = isSelected
        ? colorScheme.onSecondaryContainer
        : colorScheme.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(OrlinRadii.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 32,
                  child: Center(
                    // 24dp, the M3 navigation-drawer icon size and the size
                    // the Lists rows use (DESIGN.md §navigation list rows).
                    child: Icon(
                      icon,
                      size: 24,
                      color: contentColor,
                      fill: isSelected ? 1 : 0,
                      weight: 400,
                      opticalSize: 24,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(color: contentColor),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AccountSettingsCard extends StatelessWidget {
  const _AccountSettingsCard({
    required this.account,
    required this.isExpanded,
    required this.showExpansionControl,
    required this.collectionCount,
    required this.hiddenCollections,
    required this.taskCount,
    required this.lastSyncedAt,
    required this.dateTimeFormatter,
    required this.syncStatus,
    required this.syncState,
    required this.muteListColorsToTheme,
    required this.onExpansionChanged,
    required this.onEnabledChanged,
    required this.onRename,
    required this.onReconnect,
    required this.onRemove,
    required this.onListUnhidden,
  });

  final CalDavAccount account;
  final bool isExpanded;
  final bool showExpansionControl;
  final int collectionCount;
  final List<TaskCollection> hiddenCollections;
  final int taskCount;
  final DateTime? lastSyncedAt;
  final AppDateTimeFormatter dateTimeFormatter;
  final _AccountSyncStatus? syncStatus;
  final SyncState syncState;
  final bool muteListColorsToTheme;
  final ValueChanged<bool>? onExpansionChanged;
  final ValueChanged<bool> onEnabledChanged;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String displayName,
  })
  onRename;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String password,
  })
  onReconnect;
  final Future<Result<void>> Function(CalDavAccount account) onRemove;
  final ValueChanged<String> onListUnhidden;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final animationDuration = disableAnimations
        ? Duration.zero
        : OrlinMotion.state;

    // The status line runs beneath the switch and chevron rather than beside
    // them, so at large text sizes it wraps in whole phrases instead of a
    // word per line (DESIGN.md §account cards).
    final headerContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(OrlinRadii.md),
                ),
                child: SizedBox.square(
                  dimension: 48,
                  child: Icon(
                    Symbols.account_circle,
                    color: colorScheme.onTertiaryContainer,
                    weight: 400,
                    opticalSize: 24,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(account.displayName, style: textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(
                      account.serverUrl.host,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Semantics(
                label: 'Sync ${account.displayName}',
                toggled: account.isEnabled,
                child: Switch(
                  key: ValueKey('settings-account-sync-${account.accountId}'),
                  value: account.isEnabled,
                  onChanged: onEnabledChanged,
                ),
              ),
              if (showExpansionControl) ...[
                const SizedBox(width: 8),
                IconButton(
                  tooltip:
                      '${isExpanded ? 'Collapse' : 'Expand'} ${account.displayName}',
                  onPressed: () => onExpansionChanged?.call(!isExpanded),
                  icon: AnimatedRotation(
                    turns: isExpanded ? 0.5 : 0,
                    duration: animationDuration,
                    curve: OrlinMotion.curve,
                    child: Icon(
                      Symbols.expand_more,
                      color: colorScheme.onSurfaceVariant,
                      weight: 400,
                      opticalSize: 24,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            // Under the name: the 48dp tile plus its 16dp gap.
            padding: const EdgeInsets.only(left: 64),
            child: _AccountSyncStatusLine(
              account: account,
              collectionCount: collectionCount,
              taskCount: taskCount,
              lastSyncedAt: lastSyncedAt,
              dateTimeFormatter: dateTimeFormatter,
              syncStatus: syncStatus,
              syncState: syncState,
            ),
          ),
        ],
      ),
    );

    final headerBorderRadius = BorderRadius.vertical(
      top: const Radius.circular(OrlinRadii.md),
      bottom: isExpanded ? Radius.zero : const Radius.circular(OrlinRadii.md),
    );
    final Widget header = showExpansionControl
        ? Semantics(
            button: true,
            expanded: isExpanded,
            label:
                '${isExpanded ? 'Collapse' : 'Expand'} ${account.displayName}',
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey('settings-account-header-${account.accountId}'),
                customBorder: RoundedRectangleBorder(
                  borderRadius: headerBorderRadius,
                ),
                onTap: () => onExpansionChanged?.call(!isExpanded),
                child: headerContent,
              ),
            ),
          )
        : headerContent;

    return _SettingsPanel(
      key: ValueKey('settings-account-card-${account.accountId}'),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          AnimatedSize(
            duration: animationDuration,
            curve: OrlinMotion.curve,
            child: isExpanded
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(height: 1, color: colorScheme.outlineVariant),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
                        child: _ReconnectAccountPanel(
                          account: account,
                          onRename: onRename,
                          onReconnect: onReconnect,
                          onRemove: onRemove,
                          framed: false,
                        ),
                      ),
                      if (hiddenCollections.isNotEmpty) ...[
                        Divider(height: 1, color: colorScheme.outlineVariant),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                          child: _HiddenListsSettingsGroup(
                            collections: hiddenCollections,
                            muteListColorsToTheme: muteListColorsToTheme,
                            onListUnhidden: onListUnhidden,
                          ),
                        ),
                      ],
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _HiddenListsSettingsGroup extends StatelessWidget {
  const _HiddenListsSettingsGroup({
    required this.collections,
    required this.onListUnhidden,
    required this.muteListColorsToTheme,
  });

  final List<TaskCollection> collections;
  final ValueChanged<String> onListUnhidden;
  final bool muteListColorsToTheme;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Hidden lists', style: textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          'Hidden only on this device. Tasks remain on your server.',
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        for (final (index, collection) in collections.indexed)
          _ResponsiveActionRow(
            tooltip: 'Unhide ${collection.displayName}',
            child: ListTile(
              key: ValueKey('settings-hidden-list-${collection.collectionId}'),
              contentPadding: EdgeInsets.zero,
              onTap: () => onListUnhidden(collection.collectionId),
              leading: DecoratedBox(
                decoration: BoxDecoration(
                  color: _collectionAccentColorForCollection(
                    colorScheme: colorScheme,
                    collection: collection,
                    fallbackIndex: index,
                    muteToTheme: muteListColorsToTheme,
                  ),
                  shape: BoxShape.circle,
                ),
                child: const SizedBox.square(dimension: 9),
              ),
              title: Text(collection.displayName),
              trailing: KeyedSubtree(
                key: ValueKey(
                  'settings-unhide-list-${collection.collectionId}',
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Symbols.visibility),
                    SizedBox(width: 8),
                    Text('Unhide'),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ResponsiveActionRow extends StatelessWidget {
  const _ResponsiveActionRow({required this.tooltip, required this.child});

  final String tooltip;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final theme = Theme.of(context);
        final row = constraints.maxWidth > 400
            ? Theme(
                data: theme.copyWith(splashFactory: NoSplash.splashFactory),
                child: child,
              )
            : child;
        return Tooltip(message: tooltip, child: row);
      },
    );
  }
}

/// The height of one line of [style] at the current text size, so a leading
/// icon can centre on a paragraph's first line.
double _firstLineHeight(BuildContext context, TextStyle? style) {
  final fontSize = style?.fontSize ?? 12;
  final lineHeight = style?.height ?? 1.0;
  return MediaQuery.textScalerOf(context).scale(fontSize) * lineHeight;
}

/// The username an account signs in with, read-only. It is part of the
/// account's identity on the server, so changing it means a new account, like
/// the server URL.
class _AccountUsernameField extends ConsumerWidget {
  const _AccountUsernameField({
    required this.accountId,
    required this.labelStyle,
  });

  final String accountId;
  final TextStyle? labelStyle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final username = ref.watch(accountUsernameProvider(accountId));
    final value = switch (username) {
      AsyncData(:final value) => value ?? 'Not available',
      AsyncError() => 'Not available',
      _ => '',
    };
    return TextFormField(
      // Rebuilt with the loaded value; initialValue is read only once.
      key: ValueKey('account-username-$accountId-$value'),
      initialValue: value,
      readOnly: true,
      minLines: 1,
      maxLines: 3,
      decoration: InputDecoration(
        labelText: 'Username',
        labelStyle: labelStyle,
        floatingLabelStyle: labelStyle,
        suffixIcon: Icon(
          Symbols.lock,
          color: colorScheme.onSurfaceVariant,
          weight: 400,
          opticalSize: 24,
        ),
        filled: false,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 12,
        ),
      ),
    );
  }
}

class _AccountSyncStatusLine extends StatelessWidget {
  const _AccountSyncStatusLine({
    required this.account,
    required this.collectionCount,
    required this.taskCount,
    required this.lastSyncedAt,
    required this.dateTimeFormatter,
    required this.syncStatus,
    required this.syncState,
  });

  final CalDavAccount account;
  final int collectionCount;
  final int taskCount;
  final DateTime? lastSyncedAt;
  final AppDateTimeFormatter dateTimeFormatter;
  final _AccountSyncStatus? syncStatus;
  final SyncState syncState;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isPaused = !account.isEnabled;
    final persistentFailureReason = switch (syncState) {
      FailedSyncState(:final reason, isPersistent: true) when !isPaused =>
        reason,
      _ => null,
    };
    final contentColor = isPaused
        ? colorScheme.onSurfaceVariant
        : _syncStateColor(context, syncState);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Tooltip(
          message: _absoluteSyncTooltip(),
          // The icon centres on the first line, so a status that wraps keeps
          // it beside "Synced" rather than floating between the lines.
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: _firstLineHeight(context, textTheme.bodySmall),
                child: Icon(
                  isPaused ? Symbols.pause_circle : _syncStateIcon(syncState),
                  size: 16,
                  color: contentColor,
                  weight: 400,
                  opticalSize: 24,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${_syncDetailLabel(syncState)} · $collectionCount task '
                  'list${collectionCount == 1 ? '' : 's'} · '
                  '$taskCount task${taskCount == 1 ? '' : 's'}',
                  style: textTheme.bodySmall?.copyWith(color: contentColor),
                ),
              ),
            ],
          ),
        ),
        if (persistentFailureReason != null) ...[
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: _firstLineHeight(
                  context,
                  textTheme.bodySmall?.copyWith(height: 1.35),
                ),
                child: Icon(
                  Symbols.error,
                  size: 16,
                  color: colorScheme.error,
                  weight: 400,
                  opticalSize: 24,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  persistentFailureReason,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  String _syncDetailLabel(SyncState state) {
    if (!account.isEnabled) {
      return 'Paused';
    }
    return switch (state) {
      NeverSyncedSyncState() => 'Not synced yet',
      SyncedSyncState(lastSyncedAt: final stateLastSyncedAt) =>
        _syncedDetailLabel(
          stateLastSyncedAt ?? syncStatus?.updatedAt ?? lastSyncedAt,
        ),
      SyncingSyncState() => 'Syncing…',
      OfflineSyncState(:final queuedCount) => _offlineSyncLabel(queuedCount),
      FailedSyncState(:final reason) => reason,
    };
  }

  String _syncedDetailLabel(DateTime? syncedAt) {
    if (syncedAt == null) {
      return 'Not synced yet';
    }
    return 'Synced · ${_relativeSyncTime(syncedAt)}';
  }

  String _relativeSyncTime(DateTime? syncedAt) {
    if (syncedAt == null) {
      return 'not yet';
    }
    final value = syncedAt;
    final difference = DateTime.now().toUtc().difference(value.toUtc());
    if (difference.inMinutes < 1) {
      return 'just now';
    }
    if (difference.inHours < 1) {
      return '${difference.inMinutes} min ago';
    }
    return dateTimeFormatter.formatHumanDateTime(value);
  }

  String _absoluteSyncTooltip() {
    final syncedAt = switch (syncState) {
      SyncedSyncState(lastSyncedAt: final stateLastSyncedAt) =>
        stateLastSyncedAt ?? syncStatus?.updatedAt ?? lastSyncedAt,
      _ => null,
    };
    return syncedAt == null
        ? _syncDetailLabel(syncState)
        : 'Last synced ${dateTimeFormatter.formatHumanDateTime(syncedAt)}';
  }
}

class _ReconnectAccountPanel extends StatefulWidget {
  const _ReconnectAccountPanel({
    required this.account,
    required this.onRename,
    required this.onReconnect,
    required this.onRemove,
    this.framed = true,
  });

  final CalDavAccount account;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String displayName,
  })
  onRename;
  final Future<Result<void>> Function({
    required CalDavAccount account,
    required String password,
  })
  onReconnect;
  final Future<Result<void>> Function(CalDavAccount account) onRemove;
  final bool framed;

  @override
  State<_ReconnectAccountPanel> createState() => _ReconnectAccountPanelState();
}

class _ReconnectAccountPanelState extends State<_ReconnectAccountPanel> {
  late final TextEditingController _displayNameController;
  late String _currentDisplayName;
  final _passwordController = TextEditingController();
  bool _hasNameChange = false;
  bool _isSavingName = false;
  bool _hasPassword = false;
  bool _obscurePassword = true;
  bool _isReconnecting = false;
  bool _isRemoving = false;
  String? _reconnectResult;
  bool _reconnectResultIsError = false;

  @override
  void initState() {
    super.initState();
    _currentDisplayName = widget.account.displayName;
    _displayNameController = TextEditingController(text: _currentDisplayName);
  }

  @override
  void didUpdateWidget(covariant _ReconnectAccountPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account.accountId != widget.account.accountId ||
        oldWidget.account.displayName != widget.account.displayName) {
      _currentDisplayName = widget.account.displayName;
      _displayNameController.text = _currentDisplayName;
      _hasNameChange = false;
    }
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final fieldLabelStyle = WidgetStateTextStyle.resolveWith((states) {
      final textStyle = Theme.of(context).textTheme.bodySmall;
      final color = states.contains(WidgetState.focused)
          ? colorScheme.primary
          : colorScheme.onSurfaceVariant;
      return textStyle?.copyWith(color: color) ?? TextStyle(color: color);
    });

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Connection',
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        const _SettingsProse(
          'Update the account name or reconnect with a new password. '
          'All data stays stored locally and securely.',
          contentKey: ValueKey('settings-connection-copy'),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                controller: _displayNameController,
                autocorrect: false,
                autofillHints: const [AutofillHints.name],
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: 'Name',
                  labelStyle: fieldLabelStyle,
                  floatingLabelStyle: fieldLabelStyle,
                ),
                enabled: !_isSavingName && !_isReconnecting && !_isRemoving,
                onChanged: (value) {
                  setState(() {
                    _hasNameChange = value.trim() != _currentDisplayName.trim();
                  });
                },
                onFieldSubmitted: (_) {
                  if (_canSaveName) {
                    _saveName();
                  }
                },
              ),
            ),
            if (_hasNameChange || _isSavingName) ...[
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton.icon(
                  onPressed: _canSaveName ? _saveName : null,
                  icon: _isSavingName
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Symbols.save),
                  label: const Text('Save name'),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        _AccountUsernameField(
          accountId: widget.account.accountId,
          labelStyle: fieldLabelStyle,
        ),
        const SizedBox(height: 16),
        TextFormField(
          initialValue: widget.account.serverUrl.toString(),
          readOnly: true,
          // Read-only, so it wraps rather than cutting the address off.
          minLines: 1,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: 'Server URL',
            labelStyle: fieldLabelStyle,
            floatingLabelStyle: fieldLabelStyle,
            suffixIcon: Icon(
              Symbols.lock,
              color: colorScheme.onSurfaceVariant,
              weight: 400,
              opticalSize: 24,
            ),
            helperText:
                "Server can't be changed — remove and re-add to move servers.",
            helperMaxLines: 3,
            filled: false,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 12,
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _passwordController,
          autocorrect: false,
          autofillHints: const [AutofillHints.password],
          obscureText: _obscurePassword,
          decoration: InputDecoration(
            labelText: 'Password',
            labelStyle: fieldLabelStyle,
            floatingLabelStyle: fieldLabelStyle,
            helperText:
                'Use an app-specific password if your provider requires one.',
            helperMaxLines: 3,
            suffixIcon: IconButton(
              tooltip: _obscurePassword ? 'Show password' : 'Hide password',
              icon: Icon(
                _obscurePassword ? Symbols.visibility : Symbols.visibility_off,
                weight: 400,
                opticalSize: 24,
              ),
              onPressed: () {
                setState(() {
                  _obscurePassword = !_obscurePassword;
                });
              },
            ),
          ),
          onChanged: (value) {
            setState(() {
              _hasPassword = value.isNotEmpty;
              _reconnectResult = null;
            });
          },
        ),
        if (_reconnectResult != null) ...[
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                _reconnectResultIsError ? Symbols.error : Symbols.cloud_done,
                size: 18,
                color: _reconnectResultIsError
                    ? colorScheme.error
                    : colorScheme.primary,
                weight: 400,
                opticalSize: 24,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _reconnectResult!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: _reconnectResultIsError
                        ? colorScheme.error
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        // One right-aligned row; the primary action (Reconnect) is last and the
        // destructive one sits before it (DESIGN.md §settings).
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: colorScheme.error),
                onPressed: _isReconnecting || _isRemoving ? null : _remove,
                icon: _isRemoving
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Symbols.delete),
                label: const Text('Remove account'),
              ),
              OutlinedButton.icon(
                onPressed:
                    _hasPassword &&
                        !_isSavingName &&
                        !_isReconnecting &&
                        !_isRemoving
                    ? _reconnect
                    : null,
                icon: _isReconnecting
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Symbols.link),
                label: const Text('Reconnect'),
              ),
            ],
          ),
        ),
      ],
    );

    if (!widget.framed) {
      return content;
    }

    return _SettingsPanel(child: content);
  }

  bool get _canSaveName {
    return _hasNameChange &&
        _displayNameController.text.trim().isNotEmpty &&
        !_isSavingName &&
        !_isReconnecting &&
        !_isRemoving;
  }

  Future<void> _saveName() async {
    setState(() {
      _isSavingName = true;
    });
    final result = await widget.onRename(
      account: widget.account,
      displayName: _displayNameController.text,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _isSavingName = false;
    });

    switch (result) {
      case Success():
        setState(() {
          _currentDisplayName = _displayNameController.text.trim();
          _hasNameChange = false;
        });
        _showSettingsSavedSnackBar(context);
      case Failure(:final error):
        _showPlainSnackBar(context, error.message);
    }
  }

  Future<void> _reconnect() async {
    setState(() {
      _isReconnecting = true;
    });
    final result = await widget.onReconnect(
      account: widget.account,
      password: _passwordController.text,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _isReconnecting = false;
    });

    switch (result) {
      case Success():
        _passwordController.clear();
        setState(() {
          _hasPassword = false;
          _reconnectResult = 'Reconnected successfully.';
          _reconnectResultIsError = false;
        });
        _showSettingsSavedSnackBar(context);
      case Failure(:final error):
        setState(() {
          _reconnectResult = error.message;
          _reconnectResultIsError = true;
        });
    }
  }

  Future<void> _remove() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Center(
          child: Icon(
            Symbols.delete,
            color: Theme.of(context).colorScheme.error,
            weight: 400,
            opticalSize: 24,
          ),
        ),
        title: const Text('Remove this account?'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Text(
            'Tasks synced from it will be removed from this device. '
            "Your tasks on the server aren't affected.",
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actionsOverflowAlignment: OverflowBarAlignment.center,
        actionsOverflowButtonSpacing: 12,
        buttonPadding: const EdgeInsets.symmetric(horizontal: 6),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            autofocus: false,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove account'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    setState(() {
      _isRemoving = true;
    });
    final result = await widget.onRemove(widget.account);
    if (!mounted) {
      return;
    }
    setState(() {
      _isRemoving = false;
    });

    switch (result) {
      case Success():
        _showPlainSnackBar(context, '${widget.account.displayName} removed.');
      case Failure(:final error):
        _showPlainSnackBar(context, error.message);
    }
  }
}

class _SettingsPanel extends StatelessWidget {
  const _SettingsPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(24),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(OrlinRadii.md),
        side: BorderSide.none,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class _SyncGlance extends StatefulWidget {
  const _SyncGlance({
    required this.syncState,
    required this.review,
    required this.tooltipBelow,
    required this.onSyncNow,
    required this.onOpenSyncSettings,
  });

  final SyncState syncState;
  final _SyncReview? review;
  final bool tooltipBelow;
  final VoidCallback onSyncNow;
  final VoidCallback onOpenSyncSettings;

  @override
  State<_SyncGlance> createState() => _SyncGlanceState();
}

class _SyncGlanceState extends State<_SyncGlance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _turns;
  OverlayEntry? _popoverEntry;
  OverlayEntry? _tooltipEntry;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: OrlinMotion.spin);
    _turns = CurvedAnimation(parent: _controller, curve: OrlinMotion.curve);
  }

  @override
  void didUpdateWidget(covariant _SyncGlance oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateAnimation();
    if (oldWidget.syncState != widget.syncState ||
        oldWidget.review?.count != widget.review?.count) {
      _hidePopover();
      _hideTooltip();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateAnimation();
  }

  @override
  void dispose() {
    _hidePopover();
    _hideTooltip();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isFailed = widget.syncState is FailedSyncState;
    final iconColor = _syncStateColor(context, widget.syncState);
    final review = widget.review;
    final icon = _syncStateIcon(widget.syncState, review: review);
    final detail = _syncStateDetailLabel(widget.syncState, review: review);
    final iconWidget = Icon(
      icon,
      size: 20,
      color: iconColor,
      weight: 400,
      opticalSize: 24,
    );
    final animatedIcon =
        widget.syncState is SyncingSyncState &&
            !MediaQuery.disableAnimationsOf(context)
        ? RotationTransition(turns: _turns, child: iconWidget)
        : iconWidget;

    return MouseRegion(
      onEnter: (_) => _showTooltip(detail),
      onExit: (_) => _hideTooltip(),
      child: Semantics(
        button: true,
        label: detail,
        child: IconButton(
          key: const ValueKey('sync-glance-button'),
          iconSize: 20,
          // M3: a 40dp state layer inside a 48dp target. `padded` keeps the
          // 48dp hit area on every platform, the layout stays 48.
          style: IconButton.styleFrom(
            fixedSize: const Size.square(40),
            minimumSize: const Size.square(40),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          onPressed: () {
            _hideTooltip();
            _togglePopover();
          },
          icon: review == null
              ? _syncGlyph(animatedIcon, isFailed, colorScheme)
              : Badge.count(
                  key: const ValueKey('sync-review-count'),
                  count: review.count,
                  maxCount: 99,
                  backgroundColor: _orlinColorsFor(context).warning,
                  textColor: _orlinColorsFor(context).onWarning,
                  child: animatedIcon,
                ),
        ),
      ),
    );
  }

  Widget _syncGlyph(
    Widget animatedIcon,
    bool isFailed,
    ColorScheme colorScheme,
  ) {
    return SizedBox.square(
      dimension: 20,
      child: Center(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            animatedIcon,
            if (isFailed)
              Positioned(
                right: -1,
                top: -1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colorScheme.error,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(dimension: 6),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _updateAnimation() {
    final shouldSpin =
        widget.syncState is SyncingSyncState &&
        !MediaQuery.disableAnimationsOf(context);
    if (shouldSpin && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldSpin && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  void _togglePopover() {
    if (_popoverEntry != null) {
      _hidePopover();
      return;
    }
    _showPopover();
  }

  void _showPopover() {
    _hidePopover();
    _hideTooltip();
    final overlay = Overlay.of(context, rootOverlay: true);
    final renderObject = context.findRenderObject();
    final overlayRenderObject = overlay.context.findRenderObject();
    if (renderObject is! RenderBox || overlayRenderObject is! RenderBox) {
      return;
    }

    final targetTopLeft = renderObject.localToGlobal(
      Offset.zero,
      ancestor: overlayRenderObject,
    );
    final targetRect = targetTopLeft & renderObject.size;
    _popoverEntry = OverlayEntry(
      builder: (context) {
        final overlaySize = MediaQuery.sizeOf(context);
        const overlayMargin = 16.0;
        final popoverWidth = math.min(
          280.0,
          overlaySize.width - (2 * overlayMargin),
        );
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _hidePopover,
              ),
            ),
            Positioned.fill(
              child: CustomSingleChildLayout(
                delegate: _AnchoredPopoverLayout(
                  target: targetRect,
                  width: popoverWidth,
                  margin: overlayMargin,
                  below: widget.tooltipBelow,
                ),
                child: _SyncGlancePopover(
                  syncState: widget.syncState,
                  review: widget.review,
                  onReview: () {
                    _hidePopover();
                    widget.review?.open();
                  },
                  onSyncNow: () {
                    _hidePopover();
                    widget.onSyncNow();
                  },
                  onReconnect: () {
                    _hidePopover();
                    widget.onOpenSyncSettings();
                  },
                  onOpenSyncSettings: () {
                    _hidePopover();
                    widget.onOpenSyncSettings();
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
    overlay.insert(_popoverEntry!);
  }

  void _hidePopover() {
    _popoverEntry?.remove();
    _popoverEntry = null;
  }

  void _showTooltip(String message) {
    _hideTooltip();
    final overlay = Overlay.of(context, rootOverlay: true);
    final renderObject = context.findRenderObject();
    final overlayRenderObject = overlay.context.findRenderObject();
    if (renderObject is! RenderBox || overlayRenderObject is! RenderBox) {
      return;
    }

    final targetTopLeft = renderObject.localToGlobal(
      Offset.zero,
      ancestor: overlayRenderObject,
    );
    final targetRect = targetTopLeft & renderObject.size;
    _tooltipEntry = OverlayEntry(
      builder: (context) {
        final overlaySize = MediaQuery.sizeOf(context);
        final tooltipWidth = _plainTooltipWidthFor(context, message);
        const tooltipHeight = 24.0;
        final left = widget.tooltipBelow
            ? (targetRect.center.dx - tooltipWidth / 2).clamp(
                8.0,
                math.max(8.0, overlaySize.width - tooltipWidth - 8),
              ) as double
            : targetRect.right + 8;
        final top = widget.tooltipBelow
            ? (targetRect.bottom + 8).clamp(
                8.0,
                math.max(8.0, overlaySize.height - tooltipHeight - 8),
              ) as double
            : (targetRect.center.dy - tooltipHeight / 2).clamp(
                8.0,
                math.max(8.0, overlaySize.height - tooltipHeight - 8),
              ) as double;

        return IgnorePointer(
          child: Stack(
            children: [
              Positioned(
                left: left,
                top: top,
                width: tooltipWidth,
                height: tooltipHeight,
                child: _SyncGlanceTooltip(message: message),
              ),
            ],
          ),
        );
      },
    );
    overlay.insert(_tooltipEntry!);
  }

  void _hideTooltip() {
    _tooltipEntry?.remove();
    _tooltipEntry = null;
  }
}

class _SyncGlanceTooltip extends StatelessWidget {
  const _SyncGlanceTooltip({required this.message, this.surfaceKey});

  final String message;
  final Key? surfaceKey;

  @override
  Widget build(BuildContext context) {
    final tooltipTheme = TooltipTheme.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: DecoratedBox(
        key: surfaceKey ?? const ValueKey('sync-glance-tooltip'),
        decoration:
            tooltipTheme.decoration ??
            BoxDecoration(
              color: colorScheme.inverseSurface,
              borderRadius: BorderRadius.circular(4),
            ),
        child: Center(
          child: Padding(
            padding:
                tooltipTheme.padding ??
                const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  tooltipTheme.textStyle ??
                  Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onInverseSurface),
            ),
          ),
        ),
      ),
    );
  }
}

/// Width for a single-line plain tooltip: the measured message plus the
/// tooltip padding, capped only by the window (DESIGN.md §tooltips: single
/// line, never cut off).
double _plainTooltipWidthFor(BuildContext context, String message) {
  final tooltipTheme = TooltipTheme.of(context);
  final style =
      tooltipTheme.textStyle ??
      Theme.of(context).textTheme.bodySmall ??
      const TextStyle(fontSize: 12);
  final horizontalPadding =
      (tooltipTheme.padding ?? const EdgeInsets.symmetric(horizontal: 8))
          .resolve(TextDirection.ltr)
          .horizontal;
  final painter = TextPainter(
    text: TextSpan(text: message, style: style),
    maxLines: 1,
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final textWidth = painter.width;
  painter.dispose();
  final available = math.max(48.0, MediaQuery.sizeOf(context).width - 16);
  return (textWidth + horizontalPadding).ceilToDouble().clamp(48.0, available);
}

/// The plain tooltip for a trailing app-bar control (DESIGN.md §tooltips): opens
/// **below** it with its **right edge on the control's right edge** — not
/// centred under it and shoved back in from the window edge — and stays away
/// while the control's own menu is open, since that menu opens in the same
/// place and the two would overlap.
class _TrailingTooltip extends StatelessWidget {
  const _TrailingTooltip({
    required this.message,
    required this.suppressed,
    required this.child,
  });

  final String message;
  final bool suppressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      // An empty message shows no tooltip and leaves the child as it is.
      message: suppressed ? '' : message,
      positionDelegate: _trailingTooltipPosition,
      child: child,
    );
  }
}

Offset _trailingTooltipPosition(TooltipPositionContext context) {
  const margin = 8.0;
  final right = context.target.dx + context.targetSize.width / 2;
  final left = (right - context.tooltipSize.width).clamp(
    margin,
    math.max(
      margin,
      context.overlaySize.width - context.tooltipSize.width - margin,
    ),
  );
  final below = context.target.dy + context.targetSize.height / 2 + margin;
  final fitsBelow =
      below + context.tooltipSize.height <= context.overlaySize.height - margin;
  final top = fitsBelow
      ? below
      : context.target.dy -
            context.targetSize.height / 2 -
            margin -
            context.tooltipSize.height;
  return Offset(left.toDouble(), top);
}

class _TrailingAppBarTooltip extends StatefulWidget {
  const _TrailingAppBarTooltip({required this.message, required this.child});

  final String message;
  final Widget child;

  @override
  State<_TrailingAppBarTooltip> createState() => _TrailingAppBarTooltipState();
}

class _TrailingAppBarTooltipState extends State<_TrailingAppBarTooltip> {
  OverlayEntry? _tooltipEntry;
  bool _isHovered = false;
  bool _hasFocus = false;

  @override
  void dispose() {
    _hideTooltip();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onFocusChange: (hasFocus) {
        _hasFocus = hasFocus;
        _updateTooltipVisibility();
      },
      child: MouseRegion(
        onEnter: (_) {
          _isHovered = true;
          _updateTooltipVisibility();
        },
        onExit: (_) {
          _isHovered = false;
          _updateTooltipVisibility();
        },
        child: widget.child,
      ),
    );
  }

  void _updateTooltipVisibility() {
    if (_isHovered || _hasFocus) {
      _showTooltip();
    } else {
      _hideTooltip();
    }
  }

  void _showTooltip() {
    if (_tooltipEntry != null || !mounted) {
      return;
    }
    final overlay = Overlay.of(context, rootOverlay: true);
    final renderObject = context.findRenderObject();
    final overlayRenderObject = overlay.context.findRenderObject();
    if (renderObject is! RenderBox || overlayRenderObject is! RenderBox) {
      return;
    }
    final targetTopLeft = renderObject.localToGlobal(
      Offset.zero,
      ancestor: overlayRenderObject,
    );
    final targetRect = targetTopLeft & renderObject.size;
    _tooltipEntry = OverlayEntry(
      builder: (context) {
        final overlaySize = MediaQuery.sizeOf(context);
        final tooltipWidth = _plainTooltipWidthFor(context, widget.message);
        const tooltipHeight = 24.0;
        final left = (targetRect.right - tooltipWidth).clamp(
          8.0,
          math.max(8.0, overlaySize.width - tooltipWidth - 8),
        );
        final top = (targetRect.bottom + 8).clamp(
          8.0,
          math.max(8.0, overlaySize.height - tooltipHeight - 8),
        );
        return IgnorePointer(
          child: Stack(
            children: [
              Positioned(
                left: left.toDouble(),
                top: top.toDouble(),
                width: tooltipWidth,
                height: tooltipHeight,
                child: _SyncGlanceTooltip(
                  message: widget.message,
                  surfaceKey: const ValueKey('view-options-tooltip'),
                ),
              ),
            ],
          ),
        );
      },
    );
    overlay.insert(_tooltipEntry!);
  }

  void _hideTooltip() {
    _tooltipEntry?.remove();
    _tooltipEntry = null;
  }
}

/// Places a popover next to the control that opened it, measured — never from a
/// guessed height — and edge-aligned to it (DESIGN.md §menus):
///
/// * horizontally: to the **right** of the trigger when there is room, else its
///   right edge aligned to the trigger's;
/// * vertically, [below] a header trigger: under it, flipping above when there
///   is no room; beside a rail trigger: the popover's **top** aligned to the
///   trigger's top, or, when it would run off the bottom, its **bottom** aligned
///   to the trigger's bottom so it grows upward from it.
class _AnchoredPopoverLayout extends SingleChildLayoutDelegate {
  const _AnchoredPopoverLayout({
    required this.target,
    required this.width,
    required this.margin,
    required this.below,
  });

  final Rect target;
  final double width;
  final double margin;
  final bool below;

  static const _gap = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: math.max(0, constraints.maxHeight - 2 * margin),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final canPlaceRight =
        target.right + _gap + childSize.width + margin <= size.width;
    final left = canPlaceRight
        ? target.right + _gap
        : (target.right - childSize.width).clamp(
            margin,
            math.max(margin, size.width - childSize.width - margin),
          );
    final bottomLimit = size.height - margin;
    double top;
    if (below) {
      top = target.bottom + _gap;
      if (top + childSize.height > bottomLimit) {
        top = target.top - _gap - childSize.height;
      }
    } else {
      top = target.top;
      if (top + childSize.height > bottomLimit) {
        top = target.bottom - childSize.height;
      }
    }
    final maxTop = math.max(margin, bottomLimit - childSize.height);
    return Offset(left.toDouble(), top.clamp(margin, maxTop).toDouble());
  }

  @override
  bool shouldRelayout(_AnchoredPopoverLayout oldDelegate) {
    return oldDelegate.target != target ||
        oldDelegate.width != width ||
        oldDelegate.margin != margin ||
        oldDelegate.below != below;
  }
}

class _SyncGlancePopover extends StatelessWidget {
  const _SyncGlancePopover({
    required this.syncState,
    required this.review,
    required this.onReview,
    required this.onSyncNow,
    required this.onReconnect,
    required this.onOpenSyncSettings,
  });

  final SyncState syncState;
  final _SyncReview? review;
  final VoidCallback onReview;
  final VoidCallback onSyncNow;
  final VoidCallback onReconnect;
  final VoidCallback onOpenSyncSettings;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isSyncing = syncState is SyncingSyncState;
    final isOffline = syncState is OfflineSyncState;
    final statusColor = _syncStateColor(context, syncState);
    final isFailed = syncState is FailedSyncState;
    final isPersistentFailure = switch (syncState) {
      FailedSyncState(isPersistent: true) => true,
      _ => false,
    };
    final primaryLabel = isFailed ? 'Retry' : 'Sync now';
    final primaryIcon = isFailed ? Symbols.refresh : Symbols.sync;
    final primaryEnabled = !isSyncing && !isOffline;

    return _AppMenu(
      key: const ValueKey('sync-glance-popover-surface'),
      minWidth: 240,
      maxWidth: 280,
      children: [
        // Status header: a non-interactive 36dp row on the menu's own
        // leading-slot / label axes (DESIGN.md §menus, B17).
        Semantics(
          header: true,
          child: ConstrainedBox(
            key: const ValueKey('sync-popover-status-header'),
            constraints: const BoxConstraints(minHeight: _menuHeaderHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    height: 20,
                    child: Center(
                      child: Icon(
                        _syncStateIcon(syncState, review: review),
                        size: 20,
                        color: statusColor,
                        weight: 400,
                        opticalSize: 24,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // bodyMedium: the same 14 size as the action
                        // labels, regular weight because it is a readout,
                        // not an action. A warning wraps rather than being
                        // cut to "Sync completed with warnin…".
                        Text(
                          key: const ValueKey('sync-popover-status-label'),
                          _syncStateDetailLabel(syncState, review: review),
                          maxLines: isFailed ? 6 : 3,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            color: statusColor,
                          ),
                        ),
                        if (isOffline) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Waiting for a connection.',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const _AppMenuDivider(),
        if (review case final action?)
          _AppMenuActionItem(
            icon: Symbols.compare_arrows,
            label: action.count == 1 ? 'Review task' : 'Review tasks',
            trailingText: '${action.count}',
            onPressed: onReview,
          ),
        _AppMenuActionItem(
          icon: primaryIcon,
          label: primaryLabel,
          enabled: primaryEnabled,
          onPressed: onSyncNow,
        ),
        if (isPersistentFailure)
          _AppMenuActionItem(
            icon: Symbols.link,
            label: 'Reconnect account',
            onPressed: onReconnect,
          ),
        const _AppMenuDivider(),
        _AppMenuActionItem(
          icon: Symbols.settings,
          label: 'Open sync settings',
          onPressed: onOpenSyncSettings,
        ),
      ],
    );
  }
}

class _NavigationRail extends StatelessWidget {
  const _NavigationRail({
    required this.selectedDestination,
    required this.onDestinationSelected,
    required this.syncState,
    required this.review,
    required this.onSyncNow,
    required this.onOpenSyncSettings,
    required this.onAddPressed,
    this.bulkSelectionController,
  });

  final _HomeDestination selectedDestination;
  final ValueChanged<_HomeDestination> onDestinationSelected;
  final SyncState syncState;
  final _SyncReview? review;
  final VoidCallback onSyncNow;
  final VoidCallback onOpenSyncSettings;
  final VoidCallback onAddPressed;
  final _BulkSelectionController? bulkSelectionController;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      key: const ValueKey('home-navigation-rail'),
      color: colorScheme.surface,
      // On a short window (a phone on its side) the rail scrolls instead of
      // overflowing; otherwise the sync glance and Settings sit at its foot.
      child: SizedBox(
        width: _desktopNavigationRailWidth,
        child: CustomScrollView(
          key: const ValueKey('home-navigation-rail-scroll'),
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.only(top: 18, bottom: 18),
                child: Column(
                  children: [
                  const OrlinMark(size: 44),
                  const SizedBox(height: 18),
                  _AddTaskFab(
                    onPressed: onAddPressed,
                    selectionController: bulkSelectionController,
                    reserveSpace: true,
                  ),
                  const SizedBox(height: 26),
                  _RailDestination(
                    key: const ValueKey('rail-destination-today'),
                    icon: Symbols.today,
                    label: 'Today',
                    isSelected: selectedDestination == _HomeDestination.today,
                    onPressed: () => onDestinationSelected(_HomeDestination.today),
                  ),
                  const SizedBox(height: 16),
                  _RailDestination(
                    key: const ValueKey('rail-destination-lists'),
                    icon: Symbols.list_alt,
                    label: 'Lists',
                    isSelected: selectedDestination == _HomeDestination.lists,
                    onPressed: () => onDestinationSelected(_HomeDestination.lists),
                  ),
                  const Spacer(),
                  _SyncGlance(
                    syncState: syncState,
                    review: review,
                    tooltipBelow: false,
                    onSyncNow: onSyncNow,
                    onOpenSyncSettings: onOpenSyncSettings,
                  ),
                  const SizedBox(height: 14),
                  _RailDestination(
                    key: const ValueKey('rail-footer-settings'),
                    icon: Symbols.settings,
                    label: 'Settings',
                    selectedGrade: -25,
                    isSelected: selectedDestination == _HomeDestination.settings,
                    onPressed: () =>
                        onDestinationSelected(_HomeDestination.settings),
                  ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailDestination extends StatelessWidget {
  const _RailDestination({
    super.key,
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onPressed,
    this.selectedGrade = 0,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onPressed;

  /// GRAD of the filled glyph (the cog uses -25 to tame its weight).
  final double selectedGrade;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final foreground = isSelected
        ? colorScheme.onSecondaryContainer
        : colorScheme.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 80, minHeight: 56),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                key: ValueKey('rail-destination-$label-pill'),
                color: isSelected
                    ? colorScheme.secondaryContainer
                    : Colors.transparent,
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: ValueKey('rail-destination-$label-ink'),
                  onTap: onPressed,
                  customBorder: const StadiumBorder(),
                  overlayColor: _stateLayer(foreground),
                  child: SizedBox(
                    width: 56,
                    height: 32,
                    child: Center(
                      child: Icon(
                        icon,
                        size: 24,
                        fill: isSelected ? 1 : 0,
                        weight: 400,
                        grade: isSelected ? selectedGrade : 0,
                        opticalSize: 24,
                        color: foreground,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    (isSelected
                        ? theme.navigationRailTheme.selectedLabelTextStyle
                        : theme.navigationRailTheme.unselectedLabelTextStyle) ??
                    theme.textTheme.labelMedium?.copyWith(color: foreground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactNavigationBar extends StatelessWidget {
  const _CompactNavigationBar({
    required this.selectedDestination,
    required this.onDestinationSelected,
  });

  final _HomeDestination selectedDestination;
  final ValueChanged<_HomeDestination> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return NavigationBar(
      indicatorColor: colorScheme.secondaryContainer,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      selectedIndex: selectedDestination.index,
      onDestinationSelected: (index) {
        onDestinationSelected(_HomeDestination.values[index]);
      },
      destinations: const [
        NavigationDestination(
          icon: Icon(
            Symbols.today,
            size: 24,
            fill: 0,
            weight: 400,
            opticalSize: 24,
          ),
          selectedIcon: Icon(
            Symbols.today,
            size: 24,
            fill: 1,
            weight: 400,
            opticalSize: 24,
          ),
          label: 'Today',
        ),
        NavigationDestination(
          icon: Icon(
            Symbols.list_alt,
            size: 24,
            fill: 0,
            weight: 400,
            opticalSize: 24,
          ),
          selectedIcon: Icon(
            Symbols.list_alt,
            size: 24,
            fill: 1,
            weight: 400,
            opticalSize: 24,
          ),
          label: 'Lists',
        ),
        NavigationDestination(
          icon: Icon(
            Symbols.settings,
            size: 24,
            fill: 0,
            weight: 400,
            opticalSize: 24,
          ),
          // The filled cog carries more ink than its outline; GRAD -25 trims
          // the weight without touching the size (DESIGN.md §iconography).
          selectedIcon: Icon(
            Symbols.settings,
            size: 24,
            fill: 1,
            weight: 400,
            grade: -25,
            opticalSize: 24,
          ),
          label: 'Settings',
        ),
      ],
    );
  }
}

/// Clear space between the quick-add focus fill and its hairline.
const double _quickAddDividerGap = 4;

class _QuickAddRow extends StatefulWidget {
  const _QuickAddRow({
    required this.onSubmit,
    required this.interpret,
    this.hintText = 'Add a task…',
    super.key,
  });

  final Future<bool> Function(QuickAddSubmission submission) onSubmit;

  /// Reads the typed text into a title and due date (the due-date chip and
  /// what Enter saves).
  final QuickAddInterpreter interpret;
  final String hintText;

  @override
  State<_QuickAddRow> createState() => _QuickAddRowState();
}

class _QuickAddRowState extends State<_QuickAddRow> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  var _isFocused = false;
  var _isSaving = false;
  var _readDueFromText = true;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChanged);
    _controller.addListener(_handleTextChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleTextChanged);
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChanged() => setState(() {
    _isFocused = _focusNode.hasFocus;
  });

  // The chip follows the text; an emptied field starts reading dates again.
  void _handleTextChanged() => setState(() {
    if (_controller.text.isEmpty) _readDueFromText = true;
  });

  void _clear() {
    _controller.clear();
    _focusNode.requestFocus();
  }

  /// The person kept the date words as part of the title.
  void _keepAsText() {
    setState(() => _readDueFromText = false);
    _focusNode.requestFocus();
  }

  Future<void> _submit(String value) async {
    if (_isSaving) return;
    final reading = widget.interpret(value, readDue: _readDueFromText);
    if (reading.title.isEmpty) return;
    setState(() => _isSaving = true);
    final saved = await widget.onSubmit(reading.submission);
    if (!mounted) return;
    if (saved) _controller.clear();
    setState(() => _isSaving = false);
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final dueLabel = widget
        .interpret(_controller.text, readDue: _readDueFromText)
        .dueLabel;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _clear},
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : OrlinMotion.state,
            decoration: BoxDecoration(
              color: _isFocused
                  ? colorScheme.surfaceContainerHigh
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(OrlinRadii.md),
            ),
            child: Row(
              children: [
                const SizedBox(width: kTaskRowHorizontalPadding),
                // Same 48dp slot as a task row's checkbox, so the glyph sits
                // in the checkbox column and the text starts where task
                // titles start (DESIGN.md §quick add).
                SizedBox(
                  width: 48,
                  child: Center(
                    child: Icon(
                      Symbols.add,
                      color: _isFocused
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                      size: 18,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: const ValueKey('quick-add-field'),
                    controller: _controller,
                    focusNode: _focusNode,
                    enabled: !_isSaving,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      hintText: widget.hintText,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onSubmitted: _submit,
                  ),
                ),
                // The field keeps at least 3/5 of the free width, so a large
                // text scale or a narrow pane shortens the chip's label (it
                // ellipsizes) rather than squeezing out the typing area.
                if (dueLabel != null)
                  Flexible(
                    flex: 2,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        left: 8,
                        right: kTaskRowHorizontalPadding,
                      ),
                      child: QuickAddDueChip(
                        key: const ValueKey('quick-add-due-chip'),
                        label: dueLabel,
                        onDismissed: _keepAsText,
                      ),
                    ),
                  ),
                if (_isSaving)
                  const Padding(
                    padding: EdgeInsets.only(right: kTaskRowHorizontalPadding),
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
              ],
            ),
          ),
          // The hairline belongs to the list, outside the focus fill. It is an
          // M3 inset divider (same 14dp indent as task rows) and sits a few dp
          // below the fill, so it never touches the fill's rounded corners
          // (DESIGN.md §quick add).
          const SizedBox(height: _quickAddDividerGap),
          Divider(
            key: const ValueKey('quick-add-divider'),
            height: 1,
            thickness: 1,
            indent: kTaskRowHorizontalPadding,
            endIndent: kTaskRowHorizontalPadding,
            color: colorScheme.outlineVariant,
          ),
        ],
      ),
    );
  }
}

/// A Settings section on a phone, where the whole page scrolls. It is the M3
/// large top app bar: the back / sync row stays pinned, the large title and
/// supporting line scroll with the content, and once the title has gone
/// under the pinned row it reappears there in `titleLarge`. The back button
/// is therefore always reachable (DESIGN.md §page header — collapsing header).
/// A compact-window page with an M3 large top app bar: the row holding back,
/// sync and the page's actions stays pinned, while the large title (and
/// whatever sits under it, such as Today's chips) scrolls away beneath it.
/// Once the title has gone, the row shows it at titleLarge and takes
/// surfaceContainer.
///
/// [body] is the page's scrolling content and must begin with the large title
/// block (`_PageHeader(part: _PageHeaderPart.titleBlock, ...)`). Collapse is
/// read from the body's own vertical scroll notifications, so the body keeps
/// its own controller and `PageStorageKey`.
class _CollapsingTopAppBarPage extends StatefulWidget {
  const _CollapsingTopAppBarPage({
    required this.appBarKey,
    required this.title,
    required this.collapsedTitleKey,
    required this.body,
    this.leading,
    this.trailingActions = const [],
    this.selectionTasks,
    this.inlineTitle,
  });

  final Key appBarKey;
  final String title;
  final Key collapsedTitleKey;
  final Widget body;
  final Widget? leading;
  final List<Widget> trailingActions;

  /// When set, an active bulk selection replaces the pinned row with the
  /// contextual selection bar.
  final List<Task>? selectionTasks;

  /// For a top-level destination with no back arrow (Today): the title stays
  /// in the pinned row beside the actions, at the same place as every other
  /// tab's title, and only what sits under it scrolls away. The body then
  /// starts below the title rather than with it.
  final Widget? inlineTitle;

  @override
  State<_CollapsingTopAppBarPage> createState() =>
      _CollapsingTopAppBarPageState();
}

class _CollapsingTopAppBarPageState extends State<_CollapsingTopAppBarPage> {
  bool _isCollapsed = false;

  void _updateCollapsed(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    // Only real scrolling counts. iOS lets any list be pulled past its ends
    // (bounce), so a list that fits on screen must not collapse while pulled.
    final scrolled = metrics.pixels.clamp(
      metrics.minScrollExtent,
      metrics.maxScrollExtent,
    );
    // Collapsed once the large title's row has scrolled under the pinned row;
    // with the title inline, as soon as any content passes under the row.
    final threshold = widget.inlineTitle == null
        ? _pageHeaderTitleRowHeight / 2
        : 0.0;
    final isCollapsed = scrolled > threshold;
    if (isCollapsed != _isCollapsed) {
      setState(() => _isCollapsed = isCollapsed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : OrlinMotion.state;

    final inlineTitle = widget.inlineTitle;
    Widget row = inlineTitle != null
        // The tab header's own layout (title and actions on one row, same
        // top offset), with the 8dp an app bar keeps under its row.
        ? Padding(
            padding: const EdgeInsets.only(
              bottom: _compactAppBarVerticalPadding,
            ),
            child: _PageHeader(
              title: inlineTitle,
              trailingActions: widget.trailingActions,
              supportingRowHeight: 0,
            ),
          )
        : _PageHeader(
            part: _PageHeaderPart.chrome,
            leading: widget.leading,
            title: Text(widget.title),
            trailingActions: widget.trailingActions,
            collapsedTitle: AnimatedSwitcher(
              duration: duration,
              child: _isCollapsed
                  // The large title is still in the tree (scrolled away), so
                  // screen readers hear the page name once.
                  ? ExcludeSemantics(
                      key: widget.collapsedTitleKey,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          );
    final selectionTasks = widget.selectionTasks;
    if (selectionTasks != null) {
      row = _SelectionAwareHeader(
        tasks: selectionTasks,
        pinned: true,
        normalHeader: row,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // M3: a top app bar with content scrolled under it takes
        // surfaceContainer, so the pinned row reads as separate from the
        // content passing beneath it.
        TweenAnimationBuilder<Color?>(
          duration: duration,
          tween: ColorTween(
            end: _isCollapsed
                ? colorScheme.surfaceContainer
                : colorScheme.surface,
          ),
          builder: (context, color, child) => CustomPaint(
            // The bar's colour continues up behind the status bar, so a
            // scrolled-under bar is one band to the top of the screen.
            painter: _StatusBarFillPainter(
              color: color ?? colorScheme.surface,
              height: _StatusBarInsetScope.of(context),
            ),
            child: ColoredBox(
              key: widget.appBarKey,
              color: color ?? colorScheme.surface,
              child: child,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: kAppHorizontalContentMargin,
            ),
            child: ContentWidthConstraint(child: row),
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollMetricsNotification>(
            // Also fires after a restored scroll offset is laid out, when no
            // scroll gesture has happened yet.
            onNotification: (notification) {
              if (notification.depth == 0) {
                _updateCollapsed(notification.metrics);
              }
              return false;
            },
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification.depth == 0) {
                  _updateCollapsed(notification.metrics);
                }
                return false;
              },
              child: widget.body,
            ),
          ),
        ),
      ],
    );
  }
}

/// The top inset a `SafeArea` removed, so a pinned top app bar can paint its
/// colour up behind the status bar, as an M3 app bar does.
class _StatusBarInsetScope extends InheritedWidget {
  const _StatusBarInsetScope({required this.inset, required super.child});

  final double inset;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_StatusBarInsetScope>()
          ?.inset ??
      0;

  @override
  bool updateShouldNotify(_StatusBarInsetScope oldWidget) =>
      oldWidget.inset != inset;
}

/// A `SafeArea` that records the top inset it removes for
/// [_StatusBarInsetScope].
class _StatusBarAwareSafeArea extends StatelessWidget {
  const _StatusBarAwareSafeArea({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return _StatusBarInsetScope(
      inset: MediaQuery.paddingOf(context).top,
      child: SafeArea(child: child),
    );
  }
}

/// Paints [color] in the [height] above its own box: the status-bar strip
/// the home `SafeArea` keeps clear.
class _StatusBarFillPainter extends CustomPainter {
  const _StatusBarFillPainter({required this.color, required this.height});

  final Color color;
  final double height;

  @override
  void paint(Canvas canvas, Size size) {
    if (height <= 0) return;
    canvas.drawRect(
      Rect.fromLTWH(0, -height, size.width, height),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_StatusBarFillPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.height != height;
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({
    required this.title,
    this.supporting,
    this.leading,
    this.trailingActions = const [],
    this.titleRowHeight = _pageHeaderTitleRowHeight,
    this.supportingRowHeight = _pageHeaderSupportingRowHeight,
    this.growTitleRow = false,
    this.overlayTrailingActions = false,
    this.part = _PageHeaderPart.whole,
    this.collapsedTitle,
    this.showSyncAction = true,
  });

  final Widget title;
  final Widget? supporting;
  final Widget? leading;
  final List<Widget> trailingActions;
  final double titleRowHeight;

  /// Space reserved under the title for a supporting line; 0 for a header that
  /// never has one (task detail), so it does not read as dead space.
  final double supportingRowHeight;
  final bool growTitleRow;
  final bool overlayTrailingActions;

  /// [_PageHeaderPart.whole] unless the page pins its chrome row separately.
  final _PageHeaderPart part;

  /// Shown between the leading and trailing controls of the [chrome] part,
  /// once the large title has scrolled under it.
  final Widget? collapsedTitle;

  /// Whether the compact window's sync glance joins the trailing actions.
  final bool showSyncAction;

  @override
  Widget build(BuildContext context) {
    final compactSyncAction = showSyncAction
        ? _CompactHeaderSyncScope.maybeOf(context)?.syncAction
        : null;
    final effectiveTrailingActions = [?compactSyncAction, ...trailingActions];
    // The task-detail header overlays its own fixed 40dp action box.
    final padded = _hasPaddedHeaderTargets(context) && !overlayTrailingActions;
    final lift = padded ? 4.0 : 0.0;
    final effectiveLeading = leading == null
        ? null
        : Transform.translate(offset: const Offset(-12, 0), child: leading);
    return LayoutBuilder(
      builder: (context, _) {
        final separatesChrome =
            part != _PageHeaderPart.whole ||
            (MediaQuery.sizeOf(context).width < kExpandedBreakpoint &&
                leading != null);
        // Touch targets are 48dp, so the trailing group is 48 tall and 4dp
        // wider on each side than its 40dp layer: nudge it so the glyph stays
        // on the content margin.
        Widget trailingGroup() => Transform.translate(
          offset: Offset(padded ? 4 : 0, 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: effectiveTrailingActions,
          ),
        );
        final titleRow = Align(
          alignment: growTitleRow ? Alignment.topLeft : Alignment.centerLeft,
          child: title,
        );
        // Both rows reserve a *minimum* height, never a fixed one: at the
        // default text size they lay out exactly as before, but a larger
        // system text size grows them instead of clipping the descenders
        // ("Today" drawing as "Todav").
        final titleBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: titleRowHeight),
              child: titleRow,
            ),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: supportingRowHeight),
              child: supporting == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(
                        top: _pageHeaderSupportingGap,
                      ),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: supporting,
                      ),
                    ),
            ),
          ],
        );

        final chromeRow = SizedBox(
          height: 48,
          child: Row(
            children: [
              ?effectiveLeading,
              if (collapsedTitle != null) ...[
                if (effectiveLeading != null) const SizedBox(width: 4),
                Expanded(child: collapsedTitle!),
              ] else
                const Spacer(),
              if (effectiveTrailingActions.isNotEmpty) trailingGroup(),
            ],
          ),
        );
        switch (part) {
          case _PageHeaderPart.chrome:
            return Padding(
              padding: const EdgeInsets.symmetric(
                vertical: _compactAppBarVerticalPadding,
              ),
              child: chromeRow,
            );
          case _PageHeaderPart.titleBlock:
            return titleBlock;
          case _PageHeaderPart.whole:
            break;
        }

        return Padding(
          padding: EdgeInsets.only(
            top: separatesChrome
                ? _compactAppBarVerticalPadding
                : _pageHeaderTopOffset - lift,
          ),
          child: separatesChrome
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    chromeRow,
                    const SizedBox(height: _compactAppBarVerticalPadding),
                    titleBlock,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (effectiveLeading != null)
                      Padding(
                        padding: EdgeInsets.only(
                          top:
                              lift +
                              (overlayTrailingActions
                                  ? 0
                                  : _pageHeaderControlOpticalDrop),
                        ),
                        child: effectiveLeading,
                      ),
                    if (leading != null) const SizedBox(width: 8),
                    Expanded(
                      child:
                          overlayTrailingActions &&
                              effectiveTrailingActions.isNotEmpty
                          ? Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Padding(
                                  padding: EdgeInsets.only(top: lift),
                                  child: titleBlock,
                                ),
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  child: trailingGroup(),
                                ),
                              ],
                            )
                          : Padding(
                              padding: EdgeInsets.only(top: lift),
                              child: titleBlock,
                            ),
                    ),
                    if (!overlayTrailingActions &&
                        effectiveTrailingActions.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(
                          top: _pageHeaderControlOpticalDrop,
                        ),
                        child: trailingGroup(),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _SelectionAwareHeader extends StatelessWidget {
  const _SelectionAwareHeader({
    required this.tasks,
    required this.normalHeader,
    this.pinned = false,
  });

  final List<Task> tasks;
  final Widget normalHeader;

  /// True inside a pinned top app bar row ([_CollapsingTopAppBarPage]).
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final scope = _BulkSelectionScope.maybeOf(context);
    if (scope == null) return normalHeader;
    return AnimatedBuilder(
      animation: scope.controller,
      builder: (context, _) => scope.controller.isActive
          ? _BulkSelectionBar(tasks: tasks, scope: scope, pinned: pinned)
          : normalHeader,
    );
  }
}

class _BulkSelectionBar extends StatelessWidget {
  const _BulkSelectionBar({
    required this.tasks,
    required this.scope,
    this.pinned = false,
  });

  final List<Task> tasks;
  final _BulkSelectionScope scope;

  /// As a pinned top app bar row: the count sits in the row (M3 contextual
  /// top app bar) and the sync action steps aside for the selection actions.
  final bool pinned;

  List<Task> get _selectedTasks => tasks
      .where((task) => scope.controller.contains(task.localId))
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final selected = _selectedTasks;
    final title = Text(
      '${selected.length} selected',
      maxLines: pinned ? 1 : null,
      overflow: pinned ? TextOverflow.ellipsis : null,
      style: Theme.of(context).textTheme.titleLarge,
    );
    return KeyedSubtree(
      key: const ValueKey('bulk-selection-bar'),
      child: _PageHeader(
        part: pinned ? _PageHeaderPart.chrome : _PageHeaderPart.whole,
        showSyncAction: !pinned,
        collapsedTitle: pinned
            ? Align(alignment: Alignment.centerLeft, child: title)
            : null,
        leading: IconButton(
          key: const ValueKey('bulk-selection-close'),
          tooltip: 'Close selection',
          onPressed: scope.controller.clear,
          icon: Icon(
            Symbols.close,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        title: title,
        trailingActions: [
          IconButton(
            key: const ValueKey('bulk-selection-schedule'),
            tooltip: 'Schedule',
            onPressed: selected.isEmpty
                ? null
                : () => unawaited(scope.onSchedule(selected)),
            icon: const Icon(Symbols.event),
          ),
          IconButton(
            key: const ValueKey('bulk-selection-move'),
            tooltip: 'Move to',
            onPressed: selected.isEmpty
                ? null
                : () => unawaited(scope.onMove(selected)),
            icon: const Icon(Symbols.drive_file_move),
          ),
          IconButton(
            key: const ValueKey('bulk-selection-priority'),
            tooltip: 'Set priority',
            onPressed: selected.isEmpty
                ? null
                : () => unawaited(scope.onPriority(selected)),
            icon: const Icon(Symbols.flag),
          ),
          _BulkSelectionMoreMenu(
            tasks: tasks,
            selected: selected,
            scope: scope,
          ),
        ],
      ),
    );
  }
}

/// The selection bar keeps destructive actions below the routine ones.
class _BulkSelectionMoreMenu extends StatefulWidget {
  const _BulkSelectionMoreMenu({
    required this.tasks,
    required this.selected,
    required this.scope,
  });

  final List<Task> tasks;
  final List<Task> selected;
  final _BulkSelectionScope scope;

  @override
  State<_BulkSelectionMoreMenu> createState() => _BulkSelectionMoreMenuState();
}

class _BulkSelectionMoreMenuState extends State<_BulkSelectionMoreMenu> {
  final MenuController _menuController = MenuController();
  static const _menuWidth = 208.0;

  void _selectAction(VoidCallback action) {
    _menuController.close();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final scope = widget.scope;
    // Everything selected is already done → offer the reverse action.
    final markIncomplete =
        selected.isNotEmpty && selected.every((task) => task.isCompleted);

    return MenuAnchor(
      controller: _menuController,
      style: _appMenuAnchorStyle,
      menuChildren: [
        _AppMenu(
          key: const ValueKey('bulk-selection-menu'),
          minWidth: _menuWidth,
          maxWidth: _menuWidth,
          children: [
            _AppMenuActionItem(
              icon: Symbols.select_all,
              label: 'Select all',
              onPressed: () => _selectAction(
                () => scope.controller.selectAll(
                  widget.tasks.map((task) => task.localId),
                ),
              ),
            ),
            _AppMenuActionItem(
              icon: markIncomplete ? Symbols.remove_done : Symbols.task_alt,
              label: markIncomplete ? 'Mark incomplete' : 'Mark complete',
              onPressed: () => _selectAction(() {
                if (selected.isEmpty) return;
                unawaited(
                  markIncomplete
                      ? scope.onMarkIncomplete(selected)
                      : scope.onMarkComplete(selected),
                );
              }),
            ),
            if (selected.isNotEmpty) ...[
              const _AppMenuDivider(),
              _AppMenuActionItem(
                icon: Symbols.delete,
                label: 'Delete',
                iconColor: Theme.of(context).colorScheme.error,
                textColor: Theme.of(context).colorScheme.error,
                onPressed: () =>
                    _selectAction(() => unawaited(scope.onDelete(selected))),
              ),
            ],
          ],
        ),
      ],
      builder: (context, controller, child) {
        return _TrailingTooltip(
          message: 'More selection actions',
          suppressed: controller.isOpen,
          child: IconButton(
            key: const ValueKey('bulk-selection-more'),
            style: _headerTrailingIconButtonStyle(context),
            onPressed: () {
              if (controller.isOpen) {
                controller.close();
              } else {
                _openAnchoredMenu(
                  context: context,
                  controller: controller,
                  edge: _AppMenuAnchorEdge.right,
                  menuWidth: _menuWidth,
                );
              }
            },
            icon: const Icon(Symbols.more_vert),
          ),
        );
      },
    );
  }
}

class _TaskGroupHeader extends StatelessWidget {
  const _TaskGroupHeader({
    required this.title,
    required this.isWarning,
    super.key,
  });

  final String title;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final inset = _taskListLabelInset(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 8, inset, 6),
      child: Text(
        title.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: isWarning ? colorScheme.error : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _TaskGroup extends StatefulWidget {
  const _TaskGroup({
    required this.title,
    this.headerKey,
    this.headerAnchorKey,
    required this.tasks,
    this.taskRowKeys = const {},
    required this.collectionNames,
    required this.collectionColors,
    this.showCollectionName = true,
    required this.selectedTaskId,
    this.pendingTaskCompletionStates = const {},
    this.departingTaskIds = const {},
    this.completionDepartingTaskIds = const {},
    required this.dateTimeFormatter,
    required this.onTaskSelected,
    required this.onTaskCompletionToggled,
    this.dueDateDisplay = _DueDateDisplay.dateAndTime,
    this.isWarning = false,
    this.showIdentityDot = true,
    this.enableDragging = false,
  });

  final String title;
  final Key? headerKey;
  final Key? headerAnchorKey;
  final List<Task> tasks;
  final Map<String, GlobalKey> taskRowKeys;
  final Map<String, String> collectionNames;
  final Map<String, Color> collectionColors;
  final bool showCollectionName;
  final String? selectedTaskId;
  final Map<String, bool> pendingTaskCompletionStates;
  final Set<String> departingTaskIds;
  final Set<String> completionDepartingTaskIds;
  final AppDateTimeFormatter dateTimeFormatter;
  final ValueChanged<Task> onTaskSelected;
  final ValueChanged<Task> onTaskCompletionToggled;
  final _DueDateDisplay dueDateDisplay;
  final bool isWarning;
  final bool showIdentityDot;
  final bool enableDragging;

  @override
  State<_TaskGroup> createState() => _TaskGroupState();
}

class _TaskGroupState extends State<_TaskGroup> {
  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final selectionScope = _BulkSelectionScope.maybeOf(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.title.isNotEmpty)
            KeyedSubtree(
              key: widget.headerAnchorKey,
              child: _TaskGroupHeader(
                key: widget.headerKey,
                title: widget.title,
                isWarning: widget.isWarning,
              ),
            ),
          ...widget.tasks.map((task) {
            final isDeparting = widget.departingTaskIds.contains(task.localId);
            final isCompletionDeparture = widget.completionDepartingTaskIds
                .contains(task.localId);
            Widget buildTaskRow({bool showDivider = true}) => _TaskRow(
              showDivider: showDivider,
              task: task,
              collectionName:
                  widget.collectionNames[task.collectionId] ?? 'Tasks',
              collectionColor:
                  widget.collectionColors[task.collectionId] ??
                  colorScheme.primary,
              showCollectionName: widget.showCollectionName,
              dateTimeFormatter: widget.dateTimeFormatter,
              dueDateDisplay: widget.dueDateDisplay,
              isSelected: task.localId == widget.selectedTaskId,
              isBulkSelectionActive:
                  selectionScope?.controller.isActive ?? false,
              isBulkSelected:
                  selectionScope?.controller.contains(task.localId) ?? false,
              completionStateOverride:
                  widget.pendingTaskCompletionStates[task.localId],
              onPressed: () {
                if (selectionScope?.controller.isActive ?? false) {
                  selectionScope!.controller.toggle(task.localId);
                } else {
                  widget.onTaskSelected(task);
                }
              },
              onSelect: selectionScope == null
                  ? null
                  : () => selectionScope.controller.select(task.localId),
              onToggleSelection: selectionScope == null
                  ? null
                  : () => selectionScope.controller.toggle(task.localId),
              onToggleCompleted: () => widget.onTaskCompletionToggled(task),
              showIdentityDot: widget.showIdentityDot,
            );
            Widget taskRow = selectionScope == null
                ? buildTaskRow()
                : AnimatedBuilder(
                    animation: selectionScope.controller,
                    builder: (context, _) => buildTaskRow(),
                  );
            if (widget.enableDragging &&
                !(selectionScope?.controller.isActive ?? false)) {
              taskRow = Draggable<Task>(
                data: task,
                feedback: SizedBox(
                  width: 280,
                  child: Material(
                    color: colorScheme.surfaceContainerHigh,
                    elevation: 3,
                    borderRadius: BorderRadius.circular(OrlinRadii.md),
                    // The row's hairline belongs to the list, not the row: it
                    // must not travel with the drag.
                    child: buildTaskRow(showDivider: false),
                  ),
                ),
                childWhenDragging: Opacity(opacity: 0.32, child: taskRow),
                child: taskRow,
              );
            }
            final taskRowKey = widget.taskRowKeys[task.localId];
            if (taskRowKey != null) {
              taskRow = KeyedSubtree(key: taskRowKey, child: taskRow);
            }
            return ExcludeSemantics(
              excluding: isDeparting,
              child: IgnorePointer(
                ignoring: isDeparting,
                child: AnimatedSwitcher(
                  key: ValueKey('task-departure-${task.localId}'),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : isCompletionDeparture
                      ? OrlinMotion.complete
                      : OrlinMotion.state,
                  switchInCurve: OrlinMotion.curve,
                  switchOutCurve: OrlinMotion.curve,
                  transitionBuilder: (child, animation) => SizeTransition(
                    sizeFactor: animation,
                    alignment: Alignment.topLeft,
                    child: FadeTransition(opacity: animation, child: child),
                  ),
                  child: isDeparting
                      ? SizedBox.shrink(
                          key: ValueKey('task-departed-${task.localId}'),
                        )
                      : KeyedSubtree(
                          key: ValueKey('task-present-${task.localId}'),
                          child: taskRow,
                        ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

enum _DueDateDisplay {
  timeOnly,
  overdue,
  relativeDateAndTime,
  shortDateAndTime,
  dateAndTime,
}

enum _ListSortMode { dueTime, priority, manual }

/// A task's due value as the display zone reads it.
///
/// A timed due is the instant itself. A date-only due is midnight of its
/// calendar day in the display zone, so the date methods of
/// [AppDateTimeFormatter] read the right day in every zone.
extension _TaskDueDisplay on Task {
  DateTime? displayDue(AppDateTimeFormatter dateTimeFormatter) {
    final due = dueAt;
    return due == null
        ? null
        : dateTimeFormatter.dueInstant(due, dateOnly: dueIsDateOnly);
  }
}

/// Orders tasks by the wall-clock their due shows: a date-only due is midnight
/// of its day, a timed due its time in the device's zone. Comparing the raw
/// values would put a date-only due (a zone-less day) among the wrong timed ones
/// west of UTC.
DateTime? _dueSortKey(Task task) {
  final due = task.dueAt;
  if (due == null) {
    return null;
  }
  if (task.dueIsDateOnly) {
    final day = due.toUtc();
    return DateTime.utc(day.year, day.month, day.day);
  }
  final local = due.toLocal();
  return DateTime.utc(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
  );
}

/// Whether [task] is past due at [now]. A date-only due is overdue from the day
/// after it; a timed due from its moment.
bool _isTaskOverdue(
  AppDateTimeFormatter dateTimeFormatter,
  Task task,
  DateTime now,
) {
  final due = task.displayDue(dateTimeFormatter);
  if (due == null) {
    return false;
  }
  if (task.dueIsDateOnly) {
    return dateTimeFormatter.isBeforeDisplayDay(due, now);
  }
  return dateTimeFormatter
      .displayDateTime(due)
      .isBefore(dateTimeFormatter.displayDateTime(now));
}

TodayGroup _todayGroupForTask(
  Task task, {
  required DateTime now,
  required AppDateTimeFormatter dateTimeFormatter,
}) {
  return todayGroupForTask(
    task: task,
    now: now,
    displayDateTime: dateTimeFormatter.displayDateTime,
    isOverdue: (candidate, currentTime) =>
        _isTaskOverdue(dateTimeFormatter, candidate, currentTime),
  );
}

DateTime? _todayDueTimeForQuickSet({
  required TodayGroup group,
  required DateTime now,
  required TaskCreationPreferences preferences,
  required AppDateTimeFormatter dateTimeFormatter,
}) {
  final quickSet = switch (group) {
    TodayGroup.morning => preferences.morningTime,
    // Later (before the morning cut-off) is the afternoon + evening bands
    // merged; a drop into it takes the Afternoon quick-set time.
    TodayGroup.afternoon || TodayGroup.later => preferences.afternoonTime,
    TodayGroup.evening => preferences.eveningTime,
    _ => null,
  };
  if (quickSet == null) {
    return null;
  }
  final displayNow = dateTimeFormatter.displayDateTime(now);
  return switch (dateTimeFormatter.preferences.timeZone) {
    AppTimeZonePreference.system => DateTime(
      displayNow.year,
      displayNow.month,
      displayNow.day,
      quickSet.hour,
      quickSet.minute,
    ).toUtc(),
    AppTimeZonePreference.utc => DateTime.utc(
      displayNow.year,
      displayNow.month,
      displayNow.day,
      quickSet.hour,
      quickSet.minute,
    ),
  };
}

WidgetStateProperty<Color?> _stateLayer(Color color) {
  return WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.dragged)) {
      return color.withValues(alpha: 0.16);
    }
    if (states.contains(WidgetState.focused) ||
        states.contains(WidgetState.pressed)) {
      return color.withValues(alpha: 0.10);
    }
    if (states.contains(WidgetState.hovered)) {
      return color.withValues(alpha: 0.08);
    }
    return null;
  });
}

/// Header action buttons keep a 40dp visual layer. The tap target follows the
/// platform: M3's 48dp on touch platforms (`MaterialTapTargetSize.padded`) and
/// shrink-wrapped on desktop pointer platforms, matching Flutter's own M3
/// defaults. [_PageHeader] absorbs the extra 4dp so the glyph does not move.
ButtonStyle _headerTrailingIconButtonStyle(BuildContext context) {
  return IconButton.styleFrom(
    fixedSize: const Size.square(40),
    minimumSize: const Size.square(40),
    padding: EdgeInsets.zero,
    tapTargetSize: Theme.of(context).materialTapTargetSize,
  );
}

/// True when header buttons get the padded 48dp touch target.
bool _hasPaddedHeaderTargets(BuildContext context) =>
    Theme.of(context).materialTapTargetSize == MaterialTapTargetSize.padded;

InteractiveInkFeatureFactory _splashFactoryFor(BuildContext context) {
  return MediaQuery.disableAnimationsOf(context)
      ? NoSplash.splashFactory
      : InkRipple.splashFactory;
}

OrlinColors _orlinColorsFor(BuildContext context) {
  return Theme.of(context).extension<OrlinColors>() ??
      OrlinColors.fromBrightness(Theme.of(context).brightness);
}

/// Container for the priority tile — same mapping as the priority picker.
Color _priorityTileColor({
  required int? priority,
  required ColorScheme colorScheme,
  required OrlinColors orlinColors,
}) {
  if (priority == null || priority <= 0) {
    return colorScheme.surfaceContainerHigh;
  }
  if (priority <= 4) {
    return colorScheme.errorContainer;
  }
  if (priority == 5) {
    return orlinColors.warningContainer;
  }
  if (priority <= 9) {
    return colorScheme.primaryContainer;
  }
  return colorScheme.surfaceContainerHigh;
}

Color? _priorityFlagAccentColor({
  required int? priority,
  required ColorScheme colorScheme,
  required OrlinColors orlinColors,
}) {
  if (priority == null || priority <= 0) {
    return null;
  }
  if (priority <= 4) {
    return colorScheme.error;
  }
  if (priority == 5) {
    return orlinColors.warning;
  }
  if (priority <= 9) {
    return colorScheme.onPrimaryContainer;
  }
  return null;
}

/// Press target for a task row: M3 state layers only. Rows wider than ~400px
/// cross-fade a flat layer instead of rippling (an origin ripple across a wide
/// row reads as a progress bar) — DESIGN.md §interaction & state layers.
class _TaskRowInkWell extends StatelessWidget {
  const _TaskRowInkWell({
    required this.onTap,
    required this.onLongPress,
    required this.borderRadius,
    required this.child,
  });

  final GestureTapCallback? onTap;
  final GestureLongPressCallback? onLongPress;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) => InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: borderRadius,
        splashFactory: constraints.maxWidth > 400
            ? NoSplash.splashFactory
            : null,
        overlayColor: _stateLayer(colorScheme.onSurface),
        child: child,
      ),
    );
  }
}

class _TaskCompletionCheckbox extends StatelessWidget {
  static const _visualSize = 18.0;

  const _TaskCompletionCheckbox({
    required this.task,
    this.completionStateOverride,
    required this.onToggleCompleted,
    required this.surfaceKey,
    required this.visualKey,
  });

  final Task task;
  final bool? completionStateOverride;
  final VoidCallback onToggleCompleted;
  final Key surfaceKey;
  final Key visualKey;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isCompleted = completionStateOverride ?? task.isCompleted;

    return Semantics(
      button: true,
      checked: isCompleted,
      label: isCompleted ? 'Mark incomplete' : 'Mark complete',
      child: SizedBox.square(
        key: surfaceKey,
        dimension: 48,
        child: Material(
          color: Colors.transparent,
          // M3: a 40dp circular state layer inside the 48dp target.
          child: InkResponse(
            onTap: onToggleCompleted,
            radius: 20,
            highlightShape: BoxShape.circle,
            containedInkWell: false,
            overlayColor: _stateLayer(colorScheme.primary),
            splashFactory: _splashFactoryFor(context),
            child: Center(
              child: AnimatedContainer(
                key: visualKey,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : OrlinMotion.complete,
                curve: OrlinMotion.curve,
                width: _visualSize,
                height: _visualSize,
                decoration: BoxDecoration(
                  color: isCompleted ? colorScheme.primary : Colors.transparent,
                  border: Border.all(
                    color: isCompleted
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                    width: 2,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
                child: isCompleted
                    ? Icon(
                        Symbols.check,
                        size: 14,
                        color: colorScheme.onPrimary,
                        weight: 400,
                        opticalSize: 24,
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskSelectionCheckbox extends StatelessWidget {
  const _TaskSelectionCheckbox({
    required this.taskId,
    required this.selected,
    required this.onToggle,
  });

  final String taskId;
  final bool selected;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      checked: selected,
      label: selected ? 'Deselect task' : 'Select task',
      child: SizedBox.square(
        key: ValueKey('task-row-selection-checkbox-$taskId'),
        dimension: 48,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(24),
            overlayColor: _stateLayer(colorScheme.primary),
            child: Center(
              child: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : OrlinMotion.complete,
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: selected ? colorScheme.primary : Colors.transparent,
                  border: Border.all(
                    color: selected
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                    width: 2,
                  ),
                  borderRadius: BorderRadius.circular(2),
                ),
                child: selected
                    ? Icon(
                        Symbols.check,
                        size: 14,
                        color: colorScheme.onPrimary,
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.collectionName,
    required this.collectionColor,
    required this.showCollectionName,
    required this.dateTimeFormatter,
    this.dueDateDisplay = _DueDateDisplay.dateAndTime,
    required this.isSelected,
    this.isBulkSelectionActive = false,
    this.isBulkSelected = false,
    this.completionStateOverride,
    required this.onPressed,
    this.onSelect,
    this.onToggleSelection,
    required this.onToggleCompleted,
    this.showIdentityDot = true,
    this.showDivider = true,
  });

  final Task task;
  final String collectionName;
  final Color collectionColor;
  final bool showCollectionName;
  final AppDateTimeFormatter dateTimeFormatter;
  final _DueDateDisplay dueDateDisplay;
  final bool isSelected;
  final bool isBulkSelectionActive;
  final bool isBulkSelected;
  final bool? completionStateOverride;
  final VoidCallback onPressed;
  final VoidCallback? onSelect;
  final VoidCallback? onToggleSelection;
  final VoidCallback onToggleCompleted;
  final bool showIdentityDot;

  /// The hairline under the row. Off for drag feedback.
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final orlinColors = _orlinColorsFor(context);
    final isCompleted = completionStateOverride ?? task.isCompleted;
    final metadataLineChildren = _metadataLineChildren(
      context: context,
      colorScheme: colorScheme,
    );
    final priorityFlagColor = _priorityFlagAccentColor(
      priority: task.priority,
      colorScheme: colorScheme,
      orlinColors: orlinColors,
    );
    final rowColor = (isBulkSelectionActive ? isBulkSelected : isSelected)
        ? colorScheme.secondaryContainer
        : Colors.transparent;
    final borderRadius = BorderRadius.circular(OrlinRadii.md);
    final leadingControl = isBulkSelectionActive
        ? _TaskSelectionCheckbox(
            taskId: task.localId,
            selected: isBulkSelected,
            onToggle: onToggleSelection!,
          )
        : _TaskCompletionCheckbox(
            task: task,
            completionStateOverride: completionStateOverride,
            onToggleCompleted: onToggleCompleted,
            surfaceKey: ValueKey('task-row-checkbox-${task.localId}'),
            visualKey: ValueKey('task-row-checkbox-visual-${task.localId}'),
          );

    final animationDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : OrlinMotion.complete;
    final titleStyle =
        Theme.of(context).textTheme.bodyLarge?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w400,
          color: isCompleted
              ? colorScheme.onSurfaceVariant
              : colorScheme.onSurface,
          decoration: isCompleted
              ? TextDecoration.lineThrough
              : TextDecoration.none,
        ) ??
        TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w400,
          color: isCompleted
              ? colorScheme.onSurfaceVariant
              : colorScheme.onSurface,
          decoration: isCompleted
              ? TextDecoration.lineThrough
              : TextDecoration.none,
        );

    // Bleeding rows put the checkbox's drawn box on the title's keyline: the
    // target's own slack is the leading padding, and the trailing marks stay
    // where they were.
    final bleed = _TaskRowBleedScope.of(context);
    final leadingPadding = bleed > 0
        ? bleed - _taskRowCheckboxSlack
        : kTaskRowHorizontalPadding;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedOpacity(
          duration: animationDuration,
          curve: OrlinMotion.curve,
          opacity: isCompleted ? 0.6 : 1,
          child: GestureDetector(
            onSecondaryTap: onSelect,
            child: Material(
              key: ValueKey('task-row-card-${task.localId}'),
              color: rowColor,
              shape: RoundedRectangleBorder(
                borderRadius: borderRadius,
                side: BorderSide.none,
              ),
              child: _TaskRowInkWell(
                onTap: onPressed,
                onLongPress: onSelect,
                borderRadius: borderRadius,
                child: Stack(
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        leadingPadding,
                        12,
                        kTaskRowHorizontalPadding + bleed,
                        12,
                      ),
                      // M3 list item: leading and trailing elements are
                      // centred on a one- or two-line row (titles never wrap).
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 48,
                            height: _taskRowTitleLineHeight,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TweenAnimationBuilder<TextStyle?>(
                                  duration: animationDuration,
                                  curve: OrlinMotion.curve,
                                  tween: TextStyleTween(end: titleStyle),
                                  builder: (context, style, child) => Text(
                                    _displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: style,
                                  ),
                                ),
                                if (metadataLineChildren.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Row(children: metadataLineChildren),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!isCompleted &&
                                  priorityFlagColor != null) ...[
                                Icon(
                                  Symbols.flag,
                                  size: 18,
                                  color: priorityFlagColor,
                                  fill: 1,
                                  weight: 400,
                                  opticalSize: 24,
                                ),
                                if (_hasTrailingUrl || showIdentityDot)
                                  const SizedBox(width: 11),
                              ],
                              if (_hasTrailingUrl) ...[
                                Icon(
                                  Symbols.link,
                                  size: 18,
                                  color: colorScheme.onSurfaceVariant,
                                  weight: 400,
                                  opticalSize: 24,
                                ),
                                if (showIdentityDot) const SizedBox(width: 8),
                              ],
                              if (showIdentityDot)
                                _IdentityDot(
                                  key: ValueKey(
                                    'task-row-identity-dot-${task.localId}',
                                  ),
                                  color: collectionColor,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: leadingPadding,
                      top: 0,
                      bottom: 0,
                      child: Center(child: leadingControl),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // An M3 inset divider (related items in one section): indented by the
        // row's own 14dp padding each side, so it never meets the rounded corners
        // of a hover / selected fill. Its box stays the row's full width. Where
        // rows bleed past the margin it spans the title's keyline to the
        // trailing margin instead.
        if (showDivider)
          Divider(
            key: ValueKey('task-row-divider-${task.localId}'),
            height: 1,
            thickness: 1,
            indent: bleed > 0 ? bleed : kTaskRowHorizontalPadding,
            endIndent: bleed > 0 ? bleed : kTaskRowHorizontalPadding,
            color: colorScheme.outlineVariant,
          ),
      ],
    );
  }

  List<Widget> _metadataLineChildren({
    required BuildContext context,
    required ColorScheme colorScheme,
  }) {
    final isOverdue =
        !task.isCompleted &&
        task.dueAt != null &&
        _isTaskOverdue(dateTimeFormatter, task, DateTime.now());
    final textStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      color: colorScheme.onSurfaceVariant,
    );
    final overdueTextStyle = textStyle?.copyWith(color: colorScheme.error);
    final children = <Widget>[];

    void addSeparator() {
      if (children.isNotEmpty) {
        children.add(_MetadataText(' · ', style: textStyle));
      }
    }

    void addText(String text, {bool flexible = true, TextStyle? style}) {
      if (text.isEmpty) {
        return;
      }
      final child = _MetadataText(text, style: style ?? textStyle);
      children.add(
        flexible ? Flexible(fit: FlexFit.loose, child: child) : child,
      );
    }

    void addRecurrenceIcon() {
      if (task.isCompleted || task.recurrenceRule == null) {
        return;
      }
      children.add(
        Tooltip(
          message: _recurrenceTooltip(task.recurrenceRule!),
          child: Icon(
            Symbols.loop,
            size: 16,
            color: colorScheme.onSurfaceVariant,
            fill: 0,
            weight: 400,
            opticalSize: 24,
          ),
        ),
      );
      children.add(const SizedBox(width: 5));
    }

    if (task.conflictDraft != null ||
        task.syncStatus == TaskSyncStatus.syncConflict) {
      final warning = _orlinColorsFor(context).warning;
      children.add(
        Icon(
          Symbols.warning,
          size: 16,
          color: warning,
          weight: 400,
          opticalSize: 24,
        ),
      );
      children.add(const SizedBox(width: 4));
      addText('Needs review', style: textStyle?.copyWith(color: warning));
      if (task.dueAt != null ||
          task.reminderAt != null ||
          (!task.isCompleted && task.recurrenceRule != null)) {
        addSeparator();
      }
    } else if (_hasQueuedSyncChange(task.syncStatus) ||
        task.syncStatus == TaskSyncStatus.syncError) {
      final rejected =
          task.writePaused || task.syncStatus == TaskSyncStatus.syncError;
      final label =
          task.writeRejection?.message ??
          (task.storageBlocked
              ? TaskSyncSummary.storageWarning
              : _isListMove(task)
              ? (rejected ? 'Move could not sync' : 'Move waiting to sync')
              : (rejected ? 'Changes could not sync' : 'Waiting to sync'));
      children.add(
        Tooltip(
          message: label,
          child: Icon(
            _taskSyncStatusIcon(task),
            size: 16,
            color: rejected
                ? colorScheme.error
                : _orlinColorsFor(context).warning,
            weight: 400,
            opticalSize: 24,
          ),
        ),
      );
      children.add(const SizedBox(width: 5));
    }

    if (task.dueAt != null) {
      _addDueMetadata(
        children: children,
        addSeparator: addSeparator,
        addText: addText,
        addRecurrenceIcon: addRecurrenceIcon,
        dueTextStyle: isOverdue ? overdueTextStyle : textStyle,
      );
    } else if (task.reminderAt != null) {
      addRecurrenceIcon();
      final time = dateTimeFormatter.formatTime(task.reminderAt!);
      children.addAll([
        Tooltip(
          message: 'Reminder',
          excludeFromSemantics: true,
          child: Icon(
            Symbols.notifications,
            size: 16,
            color: colorScheme.onSurfaceVariant,
            fill: 0,
            weight: 400,
            opticalSize: 24,
          ),
        ),
        const SizedBox(width: 5),
        Flexible(
          child: _MetadataText(
            time,
            style: textStyle,
            semanticsLabel: 'Reminder, $time',
          ),
        ),
      ]);
    } else {
      addRecurrenceIcon();
    }

    if (showCollectionName) {
      addSeparator();
      addText(collectionName);
    }
    return children;
  }

  void _addDueMetadata({
    required List<Widget> children,
    required VoidCallback addSeparator,
    required void Function(String text, {bool flexible, TextStyle? style})
    addText,
    required VoidCallback addRecurrenceIcon,
    required TextStyle? dueTextStyle,
  }) {
    // The due as the display zone reads it, so a date-only due shows its own
    // day in every zone.
    final dueAt = task.displayDue(dateTimeFormatter)!;
    if (task.dueIsDateOnly) {
      addRecurrenceIcon();
      addText(_formatDueAt(dueAt), style: dueTextStyle);
      return;
    }

    switch (dueDateDisplay) {
      case _DueDateDisplay.timeOnly:
        addRecurrenceIcon();
        addText(dateTimeFormatter.formatTime(dueAt), style: dueTextStyle);
      case _DueDateDisplay.overdue:
        addRecurrenceIcon();
        addText(_formatOverdueDueAt(dueAt), style: dueTextStyle);
      case _DueDateDisplay.relativeDateAndTime:
        addText(_formatRelativeDueDate(dueAt), style: dueTextStyle);
        addSeparator();
        addRecurrenceIcon();
        addText(dateTimeFormatter.formatTime(dueAt), style: dueTextStyle);
      case _DueDateDisplay.shortDateAndTime:
      case _DueDateDisplay.dateAndTime:
        addRecurrenceIcon();
        addText(_formatDueAt(dueAt), style: dueTextStyle);
    }
  }

  String _formatDueAt(DateTime dueAt) {
    return switch (dueDateDisplay) {
      _DueDateDisplay.timeOnly =>
        task.dueIsDateOnly ? '' : dateTimeFormatter.formatTime(dueAt),
      _DueDateDisplay.overdue => _formatOverdueDueAt(dueAt),
      _DueDateDisplay.relativeDateAndTime => _formatRelativeDueAt(dueAt),
      _DueDateDisplay.shortDateAndTime =>
        task.dueIsDateOnly
            ? dateTimeFormatter.formatHumanDate(dueAt)
            : dateTimeFormatter.formatHumanDateTime(dueAt),
      _DueDateDisplay.dateAndTime =>
        task.dueIsDateOnly
            ? dateTimeFormatter.formatHumanDate(dueAt)
            : dateTimeFormatter.formatHumanDateTime(dueAt),
    };
  }

  String _formatOverdueDueAt(DateTime dueAt) {
    final dueDate = dateTimeFormatter.displayDate(dueAt);
    final today = dateTimeFormatter.displayDate(DateTime.now());
    return dueDate == today
        ? dateTimeFormatter.formatTime(dueAt)
        : _formatRelativeDueDate(dueAt);
  }

  String _formatRelativeDueAt(DateTime dueAt) {
    final dateLabel = _formatRelativeDueDate(dueAt);
    if (task.dueIsDateOnly) {
      return dateLabel;
    }

    return '$dateLabel · ${dateTimeFormatter.formatTime(dueAt)}';
  }

  String _formatRelativeDueDate(DateTime dueAt) {
    final now = DateTime.now();
    final name = dateTimeFormatter.relativeDayName(dueAt, relativeTo: now);
    if (name != null) return name;
    final difference = dateTimeFormatter.displayDayDifference(
      dueAt,
      relativeTo: now,
    );
    if (difference > -7 && difference < 7) {
      return _shortWeekday(dateTimeFormatter.displayDateTime(dueAt));
    }

    return dateTimeFormatter.formatShortMonthDay(dueAt);
  }

  String get _displayTitle {
    return task.title
        .replaceFirst(
          RegExp(r'\s+https?:\/\/\S+\s*$', caseSensitive: false),
          '',
        )
        .trim();
  }

  bool get _hasTrailingUrl {
    return RegExp(
      r'\s+https?:\/\/\S+\s*$',
      caseSensitive: false,
    ).hasMatch(task.title);
  }

  String _shortWeekday(DateTime value) {
    return switch (value.weekday) {
      DateTime.monday => 'Mon',
      DateTime.tuesday => 'Tue',
      DateTime.wednesday => 'Wed',
      DateTime.thursday => 'Thu',
      DateTime.friday => 'Fri',
      DateTime.saturday => 'Sat',
      _ => 'Sun',
    };
  }

  String _recurrenceTooltip(String recurrenceRule) {
    return _recurrenceSummary(
      recurrenceRule,
      sourceTask: task,
      fallback: 'Repeats',
      dateTimeFormatter: dateTimeFormatter,
      sentence: true,
    );
  }
}

class _MetadataText extends StatelessWidget {
  const _MetadataText(this.text, {required this.style, this.semanticsLabel});

  final String text;
  final TextStyle? style;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      semanticsLabel: semanticsLabel,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}

class _TodayHeaderSummary extends StatelessWidget {
  const _TodayHeaderSummary({
    required this.dateLabel,
    required this.taskCountLabel,
    required this.isPeekingAllLists,
  });

  final String dateLabel;
  final String taskCountLabel;
  final bool isPeekingAllLists;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: colorScheme.onSurfaceVariant);
    return Text(
      '$dateLabel · ${isPeekingAllLists ? 'Viewing all lists · ' : ''}'
      '$taskCountLabel',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}

String _attachmentCount(int count) => count == 1 ? '1 file' : '$count files';

Future<void> _showAttachments(
  BuildContext context,
  String taskTitle,
  List<TaskAttachment> attachments,
) => _showPickerSurface<void>(
  context: context,
  builder: (context) => _PickerSurface(
    maxWidth: 500,
    actions: Align(
      alignment: AlignmentDirectional.centerEnd,
      child: TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ),
    child: Padding(
      padding: _pickerContentPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _PickerHeader(
            icon: Symbols.attach_file,
            title: 'Attachments',
            subtitle: taskTitle,
          ),
          const SizedBox(height: 16),
          TaskAttachmentList(attachments: attachments),
        ],
      ),
    ),
  ),
);

Future<void> _compareTaskVersions({
  required BuildContext context,
  required WidgetRef ref,
  required Task server,
  required AppDateTimeFormatter dateTimeFormatter,
  required VoidCallback onRetrySync,
}) async {
  final draft = server.conflictDraft;
  if (draft == null) return;
  final deleting = draft.syncStatus == TaskSyncStatus.pendingDelete;
  final recovering = draft.syncStatus == TaskSyncStatus.pendingCreate &&
      draft.sourceCalendarData != null;
  final moving = !deleting && draft.collectionId != server.collectionId;
  final review = ref.read(repeatEditReviewProvider(server));
  final canKeepLocal = review == null || review.proposed != null;
  final preview = review?.proposed ?? draft;
  final serverFiles = ref.read(taskAttachmentsProvider(server));
  final serverSchedule = ref.read(importedTaskScheduleProvider(server));
  final draftSchedule = ref.read(importedTaskScheduleProvider(preview));
  final repairedStart = ref.read(conflictRepeatStartProvider(server));
  final draftFiles = deleting
      ? const <TaskAttachment>[]
      : ref.read(taskAttachmentsProvider(preview));
  final showFiles = serverFiles.isNotEmpty || draftFiles.isNotEmpty;
  final differentSchedule = serverSchedule != draftSchedule &&
      server.dueAt == null && draft.dueAt == null &&
      server.repeatStartDate == null && draft.repeatStartDate == null;
  final restoreCalendar = (showFiles || differentSchedule) &&
      ref.read(restoresDraftCalendarProvider(server));
  final repository = await ref.read(taskRepositoryProvider.future);
  final listNames = <String, String>{};
  if (moving) {
    final result = await repository.loadTaskCollections(server.accountId);
    if (result case Success(:final value)) {
      for (final collection in value) {
        listNames[collection.collectionId] = collection.displayName;
      }
    }
  }
  if (!context.mounted) return;

  Widget versionSummary(
    String label,
    Task version,
    List<TaskAttachment> files,
    ImportedTaskSchedule? schedule,
  ) {
    final status = switch (version.status) {
      TaskStatus.needsAction => 'Open',
      TaskStatus.completed => 'Completed',
      TaskStatus.inProcess => 'In progress',
      TaskStatus.cancelled => 'Cancelled',
      TaskStatus.pending => 'Pending',
      TaskStatus.failed => 'Failed',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(version.title),
        if (moving)
          Text('List · ${listNames[version.collectionId] ?? 'Unavailable'}'),
        if (version.description case final notes?)
          Text(notes)
        else if (review != null && server.description != preview.description)
          const Text('No notes'),
        Text(status),
        if (version.dueAt != null)
          Text('Due ${_formatTaskDue(version, dateTimeFormatter)}'),
        if (version.reminderAt case final reminder?)
          Text('Reminder ${dateTimeFormatter.formatHumanDateTime(reminder)}'),
        if (version.priority != null ||
            (review != null && server.priority != preview.priority))
          Text('Priority ${_priorityLabel(version.priority)}'),
        if (version.recurrenceRule != null)
          Text(_taskRecurrenceText(version, dateTimeFormatter)),
        if (schedule != null) ...[
          Text('Starts ${_scheduleDate(schedule.start, schedule, dateTimeFormatter)}'),
          if (schedule.derivedDue case final end?)
            Text('Due ${_scheduleDate(end, schedule, dateTimeFormatter)} (from duration)'),
        ] else if (version.repeatStartDate case final start?)
          Text('Starts ${dateTimeFormatter.formatRepeatDate(start)}'),
        if (files.isNotEmpty)
          TextButton.icon(
            onPressed: () => _showAttachments(context, version.title, files),
            icon: const Icon(Symbols.attach_file),
            label: Text('Attachments · ${_attachmentCount(files.length)}'),
          )
        else if (showFiles)
          const Text('No attachments'),
      ],
    );
  }

  final keepLocal = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Compare versions'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          versionSummary('Server copy', server, serverFiles, serverSchedule),
          const Divider(height: 32),
          if (deleting)
            const Text(
              'You asked to delete this task before it changed on the server.',
            )
          else
            versionSummary('Your changes', preview, draftFiles, draftSchedule),
          const SizedBox(height: 16),
          Text(
            !canKeepLocal
                ? 'The server copy changed again. Orlin can’t safely apply '
                      'your edits to this repeat. Choose Decide later to keep '
                      'them on this device.'
                : deleting
                ? 'Deleting will remove the updated task on the next sync.'
                : moving
                ? 'Keeping your changes will move this task on the next sync.'
                : recovering
                ? 'The recovered task may differ in details that aren’t shown '
                      'here, such as extra reminders. Keeping your changes '
                      'will replace the server copy on the next sync.'
                : review?.titleOnly == true
                ? 'The repeat dates changed on the server. You can keep your '
                      'title and use the server’s dates and other details.'
                : review != null
                ? 'Keeping your changes uses the server’s repeat dates and '
                      'keeps any details you didn’t edit.'
                : repairedStart != null
                ? 'The server has the same start and due date. Keeping your '
                      'changes will set the start to '
                      '${dateTimeFormatter.formatRepeatDate(repairedStart)} '
                      'and keep the due dates.'
                : 'Your changes will replace the server copy on the next sync.',
          ),
          if (showFiles && !deleting && review == null)
            Text(
              restoreCalendar
                  ? 'Keeping your changes uses the files saved on this device.'
                  : 'Keeping your changes uses the server’s attachments.',
            ),
          if (differentSchedule && !deleting)
            Text(
              restoreCalendar
                  ? 'Keeping your changes uses the start and duration saved on this device.'
                  : 'Keeping your changes uses the server’s start and duration.',
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Decide later'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Keep server copy'),
        ),
        if (canKeepLocal)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: deleting
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  )
                : null,
            child: Text(
              deleting
                  ? 'Delete task'
                  : review?.titleOnly == true
                  ? 'Keep my title'
                  : 'Keep my changes',
            ),
          ),
      ],
    ),
  );
  if (!context.mounted || keepLocal == null) return;
  final result = await repository.resolveTaskConflict(
    server,
    keepLocal: keepLocal,
  );
  if (!context.mounted) return;
  if (result case Failure(:final error)) {
    _showPlainSnackBar(context, error.message);
    return;
  }
  ref.invalidate(cachedHomeDataProvider(server.accountId));
  ref.invalidate(cachedAccountsHomeDataProvider);
  if (ref.read(syncStatusProvider) case FailedSyncState(conflictsOnly: true)) {
    ref.invalidate(syncStatusProvider);
  }
  if (keepLocal) onRetrySync();
}

String _scheduleDate(
  DateTime date,
  ImportedTaskSchedule schedule,
  AppDateTimeFormatter formatter,
) {
  if (schedule.dateOnly) return formatter.formatRepeatDate(date);
  final day = formatter.relativeDayName(date) ?? formatter.formatNumericDate(date);
  return '$day, ${formatter.formatTime(date)}';
}

String _formatTaskDue(Task task, AppDateTimeFormatter formatter) {
  final due = task.displayDue(formatter)!;
  return task.dueIsDateOnly
      ? formatter.formatHumanDate(due)
      : formatter.formatHumanDateTime(due);
}

String _taskRecurrenceText(Task task, AppDateTimeFormatter formatter) =>
    _recurrenceSummary(
      task.recurrenceRule!,
      sourceTask: task,
      fallback: 'Repeats',
      dateTimeFormatter: formatter,
    );

String _priorityLabel(int? priority) {
  if (priority == null || priority <= 0) return 'None';
  return _priorityLabels[priority] ?? 'Priority $priority';
}

class _TaskSyncReviewPanel extends StatelessWidget {
  const _TaskSyncReviewPanel({this.onCompare});

  final VoidCallback? onCompare;

  @override
  Widget build(BuildContext context) {
    final colors = _orlinColorsFor(context);
    final foreground = colors.onWarningContainer;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.warningContainer,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Symbols.warning,
              color: foreground,
              weight: 400,
              opticalSize: 24,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Needs review',
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(color: foreground),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    onCompare == null
                        ? 'This task changed before your edits synced. '
                              'orlin loaded the server copy for review.'
                        : 'You’re viewing the server copy. Your changes are '
                              'saved on this device until you choose.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: foreground,
                    ),
                  ),
                  if (onCompare != null) ...[
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: onCompare,
                      style: FilledButton.styleFrom(
                        backgroundColor: foreground,
                        foregroundColor: colors.warningContainer,
                      ),
                      child: const Text('Compare versions'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskSyncRetryPanel extends StatelessWidget {
  const _TaskSyncRetryPanel({
    required this.task,
    required this.onRetrySync,
    required this.isSyncing,
  });

  final Task task;
  final VoidCallback onRetrySync;
  final bool isSyncing;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final foreground = colorScheme.onErrorContainer;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(OrlinRadii.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(
              _taskSyncStatusIcon(task),
              color: foreground,
              weight: 400,
              opticalSize: 24,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                task.writeRejection?.message ??
                    (task.storageBlocked
                        ? TaskSyncSummary.storageWarning
                        : _isListMove(task)
                        ? 'This move could not sync. Check both lists before retrying.'
                        : 'This task has changes that have not synced yet.'),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: foreground, height: 1.45),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: foreground,
                foregroundColor: colorScheme.errorContainer,
              ),
              onPressed: isSyncing ? null : onRetrySync,
              icon: isSyncing
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Symbols.refresh),
              label: const Text('Retry sync'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the full-screen task detail on compact windows.
///
/// The page follows the live cached task (by `localId`) rather than the
/// snapshot it was opened with, so an edit made from the page — a new due
/// date, list or title — shows straight away, and every action receives the
/// current task, never a stale copy.
Future<void> _openCompactTaskDetail({
  required BuildContext context,
  required Task task,
  required _TaskCompletionViewState completionViewState,
  required String Function(Task task) collectionNameFor,
  required Color Function(BuildContext context, Task task) collectionColorFor,
  required AppDateTimeFormatter dateTimeFormatter,
  required ValueChanged<Task> onEditList,
  required ValueChanged<Task> onEditDue,
  required ValueChanged<Task> onEditRepeat,
  required ValueChanged<Task> onEditReminder,
  required ValueChanged<Task> onEditPriority,
  required ValueChanged<Task> onDuplicate,
  required Future<void> Function(Task task, String title) onTitleChanged,
  required Future<void> Function(Task task, String notes) onNotesChanged,
  required Future<bool> Function(Task task, {required bool isCompleted})
  onToggleCompleted,
  required ValueChanged<Task> onDelete,
  required VoidCallback onRetrySync,
  required bool isSyncing,
}) {
  final bulkSelectionScope = _BulkSelectionScope.maybeOf(context);
  var current = task;
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => _preserveBulkSelectionScope(
        bulkSelectionScope,
        Consumer(
          builder: (context, ref, _) {
            final tasks = ref.watch(cachedTaskChangesProvider).value;
            if (tasks != null) {
              for (final candidate in tasks) {
                if (candidate.localId == task.localId) {
                  current = candidate;
                  break;
                }
              }
            }
            final live = current;
            return Scaffold(
              body: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    kAppHorizontalContentMargin,
                    0,
                    kAppHorizontalContentMargin,
                    32,
                  ),
                  child: _TaskDetailPane(
                    task: live,
                    completionViewState: completionViewState,
                    collectionName: collectionNameFor(live),
                    collectionColor: collectionColorFor(context, live),
                    dateTimeFormatter: dateTimeFormatter,
                    onEditList: () => onEditList(current),
                    onEditDue: () => onEditDue(current),
                    onEditRepeat: () => onEditRepeat(current),
                    onEditReminder: () => onEditReminder(current),
                    onEditPriority: () => onEditPriority(current),
                    onDuplicate: () => onDuplicate(current),
                    onTitleChanged: (title) => onTitleChanged(current, title),
                    onNotesChanged: (notes) => onNotesChanged(current, notes),
                    onToggleCompleted: (isCompleted) =>
                        onToggleCompleted(current, isCompleted: isCompleted),
                    onDelete: () => onDelete(current),
                    onRetrySync: onRetrySync,
                    isSyncing: isSyncing,
                    onClose: () => Navigator.of(context).pop(),
                    leadingIcon: Symbols.arrow_back,
                    leadingTooltip: 'Back',
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

bool _isListMove(Task task) =>
    task.remoteCollectionId != null &&
    task.collectionId != task.remoteCollectionId;

bool _hasQueuedSyncChange(TaskSyncStatus syncStatus) {
  return switch (syncStatus) {
    TaskSyncStatus.pendingCreate ||
    TaskSyncStatus.pendingUpdate ||
    TaskSyncStatus.pendingDelete => true,
    TaskSyncStatus.synced ||
    TaskSyncStatus.syncConflict ||
    TaskSyncStatus.syncError => false,
  };
}

bool _sameSyncState(SyncState left, SyncState right) {
  if (left.runtimeType != right.runtimeType ||
      left.lastSyncedAt != right.lastSyncedAt) {
    return false;
  }
  return switch ((left, right)) {
    (
      OfflineSyncState(queuedCount: final leftCount),
      OfflineSyncState(queuedCount: final rightCount),
    ) =>
      leftCount == rightCount,
    (
      FailedSyncState leftFailure,
      FailedSyncState rightFailure,
    ) =>
      leftFailure.reason == rightFailure.reason &&
          leftFailure.isPersistent == rightFailure.isPersistent &&
          leftFailure.conflictsOnly == rightFailure.conflictsOnly,
    _ => true,
  };
}

Color _syncStateColor(BuildContext context, SyncState state) {
  final scheme = Theme.of(context).colorScheme;
  return switch (state) {
    FailedSyncState() => scheme.error,
    OfflineSyncState() => _orlinColorsFor(context).warning,
    _ => scheme.onSurfaceVariant,
  };
}

IconData _syncStateIcon(SyncState state, {_SyncReview? review}) {
  if (review != null &&
      (state is NeverSyncedSyncState || state is SyncedSyncState)) {
    return Symbols.cloud;
  }
  return switch (state) {
    NeverSyncedSyncState() => Symbols.cloud_queue,
    SyncedSyncState() => Symbols.cloud_done,
    SyncingSyncState() => Symbols.sync,
    OfflineSyncState() => Symbols.cloud_off,
    FailedSyncState() => Symbols.sync_problem,
  };
}

String _reviewCountLabel(int count) =>
    count == 1 ? '1 task needs review' : '$count tasks need review';

String _syncStateDetailLabel(SyncState state, {_SyncReview? review}) {
  final detail = switch (state) {
    NeverSyncedSyncState() => 'Not synced yet',
    SyncedSyncState(:final lastSyncedAt) =>
      'Synced · ${_relativeSyncGlanceTime(lastSyncedAt)}',
    SyncingSyncState() => 'Syncing…',
    OfflineSyncState(:final queuedCount) => _offlineSyncLabel(queuedCount),
    FailedSyncState(:final reason) => reason,
  };
  if (review == null) return detail;
  final label = _reviewCountLabel(review.count);
  return switch (state) {
    NeverSyncedSyncState() || SyncedSyncState() ||
    FailedSyncState(conflictsOnly: true) => label,
    _ => '$label · $detail',
  };
}

String _offlineSyncLabel(int queuedCount) {
  if (queuedCount == 0) {
    return 'Offline';
  }
  final changes = '$queuedCount change${queuedCount == 1 ? '' : 's'}';
  return 'Offline · $changes queued';
}

String _syncSummaryMessage(TaskSyncSummary summary) {
  final sent = summary.pushedChanges;
  final refreshed = summary.refreshedTasks;
  final sentLabel = '$sent change${sent == 1 ? '' : 's'} sent';
  final refreshedLabel =
      '$refreshed task${refreshed == 1 ? '' : 's'} refreshed';
  return '$sentLabel, $refreshedLabel.';
}

String _relativeSyncGlanceTime(DateTime? value) {
  if (value == null) {
    return 'not yet';
  }
  final difference = DateTime.now().toUtc().difference(value.toUtc());
  if (difference.inMinutes < 1) {
    return 'just now';
  }
  if (difference.inHours < 1) {
    return '${difference.inMinutes} min ago';
  }
  return '${difference.inHours} hr ago';
}

IconData _taskSyncStatusIcon(Task task) {
  if (task.writePaused) return Symbols.error;
  return switch (task.syncStatus) {
    TaskSyncStatus.synced => Symbols.cloud_done,
    TaskSyncStatus.pendingCreate ||
    TaskSyncStatus.pendingUpdate ||
    TaskSyncStatus.pendingDelete => Symbols.cloud_upload,
    TaskSyncStatus.syncConflict => Symbols.warning,
    TaskSyncStatus.syncError => Symbols.error,
  };
}

String _notificationPlatformMessage() {
  return "orlin tasks may not appear in your system's notification settings "
      'until its first notification arrives. Send a test to check that '
      'reminders reach you.';
}

class _ListDetailPane extends StatelessWidget {
  const _ListDetailPane({
    required this.collection,
    required this.tasks,
    required this.pendingTaskCompletionStates,
    required this.departingTaskIds,
    required this.collectionNames,
    required this.collectionColors,
    required this.showCompleted,
    this.selectedTaskId,
    required this.sortMode,
    required this.dateTimeFormatter,
    required this.onTaskSelected,
    required this.onTaskCompletionToggled,
    required this.onListEdited,
    required this.onListHidden,
    required this.onShowCompletedChanged,
    required this.onSortModeChanged,
    this.leading,
    this.onQuickAdd,
    this.quickAddInterpreter,
    this.pinnedAppBar = false,
  });

  final TaskCollection collection;
  final List<Task> tasks;
  final Map<String, bool> pendingTaskCompletionStates;
  final Set<String> departingTaskIds;
  final Map<String, String> collectionNames;
  final Map<String, Color> collectionColors;
  final bool showCompleted;
  final String? selectedTaskId;
  final _ListSortMode sortMode;
  final AppDateTimeFormatter dateTimeFormatter;
  final ValueChanged<Task> onTaskSelected;
  final ValueChanged<Task> onTaskCompletionToggled;
  final VoidCallback onListEdited;
  final VoidCallback onListHidden;
  final ValueChanged<bool> onShowCompletedChanged;
  final ValueChanged<_ListSortMode> onSortModeChanged;
  final Widget? leading;
  final Future<bool> Function(QuickAddSubmission submission)? onQuickAdd;
  final QuickAddInterpreter? quickAddInterpreter;

  /// Compact windows: the back and actions row stays pinned as an M3 large
  /// top app bar while the title scrolls away ([_CollapsingTopAppBarPage]).
  /// The pane then supplies its own horizontal margins.
  final bool pinnedAppBar;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final activeTasks = tasks.where((task) => !task.isCompleted).toList();
    final completedTasks = tasks.where((task) => task.isCompleted).toList();

    final hasNonDefaultView =
        showCompleted || sortMode != _ListSortMode.dueTime;
    final isTrulyEmpty = activeTasks.isEmpty && completedTasks.isEmpty;
    final titleText = Text(
      collection.displayName,
      style: Theme.of(context).textTheme.headlineMedium,
    );
    final supporting = Text(
      '${activeTasks.length} active · '
      '${completedTasks.length} completed',
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: colorScheme.onSurfaceVariant),
    );
    final actionsMenu = _ListActionsMenuButton(
      hasNonDefaultView: hasNonDefaultView,
      showCompleted: showCompleted,
      sortMode: sortMode,
      collectionColor:
          collectionColors[collection.collectionId] ??
          colorScheme.primary,
      onEditList: onListEdited,
      onHideList: onListHidden,
      onShowCompletedChanged: onShowCompletedChanged,
      onSortModeChanged: onSortModeChanged,
    );
    final selectionTasks = [
      ...activeTasks,
      if (showCompleted) ...completedTasks,
    ];
    final Widget header = pinnedAppBar
        ? _PageHeader(
            part: _PageHeaderPart.titleBlock,
            title: titleText,
            supporting: supporting,
          )
        : _SelectionAwareHeader(
            tasks: selectionTasks,
            normalHeader: _PageHeader(
              leading: leading,
              title: titleText,
              supporting: supporting,
              trailingActions: [actionsMenu],
            ),
          );

    final Widget body;
    if (isTrulyEmpty) {
      final emptyBody = Column(
        children: [
          header,
          const SizedBox(height: 28),
          if (onQuickAdd != null && quickAddInterpreter != null) ...[
            _QuickAddRow(
              key: ValueKey('list-quick-add-${collection.collectionId}'),
              hintText: 'Add to ${collection.displayName}…',
              onSubmit: onQuickAdd!,
              interpret: quickAddInterpreter!,
            ),
            const SizedBox(height: 10),
          ],
          const Expanded(
            child: SizedBox(
              key: ValueKey('list-detail-content'),
              width: double.infinity,
              child: _EmptyListHero(message: 'No tasks in this list yet.'),
            ),
          ),
        ],
      );
      body = pinnedAppBar
          ? Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kAppHorizontalContentMargin,
              ),
              child: emptyBody,
            )
          : emptyBody;
    } else {
      body = ListView(
        key: PageStorageKey<String>(
          'list-detail-scroll-${collection.collectionId}',
        ),
        // A pushed phone page has its own FAB: with the route's 32dp, this
        // keeps the last row clear of it (the 88dp of §page bottom padding).
        // Its rows reach past the margin so their checkboxes sit on the
        // title's keyline; the header keeps the margin.
        padding: pinnedAppBar
            ? const EdgeInsets.fromLTRB(
                kAppHorizontalContentMargin - kSinglePaneTaskRowBleed,
                0,
                kAppHorizontalContentMargin - kSinglePaneTaskRowBleed,
                56,
              )
            : null,
        children: [
          if (pinnedAppBar)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSinglePaneTaskRowBleed,
              ),
              child: header,
            )
          else
            header,
          const SizedBox(height: 28),
          if (onQuickAdd != null && quickAddInterpreter != null) ...[
            _QuickAddRow(
              key: ValueKey('list-quick-add-${collection.collectionId}'),
              hintText: 'Add to ${collection.displayName}…',
              onSubmit: onQuickAdd!,
              interpret: quickAddInterpreter!,
            ),
            const SizedBox(height: 10),
          ],
          SizedBox(
            key: const ValueKey('list-detail-content'),
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (activeTasks.isEmpty && completedTasks.isNotEmpty) ...[
                  const _TaskGroupHeader(title: 'Active · 0', isWarning: false),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: _taskListLabelInset(context),
                      vertical: 12,
                    ),
                    child: Text(
                      'No active tasks in this list.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                if (activeTasks.isNotEmpty)
                  _TaskGroup(
                    title: 'Active · ${activeTasks.length}',
                    tasks: activeTasks,
                    collectionNames: collectionNames,
                    collectionColors: collectionColors,
                    showCollectionName: false,
                    showIdentityDot: false,
                    selectedTaskId: selectedTaskId,
                    pendingTaskCompletionStates: pendingTaskCompletionStates,
                    departingTaskIds: departingTaskIds,
                    completionDepartingTaskIds: departingTaskIds,
                    dateTimeFormatter: dateTimeFormatter,
                    dueDateDisplay: _DueDateDisplay.relativeDateAndTime,
                    onTaskSelected: onTaskSelected,
                    onTaskCompletionToggled: onTaskCompletionToggled,
                  ),
                if (completedTasks.isNotEmpty)
                  _CompletedDisclosure(
                    count: completedTasks.length,
                    isExpanded: showCompleted,
                    onPressed: () {
                      if (showCompleted) {
                        _BulkSelectionScope.maybeOf(context)?.controller
                            .deselectAll(
                              completedTasks.map((task) => task.localId),
                            );
                      }
                      onShowCompletedChanged(!showCompleted);
                    },
                  ),
                if (showCompleted && completedTasks.isNotEmpty)
                  _TaskGroup(
                    title: '',
                    tasks: completedTasks,
                    collectionNames: collectionNames,
                    collectionColors: collectionColors,
                    showCollectionName: false,
                    showIdentityDot: false,
                    selectedTaskId: selectedTaskId,
                    pendingTaskCompletionStates: pendingTaskCompletionStates,
                    departingTaskIds: departingTaskIds,
                    completionDepartingTaskIds: departingTaskIds,
                    dateTimeFormatter: dateTimeFormatter,
                    dueDateDisplay: _DueDateDisplay.relativeDateAndTime,
                    onTaskSelected: onTaskSelected,
                    onTaskCompletionToggled: onTaskCompletionToggled,
                  ),
              ],
            ),
          ),
        ],
      );
    }

    if (!pinnedAppBar) return body;
    return _CollapsingTopAppBarPage(
      appBarKey: const ValueKey('list-detail-app-bar'),
      collapsedTitleKey: const ValueKey('list-detail-collapsed-title'),
      title: collection.displayName,
      leading: leading,
      trailingActions: [actionsMenu],
      selectionTasks: selectionTasks,
      body: _TaskRowBleedScope(bleed: kSinglePaneTaskRowBleed, child: body),
    );
  }
}

class _SmartListDetailPane extends StatelessWidget {
  const _SmartListDetailPane({
    required this.smartListType,
    required this.tasks,
    required this.pendingTaskCompletionStates,
    required this.departingTaskIds,
    required this.collectionNames,
    required this.collectionColors,
    this.selectedTaskId,
    required this.sortMode,
    required this.dateTimeFormatter,
    required this.onTaskSelected,
    required this.onTaskCompletionToggled,
    required this.onShowCompletedChanged,
    required this.onSortModeChanged,
    this.leading,
    this.onQuickAdd,
    this.quickAddInterpreter,
    this.pinnedAppBar = false,
  });

  final _SmartListType smartListType;
  final List<Task> tasks;
  final Map<String, bool> pendingTaskCompletionStates;
  final Set<String> departingTaskIds;
  final Map<String, String> collectionNames;
  final Map<String, Color> collectionColors;
  final String? selectedTaskId;
  final _ListSortMode sortMode;
  final AppDateTimeFormatter dateTimeFormatter;
  final ValueChanged<Task> onTaskSelected;
  final ValueChanged<Task> onTaskCompletionToggled;
  final ValueChanged<bool> onShowCompletedChanged;
  final ValueChanged<_ListSortMode> onSortModeChanged;
  final Widget? leading;
  final Future<bool> Function(QuickAddSubmission submission)? onQuickAdd;
  final QuickAddInterpreter? quickAddInterpreter;

  /// Compact windows: the back and actions row stays pinned as an M3 large
  /// top app bar while the title scrolls away ([_CollapsingTopAppBarPage]).
  /// The pane then supplies its own horizontal margins.
  final bool pinnedAppBar;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final activeTasks = tasks.where((task) => !task.isCompleted).toList();
    final hasNonDefaultView = sortMode != _ListSortMode.dueTime;
    final isTrulyEmpty = activeTasks.isEmpty;
    final titleText = Text(
      _smartListTitle(smartListType),
      style: Theme.of(context).textTheme.headlineMedium,
    );
    final supporting = Text(
      '${activeTasks.length} active',
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: colorScheme.onSurfaceVariant),
    );
    final actionsMenu = _ListActionsMenuButton(
      hasNonDefaultView: hasNonDefaultView,
      showCompleted: false,
      sortMode: sortMode,
      showManagementActions: false,
      showCompletedAction: false,
      onShowCompletedChanged: onShowCompletedChanged,
      onSortModeChanged: onSortModeChanged,
    );
    final selectionTasks = activeTasks;
    final Widget header = pinnedAppBar
        ? _PageHeader(
            part: _PageHeaderPart.titleBlock,
            title: titleText,
            supporting: supporting,
          )
        : _SelectionAwareHeader(
            tasks: selectionTasks,
            normalHeader: _PageHeader(
              leading: leading,
              title: titleText,
              supporting: supporting,
              trailingActions: [actionsMenu],
            ),
          );

    final Widget body;
    if (isTrulyEmpty) {
      final emptyBody = Column(
        children: [
          header,
          const SizedBox(height: 28),
          if (onQuickAdd != null && quickAddInterpreter != null) ...[
            _QuickAddRow(
              key: ValueKey('smart-list-quick-add-${smartListType.name}'),
              onSubmit: onQuickAdd!,
              interpret: quickAddInterpreter!,
            ),
            const SizedBox(height: 10),
          ],
          Expanded(
            child: SizedBox(
              key: const ValueKey('smart-list-detail-content'),
              width: double.infinity,
              child: _EmptyListHero(
                message: _smartListEmptyMessage(smartListType),
              ),
            ),
          ),
        ],
      );
      body = pinnedAppBar
          ? Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kAppHorizontalContentMargin,
              ),
              child: emptyBody,
            )
          : emptyBody;
    } else {
      body = ListView(
        key: PageStorageKey<String>(
          'smart-list-detail-scroll-${smartListType.name}',
        ),
        // A pushed phone page has its own FAB: with the route's 32dp, this
        // keeps the last row clear of it (the 88dp of §page bottom padding).
        // Its rows reach past the margin so their checkboxes sit on the
        // title's keyline; the header keeps the margin.
        padding: pinnedAppBar
            ? const EdgeInsets.fromLTRB(
                kAppHorizontalContentMargin - kSinglePaneTaskRowBleed,
                0,
                kAppHorizontalContentMargin - kSinglePaneTaskRowBleed,
                56,
              )
            : null,
        children: [
          if (pinnedAppBar)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: kSinglePaneTaskRowBleed,
              ),
              child: header,
            )
          else
            header,
          const SizedBox(height: 28),
          if (onQuickAdd != null && quickAddInterpreter != null) ...[
            _QuickAddRow(
              key: ValueKey('smart-list-quick-add-${smartListType.name}'),
              onSubmit: onQuickAdd!,
              interpret: quickAddInterpreter!,
            ),
            const SizedBox(height: 10),
          ],
          SizedBox(
            key: const ValueKey('smart-list-detail-content'),
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (activeTasks.isNotEmpty)
                  _TaskGroup(
                    title: 'Active · ${activeTasks.length}',
                    tasks: activeTasks,
                    collectionNames: collectionNames,
                    collectionColors: collectionColors,
                    showCollectionName: true,
                    showIdentityDot: true,
                    selectedTaskId: selectedTaskId,
                    pendingTaskCompletionStates: pendingTaskCompletionStates,
                    departingTaskIds: departingTaskIds,
                    completionDepartingTaskIds: departingTaskIds,
                    dateTimeFormatter: dateTimeFormatter,
                    dueDateDisplay: smartListType == _SmartListType.overdue
                        ? _DueDateDisplay.overdue
                        : _DueDateDisplay.relativeDateAndTime,
                    onTaskSelected: onTaskSelected,
                    onTaskCompletionToggled: onTaskCompletionToggled,
                  ),
              ],
            ),
          ),
        ],
      );
    }

    if (!pinnedAppBar) return body;
    return _CollapsingTopAppBarPage(
      appBarKey: const ValueKey('smart-list-detail-app-bar'),
      collapsedTitleKey: const ValueKey('smart-list-detail-collapsed-title'),
      title: _smartListTitle(smartListType),
      leading: leading,
      trailingActions: [actionsMenu],
      selectionTasks: selectionTasks,
      body: _TaskRowBleedScope(bleed: kSinglePaneTaskRowBleed, child: body),
    );
  }
}

class _EmptyListHero extends StatelessWidget {
  const _EmptyListHero({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      key: const ValueKey('empty-list-hero'),
      height: 360,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.task_alt,
              size: 32,
              color: colorScheme.onSurfaceVariant,
              fill: 0,
              weight: 400,
              opticalSize: 24,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.bodyLarge?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompletedDisclosure extends StatelessWidget {
  const _CompletedDisclosure({
    required this.count,
    required this.isExpanded,
    required this.onPressed,
  });

  final int count;
  final bool isExpanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : OrlinMotion.state;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(OrlinRadii.sm),
        // The label sits on the same inset as the section headers above.
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            _taskListLabelInset(context),
            6,
            8,
            6,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'COMPLETED · $count',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
              const SizedBox(width: 6),
              AnimatedRotation(
                turns: isExpanded ? 0.5 : 0,
                duration: duration,
                curve: OrlinMotion.curve,
                child: Icon(
                  Symbols.expand_more,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                  weight: 400,
                  opticalSize: 24,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListActionsMenuButton extends StatefulWidget {
  const _ListActionsMenuButton({
    required this.hasNonDefaultView,
    required this.showCompleted,
    required this.sortMode,
    required this.onShowCompletedChanged,
    required this.onSortModeChanged,
    this.onEditList,
    this.onHideList,
    this.collectionColor,
    this.showManagementActions = true,
    this.showCompletedAction = true,
  });

  final bool hasNonDefaultView;
  final bool showCompleted;
  final _ListSortMode sortMode;
  final ValueChanged<bool> onShowCompletedChanged;
  final ValueChanged<_ListSortMode> onSortModeChanged;
  final VoidCallback? onEditList;
  final VoidCallback? onHideList;
  final Color? collectionColor;
  final bool showManagementActions;
  final bool showCompletedAction;

  @override
  State<_ListActionsMenuButton> createState() => _ListActionsMenuButtonState();
}

class _ListActionsMenuButtonState extends State<_ListActionsMenuButton> {
  final MenuController _menuController = MenuController();
  static const _menuWidth = 288.0;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        MenuAnchor(
          controller: _menuController,
          style: _appMenuAnchorStyle,
          menuChildren: [
            _AppMenu(
              key: const ValueKey('list-actions-menu'),
              minWidth: _menuWidth,
              maxWidth: _menuWidth,
              children: [
                if (widget.showCompletedAction) ...[
                  const _AppMenuSection(label: 'View'),
                  _AppMenuCheckItem(
                    label: 'Show completed',
                    checked: widget.showCompleted,
                    onPressed: () => _selectMenuAction(
                      () =>
                          widget.onShowCompletedChanged(!widget.showCompleted),
                    ),
                  ),
                ],
                const _AppMenuSection(label: 'Sort by'),
                _AppMenuRadioItem(
                  label: 'Due time',
                  selected: widget.sortMode == _ListSortMode.dueTime,
                  onPressed: () => _selectMenuAction(
                    () => widget.onSortModeChanged(_ListSortMode.dueTime),
                  ),
                ),
                _AppMenuRadioItem(
                  label: 'Priority',
                  selected: widget.sortMode == _ListSortMode.priority,
                  onPressed: () => _selectMenuAction(
                    () => widget.onSortModeChanged(_ListSortMode.priority),
                  ),
                ),
                _AppMenuRadioItem(
                  label: 'Manual',
                  selected: widget.sortMode == _ListSortMode.manual,
                  onPressed: () => _selectMenuAction(
                    () => widget.onSortModeChanged(_ListSortMode.manual),
                  ),
                ),
                if (widget.showManagementActions) ...[
                  const _AppMenuDivider(),
                  _AppMenuActionItem(
                    icon: Symbols.edit,
                    label: 'Edit list',
                    trailing: _IdentityDot(
                      color: widget.collectionColor ?? colorScheme.primary,
                      dimension: 9,
                    ),
                    onPressed: () => _selectMenuAction(
                      widget.onEditList ??
                          () => _showUnavailableListAction(context),
                    ),
                  ),
                  _AppMenuActionItem(
                    icon: Symbols.visibility_off,
                    label: 'Hide list',
                    checked: false,
                    onPressed: () => _selectMenuAction(
                      widget.onHideList ??
                          () => _showUnavailableListAction(context),
                    ),
                  ),
                ],
              ],
            ),
          ],
          builder: (context, controller, child) {
            return _TrailingTooltip(
              message: 'List actions',
              suppressed: controller.isOpen,
              child: IconButton(
                key: const ValueKey('list-actions-button'),
                style: _headerTrailingIconButtonStyle(context),
                onPressed: () {
                  if (controller.isOpen) {
                    controller.close();
                  } else {
                    _openAnchoredMenu(
                      context: context,
                      controller: controller,
                      edge: _AppMenuAnchorEdge.right,
                      menuWidth: _menuWidth,
                    );
                  }
                },
                icon: const Icon(Symbols.more_vert),
              ),
            );
          },
        ),
        if (widget.hasNonDefaultView)
          Positioned(
            right: 8 + (_hasPaddedHeaderTargets(context) ? 4 : 0),
            top: 8 + (_hasPaddedHeaderTargets(context) ? 4 : 0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colorScheme.primary,
                shape: BoxShape.circle,
              ),
              child: const SizedBox.square(dimension: 6),
            ),
          ),
      ],
    );
  }

  void _selectMenuAction(VoidCallback action) {
    action();
    _menuController.close();
  }
}

void _showUnavailableListAction(BuildContext context) {
  _showPlainSnackBar(context, 'List action is not available yet.');
}

const MenuStyle _appMenuAnchorStyle = MenuStyle(
  backgroundColor: WidgetStatePropertyAll(Colors.transparent),
  elevation: WidgetStatePropertyAll(0),
  padding: WidgetStatePropertyAll(EdgeInsets.zero),
);

enum _AppMenuAnchorEdge { left, right }

void _openAnchoredMenu({
  required BuildContext context,
  required MenuController controller,
  required _AppMenuAnchorEdge edge,
  required double menuWidth,
}) {
  final anchorSize = context.size ?? Size.zero;
  final dx = switch (edge) {
    _AppMenuAnchorEdge.left => 0.0,
    _AppMenuAnchorEdge.right => anchorSize.width - menuWidth,
  };
  controller.open(position: Offset(dx, anchorSize.height));
}

class _AppMenu extends StatelessWidget {
  const _AppMenu({
    super.key,
    required this.children,
    this.minWidth = 268,
    this.maxWidth = 320,
    this.isSheet = false,
  });

  final List<Widget> children;
  final double minWidth;
  final double maxWidth;
  final bool isSheet;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (isSheet) {
      // The sheet is already the surface (surfaceContainerLow, extra-large top
      // corners), so the menu adds no second container of its own. It sits on
      // the app's 24dp content margin rather than the floating menu's 12dp, and
      // scrolls because a modal sheet is capped below the full screen height.
      return _AppMenuInset(
        horizontal: kAppHorizontalContentMargin,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 8, bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      );
    }

    final menu = Material(
      color: colorScheme.surfaceContainer,
      // M3 menu: elevation level 2 (3dp).
      elevation: 3,
      shadowColor: colorScheme.shadow,
      surfaceTintColor: Colors.transparent,
      borderRadius: BorderRadius.circular(OrlinRadii.xs),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: minWidth, maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
    return _MenuReveal(child: menu);
  }
}

/// The horizontal inset menu rows and section labels sit on: 12dp in a floating
/// menu (M3 menu item padding), the app's 24dp content margin in a bottom sheet.
class _AppMenuInset extends InheritedWidget {
  const _AppMenuInset({required this.horizontal, required super.child});

  static const double menu = 12;

  final double horizontal;

  static double of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<_AppMenuInset>()
            ?.horizontal ??
        menu;
  }

  @override
  bool updateShouldNotify(_AppMenuInset oldWidget) =>
      horizontal != oldWidget.horizontal;
}

/// The shared menu entrance: a quick fade with a slight vertical expand from the
/// top edge (`OrlinMotion.menu`, `Easing.standard`). Under reduce-motion the
/// menu simply appears.
class _MenuReveal extends StatelessWidget {
  const _MenuReveal({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: OrlinMotion.menu,
      curve: OrlinMotion.curve,
      child: child,
      builder: (context, progress, child) => Opacity(
        opacity: progress,
        child: Transform.scale(
          scaleY: 0.9 + 0.1 * progress,
          alignment: Alignment.topCenter,
          child: child,
        ),
      ),
    );
  }
}

class _AppMenuSection extends StatelessWidget {
  const _AppMenuSection({
    required this.label,
    this.trailingLabel,
    this.onTrailingPressed,
  });

  final String label;
  final String? trailingLabel;
  final VoidCallback? onTrailingPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final inset = _AppMenuInset.of(context);
    // The trailing TextButton carries 8dp of its own padding, so its label
    // lands on the same edge as the rows' trailing controls.
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, 8, inset - 8, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label.toUpperCase(),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                letterSpacing: 0.5,
              ),
            ),
          ),
          if (trailingLabel != null)
            TextButton(
              onPressed: onTrailingPressed,
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(trailingLabel!),
            ),
        ],
      ),
    );
  }
}

class _AppMenuDivider extends StatelessWidget {
  const _AppMenuDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 12,
      thickness: 1,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
  }
}

class _AppMenuCheckItem extends StatelessWidget {
  const _AppMenuCheckItem({
    required this.label,
    required this.checked,
    required this.onPressed,
  });

  final String label;
  final bool checked;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return _AppMenuRow(
      label: label,
      leading: _AppMenuCheckbox(keyPrefix: label, checked: checked),
      onPressed: onPressed,
      semanticsChecked: checked,
    );
  }
}

class _AppMenuRadioItem extends StatelessWidget {
  const _AppMenuRadioItem({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return _AppMenuRow(
      label: label,
      leading: Icon(
        selected
            ? Symbols.radio_button_checked
            : Symbols.radio_button_unchecked,
        size: 20,
        color: selected ? colorScheme.primary : colorScheme.onSurfaceVariant,
        fill: selected ? 1 : 0,
        weight: 400,
        opticalSize: 24,
      ),
      onPressed: onPressed,
      semanticsSelected: selected,
      inMutuallyExclusiveGroup: true,
    );
  }
}

class _AppMenuActionItem extends StatelessWidget {
  const _AppMenuActionItem({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.trailing,
    this.trailingText,
    this.checked = false,
    this.enabled = true,
    this.iconColor,
    this.textColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final Widget? trailing;
  final String? trailingText;
  final bool checked;
  final bool enabled;
  final Color? iconColor;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final trailingWidget =
        trailing ??
        (checked
            ? Icon(
                Symbols.check,
                size: 20,
                color: colorScheme.primary,
                weight: 400,
                opticalSize: 24,
              )
            : null);

    return _AppMenuRow(
      label: label,
      leading: Icon(
        icon,
        size: 20,
        color: enabled
            ? (iconColor ?? colorScheme.onSurfaceVariant)
            : colorScheme.onSurface.withValues(alpha: 0.38),
        fill: 0,
        weight: 400,
        opticalSize: 24,
      ),
      trailing: trailingWidget,
      trailingText: trailingText,
      onPressed: onPressed,
      enabled: enabled,
      semanticsChecked: checked ? true : null,
      textColor: textColor,
    );
  }
}

class _AppMenuFilterItem extends StatelessWidget {
  const _AppMenuFilterItem({
    required this.label,
    required this.color,
    required this.checked,
    required this.onPressed,
  });

  final String label;
  final Color color;
  final bool checked;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return _AppMenuRow(
      label: label,
      leading: _IdentityDot(color: color),
      trailing: _AppMenuCheckbox(keyPrefix: label, checked: checked),
      onPressed: onPressed,
      semanticsChecked: checked,
    );
  }
}

class _AppMenuRow extends StatelessWidget {
  const _AppMenuRow({
    required this.label,
    required this.leading,
    required this.onPressed,
    this.trailing,
    this.trailingText,
    this.semanticsChecked,
    this.semanticsSelected = false,
    this.inMutuallyExclusiveGroup = false,
    this.textColor,
    this.enabled = true,
  });

  static const _slotWidth = 24.0;

  final String label;
  final Widget leading;
  final Widget? trailing;

  /// M3's trailing supporting text (a shortcut, a time). The trailing slot
  /// widens to fit it on one line; a menu that uses it uses it on every row, so
  /// the texts still share one right edge.
  final String? trailingText;
  final VoidCallback onPressed;
  final bool enabled;
  final bool? semanticsChecked;
  final bool semanticsSelected;
  final bool inMutuallyExclusiveGroup;
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      checked: semanticsChecked,
      selected: semanticsSelected,
      inMutuallyExclusiveGroup: inMutuallyExclusiveGroup,
      button: true,
      enabled: enabled,
      child: InkWell(
        key: ValueKey('app-menu-row-${_menuRowKeyLabel(label)}'),
        onTap: enabled ? onPressed : null,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: _AppMenuInset.of(context),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: _slotWidth,
                  child: Center(child: leading),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    // M3 menu item label: labelLarge.
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: enabled
                          ? textColor
                          : colorScheme.onSurface.withValues(alpha: 0.38),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                if (trailingText case final text?)
                  ConstrainedBox(
                    key: ValueKey(
                      'app-menu-row-trailing-${_menuRowKeyLabel(label)}',
                    ),
                    constraints: const BoxConstraints(minWidth: _slotWidth),
                    child: Text(
                      text,
                      maxLines: 1,
                      softWrap: false,
                      textAlign: TextAlign.end,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  )
                else
                  SizedBox(
                    key: ValueKey(
                      'app-menu-row-trailing-${_menuRowKeyLabel(label)}',
                    ),
                    width: _slotWidth,
                    child: Center(child: trailing),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AppMenuCheckbox extends StatelessWidget {
  const _AppMenuCheckbox({required this.keyPrefix, required this.checked});

  final String keyPrefix;
  final bool checked;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final borderColor = checked
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;
    final animationDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : OrlinMotion.complete;

    return SizedBox.square(
      key: ValueKey('app-menu-checkbox-$keyPrefix'),
      dimension: 24,
      child: Center(
        child: AnimatedContainer(
          key: ValueKey('app-menu-checkbox-$keyPrefix-visual'),
          duration: animationDuration,
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: checked ? colorScheme.primary : Colors.transparent,
            border: Border.all(color: borderColor, width: 2),
            borderRadius: BorderRadius.circular(2),
          ),
          child: checked
              ? Icon(
                  key: ValueKey('app-menu-checkbox-$keyPrefix-check'),
                  Symbols.check,
                  size: 14,
                  color: colorScheme.onPrimary,
                  weight: 500,
                  opticalSize: 24,
                )
              : null,
        ),
      ),
    );
  }
}

String _menuRowKeyLabel(String label) {
  return label.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
}

class _TaskDetailPane extends ConsumerStatefulWidget {
  const _TaskDetailPane({
    required this.task,
    required this.completionViewState,
    required this.collectionName,
    required this.collectionColor,
    required this.dateTimeFormatter,
    required this.onEditList,
    required this.onEditDue,
    required this.onEditRepeat,
    required this.onEditReminder,
    required this.onEditPriority,
    required this.onDuplicate,
    required this.onTitleChanged,
    required this.onNotesChanged,
    required this.onToggleCompleted,
    required this.onDelete,
    required this.onRetrySync,
    required this.isSyncing,
    this.onClose,
    this.leadingIcon = Symbols.close,
    this.leadingTooltip = 'Close',
  });

  final Task task;
  final _TaskCompletionViewState completionViewState;
  final String collectionName;
  final Color collectionColor;
  final AppDateTimeFormatter dateTimeFormatter;
  final VoidCallback onEditList;
  final VoidCallback onEditDue;
  final VoidCallback onEditRepeat;
  final VoidCallback onEditReminder;
  final VoidCallback onEditPriority;
  final VoidCallback onDuplicate;
  final Future<void> Function(String title) onTitleChanged;
  final Future<void> Function(String notes) onNotesChanged;
  final Future<bool> Function(bool isCompleted) onToggleCompleted;
  final VoidCallback onDelete;
  final VoidCallback onRetrySync;
  final bool isSyncing;
  final VoidCallback? onClose;
  final IconData leadingIcon;
  final String leadingTooltip;

  @override
  ConsumerState<_TaskDetailPane> createState() => _TaskDetailPaneState();
}

class _TaskDetailPaneState extends ConsumerState<_TaskDetailPane> {
  late final TextEditingController _titleController;
  late final TextEditingController _notesController;
  final MenuController _moreActionsMenuController = MenuController();
  static const _moreActionsMenuWidth = 188.0;
  final _titleFocusNode = FocusNode();
  final _notesFocusNode = FocusNode();
  var _isEditingTitle = false;
  var _isEditingNotes = false;
  var _isSavingCompletion = false;
  Future<void>? _pendingInlineCommit;

  Task get task => widget.task;
  bool get _isCompleted => widget.completionViewState.valueFor(task);
  AppDateTimeFormatter get dateTimeFormatter => widget.dateTimeFormatter;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.task.title);
    _notesController = TextEditingController(
      text: widget.task.description ?? '',
    );
    _titleFocusNode.addListener(_handleTitleFocusChanged);
    _notesFocusNode.addListener(_handleNotesFocusChanged);
  }

  @override
  void didUpdateWidget(covariant _TaskDetailPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.localId != widget.task.localId) {
      _isSavingCompletion = false;
    }
    if (!_isEditingTitle && oldWidget.task.title != widget.task.title) {
      _titleController.text = widget.task.title;
    }
    if (!_isEditingNotes &&
        oldWidget.task.description != widget.task.description) {
      _notesController.text = widget.task.description ?? '';
    }
  }

  @override
  void dispose() {
    _titleFocusNode.removeListener(_handleTitleFocusChanged);
    _notesFocusNode.removeListener(_handleNotesFocusChanged);
    _titleFocusNode.dispose();
    _notesFocusNode.dispose();
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _compareVersions() => _compareTaskVersions(
    context: context,
    ref: ref,
    server: task,
    dateTimeFormatter: dateTimeFormatter,
    onRetrySync: widget.onRetrySync,
  );

  void _handleTitleFocusChanged() {
    if (!_titleFocusNode.hasFocus && _isEditingTitle) {
      _queueInlineCommit(_finishTitleEdit);
    }
  }

  void _handleNotesFocusChanged() {
    if (!_notesFocusNode.hasFocus && _isEditingNotes) {
      _queueInlineCommit(_finishNotesEdit);
    }
  }

  void _queueInlineCommit(Future<void> Function() action) {
    final future = action();
    _pendingInlineCommit = future;
    unawaited(
      future.whenComplete(() {
        if (_pendingInlineCommit == future) {
          _pendingInlineCommit = null;
        }
      }),
    );
  }

  void _startTitleEdit() {
    setState(() {
      _isEditingTitle = true;
      _titleController.text = widget.task.title;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _titleFocusNode.requestFocus();
      _titleController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _titleController.text.length,
      );
    });
  }

  void _startNotesEdit() {
    setState(() {
      _isEditingNotes = true;
      _notesController.text = widget.task.description ?? '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _notesFocusNode.requestFocus();
      _notesController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _notesController.text.length,
      );
    });
  }

  Future<void> _finishTitleEdit() async {
    final nextTitle = _titleController.text.trim();
    setState(() {
      _isEditingTitle = false;
      if (nextTitle.isEmpty) {
        _titleController.text = widget.task.title;
      }
    });
    if (nextTitle.isNotEmpty) {
      await widget.onTitleChanged(nextTitle);
    }
  }

  Future<void> _finishNotesEdit() async {
    final nextNotes = _notesController.text.trim();
    setState(() {
      _isEditingNotes = false;
    });
    await widget.onNotesChanged(nextNotes);
  }

  Future<void> _commitInlineEdits() async {
    final pendingCommit = _pendingInlineCommit;
    if (pendingCommit != null) {
      await pendingCommit;
    }
    if (_isEditingTitle) {
      await _finishTitleEdit();
    }
    if (_isEditingNotes) {
      await _finishNotesEdit();
    }
  }

  void _selectMoreAction(Future<void> Function() action) {
    unawaited(() async {
      await _commitInlineEdits();
      await action();
      _moreActionsMenuController.close();
    }());
  }

  Future<void> _toggleCompleted() async {
    if (_isSavingCompletion) {
      return;
    }
    await _commitInlineEdits();
    if (!mounted) {
      return;
    }

    final isCompleted = !_isCompleted;
    widget.completionViewState.setValue(task.localId, isCompleted);
    setState(() {
      _isSavingCompletion = true;
    });
    final saved = await widget.onToggleCompleted(isCompleted);
    if (!mounted) {
      return;
    }
    if (!saved) {
      widget.completionViewState.clear(task.localId);
    }
    setState(() {
      _isSavingCompletion = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final attachments = ref.watch(taskAttachmentsProvider(task));
    final schedule = ref.watch(importedTaskScheduleProvider(task));
    return AnimatedBuilder(
      animation: widget.completionViewState,
      builder: (context, _) => _buildDetail(context, attachments, schedule),
    );
  }

  Widget _buildDetail(
    BuildContext context,
    List<TaskAttachment> attachments,
    ImportedTaskSchedule? schedule,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final bulkSelectionScope = _BulkSelectionScope.maybeOf(context);
    final orlinColors = _orlinColorsFor(context);
    final notes = task.description?.trim();
    final hasNotes = notes != null && notes.isNotEmpty;
    final derivedDue = schedule?.derivedDue;
    final String dueLabel;
    if (derivedDue != null && schedule != null) {
      dueLabel = _scheduleDate(derivedDue, schedule, dateTimeFormatter);
    } else {
      dueLabel = task.dueAt == null
          ? 'None'
          : _formatTaskDue(task, dateTimeFormatter);
    }
    final priorityFlagColor = _priorityFlagAccentColor(
      priority: task.priority,
      colorScheme: colorScheme,
      orlinColors: orlinColors,
    );
    return ListView(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PageHeader(
              leading: widget.onClose == null
                  ? null
                  : Transform.translate(
                      offset: const Offset(0, -2),
                      child: IconButton(
                        key: const ValueKey('today-detail-drawer-close'),
                        tooltip: widget.leadingTooltip,
                        style:
                            IconButton.styleFrom(
                              fixedSize: const Size.square(48),
                              minimumSize: const Size.square(48),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ).copyWith(
                              overlayColor: _stateLayer(colorScheme.onSurface),
                            ),
                        onPressed: widget.onClose,
                        icon: Icon(widget.leadingIcon),
                      ),
                    ),
              titleRowHeight: 64,
              supportingRowHeight: 0,
              growTitleRow: true,
              overlayTrailingActions: true,
              title: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: _TaskCompletionCheckbox._visualSize,
                    height: 56,
                    child: OverflowBox(
                      maxWidth: 48,
                      minHeight: 48,
                      maxHeight: 48,
                      alignment: Alignment.topCenter,
                      child: Transform.translate(
                        offset: const Offset(0, -2),
                        child: SizedBox.square(
                          dimension: 48,
                          child: IgnorePointer(
                            ignoring: _isSavingCompletion,
                            child: _TaskCompletionCheckbox(
                              task: task,
                              completionStateOverride: _isCompleted,
                              onToggleCompleted: () =>
                                  unawaited(_toggleCompleted()),
                              surfaceKey: ValueKey(
                                'task-detail-checkbox-${task.localId}',
                              ),
                              visualKey: ValueKey(
                                'task-detail-checkbox-visual-${task.localId}',
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AnimatedOpacity(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : OrlinMotion.complete,
                      curve: OrlinMotion.curve,
                      opacity: _isCompleted ? 0.6 : 1,
                      child: _titleEditor(
                        context,
                        isCompleted: _isCompleted,
                        firstLineTrailingInset:
                            MediaQuery.sizeOf(context).width >=
                                kExpandedBreakpoint
                            ? 40
                            : 0,
                      ),
                    ),
                  ),
                ],
              ),
              trailingActions: [
                Transform.translate(
                  offset: const Offset(0, 2),
                  child: SizedBox(
                    key: const ValueKey('task-detail-header-actions'),
                    width: 40,
                    height: 40,
                    child: MenuAnchor(
                      controller: _moreActionsMenuController,
                      style: _appMenuAnchorStyle,
                      menuChildren: [
                        _AppMenu(
                          key: const ValueKey('task-more-actions-menu'),
                          minWidth: _moreActionsMenuWidth,
                          maxWidth: _moreActionsMenuWidth,
                          children: [
                            _AppMenuActionItem(
                              icon: Symbols.content_copy,
                              label: 'Duplicate',
                              onPressed: () => _selectMoreAction(() async {
                                widget.onDuplicate();
                              }),
                            ),
                            _AppMenuActionItem(
                              icon: Symbols.drive_file_move,
                              label: 'Move to…',
                              onPressed: () => _selectMoreAction(() async {
                                widget.onEditList();
                              }),
                            ),
                            if (bulkSelectionScope != null)
                              _AppMenuActionItem(
                                icon: Symbols.select_check_box,
                                label: 'Select',
                                onPressed: () => _selectMoreAction(() async {
                                  if (!mounted) return;
                                  widget.onClose?.call();
                                  bulkSelectionScope.controller.select(
                                    task.localId,
                                  );
                                }),
                              ),
                            const _AppMenuDivider(),
                            _AppMenuActionItem(
                              icon: Symbols.delete,
                              label: 'Delete',
                              iconColor: colorScheme.error,
                              textColor: colorScheme.error,
                              onPressed: () => _selectMoreAction(() async {
                                widget.onDelete();
                              }),
                            ),
                          ],
                        ),
                      ],
                      builder: (context, controller, child) {
                        return _TrailingTooltip(
                          message: 'More actions',
                          suppressed: controller.isOpen,
                          child: IconButton(
                            key: const ValueKey('task-more-actions-button'),
                            style: _headerTrailingIconButtonStyle(context),
                            onPressed: () {
                              if (controller.isOpen) {
                                controller.close();
                              } else {
                                _openAnchoredMenu(
                                  context: context,
                                  controller: controller,
                                  edge: _AppMenuAnchorEdge.right,
                                  menuWidth: _moreActionsMenuWidth,
                                );
                              }
                            },
                            icon: Icon(
                              Symbols.more_vert,
                              color: Theme.of(context).colorScheme.onSurface,
                              weight: 400,
                              opticalSize: 24,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
            if (task.conflictDraft != null ||
                task.syncStatus == TaskSyncStatus.syncConflict) ...[
              _TaskSyncReviewPanel(
                onCompare: task.conflictDraft == null ? null : _compareVersions,
              ),
              const SizedBox(height: 18),
            ] else if (task.writePaused ||
                task.syncStatus == TaskSyncStatus.syncError) ...[
              _TaskSyncRetryPanel(
                task: task,
                onRetrySync: widget.onRetrySync,
                isSyncing: widget.isSyncing,
              ),
              const SizedBox(height: 18),
            ],
            _TaskDetailInfoGrid(
              key: const ValueKey('task-detail-card-grid'),
              cards: [
                _TaskDetailInfoCardData(
                  icon: Symbols.list_alt,
                  label: 'List',
                  value: widget.collectionName,
                  leading: _listTileLeading(context),
                  onPressed: () async {
                    await _commitInlineEdits();
                    widget.onEditList();
                  },
                ),
                _TaskDetailInfoCardData(
                  icon: Symbols.event,
                  label: derivedDue == null ? 'Due' : 'Due (from duration)',
                  value: dueLabel,
                  valueMaxLines: derivedDue == null ? 1 : 3,
                  isEmpty: task.dueAt == null && derivedDue == null,
                  valueColor:
                      !_isCompleted &&
                          task.dueAt != null &&
                          _isTaskOverdue(
                            dateTimeFormatter,
                            task,
                            DateTime.now(),
                          )
                      ? colorScheme.error
                      : null,
                  onPressed: () async {
                    await _commitInlineEdits();
                    widget.onEditDue();
                  },
                ),
                _TaskDetailInfoCardData(
                  icon: Symbols.loop,
                  label: 'Repeat',
                  value: task.recurrenceRule == null
                      ? 'Does not repeat'
                      : _taskRecurrenceText(task, dateTimeFormatter),
                  valueMaxLines: 4,
                  isEmpty: task.recurrenceRule == null,
                  onPressed: () async {
                    await _commitInlineEdits();
                    widget.onEditRepeat();
                  },
                ),
                _TaskDetailInfoCardData(
                  icon: Symbols.notifications,
                  label: 'Reminder',
                  value: task.reminderAt == null
                      ? 'None'
                      : _reminderText(task.reminderAt!),
                  isEmpty: task.reminderAt == null,
                  valueColor: task.reminderAt == null
                      ? null
                      : colorScheme.onSurface,
                  onPressed: () async {
                    await _commitInlineEdits();
                    widget.onEditReminder();
                  },
                ),
                _TaskDetailInfoCardData(
                  icon: Symbols.flag,
                  label: 'Priority',
                  value: _priorityLabel(task.priority),
                  isEmpty: task.priority == null || task.priority! <= 0,
                  iconColor: priorityFlagColor,
                  showIcon: priorityFlagColor != null,
                  tileColor: _priorityTileColor(
                    priority: task.priority,
                    colorScheme: colorScheme,
                    orlinColors: orlinColors,
                  ),
                  onPressed: () async {
                    await _commitInlineEdits();
                    widget.onEditPriority();
                  },
                ),
                if (attachments.isNotEmpty)
                  _TaskDetailInfoCardData(
                    icon: Symbols.attach_file,
                    label: 'Attachments',
                    value: _attachmentCount(attachments.length),
                    onPressed: () async {
                      final selected = task.localId;
                      await _commitInlineEdits();
                      if (!context.mounted || task.localId != selected) return;
                      final files = ref.read(taskAttachmentsProvider(task));
                      if (files.isNotEmpty) {
                        await _showAttachments(context, task.title, files);
                      }
                    },
                  ),
              ],
            ),
            if (schedule != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 18, end: 18, top: 12),
                child: Text(
                  'Starts ${_scheduleDate(schedule.start, schedule, dateTimeFormatter)}'
                  '${schedule.derivedDue == null ? '' : '\nSetting a due date replaces the duration.'}',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            // 12 between the tiles, 16 before the notes (the DS detail rhythm).
            const SizedBox(height: 16),
            _isEditingNotes
                ? _notesEditor(context)
                : _TaskNotesCard(
                    notes: hasNotes ? notes : 'Add notes',
                    isEmpty: !hasNotes,
                    onTap: _startNotesEdit,
                  ),
          ],
        ),
      ],
    );
  }

  /// The List tile's 32dp colour tile — the same container/accent pair the list
  /// picker and Lists screen draw for this list. The accent is the list's
  /// already-muted colour, so its hue and chroma reproduce the container.
  Widget _listTileLeading(BuildContext context) {
    final muteToTheme =
        ref
            .watch(calendarColorPreferencesControllerProvider)
            .value
            ?.muteToTheme ??
        const CalendarColorPreferences().muteToTheme;
    final tileColors = tileColorsForStoredColor(
      colorScheme: Theme.of(context).colorScheme,
      color: widget.collectionColor,
      muteToTheme: muteToTheme,
    );
    return _CollectionIconTile(
      icon: Symbols.list_alt,
      iconColor: tileColors.accent,
      tileColor: tileColors.container,
      dimension: 32,
      iconSize: 18,
    );
  }

  Widget _titleEditor(
    BuildContext context, {
    required bool isCompleted,
    required double firstLineTrailingInset,
  }) {
    final textTheme = Theme.of(context).textTheme;
    if (_isEditingTitle) {
      return Padding(
        padding: EdgeInsets.only(right: firstLineTrailingInset),
        child: TextFormField(
          controller: _titleController,
          focusNode: _titleFocusNode,
          textInputAction: TextInputAction.done,
          style: textTheme.headlineMedium,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            border: UnderlineInputBorder(),
          ),
          onTapOutside: (_) => _titleFocusNode.unfocus(),
          onFieldSubmitted: (_) => _queueInlineCommit(_finishTitleEdit),
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        button: true,
        label: 'Edit task title',
        child: InkWell(
          key: const ValueKey('task-detail-title-control'),
          onTap: _startTitleEdit,
          borderRadius: BorderRadius.circular(OrlinRadii.sm),
          overlayColor: _stateLayer(Theme.of(context).colorScheme.onSurface),
          child: Container(
            constraints: BoxConstraints(
              minHeight: _hasPaddedHeaderTargets(context) ? 48 : 0,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: AnimatedDefaultTextStyle(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : OrlinMotion.complete,
              curve: OrlinMotion.curve,
              style:
                  textTheme.headlineMedium?.copyWith(
                    color: isCompleted
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : Theme.of(context).colorScheme.onSurface,
                    decoration: isCompleted
                        ? TextDecoration.lineThrough
                        : TextDecoration.none,
                  ) ??
                  const TextStyle(fontSize: 28),
              child: _TaskDetailTitleText(
                text: task.title,
                firstLineTrailingInset: firstLineTrailingInset,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _notesEditor(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const borderRadius = BorderRadius.vertical(top: Radius.circular(4));
    return TextFormField(
      controller: _notesController,
      focusNode: _notesFocusNode,
      minLines: 3,
      maxLines: 6,
      textInputAction: TextInputAction.newline,
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.6),
      decoration: InputDecoration(
        labelText: 'Notes',
        alignLabelWithHint: true,
        filled: true,
        fillColor: colorScheme.surfaceContainerHighest,
        border: UnderlineInputBorder(
          borderRadius: borderRadius,
          borderSide: BorderSide(color: colorScheme.outline),
        ),
        enabledBorder: UnderlineInputBorder(
          borderRadius: borderRadius,
          borderSide: BorderSide(color: colorScheme.outline),
        ),
        focusedBorder: UnderlineInputBorder(
          borderRadius: borderRadius,
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
        ),
      ),
      onTapOutside: (_) => _notesFocusNode.unfocus(),
      onFieldSubmitted: (_) => _queueInlineCommit(_finishNotesEdit),
    );
  }

  String _reminderText(DateTime reminderAt) {
    final lead = reminderLead(
      reminderAt: reminderAt,
      dueAt: task.dueIsDateOnly ? null : task.dueAt,
    );
    final label = lead == null ? null : reminderLeadLabel(lead);
    return label ?? dateTimeFormatter.formatHumanDateTime(reminderAt);
  }

}

class _TaskDetailTitleText extends StatelessWidget {
  const _TaskDetailTitleText({
    required this.text,
    required this.firstLineTrailingInset,
  });

  final String text;
  final double firstLineTrailingInset;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final style = DefaultTextStyle.of(context).style;
        final fullWidth = constraints.maxWidth;
        final firstLineWidth = math.max(
          0.0,
          fullWidth - firstLineTrailingInset,
        );
        final textPainter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 3,
        )..layout(maxWidth: firstLineWidth);
        final firstLine = textPainter.getLineBoundary(
          const TextPosition(offset: 0),
        );
        textPainter.dispose();

        // Fill the title slot even for a short label. On desktop the menu
        // occupies the end of line one, with room below it for longer titles.
        if (firstLine.end >= text.length) {
          return Center(
            widthFactor: 1,
            heightFactor: 1,
            child: SizedBox(
              width: firstLineWidth,
              child: Text(
                key: const ValueKey('task-detail-title-text'),
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );
        }

        final firstText = text.substring(0, firstLine.end).trimRight();
        final remainingText = text.substring(firstLine.end).trimLeft();
        return Semantics(
          label: text,
          child: ExcludeSemantics(
            child: Column(
              key: const ValueKey('task-detail-title-text'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  key: const ValueKey('task-detail-title-first-line-region'),
                  width: firstLineWidth,
                  child: Text(
                    firstText,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    softWrap: false,
                  ),
                ),
                SizedBox(
                  key: const ValueKey('task-detail-title-continuation-region'),
                  width: fullWidth,
                  child: Text(
                    remainingText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    softWrap: true,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TaskDetailInfoGrid extends StatelessWidget {
  const _TaskDetailInfoGrid({required this.cards, super.key});

  final List<_TaskDetailInfoCardData> cards;

  @override
  Widget build(BuildContext context) {
    // One column on Compact, two beside each other everywhere else.
    final columns = MediaQuery.sizeOf(context).width < kCompactBreakpoint
        ? 1
        : 2;
    final rows = <Widget>[];
    for (var index = 0; index < cards.length; index += columns) {
      final hasPair = columns == 2 && index + 1 < cards.length;
      // Stretch so a card whose value wraps (the repeat rule) does not leave
      // its neighbour a different height.
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _TaskDetailInfoCard(data: cards[index])),
              if (hasPair) ...[
                const SizedBox(width: 12),
                Expanded(child: _TaskDetailInfoCard(data: cards[index + 1])),
              ],
            ],
          ),
        ),
      );
      if (index + columns < cards.length) {
        rows.add(const SizedBox(height: 12));
      }
    }

    return Column(children: rows);
  }
}

class _TaskDetailInfoCardData {
  const _TaskDetailInfoCardData({
    required this.icon,
    required this.label,
    required this.value,
    required this.onPressed,
    this.isEmpty = false,
    this.iconColor,
    this.valueColor,
    this.showIcon = true,
    this.tileColor,
    this.leading,
    this.valueMaxLines = 1,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onPressed;
  final bool isEmpty;

  /// Lines the value may wrap onto before it is cut with an ellipsis. Most
  /// values are one short phrase; the repeat rule can be a sentence.
  final int valueMaxLines;
  final Color? iconColor;
  final Color? valueColor;
  final bool showIcon;

  /// When set, the glyph sits in a 32dp filled tile of this colour (priority).
  final Color? tileColor;

  /// Replaces the leading glyph entirely (the List tile's colour tile).
  final Widget? leading;
}

class _TaskDetailInfoCard extends StatefulWidget {
  const _TaskDetailInfoCard({required this.data});

  final _TaskDetailInfoCardData data;

  @override
  State<_TaskDetailInfoCard> createState() => _TaskDetailInfoCardState();
}

class _TaskDetailInfoCardState extends State<_TaskDetailInfoCard> {
  var _hasFocus = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final borderRadius = BorderRadius.circular(OrlinRadii.md);
    final data = widget.data;

    return Semantics(
      button: true,
      label: '${data.label}: ${data.value}',
      child: Material(
        color: colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: borderRadius,
          side: BorderSide(
            color: _hasFocus ? colorScheme.primary : Colors.transparent,
            width: _hasFocus ? 2 : 0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: data.onPressed,
          onFocusChange: (hasFocus) => setState(() {
            _hasFocus = hasFocus;
          }),
          borderRadius: borderRadius,
          overlayColor: _stateLayer(colorScheme.onSurface),
          splashFactory: _splashFactoryFor(context),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: _hasFocus ? 16 : 18,
              vertical: _hasFocus ? 14 : 16,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (data.leading != null)
                  data.leading!
                else if (data.tileColor != null)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: data.tileColor,
                      borderRadius: BorderRadius.circular(OrlinRadii.md),
                    ),
                    child: SizedBox.square(
                      dimension: 32,
                      child: Icon(
                        data.icon,
                        color: data.iconColor ?? colorScheme.onSurfaceVariant,
                        size: 18,
                        weight: 400,
                        opticalSize: 24,
                        fill: data.showIcon ? 1 : 0,
                      ),
                    ),
                  )
                else
                  SizedBox.square(
                    dimension: 24,
                    child: data.showIcon
                        ? Icon(
                            data.icon,
                            color: data.iconColor ?? colorScheme.primary,
                            size: 24,
                            weight: 400,
                            opticalSize: 24,
                          )
                        : null,
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.label,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        data.value,
                        maxLines: data.valueMaxLines,
                        softWrap: data.valueMaxLines > 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            (data.isEmpty
                                    ? textTheme.bodyMedium
                                    : textTheme.titleSmall)
                                ?.copyWith(
                                  color:
                                      data.valueColor ??
                                      (data.isEmpty
                                          ? colorScheme.onSurfaceVariant
                                          : colorScheme.onSurface),
                                ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskNotesCard extends StatelessWidget {
  const _TaskNotesCard({
    required this.notes,
    required this.isEmpty,
    required this.onTap,
  });

  final String notes;
  final bool isEmpty;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      button: true,
      label: 'Edit notes',
      child: SizedBox(
        width: double.infinity,
        child: Material(
          color: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(4),
              ),
              border: Border(bottom: BorderSide(color: colorScheme.outline)),
            ),
            child: InkWell(
              onTap: onTap,
              overlayColor: _stateLayer(colorScheme.onSurface),
              splashFactory: _splashFactoryFor(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Notes',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      notes,
                      style: textTheme.bodyLarge?.copyWith(
                        color: isEmpty
                            ? colorScheme.onSurfaceVariant
                            : colorScheme.onSurface,
                        height: 1.6,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The empty detail pane: the same hero as every other empty state — a 32dp
/// outlined glyph and one `bodyLarge` `onSurfaceVariant` line, centred in the
/// pane (DESIGN.md §three distinct empty states).
class _EmptyDetailPane extends StatelessWidget {
  const _EmptyDetailPane({
    this.message =
        'Nothing selected · Choose a task from the list to see its details, '
        'or add a new one.',
  });

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Center(
      key: const ValueKey('empty-detail-pane'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.task_alt,
              size: 32,
              color: colorScheme.onSurfaceVariant,
              fill: 0,
              weight: 400,
              grade: 0,
              opticalSize: 24,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.isSelected,
    required this.onSelected,
    this.identityColor,
    this.isDimmed = false,
    this.trailingLabel,
    this.semanticsSuffix,
    this.onFocusChange,
    this.showSelectedCheck = false,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onSelected;
  final Color? identityColor;
  final bool isDimmed;
  final String? trailingLabel;
  final String? semanticsSuffix;
  final ValueChanged<bool>? onFocusChange;
  final bool showSelectedCheck;

  static const double _height = 32;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(OrlinRadii.sm);
    final foregroundColor = isDimmed
        ? colorScheme.onSurfaceVariant
        : isSelected
        ? colorScheme.onSecondaryContainer
        : colorScheme.onSurfaceVariant;
    final shape = RoundedRectangleBorder(
      borderRadius: borderRadius,
      side: isSelected && !isDimmed
          ? BorderSide.none
          : isDimmed
          ? BorderSide.none
          : BorderSide(color: colorScheme.outline),
    );

    return Semantics(
      button: true,
      selected: isSelected,
      label: semanticsSuffix == null ? label : '$label, $semanticsSuffix',
      child: SizedBox(
        height: _height,
        child: Stack(
          children: [
            Material(
              key: ValueKey('filter-chip-$label'),
              color: isSelected && !isDimmed
                  ? colorScheme.secondaryContainer
                  : Colors.transparent,
              shape: shape,
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                height: _height,
                child: InkWell(
                  onTap: onSelected,
                  onFocusChange: onFocusChange,
                  borderRadius: borderRadius,
                  overlayColor: _stateLayer(
                    isSelected && !isDimmed
                        ? colorScheme.onSecondaryContainer
                        : colorScheme.onSurface,
                  ),
                  splashFactory: _splashFactoryFor(context),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: OrlinSpacing.lg,
                    ),
                    child: Align(
                      alignment: Alignment.center,
                      widthFactor: 1,
                      child: DefaultTextStyle.merge(
                        style: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(color: foregroundColor),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showSelectedCheck && isSelected) ...[
                              Icon(
                                Symbols.check,
                                key: ValueKey('filter-chip-$label-check'),
                                size: 18,
                                color: foregroundColor,
                                weight: 400,
                                opticalSize: 24,
                              ),
                              const SizedBox(width: 8),
                            ],
                            if (identityColor != null) ...[
                              Opacity(
                                opacity: isDimmed ? 0.4 : 1,
                                child: _IdentityDot(color: identityColor!),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Text(label),
                            if (trailingLabel != null) ...[
                              const SizedBox(width: 6),
                              _FilterChipCountBadge(
                                label: label,
                                value: trailingLabel!,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (isDimmed)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    key: ValueKey('filter-chip-$label-dashed-border'),
                    painter: _DashedRoundedRectPainter(
                      color: colorScheme.outline.withValues(alpha: 0.62),
                      radius: OrlinRadii.sm,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FilterChipCountBadge extends StatelessWidget {
  const _FilterChipCountBadge({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Container(
        key: ValueKey('filter-chip-$label-count-badge'),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHigh,
          borderRadius: const BorderRadius.all(Radius.circular(8)),
        ),
        child: Text(
          value,
          style: TextStyle(
            color: colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
            height: 1,
            letterSpacing: 0,
          ),
        ),
      ),
    );
  }
}

class _DashedRoundedRectPainter extends CustomPainter {
  const _DashedRoundedRectPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final rect = Offset.zero & size;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(rect.deflate(0.5), Radius.circular(radius)),
      );
    final metrics = path.computeMetrics();
    for (final metric in metrics) {
      var distance = 0.0;
      const dashLength = 4.0;
      const gapLength = 3.0;
      while (distance < metric.length) {
        final nextDistance = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, nextDistance), paint);
        distance = nextDistance + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRoundedRectPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.radius != radius;
  }
}

class _TodayCollectionChipRow extends StatefulWidget {
  const _TodayCollectionChipRow({
    required this.chips,
    required this.onAllSelected,
    required this.onCollectionToggled,
  });

  final List<_TodayCollectionChipData> chips;
  final VoidCallback onAllSelected;
  final ValueChanged<String> onCollectionToggled;

  @override
  State<_TodayCollectionChipRow> createState() =>
      _TodayCollectionChipRowState();
}

class _TodayCollectionChipRowState extends State<_TodayCollectionChipRow> {
  static const double _fadeWidth = 56;
  final ScrollController _scrollController = ScrollController();
  bool _showLeadingFade = false;
  bool _showTrailingFade = false;

  @override
  void initState() {
    super.initState();
    _showTrailingFade = widget.chips.isNotEmpty;
    _scrollController.addListener(_updateFadeState);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateFadeState());
  }

  @override
  void didUpdateWidget(covariant _TodayCollectionChipRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateFadeState());
  }

  @override
  void dispose() {
    _scrollController.removeListener(_updateFadeState);
    _scrollController.dispose();
    super.dispose();
  }

  void _updateFadeState() {
    if (!mounted || !_scrollController.hasClients) {
      return;
    }

    final position = _scrollController.position;
    final nextLeading = position.pixels > 0.5;
    final nextTrailing = position.maxScrollExtent - position.pixels > 0.5;
    if (nextLeading == _showLeadingFade && nextTrailing == _showTrailingFade) {
      return;
    }

    setState(() {
      _showLeadingFade = nextLeading;
      _showTrailingFade = nextTrailing;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final chipAnimationDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : OrlinMotion.state;

    return SizedBox(
      key: const ValueKey('today-collection-chip-row'),
      height: 40,
      child: Row(
        children: [
          _FilterChip(
            label: 'All',
            isSelected: !widget.chips.any((chip) => chip.isSelected),
            showSelectedCheck: true,
            onSelected: widget.onAllSelected,
          ),
          if (widget.chips.isNotEmpty) ...[
            const SizedBox(width: 8),
            Expanded(
              // Its own page-storage slot: on a phone the row sits inside
              // Today's scrolling list, which would otherwise restore the
              // chips' sideways offset as its own scroll position.
              child: KeyedSubtree(
                key: const PageStorageKey<String>('today-collection-chips'),
                child: Listener(
                  onPointerSignal: _handlePointerSignal,
                  child: NotificationListener<ScrollMetricsNotification>(
                    onNotification: (_) {
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _updateFadeState(),
                      );
                      return false;
                    },
                    child: ScrollConfiguration(
                      behavior: const _TodayChipScrollBehavior(),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          SingleChildScrollView(
                            key: const ValueKey('today-collection-chip-scroll'),
                            controller: _scrollController,
                            scrollDirection: Axis.horizontal,
                            clipBehavior: Clip.hardEdge,
                            child: FocusTraversalGroup(
                              policy: OrderedTraversalPolicy(),
                              child: AnimatedSize(
                                duration: chipAnimationDuration,
                                curve: OrlinMotion.curve,
                                alignment: Alignment.centerLeft,
                                child: Row(
                                  children: [
                                    for (final chip in widget.chips) ...[
                                      _animatedChip(
                                        chip: chip,
                                        duration: chipAnimationDuration,
                                      ),
                                      if (chip != widget.chips.last)
                                        const SizedBox(width: 8),
                                    ],
                                    if (widget.chips.isNotEmpty)
                                      const SizedBox(width: _fadeWidth),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (_showLeadingFade)
                            _ChipScrollFade(
                              key: const ValueKey(
                                'today-collection-chip-leading-fade',
                              ),
                              alignment: Alignment.centerLeft,
                              colors: [colorScheme.surface, Colors.transparent],
                              width: _fadeWidth,
                            ),
                          if (_showTrailingFade)
                            _ChipScrollFade(
                              key: const ValueKey(
                                'today-collection-chip-trailing-fade',
                              ),
                              alignment: Alignment.centerRight,
                              colors: [Colors.transparent, colorScheme.surface],
                              width: _fadeWidth,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _animatedChip({
    required _TodayCollectionChipData chip,
    required Duration duration,
  }) {
    final isDimmed = chip.isSelected && chip.visibleTaskCount == 0;
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: OrlinMotion.curve,
      switchOutCurve: OrlinMotion.curve,
      transitionBuilder: (child, animation) {
        final scale = Tween<double>(
          begin: 0.96,
          end: 1,
        ).animate(CurvedAnimation(parent: animation, curve: OrlinMotion.curve));
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: scale, child: child),
        );
      },
      child: KeyedSubtree(
        key: ValueKey(
          'today-collection-chip-${chip.collection.collectionId}-'
          '${chip.isSelected}-${chip.hasTasksToday}-${chip.visibleTaskCount}',
        ),
        child: _FilterChip(
          label: chip.collection.displayName,
          isSelected: chip.isSelected,
          isDimmed: isDimmed,
          trailingLabel: isDimmed ? '0' : null,
          semanticsSuffix: isDimmed
              ? 'selected, no tasks today, 0 tasks'
              : chip.isSelected
              ? 'selected'
              : null,
          identityColor: chip.color,
          onFocusChange: (hasFocus) {
            if (hasFocus) {
              _ensureChipVisible(chip.collection.displayName);
            }
          },
          onSelected: () =>
              widget.onCollectionToggled(chip.collection.collectionId),
        ),
      ),
    );
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        !_scrollController.hasClients ||
        event.scrollDelta.dy == 0) {
      return;
    }

    // Claim the wheel event: on a phone-width window the chips sit inside
    // Today's scrolling page, which would otherwise scroll as well.
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      if (!_scrollController.hasClients) return;
      final scrollEvent = event as PointerScrollEvent;
      final position = _scrollController.position;
      final nextOffset = (position.pixels + scrollEvent.scrollDelta.dy).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _scrollController.jumpTo(nextOffset.toDouble());
    });
  }

  void _ensureChipVisible(String chipLabel) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      final context = _findChipContext(chipLabel);
      if (context == null) {
        return;
      }
      final chip = context.findRenderObject();
      if (chip == null) {
        return;
      }
      // Only the chip row's own scroll moves: on a phone the row sits inside
      // Today's scrolling page, which must not jump to centre the chips.
      unawaited(
        _scrollController.position.ensureVisible(
          chip,
          alignment: 0.5,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : OrlinMotion.complete,
          curve: OrlinMotion.curve,
        ),
      );
    });
  }

  BuildContext? _findChipContext(String chipLabel) {
    BuildContext? foundContext;
    void visitor(Element element) {
      if (foundContext != null) {
        return;
      }
      if (element.widget.key == ValueKey('filter-chip-$chipLabel')) {
        foundContext = element;
        return;
      }
      element.visitChildren(visitor);
    }

    context.visitChildElements(visitor);
    return foundContext;
  }
}

class _TodayCollectionChipData {
  const _TodayCollectionChipData({
    required this.collection,
    required this.isSelected,
    required this.hasTasksToday,
    required this.visibleTaskCount,
    this.color,
  });

  final TaskCollection collection;
  final bool isSelected;
  final bool hasTasksToday;
  final int visibleTaskCount;
  final Color? color;
}

class _TodayChipScrollBehavior extends MaterialScrollBehavior {
  const _TodayChipScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
  };
}

class _ChipScrollFade extends StatelessWidget {
  const _ChipScrollFade({
    super.key,
    required this.alignment,
    required this.colors,
    required this.width,
  });

  final Alignment alignment;
  final List<Color> colors;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Align(
          alignment: alignment,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: colors,
              ),
            ),
            child: SizedBox(width: width, height: 40),
          ),
        ),
      ),
    );
  }
}

class _TodayViewOptionsButton extends StatefulWidget {
  const _TodayViewOptionsButton({
    required this.preferences,
    required this.active,
    required this.canClearListFilter,
    required this.collections,
    required this.collectionColors,
    required this.showListFilterSection,
    required this.onListFilterToggled,
    required this.onListFilterCleared,
    required this.onShowCompletedChanged,
    required this.onSortModeChanged,
  });

  final TodayViewPreferences preferences;
  final bool active;
  final bool canClearListFilter;
  final List<TaskCollection> collections;
  final Map<String, Color> collectionColors;
  final bool showListFilterSection;
  final ValueChanged<String> onListFilterToggled;
  final VoidCallback onListFilterCleared;
  final ValueChanged<bool> onShowCompletedChanged;
  final ValueChanged<TodaySortMode> onSortModeChanged;

  @override
  State<_TodayViewOptionsButton> createState() =>
      _TodayViewOptionsButtonState();
}

class _TodayViewOptionsButtonState extends State<_TodayViewOptionsButton> {
  final MenuController _menuController = MenuController();
  static const _menuWidth = 268.0;

  @override
  Widget build(BuildContext context) {
    final isCompact = _isCompactWidth(MediaQuery.sizeOf(context).width);
    if (isCompact) {
      return _TodayViewOptionsIconButton(
        active: widget.active,
        onPressed: _showBottomSheet,
      );
    }

    return MenuAnchor(
      controller: _menuController,
      style: _appMenuAnchorStyle,
      menuChildren: [
        _TodayViewOptionsPanel(
          preferences: widget.preferences,
          canClearListFilter: widget.canClearListFilter,
          collections: widget.collections,
          collectionColors: widget.collectionColors,
          showListFilterSection: widget.showListFilterSection,
          isSheet: false,
          onListFilterToggled: widget.onListFilterToggled,
          onListFilterCleared: widget.onListFilterCleared,
          onShowCompletedChanged: widget.onShowCompletedChanged,
          onSortModeChanged: widget.onSortModeChanged,
          onCloseRequested: _menuController.close,
        ),
      ],
      builder: (context, controller, child) {
        return _TodayViewOptionsIconButton(
          active: widget.active,
          onPressed: () {
            if (controller.isOpen) {
              controller.close();
            } else {
              _openAnchoredMenu(
                context: context,
                controller: controller,
                edge: _AppMenuAnchorEdge.right,
                menuWidth: _menuWidth,
              );
            }
          },
        );
      },
    );
  }

  Future<void> _showBottomSheet() {
    return showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: OrlinMotion.sheetAnimation,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(OrlinRadii.xl),
        ),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _SheetDragHandle(),
              Flexible(
                child: _TodayViewOptionsPanel(
                  preferences: widget.preferences,
                  canClearListFilter: widget.canClearListFilter,
                  collections: widget.collections,
                  collectionColors: widget.collectionColors,
                  showListFilterSection: widget.showListFilterSection,
                  isSheet: true,
                  onListFilterToggled: widget.onListFilterToggled,
                  onListFilterCleared: widget.onListFilterCleared,
                  onShowCompletedChanged: widget.onShowCompletedChanged,
                  onSortModeChanged: widget.onSortModeChanged,
                  onCloseRequested: () => Navigator.pop(context),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TodayViewOptionsIconButton extends StatelessWidget {
  const _TodayViewOptionsIconButton({
    required this.active,
    required this.onPressed,
  });

  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Semantics(
      button: true,
      label: 'View options',
      child: SizedBox.square(
        dimension: _hasPaddedHeaderTargets(context) ? 48 : 40,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            _TrailingAppBarTooltip(
              message: 'View options',
              child: IconButton(
                key: const ValueKey('today-view-options-button'),
                onPressed: onPressed,
                style: _headerTrailingIconButtonStyle(context),
                icon: Icon(
                  Symbols.more_vert,
                  color: colorScheme.onSurfaceVariant,
                  weight: 400,
                ),
              ),
            ),
            if (active)
              Positioned(
                key: const ValueKey('today-view-options-active-dot'),
                right: 8 + (_hasPaddedHeaderTargets(context) ? 4 : 0),
                top: 8 + (_hasPaddedHeaderTargets(context) ? 4 : 0),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colorScheme.primary,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(dimension: 6),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TodayViewOptionsPanel extends StatelessWidget {
  const _TodayViewOptionsPanel({
    required this.preferences,
    required this.canClearListFilter,
    required this.collections,
    required this.collectionColors,
    required this.showListFilterSection,
    required this.isSheet,
    required this.onListFilterToggled,
    required this.onListFilterCleared,
    required this.onShowCompletedChanged,
    required this.onSortModeChanged,
    this.onCloseRequested,
  });

  final TodayViewPreferences preferences;
  final bool canClearListFilter;
  final List<TaskCollection> collections;
  final Map<String, Color> collectionColors;
  final bool showListFilterSection;
  final bool isSheet;
  final ValueChanged<String> onListFilterToggled;
  final VoidCallback onListFilterCleared;
  final ValueChanged<bool> onShowCompletedChanged;
  final ValueChanged<TodaySortMode> onSortModeChanged;
  final VoidCallback? onCloseRequested;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return _AppMenu(
      key: ValueKey(
        isSheet ? 'today-view-options-sheet' : 'today-view-options-menu',
      ),
      minWidth: _TodayViewOptionsButtonState._menuWidth,
      maxWidth: _TodayViewOptionsButtonState._menuWidth,
      isSheet: isSheet,
      children: [
        if (showListFilterSection) ...[
          _AppMenuSection(
            label: 'Filter by list',
            trailingLabel: 'Clear',
            onTrailingPressed: canClearListFilter ? onListFilterCleared : null,
          ),
          for (final collection in collections)
            _AppMenuFilterItem(
              label: collection.displayName,
              color:
                  collectionColors[collection.collectionId] ??
                  colorScheme.primary,
              checked:
                  preferences.listFilter.isEmpty ||
                  preferences.listFilter.contains(collection.collectionId),
              onPressed: () => onListFilterToggled(collection.collectionId),
            ),
          const _AppMenuDivider(),
        ],
        const _AppMenuSection(label: 'View'),
        _AppMenuCheckItem(
          label: 'Show completed',
          checked: preferences.showCompleted,
          onPressed: () => onShowCompletedChanged(!preferences.showCompleted),
        ),
        const _AppMenuDivider(),
        const _AppMenuSection(label: 'Sort by'),
        _AppMenuRadioItem(
          label: 'Due time',
          selected: preferences.sortMode == TodaySortMode.dueTime,
          onPressed: () => _selectSortMode(TodaySortMode.dueTime),
        ),
        _AppMenuRadioItem(
          label: 'Priority',
          selected: preferences.sortMode == TodaySortMode.priority,
          onPressed: () => _selectSortMode(TodaySortMode.priority),
        ),
        _AppMenuRadioItem(
          label: 'Manual',
          selected: preferences.sortMode == TodaySortMode.manual,
          onPressed: () => _selectSortMode(TodaySortMode.manual),
        ),
      ],
    );
  }

  void _selectSortMode(TodaySortMode sortMode) {
    onSortModeChanged(sortMode);
    onCloseRequested?.call();
  }
}

class _IdentityDot extends StatelessWidget {
  const _IdentityDot({required this.color, this.dimension = 9, super.key});

  final Color color;
  final double dimension;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: dimension,
      child: DecoratedBox(
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}

class _HomeError extends StatelessWidget {
  const _HomeError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Center(
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodyLarge
            ?.copyWith(color: colorScheme.error),
      ),
    );
  }
}

class _OnboardingFeature extends StatelessWidget {
  const _OnboardingFeature({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // The icon sits on the label's first line (bodyLarge: 24dp line box), so
    // a label that wraps grows downward beneath it rather than re-centring it.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: colorScheme.primary, weight: 400, opticalSize: 24),
        const SizedBox(width: 16),
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodyLarge),
        ),
      ],
    );
  }
}

class _OnboardingStatus extends StatelessWidget {
  const _OnboardingStatus({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(OrlinRadii.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Text(
          message,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: colorScheme.onErrorContainer),
        ),
      ),
    );
  }
}

class _OnboardingIllustration extends StatelessWidget {
  const _OnboardingIllustration();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Semantics(
      label: 'Tasks synced from one place',
      image: true,
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: 520,
            height: 390,
            child: CustomPaint(
              painter: _OnboardingIllustrationPainter(colorScheme),
            ),
          ),
        ),
      ),
    );
  }
}

class _OnboardingIllustrationPainter extends CustomPainter {
  const _OnboardingIllustrationPainter(this.colorScheme);

  final ColorScheme colorScheme;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final scale = size.shortestSide / 390;
    final primary = colorScheme.primary;
    final outline = colorScheme.outline;
    final onSurface = colorScheme.onSurface;
    final onSurfaceVariant = colorScheme.onSurfaceVariant;

    final ringPaint = Paint()
      ..color = onSurface.withValues(alpha: 0.78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4 * scale
      ..isAntiAlias = true;
    final dashedPaint = Paint()
      ..color = onSurface.withValues(alpha: 0.78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2 * scale
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final linkPaint = Paint()
      ..color = onSurface.withValues(alpha: 0.78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4 * scale
      ..isAntiAlias = true;

    canvas.drawCircle(center, 138 * scale, ringPaint);
    _drawDashedCircle(canvas, center, 96 * scale, dashedPaint);

    final nodes = [
      center + Offset(-138 * scale, -96 * scale),
      center + Offset(130 * scale, -38 * scale),
      center + Offset(-42 * scale, 132 * scale),
    ];
    for (final node in nodes) {
      canvas.drawLine(center, node, linkPaint);
    }

    _drawTaskCard(
      canvas,
      topLeft: nodes[0] - Offset(88 * scale, 26 * scale),
      scale: scale,
      checkColor: primary,
      onSurfaceVariant: onSurfaceVariant,
      outline: outline,
      checked: true,
    );
    _drawTaskCard(
      canvas,
      topLeft: nodes[1] - Offset(28 * scale, 26 * scale),
      scale: scale,
      checkColor: colorScheme.tertiary,
      onSurfaceVariant: onSurfaceVariant,
      outline: outline,
      checked: true,
    );
    _drawTaskCard(
      canvas,
      topLeft: nodes[2] - Offset(88 * scale, 26 * scale),
      scale: scale,
      checkColor: primary,
      onSurfaceVariant: onSurfaceVariant,
      outline: outline,
      checked: false,
    );

    final haloPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          primary.withValues(alpha: 0.18),
          primary.withValues(alpha: 0.05),
          primary.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: 82 * scale));
    canvas.drawCircle(center, 82 * scale, haloPaint);

    final hubFill = Paint()
      ..color = colorScheme.surface
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final hubStroke = Paint()
      ..color = primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5 * scale
      ..isAntiAlias = true;
    final hubInnerStroke = Paint()
      ..color = colorScheme.primaryContainer
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2 * scale
      ..isAntiAlias = true;
    final hubDot = Paint()
      ..color = primary
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    canvas.drawCircle(center, 34 * scale, hubFill);
    canvas.drawCircle(center, 34 * scale, hubStroke);
    canvas.drawCircle(center, 21 * scale, hubInnerStroke);
    canvas.drawCircle(center, 8 * scale, hubDot);
  }

  void _drawDashedCircle(
    Canvas canvas,
    Offset center,
    double radius,
    Paint paint,
  ) {
    const dashCount = 38;
    const dashSweep = 0.055;
    for (var i = 0; i < dashCount; i += 1) {
      final start = i * (math.pi * 2 / dashCount);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        dashSweep,
        false,
        paint,
      );
    }
  }

  void _drawTaskCard(
    Canvas canvas, {
    required Offset topLeft,
    required double scale,
    required Color checkColor,
    required Color onSurfaceVariant,
    required Color outline,
    required bool checked,
  }) {
    final rect = topLeft & Size(112 * scale, 42 * scale);
    final cardPaint = Paint()
      ..color = colorScheme.surfaceContainer
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final strokePaint = Paint()
      ..color = outline.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1 * scale
      ..isAntiAlias = true;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(12 * scale));
    canvas.drawRRect(rrect, cardPaint);
    canvas.drawRRect(rrect, strokePaint);

    final boxRect =
        topLeft + Offset(13 * scale, 13 * scale) & Size(16 * scale, 16 * scale);
    if (checked) {
      final boxPaint = Paint()
        ..color = checkColor
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      canvas.drawRRect(
        RRect.fromRectAndRadius(boxRect, Radius.circular(5 * scale)),
        boxPaint,
      );
      final checkPaint = Paint()
        ..color = colorScheme.onPrimary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * scale
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true;
      final path = Path()
        ..moveTo(topLeft.dx + 17 * scale, topLeft.dy + 22 * scale)
        ..lineTo(topLeft.dx + 21 * scale, topLeft.dy + 26 * scale)
        ..lineTo(topLeft.dx + 28 * scale, topLeft.dy + 17 * scale);
      canvas.drawPath(path, checkPaint);
    } else {
      final boxStroke = Paint()
        ..color = outline.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 * scale
        ..isAntiAlias = true;
      canvas.drawRRect(
        RRect.fromRectAndRadius(boxRect, Radius.circular(4 * scale)),
        boxStroke,
      );
    }

    final linePaint = Paint()
      ..color = onSurfaceVariant.withValues(alpha: 0.45)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        topLeft + Offset(40 * scale, 15 * scale) & Size(62 * scale, 4 * scale),
        Radius.circular(2 * scale),
      ),
      linePaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        topLeft + Offset(40 * scale, 25 * scale) & Size(42 * scale, 4 * scale),
        Radius.circular(2 * scale),
      ),
      linePaint..color = onSurfaceVariant.withValues(alpha: 0.26),
    );
  }

  @override
  bool shouldRepaint(covariant _OnboardingIllustrationPainter oldDelegate) {
    return oldDelegate.colorScheme != colorScheme;
  }
}
