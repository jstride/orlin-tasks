import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the compact navigation bar is the 64dp M3 Expressive bar', () {
    expect(OrlinTheme.light.navigationBarTheme.height, 64);
    expect(OrlinTheme.dark.navigationBarTheme.height, 64);
  });

  test('every type role uses even leading', () {
    // Proportional leading (Flutter's default) drew a 16sp row title ~1.5dp
    // below the checkbox and list dot centred on its 24dp line.
    for (final theme in [OrlinTheme.light, OrlinTheme.dark]) {
      final t = theme.textTheme;
      for (final style in [
        t.displayLarge,
        t.displayMedium,
        t.displaySmall,
        t.headlineLarge,
        t.headlineMedium,
        t.headlineSmall,
        t.titleLarge,
        t.titleMedium,
        t.titleSmall,
        t.bodyLarge,
        t.bodyMedium,
        t.bodySmall,
        t.labelLarge,
        t.labelMedium,
        t.labelSmall,
      ]) {
        expect(style?.leadingDistribution, TextLeadingDistribution.even);
      }
    }
  });

  test('OrlinTheme builds Material 3 light and dark themes', () {
    final lightTheme = OrlinTheme.light;
    final darkTheme = OrlinTheme.dark;

    expect(lightTheme.useMaterial3, isTrue);
    expect(darkTheme.useMaterial3, isTrue);
    expect(lightTheme.brightness, Brightness.light);
    expect(darkTheme.brightness, Brightness.dark);
    expect(lightTheme.colorScheme.brightness, Brightness.light);
    expect(darkTheme.colorScheme.brightness, Brightness.dark);
    expect(darkTheme.colorScheme.primary, const Color(0xFF9FD3AD));
    expect(darkTheme.colorScheme.onPrimary, const Color(0xFF07391E));
    expect(darkTheme.colorScheme.primaryContainer, const Color(0xFF245132));
    expect(darkTheme.colorScheme.onPrimaryContainer, const Color(0xFFBBF0C8));
    expect(darkTheme.colorScheme.error, const Color(0xFFFFB4AB));
    expect(darkTheme.colorScheme.errorContainer, const Color(0xFF93000A));
    expect(darkTheme.colorScheme.surfaceContainerHigh, const Color(0xFF262C27));
    expect(darkTheme.colorScheme.onSurfaceVariant, const Color(0xFF9DA59C));
    expect(darkTheme.colorScheme.inverseSurface, const Color(0xFFDFE4DD));
    expect(darkTheme.colorScheme.onInverseSurface, const Color(0xFF2C322D));
    final darkOrlinColors = darkTheme.extension<OrlinColors>()!;
    expect(darkOrlinColors.warning, const Color(0xFFE7C77B));
    expect(darkOrlinColors.warningContainer, const Color(0xFF4A3F22));
    expect(lightTheme.textTheme.headlineMedium?.fontFamily, isNotNull);
  });

  test('component themes match the design system surface and state roles', () {
    final theme = OrlinTheme.dark;
    final colorScheme = theme.colorScheme;
    final selected = {WidgetState.selected};
    final unselected = <WidgetState>{};

    expect(theme.appBarTheme.backgroundColor, colorScheme.surface);
    expect(theme.appBarTheme.scrolledUnderElevation, 0);
    expect(theme.appBarTheme.surfaceTintColor, Colors.transparent);
    expect(theme.appBarTheme.centerTitle, isFalse);
    expect(colorScheme.outline, const Color(0xFF8A938A));
    expect(colorScheme.outlineVariant, const Color(0xFF404942));
    expect(theme.chipTheme.backgroundColor, Colors.transparent);
    expect(theme.chipTheme.selectedColor, colorScheme.secondaryContainer);
    expect(theme.chipTheme.side?.color, colorScheme.outline);
    expect(
      theme.chipTheme.secondaryLabelStyle?.color,
      colorScheme.onSecondaryContainer,
    );
    expect(
      theme.filledButtonTheme.style?.backgroundColor?.resolve(unselected),
      colorScheme.primary,
    );
    expect(
      theme.filledButtonTheme.style?.foregroundColor?.resolve(unselected),
      colorScheme.onPrimary,
    );
    expect(
      theme.segmentedButtonTheme.style?.backgroundColor?.resolve(unselected),
      Colors.transparent,
    );
    expect(
      theme.segmentedButtonTheme.style?.backgroundColor?.resolve(selected),
      colorScheme.secondaryContainer,
    );
    expect(
      theme.bottomSheetTheme.backgroundColor,
      colorScheme.surfaceContainerLow,
    );
    expect(
      theme.navigationBarTheme.labelTextStyle?.resolve(selected)?.color,
      colorScheme.onSecondaryContainer,
    );
    expect(
      theme.navigationBarTheme.labelTextStyle?.resolve(unselected)?.color,
      colorScheme.onSurfaceVariant,
    );
    expect(
      theme.navigationBarTheme.iconTheme?.resolve(selected)?.color,
      colorScheme.onSecondaryContainer,
    );
    expect(
      theme.navigationBarTheme.iconTheme?.resolve(unselected)?.color,
      colorScheme.onSurfaceVariant,
    );
    expect(
      theme.navigationBarTheme.indicatorColor,
      colorScheme.secondaryContainer,
    );
    expect(theme.navigationBarTheme.indicatorShape, isNull);
    expect(
      theme.navigationBarTheme.labelBehavior,
      NavigationDestinationLabelBehavior.alwaysShow,
    );
    expect(theme.navigationBarTheme.iconTheme?.resolve(selected)?.size, 24);
    expect(theme.navigationBarTheme.iconTheme?.resolve(unselected)?.size, 24);
    expect(theme.navigationBarTheme.iconTheme?.resolve(selected)?.weight, 400);
    expect(
      theme.navigationBarTheme.iconTheme?.resolve(unselected)?.weight,
      400,
    );
    expect(
      theme.navigationBarTheme.iconTheme?.resolve(selected)?.opticalSize,
      24,
    );
    expect(
      theme.navigationBarTheme.iconTheme?.resolve(unselected)?.opticalSize,
      24,
    );
    expect(theme.navigationBarTheme.backgroundColor, isNull);
    expect(theme.navigationRailTheme.backgroundColor, isNull);
    expect(theme.navigationRailTheme.minWidth, 80);
    expect(theme.navigationRailTheme.labelType, NavigationRailLabelType.all);
    expect(theme.navigationRailTheme.useIndicator, isTrue);
    expect(
      theme.navigationRailTheme.indicatorColor,
      colorScheme.secondaryContainer,
    );
    expect(theme.navigationRailTheme.indicatorShape, const StadiumBorder());
    expect(
      theme.navigationRailTheme.selectedIconTheme?.color,
      colorScheme.onSecondaryContainer,
    );
    expect(
      theme.navigationRailTheme.unselectedIconTheme?.color,
      colorScheme.onSurfaceVariant,
    );
    expect(theme.navigationRailTheme.selectedIconTheme?.size, 24);
    expect(theme.navigationRailTheme.unselectedIconTheme?.size, 24);
    expect(theme.navigationRailTheme.selectedIconTheme?.weight, 400);
    expect(theme.navigationRailTheme.unselectedIconTheme?.weight, 400);
    expect(theme.navigationRailTheme.selectedIconTheme?.opticalSize, 24);
    expect(theme.navigationRailTheme.unselectedIconTheme?.opticalSize, 24);
    expect(
      theme.navigationRailTheme.selectedLabelTextStyle?.color,
      colorScheme.onSecondaryContainer,
    );
    expect(
      theme.navigationRailTheme.unselectedLabelTextStyle?.color,
      colorScheme.onSurfaceVariant,
    );
    expect(theme.switchTheme.thumbColor, isNull);
    expect(theme.switchTheme.trackColor, isNull);
    expect(theme.switchTheme.trackOutlineColor, isNull);
    expect(theme.switchTheme.thumbIcon, isNull);
    expect(theme.snackBarTheme.behavior, SnackBarBehavior.floating);
    expect(theme.snackBarTheme.backgroundColor, colorScheme.inverseSurface);
    expect(
      theme.snackBarTheme.contentTextStyle?.color,
      colorScheme.onInverseSurface,
    );
    expect(theme.snackBarTheme.actionTextColor, colorScheme.inversePrimary);
    expect(theme.snackBarTheme.closeIconColor, colorScheme.onInverseSurface);
    expect(
      (theme.snackBarTheme.shape! as RoundedRectangleBorder).borderRadius,
      BorderRadius.circular(OrlinRadii.xs),
    );
    final tooltipDecoration = theme.tooltipTheme.decoration! as BoxDecoration;
    expect(tooltipDecoration.color, colorScheme.inverseSurface);
    expect(
      tooltipDecoration.borderRadius,
      BorderRadius.circular(OrlinRadii.xs),
    );
    expect(theme.tooltipTheme.textStyle?.color, colorScheme.onInverseSurface);
    expect(theme.tooltipTheme.textStyle?.fontSize, 12);
    expect(theme.tooltipTheme.constraints, const BoxConstraints(minHeight: 24));
    expect(
      theme.tooltipTheme.padding,
      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    );
    expect(theme.tooltipTheme.preferBelow, isTrue);
    expect(theme.tooltipTheme.verticalOffset, 8);
  });

  test('motion tokens follow DESIGN.md §motion', () {
    // Screens and the drawer: 300ms emphasizedDecelerate.
    expect(OrlinMotion.screen, const Duration(milliseconds: 300));
    expect(OrlinMotion.screenCurve, Easing.emphasizedDecelerate);
    // Bottom-sheet reveal: 250ms emphasizedDecelerate, applied through the
    // shared AnimationStyle every showModalBottomSheet uses.
    expect(OrlinMotion.sheet, const Duration(milliseconds: 250));
    expect(OrlinMotion.sheetCurve, Easing.emphasizedDecelerate);
    expect(OrlinMotion.sheetAnimation.duration, OrlinMotion.sheet);
    expect(OrlinMotion.sheetAnimation.curve, OrlinMotion.sheetCurve);
    // State changes and completion.
    expect(OrlinMotion.state, const Duration(milliseconds: 200));
    expect(OrlinMotion.complete, const Duration(milliseconds: 150));
    expect(OrlinMotion.curve, Easing.standard);
    // The two durations that used to be literals.
    expect(OrlinMotion.spin, const Duration(milliseconds: 1200));
    expect(OrlinMotion.snackbar, const Duration(seconds: 4));
  });

  test('filled input fields use the design system shape and indicators', () {
    final theme = OrlinTheme.dark;
    final colorScheme = theme.colorScheme;
    final inputTheme = theme.inputDecorationTheme;
    final border = inputTheme.border! as UnderlineInputBorder;
    final enabledBorder = inputTheme.enabledBorder! as UnderlineInputBorder;
    final disabledBorder = inputTheme.disabledBorder! as UnderlineInputBorder;
    final focusedBorder = inputTheme.focusedBorder! as UnderlineInputBorder;

    expect(inputTheme.filled, isTrue);
    expect(inputTheme.fillColor, colorScheme.surfaceContainerHighest);
    expect(border.borderRadius.topLeft, const Radius.circular(4));
    expect(border.borderRadius.bottomLeft, Radius.zero);
    // M3 filled text field: the resting active indicator is onSurfaceVariant.
    expect(border.borderSide.color, colorScheme.onSurfaceVariant);
    expect(enabledBorder.borderSide.color, colorScheme.onSurfaceVariant);
    expect(disabledBorder.borderSide.color, colorScheme.onSurfaceVariant);
    expect(focusedBorder.borderSide.color, colorScheme.primary);
    expect(focusedBorder.borderSide.width, 2);
  });

  test('brand roles use Roboto Flex and plain roles use Roboto (M3)', () {
    final textTheme = OrlinTheme.dark.textTheme;

    expect(textTheme.displayLarge?.fontFamily, contains('RobotoFlex'));
    expect(textTheme.headlineMedium?.fontFamily, contains('RobotoFlex'));
    expect(textTheme.titleLarge?.fontFamily, contains('RobotoFlex'));
    // M3 typeface references: display / headline / titleLarge are *brand*;
    // titleMedium / titleSmall are *plain* (Roboto, weight 500).
    expect(textTheme.titleMedium?.fontFamily, isNot(contains('RobotoFlex')));
    expect(textTheme.titleSmall?.fontFamily, isNot(contains('RobotoFlex')));
    expect(textTheme.titleMedium?.fontFamily, contains('Roboto'));
    expect(textTheme.titleMedium?.fontWeight, FontWeight.w500);
    expect(textTheme.titleSmall?.fontWeight, FontWeight.w500);
    expect(textTheme.bodyMedium?.fontFamily, contains('Roboto'));
    expect(textTheme.labelLarge?.fontFamily, contains('Roboto'));
  });

  test('headline and title roles match the design system scale', () {
    final textTheme = OrlinTheme.dark.textTheme;

    expect(textTheme.headlineMedium?.fontSize, 28);
    expect(textTheme.headlineMedium?.fontWeight, FontWeight.w400);
    expect(textTheme.headlineMedium?.fontVariations, [
      const FontVariation.weight(400),
    ]);

    expect(textTheme.titleLarge?.fontSize, 22);
    expect(textTheme.titleLarge?.fontWeight, FontWeight.w400);
    expect(textTheme.titleLarge?.fontVariations, [
      const FontVariation.weight(400),
    ]);
  });

  test('light scheme key text roles pass WCAG AA contrast', () {
    final colorScheme = OrlinTheme.light.colorScheme;

    expect(
      _contrastRatio(colorScheme.onSurface, colorScheme.surface),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(colorScheme.onSurfaceVariant, colorScheme.surface),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(colorScheme.error, colorScheme.surface),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(colorScheme.onPrimary, colorScheme.primary),
      greaterThanOrEqualTo(4.5),
    );
  });
}

double _contrastRatio(Color foreground, Color background) {
  final foregroundLuminance = foreground.computeLuminance();
  final backgroundLuminance = background.computeLuminance();
  final lighter = foregroundLuminance > backgroundLuminance
      ? foregroundLuminance
      : backgroundLuminance;
  final darker = foregroundLuminance > backgroundLuminance
      ? backgroundLuminance
      : foregroundLuminance;
  return (lighter + 0.05) / (darker + 0.05);
}
