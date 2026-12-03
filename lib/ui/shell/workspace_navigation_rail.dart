import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../adaptive/adaptive_display.dart';
import '../adaptive/adaptive_layout.dart';
import '../wallpaper/theme_wallpaper.dart';

/// Shared pinned navigation for online and local workspaces.
class WorkspaceNavigationRail extends StatelessWidget {
  const WorkspaceNavigationRail({
    super.key,
    required this.layout,
    required this.state,
    required this.index,
    required this.labels,
    required this.icons,
    required this.onSelected,
    this.railKey = const ValueKey('app-navigation-rail'),
    this.itemKeyPrefix = 'navigation-rail-',
  }) : assert(labels.length == icons.length);

  final AdaptiveLayout layout;
  final MiuixNavigationRailState state;
  final int index;
  final List<String> labels;
  final List<IconData> icons;
  final ValueChanged<int> onSelected;
  final Key railKey;
  final String itemKeyPrefix;

  @override
  Widget build(BuildContext context) {
    final wallpaper = WallpaperScope.activeOf(context);
    final car = AppDisplayScope.carOf(context);
    return SafeArea(
      bottom: false,
      left: false,
      right: false,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final expandable =
              layout.navigation == AppNavigationLayout.expandedRail;
          final colors = MiuixTheme.of(context).colors;
          final indicator = WallpaperScope.surface(
            context,
            colors.surfaceContainerHigh,
          );
          // The pinned rail owns its outer padding and optional toggle/header
          // gap. Fill the remaining viewport, but allow large labels to scroll
          // at their natural height rather than squeezing four fixed slots.
          const toggleHeight =
              MiuixNavigationRailDefaults.iconSize +
              MiuixNavigationRailDefaults.expandedItemContentHorizontalPadding *
                  2;
          final contentHeight = math.max(
            0.0,
            bounds.maxHeight -
                MiuixNavigationRailDefaults.verticalPadding * 2 -
                (expandable
                    ? toggleHeight + MiuixNavigationRailDefaults.headerSpacing
                    : 0),
          );
          return MiuixNavigationRail(
            key: railKey,
            colors: MiuixNavigationRailColors(
              // Share the shell wallpaper without an opaque full-height slab.
              background: wallpaper ? Colors.transparent : colors.surface,
              content: colors.onSurfaceContainer,
              indicator: indicator,
              divider: colors.dividerLine,
            ),
            state: expandable ? state : null,
            defaultWindowInsetsPadding: false,
            showDivider: false,
            iconSize: car ? 28 : 24,
            itemVerticalPadding: car ? 14 : (layout.compactHeight ? 4 : 12),
            expandedItemVerticalPadding: car
                ? 24
                : MiuixNavigationRailDefaults
                      .expandedItemContentVerticalPadding,
            labelFontSize: car ? 16 : MiuixNavigationRailDefaults.labelFontSize,
            expandedLabelFontSize: car
                ? 18
                : MiuixNavigationRailDefaults.expandedLabelFontSize,
            expandContentDescription: tr('展开导航'),
            collapseContentDescription: tr('收起导航'),
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: contentHeight),
                child: Column(
                  mainAxisAlignment: car
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < labels.length; i++)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          expandable ? 0 : 8,
                          car ? 4 : 0,
                          expandable ? 0 : 8,
                          car ? 4 : 0,
                        ),
                        child: DecoratedBox(
                          // The classic (controller-free) Miuix rail supplies
                          // semantics but no selected indicator of its own.
                          decoration: ShapeDecoration(
                            color: !expandable && index == i
                                ? indicator
                                : Colors.transparent,
                            shape: const MiuixSquircleBorder(cornerRadius: 20),
                          ),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: car ? 76 : 48,
                            ),
                            child: MiuixNavigationRailItem(
                              key: ValueKey('$itemKeyPrefix$i'),
                              selected: index == i,
                              onPressed: () => onSelected(i),
                              icon: Icon(icons[i]),
                              label: tr(labels[i]),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
