// orlin — Material 3 theme
//
// Canonical implementation of docs/DESIGN.md. Both brightnesses derive from the
// one seed (#3D5A47). The dark ColorScheme is pinned to the curated values from
// the design system; light is generated so it tracks M3 exactly.
//
import 'package:material_ui/material_ui.dart';

/// Entry point: `MaterialApp(theme: OrlinTheme.light, darkTheme: OrlinTheme.dark, themeMode: ...)`.
abstract final class OrlinTheme {
  const OrlinTheme._();

  static const Color seed = Color(0xFF3D5A47);

  static ThemeData get dark => _build(
    ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark).copyWith(
      primary: const Color(0xFF9FD3AD),
      onPrimary: const Color(0xFF07391E),
      primaryContainer: const Color(0xFF245132),
      onPrimaryContainer: const Color(0xFFBBF0C8),
      secondary: const Color(0xFFB8CCBC),
      onSecondary: const Color(0xFF243528),
      secondaryContainer: const Color(0xFF38493D),
      onSecondaryContainer: const Color(0xFFD4E8D8),
      tertiary: const Color(0xFFA6CFD6),
      onTertiary: const Color(0xFF073640),
      tertiaryContainer: const Color(0xFF1E4D54),
      onTertiaryContainer: const Color(0xFFBCEBF2),
      error: const Color(0xFFFFB4AB),
      onError: const Color(0xFF690005),
      errorContainer: const Color(0xFF93000A),
      onErrorContainer: const Color(0xFFFFDAD6),
      surface: const Color(0xFF0F1512),
      onSurface: const Color(0xFFEDEFEA),
      onSurfaceVariant: const Color(0xFF9DA59C),
      outline: const Color(0xFF8A938A),
      outlineVariant: const Color(0xFF404942),
      inverseSurface: const Color(0xFFDFE4DD),
      onInverseSurface: const Color(0xFF2C322D),
      inversePrimary: const Color(0xFF3A6B4C),
      surfaceTint: const Color(0xFF9FD3AD),
      surfaceDim: const Color(0xFF0A0F0C),
      surfaceContainerLowest: const Color(0xFF080C09),
      surfaceContainerLow: const Color(0xFF171D19),
      surfaceContainer: const Color(0xFF1B211D),
      surfaceContainerHigh: const Color(0xFF262C27),
      surfaceContainerHighest: const Color(0xFF313731),
    ),
  );
  static ThemeData get light => _build(
    ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.light),
  );

  static const String _robotoFlexFamily = 'OrlinRobotoFlex';
  static const String _robotoFamily = 'OrlinRoboto';

  // --- typography (M3 scale; Roboto Flex display/headline/title, Roboto body/label)
  static TextStyle _flex(
    double size,
    FontWeight w,
    double spacing,
    double height,
  ) => TextStyle(
    fontFamily: _robotoFlexFamily,
    fontSize: size,
    fontWeight: w,
    fontVariations: [FontVariation.weight(w.value.toDouble())],
    letterSpacing: spacing,
    height: height,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static TextStyle _roboto(
    double size,
    FontWeight w,
    double spacing,
    double height,
  ) => TextStyle(
    fontFamily: _robotoFamily,
    fontSize: size,
    fontWeight: w,
    letterSpacing: spacing,
    height: height,
    leadingDistribution: TextLeadingDistribution.even,
  );

  // Every role uses even leading: the spare line height is split equally above
  // and below the glyphs, as the M3 type scale (and CSS) assumes. Flutter's
  // default, proportional, puts ~80% of it above, so a 16sp title in its 24dp
  // line drew ~1.5dp below a checkbox or dot centred on that line.
  static TextTheme _textTheme(ColorScheme cs) => TextTheme(
    displayLarge: _flex(57, FontWeight.w400, -0.25, 1.12),
    displayMedium: _flex(45, FontWeight.w400, 0, 1.16),
    displaySmall: _flex(36, FontWeight.w400, 0, 1.22),
    headlineLarge: _flex(32, FontWeight.w400, 0, 1.25),
    headlineMedium: _flex(28, FontWeight.w400, 0, 1.29),
    headlineSmall: _flex(24, FontWeight.w400, 0, 1.33),
    titleLarge: _flex(22, FontWeight.w400, 0, 1.27),
    // M3 gives title-medium / title-small the *plain* typeface at weight 500;
    // only the brand roles (display, headline, titleLarge) use Roboto Flex.
    titleMedium: _roboto(16, FontWeight.w500, 0.15, 1.5),
    titleSmall: _roboto(14, FontWeight.w500, 0.1, 1.43),
    bodyLarge: _roboto(16, FontWeight.w400, 0.5, 1.5),
    bodyMedium: _roboto(14, FontWeight.w400, 0.25, 1.43),
    bodySmall: _roboto(12, FontWeight.w400, 0.4, 1.33),
    labelLarge: _roboto(14, FontWeight.w500, 0.1, 1.43),
    labelMedium: _roboto(12, FontWeight.w500, 0.5, 1.33),
    labelSmall: _roboto(11, FontWeight.w500, 0.5, 1.45),
  ).apply(bodyColor: cs.onSurface, displayColor: cs.onSurface);

  // --- assembled ThemeData ---------------------------------------------------
  static ThemeData _build(ColorScheme cs) {
    final text = _textTheme(cs);
    final warningColors = OrlinColors.fromBrightness(cs.brightness);
    const inputBorderRadius = BorderRadius.vertical(
      top: Radius.circular(OrlinRadii.xs),
    );
    final restingInputBorder = UnderlineInputBorder(
      borderRadius: inputBorderRadius,
      borderSide: BorderSide(color: cs.onSurfaceVariant),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      extensions: [warningColors],
      scaffoldBackgroundColor: cs.surface,
      canvasColor: cs.surface,
      textTheme: text,
      iconTheme: IconThemeData(
        color: cs.onSurfaceVariant,
        weight: 400,
        opticalSize: 24,
      ),
      splashFactory: InkRipple.splashFactory,
      dividerTheme: DividerThemeData(
        color: cs.outlineVariant,
        thickness: 1,
        space: 1,
      ),

      cardTheme: CardThemeData(
        color: cs.surfaceContainer,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.md),
        ),
      ),

      appBarTheme: AppBarThemeData(
        backgroundColor: cs.surface,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: text.titleLarge,
        centerTitle: false,
      ),

      chipTheme: ChipThemeData(
        backgroundColor: Colors.transparent,
        selectedColor: cs.secondaryContainer,
        side: BorderSide(color: cs.outline),
        labelStyle: text.labelLarge?.copyWith(color: cs.onSurfaceVariant),
        secondaryLabelStyle: text.labelLarge?.copyWith(
          color: cs.onSecondaryContainer,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.sm),
        ),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: cs.primary,
        foregroundColor: cs.onPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.lg),
        ),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: cs.primary,
          foregroundColor: cs.onPrimary,
          disabledBackgroundColor: cs.onSurface.withValues(alpha: 0.12),
          disabledForegroundColor: cs.onSurface.withValues(alpha: 0.38),
          minimumSize: const Size(0, 40),
          shape: const StadiumBorder(),
          textStyle: text.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 40),
          foregroundColor: cs.primary,
          side: BorderSide(color: cs.outline),
          shape: const StadiumBorder(),
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: cs.primary,
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: const StadiumBorder(),
          textStyle: text.labelLarge,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          textStyle: WidgetStatePropertyAll(text.labelLarge),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return cs.onSecondaryContainer;
            }
            return cs.onSurface;
          }),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return cs.secondaryContainer;
            }
            return Colors.transparent;
          }),
          side: WidgetStatePropertyAll(BorderSide(color: cs.outline)),
        ),
      ),

      // M3 Expressive's 64dp navigation bar, which replaces the original
      // 80dp bar (Flutter still defaults to 80). The 32dp indicator, 4dp gap
      // and 16dp label fit with 6dp spare above and below; each destination
      // stays a full-width third, so targets remain well over 48dp. On an
      // iPhone the home-indicator inset is added below, so the shorter bar
      // keeps the labels close to the bottom edge (DESIGN.md §navigation).
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        indicatorColor: cs.secondaryContainer,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final color = states.contains(WidgetState.selected)
              ? cs.onSecondaryContainer
              : cs.onSurfaceVariant;
          return text.labelMedium?.copyWith(color: color);
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final color = states.contains(WidgetState.selected)
              ? cs.onSecondaryContainer
              : cs.onSurfaceVariant;
          return IconThemeData(
            color: color,
            size: 24,
            weight: 400,
            opticalSize: 24,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        minWidth: 80,
        labelType: NavigationRailLabelType.all,
        useIndicator: true,
        indicatorColor: cs.secondaryContainer,
        indicatorShape: const StadiumBorder(),
        selectedIconTheme: IconThemeData(
          color: cs.onSecondaryContainer,
          size: 24,
          weight: 400,
          opticalSize: 24,
        ),
        unselectedIconTheme: IconThemeData(
          color: cs.onSurfaceVariant,
          size: 24,
          weight: 400,
          opticalSize: 24,
        ),
        selectedLabelTextStyle: text.labelMedium?.copyWith(
          color: cs.onSecondaryContainer,
        ),
        unselectedLabelTextStyle: text.labelMedium?.copyWith(
          color: cs.onSurfaceVariant,
        ),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cs.surfaceContainerHighest,
        labelStyle: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        border: restingInputBorder,
        enabledBorder: restingInputBorder,
        disabledBorder: restingInputBorder,
        focusedBorder: UnderlineInputBorder(
          borderRadius: inputBorderRadius,
          borderSide: BorderSide(color: cs.primary, width: 2),
        ),
        errorBorder: UnderlineInputBorder(
          borderRadius: inputBorderRadius,
          borderSide: BorderSide(color: cs.error),
        ),
        focusedErrorBorder: UnderlineInputBorder(
          borderRadius: inputBorderRadius,
          borderSide: BorderSide(color: cs.error, width: 2),
        ),
      ),

      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return cs.primary;
          }
          return cs.surface.withValues(alpha: 0);
        }),
        checkColor: WidgetStatePropertyAll(cs.onPrimary),
        side: BorderSide(color: cs.onSurfaceVariant, width: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cs.surfaceContainerLow,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(OrlinRadii.xl),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cs.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.xl),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: cs.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(color: cs.onInverseSurface),
        actionTextColor: cs.inversePrimary,
        closeIconColor: cs.onInverseSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrlinRadii.xs),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: cs.inverseSurface,
          borderRadius: BorderRadius.circular(OrlinRadii.xs),
        ),
        textStyle: text.bodySmall?.copyWith(color: cs.onInverseSurface),
        constraints: const BoxConstraints(minHeight: 24),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        preferBelow: true,
        verticalOffset: 8,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: cs.onSurfaceVariant,
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
    );
  }
}

@immutable
class OrlinColors extends ThemeExtension<OrlinColors> {
  const OrlinColors({
    required this.warning,
    required this.onWarning,
    required this.warningContainer,
    required this.onWarningContainer,
  });

  factory OrlinColors.fromBrightness(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return const OrlinColors(
        warning: Color(0xFFE7C77B),
        onWarning: Color(0xFF3E2E00),
        warningContainer: Color(0xFF4A3F22),
        onWarningContainer: Color(0xFFF6DFA4),
      );
    }

    final amberScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFFE7C77B),
      brightness: Brightness.light,
    );
    return OrlinColors(
      warning: amberScheme.primary,
      onWarning: amberScheme.onPrimary,
      warningContainer: amberScheme.primaryContainer,
      onWarningContainer: amberScheme.onPrimaryContainer,
    );
  }

  final Color warning;
  final Color onWarning;
  final Color warningContainer;
  final Color onWarningContainer;

  @override
  OrlinColors copyWith({
    Color? warning,
    Color? onWarning,
    Color? warningContainer,
    Color? onWarningContainer,
  }) {
    return OrlinColors(
      warning: warning ?? this.warning,
      onWarning: onWarning ?? this.onWarning,
      warningContainer: warningContainer ?? this.warningContainer,
      onWarningContainer: onWarningContainer ?? this.onWarningContainer,
    );
  }

  @override
  OrlinColors lerp(ThemeExtension<OrlinColors>? other, double t) {
    if (other is! OrlinColors) {
      return this;
    }
    return OrlinColors(
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      warningContainer: Color.lerp(
        warningContainer,
        other.warningContainer,
        t,
      )!,
      onWarningContainer: Color.lerp(
        onWarningContainer,
        other.onWarningContainer,
        t,
      )!,
    );
  }
}

/// M3 shape-scale radii (logical px). See docs/DESIGN.md → shape.
abstract final class OrlinRadii {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 28;
}

/// 4px spacing scale. See docs/DESIGN.md → spacing.
abstract final class OrlinSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double xxxxl = 48;
}

/// Motion tokens. See docs/DESIGN.md → motion.
abstract final class OrlinMotion {
  /// Screen-level transitions — the task-detail drawer (DESIGN.md §motion).
  static const Duration screen = Duration(milliseconds: 300);
  static const Duration state = Duration(milliseconds: 200);
  static const Duration sheet = Duration(milliseconds: 250);
  static const Duration complete = Duration(milliseconds: 150);

  /// A menu or popover appearing: a quick fade and expand (DESIGN.md §motion).
  static const Duration menu = Duration(milliseconds: 150);

  /// One turn of the spinning sync glyph.
  static const Duration spin = Duration(milliseconds: 1200);

  /// How long a snackbar stays up.
  static const Duration snackbar = Duration(seconds: 4);

  /// State changes (checkbox, chip, fades).
  static const Curve curve = Easing.standard;

  /// Screens and the drawer.
  static const Curve screenCurve = Easing.emphasizedDecelerate;

  /// Bottom-sheet reveal.
  static const Curve sheetCurve = Easing.emphasizedDecelerate;

  /// Passed to every `showModalBottomSheet` so the reveal uses the tokens.
  static const AnimationStyle sheetAnimation = AnimationStyle(
    duration: sheet,
    curve: sheetCurve,
  );
}
