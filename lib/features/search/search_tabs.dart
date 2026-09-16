import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

/// Controlled search selectors; selection follows stable IDs.
class SearchTabs extends StatelessWidget {
  const SearchTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.controller,
    this.secondary = false,
    this.scrollable = false,
  });

  final Map<String, String> labels;
  final String selected;
  final ValueChanged<String> onSelected;
  final ScrollController? controller;
  final bool secondary;
  final bool scrollable;

  Widget _button(BuildContext context, MapEntry<String, String> entry) {
    final theme = MiuixTheme.of(context);
    final active = entry.key == selected;
    final foreground = active
        ? theme.colors.primary
        : theme.colors.onSurfaceVariantSummary;
    final background = active
        ? theme.colors.primary.withValues(alpha: .10)
        : Colors.transparent;

    return Semantics(
      selected: active,
      child: TextButton(
        key: ValueKey('search-tab-${entry.key}'),
        onPressed: () => onSelected(entry.key),
        style: TextButton.styleFrom(
          foregroundColor: foreground,
          backgroundColor: background,
          minimumSize: Size(secondary || scrollable ? 64 : 0, 48),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.symmetric(
            horizontal: secondary || scrollable ? 12 : 4,
            vertical: 6,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: theme.textStyles.subtitle.copyWith(
            fontSize: secondary ? 12 : 13,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            letterSpacing: 0,
          ),
        ),
        child: Text(entry.value, textAlign: TextAlign.center, maxLines: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(18, secondary ? 0 : 4, 18, 4),
      child: SizedBox(
        width: double.infinity,
        child:
            secondary ||
                scrollable ||
                MediaQuery.textScalerOf(context).scale(1) > 1.3
            ? SingleChildScrollView(
                controller: controller,
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final entry in labels.entries) ...[
                      if (entry.key != labels.keys.first)
                        const SizedBox(width: 4),
                      _button(context, entry),
                    ],
                  ],
                ),
              )
            : Row(
                children: [
                  for (final entry in labels.entries) ...[
                    if (entry.key != labels.keys.first)
                      const SizedBox(width: 6),
                    Expanded(child: _button(context, entry)),
                  ],
                ],
              ),
      ),
    );
  }
}
