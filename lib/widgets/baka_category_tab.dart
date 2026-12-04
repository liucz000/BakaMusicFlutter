import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

/// A browsing category with no surface between its label and the wallpaper.
class BakaCategoryTab extends StatelessWidget {
  const BakaCategoryTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.icon,
  });

  final Widget label;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final foreground = selected ? theme.colors.primary : theme.colors.onSurface;
    return Material(
      type: MaterialType.transparency,
      child: MergeSemantics(
        child: Semantics(
          selected: selected,
          child: TextButton(
            onPressed: onSelected == null ? null : () => onSelected!(!selected),
            style: TextButton.styleFrom(
              foregroundColor: foreground,
              backgroundColor: Colors.transparent,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              textStyle: theme.textStyles.subtitle.copyWith(
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null) ...[icon!, const SizedBox(width: 6)],
                      label,
                    ],
                  ),
                ),
                if (selected)
                  ExcludeSemantics(
                    child: Container(
                      width: 18,
                      height: 3,
                      decoration: BoxDecoration(
                        color: onSelected == null
                            ? Theme.of(context).disabledColor
                            : foreground,
                        borderRadius: BorderRadius.circular(2),
                      ),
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

/// Compact filters retain a light selection tint, never an opaque chip canvas.
class BakaFilterChip extends StatelessWidget {
  const BakaFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final Widget label;
  final bool selected;
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) => BakaFilterChipTheme(
    child: ChoiceChip(
      label: label,
      selected: selected,
      onSelected: onSelected,
      materialTapTargetSize: MaterialTapTargetSize.padded,
    ),
  );
}

/// Opts an existing filter group into the same transparent chip presentation.
class BakaFilterChipTheme extends StatelessWidget {
  const BakaFilterChipTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final material = Theme.of(context);
    final colors = MiuixTheme.of(context).colors;
    final highContrast = MediaQuery.highContrastOf(context);
    return Theme(
      data: material.copyWith(
        canvasColor: Colors.transparent,
        chipTheme: material.chipTheme.copyWith(
          color: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return Colors.transparent;
            }
            if (states.contains(WidgetState.selected)) {
              return highContrast
                  ? material.colorScheme.primaryContainer
                  : colors.primary.withValues(alpha: .12);
            }
            return highContrast ? colors.surface : Colors.transparent;
          }),
          labelStyle: TextStyle(color: colors.onSurface),
          secondaryLabelStyle: TextStyle(
            color: highContrast
                ? material.colorScheme.onPrimaryContainer
                : colors.onSurface,
            fontWeight: FontWeight.w700,
          ),
          checkmarkColor: highContrast
              ? material.colorScheme.onPrimaryContainer
              : colors.primary,
          side: BorderSide(
            color: highContrast
                ? material.colorScheme.outline
                : colors.onSurface.withValues(alpha: .18),
          ),
          shape: const StadiumBorder(),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          pressElevation: 0,
          showCheckmark: true,
        ),
      ),
      child: child,
    );
  }
}
