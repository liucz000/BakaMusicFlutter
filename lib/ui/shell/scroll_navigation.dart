import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
import '../../widgets/glass_dock.dart';
import '../appearance.dart';

class ScrollNavigationController extends ValueNotifier<bool> {
  ScrollNavigationController() : super(true);

  double _distance = 0;

  void reveal() {
    _distance = 0;
    value = true;
  }

  bool onNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical || notification.depth != 0) {
      return false;
    }
    if (notification is ScrollStartNotification) _distance = 0;
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0 &&
        notification.metrics.pixels <= notification.metrics.minScrollExtent) {
      reveal();
      return false;
    }
    if (notification is! ScrollUpdateNotification ||
        notification.dragDetails == null) {
      return false;
    }
    if (notification.metrics.pixels <= notification.metrics.minScrollExtent) {
      reveal();
      return false;
    }
    final delta = notification.scrollDelta ?? 0;
    if (delta == 0) return false;
    if (_distance.sign != delta.sign) _distance = 0;
    _distance += delta;
    if (_distance >= 28) value = false;
    if (_distance <= -16) value = true;
    return false;
  }
}

class ScrollNavigationDock extends StatefulWidget {
  const ScrollNavigationDock({
    super.key,
    required this.controller,
    required this.navigation,
    required this.player,
    required this.icon,
    required this.label,
    required this.hasPlayer,
  });

  final ScrollNavigationController controller;
  final Widget navigation;
  final Widget player;
  final IconData icon;
  final String label;
  final bool hasPlayer;

  @override
  State<ScrollNavigationDock> createState() => _ScrollNavigationDockState();
}

class _ScrollNavigationDockState extends State<ScrollNavigationDock> {
  bool _autoCollapse = AppearanceSettings.instance.value.autoCollapseNavigation;

  @override
  void initState() {
    super.initState();
    AppearanceSettings.instance.addListener(_appearanceChanged);
  }

  void _appearanceChanged() {
    final enabled = AppearanceSettings.instance.value.autoCollapseNavigation;
    if (enabled == _autoCollapse) return;
    setState(() => _autoCollapse = enabled);
    widget.controller.reveal();
  }

  @override
  void dispose() {
    AppearanceSettings.instance.removeListener(_appearanceChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(ScrollNavigationDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hasPlayer != oldWidget.hasPlayer) widget.controller.reveal();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: widget.controller,
    builder: (context, expanded, child) {
      final visible = expanded || !widget.hasPlayer || !_autoCollapse;
      return TweenAnimationBuilder<double>(
        tween: Tween(end: visible ? 0 : 1),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : Duration(milliseconds: visible ? 380 : 340),
        curve: Curves.easeOutCubic,
        builder: (context, progress, child) {
          final contraction = (progress / .65).clamp(0.0, 1.0);
          return DockCollapseScope(
            progress: progress,
            child: LayoutBuilder(
              builder: (context, constraints) => ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: 64,
                  minWidth: constraints.maxWidth,
                ),
                child: Stack(
                  alignment: Alignment.bottomLeft,
                  children: [
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: EdgeInsets.only(left: 72 * progress),
                          child: widget.player,
                        ),
                        SizedBox(height: 64 * (1 - progress)),
                      ],
                    ),
                    Positioned(
                      left: 0,
                      bottom: 0,
                      width:
                          constraints.maxWidth -
                          (constraints.maxWidth - 64) * contraction,
                      height: 64,
                      child: ClipRRect(
                        key: const ValueKey('navigation-collapse-surface'),
                        borderRadius: BorderRadius.circular(32),
                        // GlassNavigationBar clips its own backdrop. Its
                        // spring-scaled indicator must paint beyond the dock;
                        // only the fixed-width fallback needs this outer clip.
                        clipBehavior: widget.navigation is GlassNavigationBar
                            ? Clip.none
                            : Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (widget.navigation is GlassNavigationBar)
                              IgnorePointer(
                                ignoring: progress > 0,
                                child: ExcludeSemantics(
                                  excluding: progress > 0,
                                  child: _morphingNavigation(
                                    contraction,
                                    constraints.maxWidth,
                                  ),
                                ),
                              )
                            else
                              OverflowBox(
                                alignment: Alignment.centerLeft,
                                minWidth: constraints.maxWidth,
                                maxWidth: constraints.maxWidth,
                                child: IgnorePointer(
                                  ignoring: !visible,
                                  child: ExcludeSemantics(
                                    excluding: !visible,
                                    child: Opacity(
                                      opacity: 1 - progress,
                                      child: widget.navigation,
                                    ),
                                  ),
                                ),
                              ),
                            if (progress > 0)
                              IgnorePointer(
                                ignoring: progress == 0,
                                child: ExcludeSemantics(
                                  excluding: progress == 0,
                                  child: Opacity(
                                    opacity: progress,
                                    child:
                                        widget.navigation is GlassNavigationBar
                                        ? Align(
                                            alignment: Alignment.centerLeft,
                                            child: SizedBox.square(
                                              dimension: 64,
                                              child: IconButton(
                                                key: const ValueKey(
                                                  'collapsed-navigation',
                                                ),
                                                tooltip:
                                                    '${tr(widget.label)} · ${tr('导航')}',
                                                onPressed:
                                                    widget.controller.reveal,
                                                icon: const SizedBox.shrink(),
                                              ),
                                            ),
                                          )
                                        : GlassDockSurface(
                                            child: Align(
                                              alignment: Alignment.centerLeft,
                                              child: SizedBox.square(
                                                dimension: 64,
                                                child: IconButton(
                                                  key: const ValueKey(
                                                    'collapsed-navigation',
                                                  ),
                                                  tooltip:
                                                      '${tr(widget.label)} · ${tr('导航')}',
                                                  onPressed:
                                                      widget.controller.reveal,
                                                  icon: Icon(
                                                    widget.icon,
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .primary,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );

  Widget _morphingNavigation(double progress, double width) {
    final navigation = widget.navigation as GlassNavigationBar;
    return GlassNavigationBar(
      key: navigation.key,
      index: navigation.index,
      onSelected: navigation.onSelected,
      itemLabels: navigation.itemLabels,
      itemIcons: navigation.itemIcons,
      itemKeyPrefix: navigation.itemKeyPrefix,
      collapseProgress: progress,
      expandedWidth: width,
    );
  }
}

class DockCollapseScope extends InheritedWidget {
  const DockCollapseScope({
    super.key,
    required this.progress,
    required super.child,
  });

  final double progress;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<DockCollapseScope>()
          ?.progress ??
      0;

  @override
  bool updateShouldNotify(DockCollapseScope oldWidget) =>
      progress != oldWidget.progress;
}
