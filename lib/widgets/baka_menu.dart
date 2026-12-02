import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../ui/adaptive/adaptive_layout.dart';
import '../ui/adaptive/adaptive_sheet.dart';

class BakaMenuItem<T> {
  const BakaMenuItem(
    this.value,
    this.label, {
    this.icon,
    this.iconWidget,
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

  /// Custom vector artwork; takes precedence over [icon].
  final Widget? iconWidget;
  final String? summary;
  final bool enabled, destructive;

  Widget? buildIcon(BuildContext context, {double? size}) {
    if (iconWidget == null && icon == null) return null;
    return IconTheme.merge(
      data: IconThemeData(
        size: size,
        color: destructive ? Theme.of(context).colorScheme.error : null,
      ),
      child: iconWidget ?? Icon(icon),
    );
  }
}

/// Shared window-level menu, including routes without a MiuixScaffold.
class BakaMenu<T> extends StatefulWidget {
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
  State<BakaMenu<T>> createState() => _BakaMenuState<T>();
}

class _BakaMenuState<T> extends State<BakaMenu<T>> {
  LocalHistoryEntry? _entry;
  ModalRoute<dynamic>? _route;
  int _menuGeneration = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!TickerMode.valuesOf(context).enabled ||
        (_route != null && !identical(route, _route))) {
      _closeMenu();
    }
    _route = route;
  }

  void _notifyBackState() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _route?.isCurrent != true ||
          !TickerMode.valuesOf(context).enabled) {
        return;
      }
      // Root-overlay dropdowns have no route PopScope. Refresh the enclosing
      // NavigatorPopHandler when their source route gains/loses local history.
      NavigationNotification(
        canHandlePop:
            _route!.canPop ||
            _route!.popDisposition == RoutePopDisposition.doNotPop,
      ).dispatch(context);
    });
  }

  void _closeMenu() {
    final entry = _entry;
    _entry = null;
    entry?.remove();
    if (entry != null) {
      _menuGeneration++;
      _notifyBackState();
    }
  }

  void _expandedChanged(bool expanded) {
    if (expanded && _entry == null) {
      final route = ModalRoute.of(context);
      if (route == null) return;
      late final LocalHistoryEntry entry;
      entry = LocalHistoryEntry(
        onRemove: () {
          if (!identical(_entry, entry)) return;
          _entry = null;
          // Window dropdowns live above the route in the root Overlay. Recreate
          // their anchor to dispose that overlay when route history handles back.
          if (mounted) setState(() => _menuGeneration++);
          _notifyBackState();
        },
      );
      _entry = entry;
      route.addLocalHistoryEntry(entry);
      _notifyBackState();
    } else if (!expanded && _entry != null) {
      final entry = _entry;
      _entry = null;
      entry!.remove();
      _notifyBackState();
    }
  }

  @override
  void dispose() {
    final entry = _entry;
    _entry = null;
    entry?.remove();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: widget.tooltip,
    child: MiuixWindowIconDropdownMenu(
      enabled:
          widget.enabled &&
          widget.onSelected != null &&
          widget.items.isNotEmpty,
      maxHeight: (AdaptiveLayout.of(context).visibleHeight - 16).clamp(
        0.0,
        MediaQuery.sizeOf(context).height * .65,
      ),
      backgroundColor: Colors.transparent,
      key: ValueKey(_menuGeneration),
      onExpandedChange: _expandedChanged,
      entry: MiuixDropdownEntry(
        items: [
          for (final item in widget.items)
            MiuixDropdownItem(
              text: item.label,
              summary: item.summary,
              selected:
                  widget.selected != null && widget.selected == item.value,
              enabled: item.enabled,
              icon: item.buildIcon(context, size: 20),
              onClick: () => widget.onSelected?.call(item.value),
            ),
        ],
      ),
      child: widget.child ?? const Icon(Icons.more_vert_rounded),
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
}) => showAdaptiveSheet<T>(
  context,
  backgroundColor: MiuixTheme.of(context).colors.surface,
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
    // The player's Material theme is always dark. Establish the sheet's text
    // and icon defaults inside the matching app Theme as well as its surface.
    child: Material(
      type: MaterialType.transparency,
      child: AdaptiveSheetBody(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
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
            if (quickActions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                child: Row(
                  children: [
                    for (final item in quickActions)
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: item.enabled
                              ? () => Navigator.pop(sheetContext, item.value)
                              : null,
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
                                  child:
                                      item.buildIcon(context, size: 26) ??
                                      const SizedBox.square(dimension: 26),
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
                  startAction: item.icon == null && item.iconWidget == null
                      ? null
                      : Padding(
                          padding: const EdgeInsets.only(right: 16),
                          child: item.buildIcon(context),
                        ),
                  endActions: [
                    if (selected == item.value) const Icon(Icons.check_rounded),
                  ],
                  onClick: () => Navigator.pop(sheetContext, item.value),
                ),
              ),
          ],
        ),
      ),
    ),
  ),
);
