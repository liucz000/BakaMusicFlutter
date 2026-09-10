import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

class BakaMenuItem<T> {
  const BakaMenuItem(
    this.value,
    this.label, {
    this.icon,
    this.summary,
    this.enabled = true,
    this.destructive = false,
    this.copyValue,
  });
  final T value;

  /// Secondary copy action; also used for long press / desktop right click.
  final T? copyValue;
  final String label;
  final IconData? icon;
  final String? summary;
  final bool enabled, destructive;
}

/// Shared window-level menu, including routes without a MiuixScaffold.
class BakaMenu<T> extends StatelessWidget {
  const BakaMenu({
    super.key,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    this.selected,
    this.enabled = true,
    this.child,
  });
  final String tooltip;
  final List<BakaMenuItem<T>> items;
  final ValueChanged<T>? onSelected;
  final T? selected;
  final bool enabled;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: MiuixWindowIconDropdownMenu(
      enabled: enabled && onSelected != null && items.isNotEmpty,
      maxHeight: MediaQuery.sizeOf(context).height * .65,
      backgroundColor: Colors.transparent,
      entry: MiuixDropdownEntry(
        items: [
          for (final item in items)
            MiuixDropdownItem(
              text: item.label,
              summary: item.summary,
              selected: selected != null && selected == item.value,
              enabled: item.enabled,
              icon: item.icon == null
                  ? null
                  : Icon(
                      item.icon,
                      size: 20,
                      color: item.destructive
                          ? Theme.of(context).colorScheme.error
                          : null,
                    ),
              onClick: () => onSelected?.call(item.value),
            ),
        ],
      ),
      child: child ?? const Icon(Icons.more_vert_rounded),
    ),
  );
}

/// Long action/playlist choices share the same typography and selection rows.
Future<T?> showBakaChoices<T>(
  BuildContext context, {
  required String title,
  required List<BakaMenuItem<T>> items,
  T? selected,
  Widget? header,
  List<BakaMenuItem<T>> quickActions = const [],
}) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  backgroundColor: MiuixTheme.of(context).colors.surface,
  constraints: const BoxConstraints(maxWidth: 560),
  shape: const RoundedSuperellipseBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  clipBehavior: Clip.antiAlias,
  builder: (sheetContext) => Theme(
    data: ThemeData(
      brightness: MiuixTheme.of(context).brightness,
      colorScheme: ColorScheme.fromSeed(
        seedColor: MiuixTheme.of(context).colors.primary,
        brightness: MiuixTheme.of(context).brightness,
        surface: MiuixTheme.of(context).colors.surface,
        onSurface: MiuixTheme.of(context).colors.onSurface,
      ),
    ),
    child: SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * .7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Center(
              child: Container(
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: MiuixTheme.of(context).colors.onSurfaceVariantSummary
                      .withValues(alpha: .25),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            if (header != null)
              header
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  if (quickActions.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                      child: Row(
                        children: [
                          for (final item in quickActions)
                            Expanded(
                              child: Column(
                                children: [
                                  Tooltip(
                                    message: item.label,
                                    child: MiuixIconButton(
                                      onPressed: item.enabled
                                          ? () => Navigator.pop(
                                              sheetContext,
                                              item.value,
                                            )
                                          : null,
                                      child: Icon(item.icon, size: 26),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    item.label,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  for (final item in items)
                    GestureDetector(
                      onLongPress: item.copyValue == null || !item.enabled
                          ? null
                          : () => Navigator.pop(sheetContext, item.copyValue),
                      onSecondaryTap: item.copyValue == null || !item.enabled
                          ? null
                          : () => Navigator.pop(sheetContext, item.copyValue),
                      child: MiuixBasicComponent(
                        title: item.label,
                        summary: item.summary,
                        enabled: item.enabled,
                        startAction: item.icon == null
                            ? null
                            : Padding(
                                padding: const EdgeInsets.only(right: 16),
                                child: Icon(
                                  item.icon,
                                  color: item.destructive
                                      ? Theme.of(context).colorScheme.error
                                      : null,
                                ),
                              ),
                        endActions: [
                          if (selected == item.value)
                            const Icon(Icons.check_rounded),
                        ],
                        onClick: () => Navigator.pop(sheetContext, item.value),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);
