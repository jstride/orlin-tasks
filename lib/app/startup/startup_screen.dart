import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/app/startup/startup_content.dart' as content;
import 'package:orlin_tasks/app/startup/startup_providers.dart';
import 'package:orlin_tasks/app/theme/app_theme.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:orlin_tasks/features/account_setup/presentation/account_setup_screen.dart';
import 'package:orlin_tasks/infrastructure/local_database/caldav_identity_repair.dart';

export 'startup_providers.dart';

class StartupScreen extends ConsumerStatefulWidget {
  const StartupScreen({super.key});

  @override
  ConsumerState<StartupScreen> createState() => _StartupScreenState();
}

class _StartupScreenState extends ConsumerState<StartupScreen> {
  bool _isConnecting = false;

  @override
  Widget build(BuildContext context) {
    final configuredAccounts = ref.watch(configuredAccountsProvider);

    if (_isConnecting) {
      return AccountSetupScreen(
        isFirstRun: true,
        onCancel: () {
          setState(() {
            _isConnecting = false;
          });
          // Re-read rather than trust the list from before setup opened.
          ref.invalidate(configuredAccountsProvider);
        },
        onConnected: () {
          setState(() {
            _isConnecting = false;
          });
          ref.invalidate(configuredAccountsProvider);
        },
      );
    }

    return switch (configuredAccounts) {
      AsyncData(value: Success(value: final accounts)) => () {
        final enabledAccounts = accounts
            .where((account) => account.isEnabled)
            .toList(growable: false);
        if (enabledAccounts.isEmpty) {
          return _StartupContent(
            builder: () => content.OnboardingScreen(
              onConnect: () {
                setState(() {
                  _isConnecting = true;
                });
              },
            ),
          );
        }

        return _StartupContent(
          builder: () =>
              content.HomeScreen(accounts: accounts, syncOnStartup: true),
        );
      }(),
      AsyncData(value: Failure(:final error)) => _StartupContent(
        builder: () => content.OnboardingScreen(
          errorMessage: error.message,
          onConnect: () {
            setState(() {
              _isConnecting = true;
            });
          },
        ),
      ),
      AsyncError(error: CalDavCacheConflict()) => const Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(24),
              child: Text(
                'Orlin found two saved copies it could not safely merge. '
                'Both copies are still on this device. Close other versions '
                'of Orlin and back up your task data before seeking help.',
              ),
            ),
          ),
        ),
      ),
      AsyncError() => _StartupContent(
        builder: () => content.OnboardingScreen(
          errorMessage:
              'Could not open your tasks on this device. Restart orlin and '
              'try again.',
          onConnect: () {
            setState(() {
              _isConnecting = true;
            });
          },
        ),
      ),
      _ => const StartupLoadingScreen(),
    };
  }
}

class _StartupContent extends StatelessWidget {
  const _StartupContent({required this.builder});

  final Widget Function() builder;

  @override
  Widget build(BuildContext context) {
    return builder();
  }
}

class StartupLoadingScreen extends StatelessWidget {
  const StartupLoadingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = OrlinTheme.dark.colorScheme;

    return Scaffold(
      backgroundColor: colorScheme.surface,
      body: Center(
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
