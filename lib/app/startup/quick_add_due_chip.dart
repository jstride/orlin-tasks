import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// The preview of a due date read from quick-add text (DESIGN.md §quick add).
///
/// Pressing the chip, or its ×, drops the reading so the text stays the title.
/// Both do the same thing so the control is reachable by keyboard.
class QuickAddDueChip extends StatelessWidget {
  const QuickAddDueChip({
    required this.label,
    required this.onDismissed,
    super.key,
  });

  final String label;
  final VoidCallback onDismissed;

  static const dismissTooltip = 'Keep as text, don’t set a due date';

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textStyle = Theme.of(context).textTheme.labelLarge
        ?.copyWith(color: colorScheme.onSecondaryContainer);
    // A polite live region: screen readers hear how the text was read as soon
    // as it changes, without the focus leaving the field.
    return Semantics(
      liveRegion: true,
      child: InputChip(
        label: Text(
          label,
          style: textStyle,
          semanticsLabel: 'Due $label',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        backgroundColor: colorScheme.secondaryContainer,
        side: BorderSide.none,
        deleteIcon: Icon(
          Symbols.close,
          size: 18,
          color: colorScheme.onSecondaryContainer,
        ),
        deleteButtonTooltipMessage: dismissTooltip,
        tooltip: dismissTooltip,
        onPressed: onDismissed,
        onDeleted: onDismissed,
      ),
    );
  }
}
