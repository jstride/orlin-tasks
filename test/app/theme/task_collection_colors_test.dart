import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/theme/task_collection_colors.dart';

void main() {
  test('custom hue mapping keeps accent readable on container', () {
    for (final brightness in Brightness.values) {
      final colorScheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF9BD6A7),
        brightness: brightness,
      );

      for (var hue = 0; hue <= 360; hue += 1) {
        final colors = tileColorsForHue(
          colorScheme: colorScheme,
          hue: hue.toDouble(),
        );

        expect(
          _contrastRatio(colors.accent, colors.container),
          greaterThanOrEqualTo(3),
          reason: 'brightness=$brightness hue=$hue',
        );
      }
    }
  });

  test('raw stored colour mapping keeps accent readable on container', () {
    for (final brightness in Brightness.values) {
      final colorScheme = ColorScheme.fromSeed(
        seedColor: const Color(0xFF9BD6A7),
        brightness: brightness,
      );

      for (var hue = 0; hue <= 360; hue += 1) {
        final colors = tileColorsForHue(
          colorScheme: colorScheme,
          hue: hue.toDouble(),
          requestedChroma: 84,
          muteToTheme: false,
        );

        expect(
          _contrastRatio(colors.accent, colors.container),
          greaterThanOrEqualTo(3),
          reason: 'brightness=$brightness hue=$hue',
        );
      }

      for (final color in [
        const Color(0xFFE8102E),
        const Color(0xFFFFFF00),
        Colors.white,
        const Color(0xFFF9F9F9),
        Colors.black,
        const Color(0xFF080808),
      ]) {
        final colors = tileColorsForStoredColor(
          colorScheme: colorScheme,
          color: color,
          muteToTheme: false,
        );

        expect(
          _contrastRatio(colors.accent, colors.container),
          greaterThanOrEqualTo(3),
          reason: 'brightness=$brightness color=$color',
        );
      }
    }
  });
}

double _contrastRatio(Color a, Color b) {
  final aLuminance = a.computeLuminance();
  final bLuminance = b.computeLuminance();
  final lighter = aLuminance > bLuminance ? aLuminance : bLuminance;
  final darker = aLuminance > bLuminance ? bLuminance : aLuminance;
  return (lighter + 0.05) / (darker + 0.05);
}
