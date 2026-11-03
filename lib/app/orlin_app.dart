import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/app/startup/startup_screen.dart';
import 'package:orlin_tasks/app/theme/app_theme.dart';
import 'package:orlin_tasks/app/theme/theme_mode_controller.dart';
import 'package:orlin_tasks/core/logging/app_logger.dart';

final List<Locale> _materialSupportedLocales = kMaterialSupportedLanguages
    .map(Locale.new)
    .toList(growable: false);

Locale _resolveMaterialLocale(
  List<Locale>? preferredLocales,
  Iterable<Locale> supportedLocales,
) {
  for (final locale in preferredLocales ?? const <Locale>[]) {
    if (GlobalMaterialLocalizations.delegate.isSupported(locale)) {
      // Preserve the country code: Material uses it for regional conventions
      // such as the first day of the week.
      return locale;
    }
  }
  return supportedLocales.first;
}

class OrlinApp extends ConsumerWidget {
  const OrlinApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appLoggingInitializerProvider);
    final themeMode =
        ref.watch(themeModeControllerProvider).value ?? ThemeMode.system;

    return MaterialApp(
      title: 'orlin tasks',
      debugShowCheckedModeBanner: false,
      theme: OrlinTheme.light,
      darkTheme: OrlinTheme.dark,
      themeMode: themeMode,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: _materialSupportedLocales,
      localeListResolutionCallback: _resolveMaterialLocale,
      scrollBehavior: const _OrlinScrollBehavior(),
      home: const StartupScreen(),
    );
  }
}

class _OrlinScrollBehavior extends MaterialScrollBehavior {
  const _OrlinScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}
