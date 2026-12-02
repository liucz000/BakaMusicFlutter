import 'package:flutter/material.dart';

import '../l10n/strings.dart';

/// Selection actions share the page surface rather than introducing a card.
class SelectionToolbar extends StatelessWidget {
  const SelectionToolbar({
    super.key,
    required this.title,
    required this.allSelected,
    required this.onSelectAll,
    required this.onDone,
    this.onRemove,
    this.removeLabel,
    this.removeKey,
    this.selectAllHint,
    this.foregroundColor,
    this.actionColor,
    this.destructiveColor,
    this.busy = false,
    this.sorting = false,
  });

  final String title;
  final bool allSelected, busy, sorting;
  final VoidCallback? onSelectAll, onDone, onRemove;
  final String? removeLabel, selectAllHint;
  final Key? removeKey;
  final Color? foregroundColor, actionColor, destructiveColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = foregroundColor ?? colors.onSurface;
    final accent = actionColor ?? colors.primary;
    final titleText = Text(
      title,
      style: TextStyle(
        color: foreground,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
    );
    final titleWidget = sorting
        ? titleText
        : Tooltip(
            message: tr('左滑起点，再左滑终点，选中整段'),
            child: Semantics(hint: tr('左滑起点，再左滑终点，选中整段'), child: titleText),
          );
    final actions = <Widget>[
      if (sorting)
        _TextAction(
          label: tr('取消'),
          color: accent,
          onPressed: busy ? null : onSelectAll,
        )
      else
        Semantics(
          checked: allSelected,
          child: Tooltip(
            message: allSelected ? tr('取消全选') : selectAllHint ?? tr('全选'),
            child: IconButton(
              onPressed: busy ? null : onSelectAll,
              style: IconButton.styleFrom(
                foregroundColor: accent,
                disabledForegroundColor: accent.withValues(alpha: .3),
                backgroundColor: Colors.transparent,
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.all(10),
              ),
              icon: const Icon(Icons.select_all_rounded, size: 21),
            ),
          ),
        ),
      if (removeLabel != null)
        Tooltip(
          message: removeLabel!,
          child: IconButton(
            key: removeKey,
            onPressed: busy ? null : onRemove,
            style: IconButton.styleFrom(
              foregroundColor: destructiveColor ?? colors.error,
              disabledForegroundColor: foreground.withValues(alpha: .3),
              backgroundColor: Colors.transparent,
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.all(10),
            ),
            icon: const Icon(Icons.delete_outline_rounded, size: 21),
          ),
        ),
      _TextAction(
        label: tr('完成'),
        color: accent,
        onPressed: busy ? null : onDone,
      ),
      if (busy)
        SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: accent),
        ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        // Large text wraps the controls naturally, retaining full touch targets.
        if (constraints.maxWidth < 300 * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              titleWidget,
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: titleWidget),
            ...actions,
          ],
        );
      },
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({required this.label, required this.color, this.onPressed});
  final String label;
  final Color color;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        disabledForegroundColor: color.withValues(alpha: .3),
        backgroundColor: Colors.transparent,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        textStyle: Theme.of(context).textTheme.labelLarge
            ?.copyWith(fontSize: 14, fontWeight: FontWeight.w500),
        elevation: 0,
        side: BorderSide.none,
      ),
      child: Text(label),
    );
  }
}
