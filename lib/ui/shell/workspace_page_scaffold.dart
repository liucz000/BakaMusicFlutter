import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../adaptive/adaptive_layout.dart';
import '../adaptive/adaptive_display.dart';
import '../wallpaper/theme_wallpaper.dart';
import 'workspace_top_app_bar.dart';

/// The same collapsing header, wallpaper and scroll contract in both workspaces.
class WorkspacePageScaffold extends StatefulWidget {
  const WorkspacePageScaffold({
    super.key,
    required this.title,
    required this.subtitle,
    required this.content,
    this.scrollBehavior,
    this.compactHeader,
    this.navigationIcon,
    this.secondary = false,
    this.topBar,
  });

  final String title, subtitle;
  final Widget Function(EdgeInsets) content;
  final MiuixExitUntilCollapsedScrollBehavior? scrollBehavior;
  final bool? compactHeader;
  final Widget? navigationIcon;
  final bool secondary;
  final Widget? topBar;

  @override
  State<WorkspacePageScaffold> createState() => _WorkspacePageScaffoldState();
}

class _WorkspacePageScaffoldState extends State<WorkspacePageScaffold> {
  final _behavior = MiuixExitUntilCollapsedScrollBehavior();

  @override
  void dispose() {
    _behavior.state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = AdaptiveLayout.of(context);
    final wallpaper = WallpaperScope.activeOf(context);
    final surface = MiuixTheme.of(context).colors.surface;
    final compact = widget.compactHeader ?? layout.compactHeader;
    final behavior = widget.scrollBehavior ?? _behavior;
    return MiuixScaffold(
      containerColor: wallpaper ? Colors.transparent : surface,
      topBar: widget.secondary
          ? widget.topBar
          : layout.isLandscape
          ? null
          : compact
          ? WallpaperSmallTopAppBar(
              title: widget.title,
              navigationIcon: widget.navigationIcon,
            )
          : WorkspaceTopAppBar(
              title: widget.title,
              subtitle: widget.subtitle,
              color: wallpaper
                  ? WallpaperScope.surface(context, surface, header: true)
                  : null,
              scrollBehavior: behavior,
              blurred: true,
              blurTintAlpha: wallpaper
                  ? (MediaQuery.highContrastOf(context) ? 1 : 0)
                  : .55,
            ),
      content: (padding) {
        final content = widget.secondary
            ? widget.content(padding)
            : MiuixScrollBehaviorListener(
                behavior: layout.isLandscape || compact
                    ? MiuixExitUntilCollapsedScrollBehavior(
                        state: behavior.state,
                        canScroll: () => false,
                      )
                    : behavior,
                child: widget.content(padding),
              );
        // Landscape omits the top app bar. Keep car content below the system
        // status area, consuming its inset before nested page bodies see it.
        return !widget.secondary &&
                layout.isLandscape &&
                AppDisplayScope.carOf(context)
            ? SafeArea(left: false, right: false, bottom: false, child: content)
            : content;
      },
    );
  }
}
