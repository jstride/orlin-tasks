import 'package:material_ui/material_ui.dart';
import 'package:material_color_utilities/hct/hct.dart';
import 'package:orlin_tasks/features/tasks/domain/task_collection.dart';

const List<String> taskCollectionPaletteKeys = [
  'green',
  'teal',
  'blue',
  'violet',
  'purple',
  'pink',
  'red',
  'orange',
  'amber',
];

class TaskCollectionTileColors {
  const TaskCollectionTileColors({
    required this.container,
    required this.accent,
    required this.onContainer,
  });

  final Color container;
  final Color accent;
  final Color onContainer;
}

TaskCollectionTileColors tileColorsForCollection({
  required ColorScheme colorScheme,
  required TaskCollection collection,
  required int fallbackIndex,
  required bool muteToTheme,
}) {
  if (!muteToTheme) {
    final rawColor = _colorFromHex(collection.calendarColorHex);
    if (rawColor != null) {
      return tileColorsForStoredColor(
        colorScheme: colorScheme,
        color: rawColor,
        muteToTheme: false,
      );
    }
  }

  return tileColorsForSelection(
    colorScheme: colorScheme,
    selection:
        collection.colorSelection ??
        _selectionFromCalendarColor(collection.calendarColorHex) ??
        TaskCollectionPaletteColor(
          taskCollectionPaletteKeys[fallbackIndex %
              taskCollectionPaletteKeys.length],
        ),
    muteToTheme: muteToTheme,
  );
}

TaskCollectionTileColors tileColorsForSelection({
  required ColorScheme colorScheme,
  required TaskCollectionColorSelection selection,
  bool muteToTheme = true,
}) {
  final hue = switch (selection) {
    TaskCollectionPaletteColor(:final paletteKey) =>
      _paletteHue(paletteKey) ?? _paletteHue(taskCollectionPaletteKeys.first)!,
    TaskCollectionCustomColor(:final hue) => hue,
  };

  return tileColorsForHue(
    colorScheme: colorScheme,
    hue: hue,
    muteToTheme: muteToTheme,
  );
}

TaskCollectionTileColors tileColorsForHue({
  required ColorScheme colorScheme,
  required double hue,
  double requestedChroma = 48,
  bool muteToTheme = true,
}) {
  return _tileColorsForHct(
    colorScheme: colorScheme,
    hue: hue,
    chroma: requestedChroma,
    muteToTheme: muteToTheme,
  );
}

TaskCollectionTileColors tileColorsForStoredColor({
  required ColorScheme colorScheme,
  required Color color,
  required bool muteToTheme,
}) {
  final hct = Hct.fromInt(color.toARGB32());
  return _tileColorsForHct(
    colorScheme: colorScheme,
    hue: hct.hue,
    chroma: hct.chroma,
    muteToTheme: muteToTheme,
  );
}

TaskCollectionTileColors _tileColorsForHct({
  required ColorScheme colorScheme,
  required double hue,
  required double chroma,
  required bool muteToTheme,
}) {
  final isDark = colorScheme.brightness == Brightness.dark;
  final containerTone = isDark ? 30.0 : 90.0;
  final accentTone = isDark ? 80.0 : 40.0;
  final onContainerTone = isDark ? 90.0 : 10.0;
  final containerChroma = muteToTheme
      ? chroma.clamp(0, 16).toDouble()
      : chroma.clamp(0, 48).toDouble();
  final accentChroma = muteToTheme
      ? chroma.clamp(0, 36).toDouble()
      : chroma.clamp(0, 72).toDouble();

  return TaskCollectionTileColors(
    container: _hctColor(hue, containerChroma, containerTone),
    accent: _hctColor(hue, accentChroma, accentTone),
    onContainer: _hctColor(hue, accentChroma, onContainerTone),
  );
}

String calendarColorHexForSelection({
  required ColorScheme colorScheme,
  required TaskCollectionColorSelection selection,
}) {
  return _hexFromColor(
    tileColorsForSelection(
      colorScheme: colorScheme,
      selection: selection,
    ).accent,
  );
}

String taskCollectionColorName(TaskCollectionColorSelection selection) {
  return switch (selection) {
    TaskCollectionPaletteColor(:final paletteKey) => paletteKey,
    TaskCollectionCustomColor() => 'custom',
  };
}

TaskCollectionColorSelection selectionForCalendarColor(String? hex) {
  return _selectionFromCalendarColor(hex) ??
      const TaskCollectionPaletteColor('green');
}

Color _hctColor(double hue, double chroma, double tone) {
  final argb = Hct.from(hue, chroma, tone).toInt();
  return Color(argb);
}

double? _paletteHue(String key) {
  return switch (key) {
    'red' => 25,
    'orange' => 45,
    'amber' => 75,
    'green' => 145,
    'teal' => 180,
    'blue' => 255,
    'violet' => 295,
    'purple' => 320,
    'pink' => 345,
    _ => null,
  };
}

TaskCollectionColorSelection? _selectionFromCalendarColor(String? hex) {
  final color = _colorFromHex(hex);
  if (color == null) {
    return null;
  }
  final hct = Hct.fromInt(color.toARGB32());
  return TaskCollectionCustomColor(hct.hue);
}

Color? _colorFromHex(String? value) {
  if (value == null) {
    return null;
  }
  final match = RegExp(r'^#?([0-9a-fA-F]{6})(?:[0-9a-fA-F]{2})?$')
      .firstMatch(value.trim());
  if (match == null) {
    return null;
  }
  return Color(int.parse('FF${match.group(1)}', radix: 16));
}

String _hexFromColor(Color color) {
  final argb = color.toARGB32();
  final rgb = argb & 0x00ffffff;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
