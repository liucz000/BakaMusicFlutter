import 'dart:math' as math;

import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../features/home/home_page.dart';
import '../../features/library/library_page.dart';
import '../../features/search/search_page.dart';
import '../../features/settings/settings_page.dart';
import '../../services/player_service.dart';
import '../../widgets/baka_menu.dart';
import '../../widgets/glass_dock.dart';
import '../../widgets/mini_player_bar.dart';
import '../adaptive/adaptive_layout.dart';
import '../adaptive/adaptive_detail_workspace.dart';
import 'retained_tab_view.dart';
import '../system_bars.dart';
import '../wallpaper/theme_wallpaper.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tab = 0;
  final _tabNotifier = ValueNotifier(0);
  final _snackbarHost = MiuixSnackbarHostState();
  final _railState = MiuixNavigationRailState(
    initialValue: MiuixNavigationRailValue.expanded,
  );
  final _behaviors = List.generate(
    4,
    (_) => MiuixExitUntilCollapsedScrollBehavior(),
  );
  static const _titles = ['首页', '搜索', '音乐库', '设置'];
  static const _subtitles = ['今天，也有好音乐', '找到此刻想听的音乐', '收藏热爱，随时重听', '让音乐更合心意'];
  @override
  void dispose() {
    _tabNotifier.dispose();
    _railState.dispose();
    for (final behavior in _behaviors) {
      behavior.state.dispose();
    }
    super.dispose();
  }

  void _switchTab(int index) {
    if (index == _tab) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _tab = index);
    _tabNotifier.value = index;
  }

  Widget _navigationMenu() => BakaMenu<int>(
    tooltip: tr('导航'),
    selected: _tab,
    items: [
      for (var i = 0; i < _titles.length; i++)
        BakaMenuItem(i, tr(_titles[i]), icon: GlassNavigationBar.icons[i]),
    ],
    onSelected: _switchTab,
    child: const SizedBox.square(
      dimension: 48,
      child: Icon(Icons.menu_rounded),
    ),
  );

  Widget _page(
    BuildContext context,
    int index,
    EdgeInsets shellPadding,
    AdaptiveLayout layout,
    bool wallpaper,
  ) {
    final hideTopBar = layout.isLandscape;
    // Keep the portrait search header independent of keyboard visibility.
    final compactHeader = index == 1
        ? layout.safeSize.height < 600 ||
              layout.navigation != AppNavigationLayout.bottom
        : layout.compactHeader;
    final surface = MiuixTheme.of(context).colors.surface;
    return MiuixScaffold(
      containerColor: wallpaper ? Colors.transparent : surface,
      topBar: hideTopBar
          ? null
          : compactHeader
          ? WallpaperHeaderBlur(
              child: MiuixSmallTopAppBar(
                title: tr(_titles[index]),
                color: wallpaper
                    ? WallpaperScope.surface(context, surface, header: true)
                    : null,
                navigationIcon: layout.showNavigationMenu
                    ? _navigationMenu()
                    : null,
              ),
            )
          : MiuixTopAppBar(
              title: tr(_titles[index]),
              color: wallpaper
                  ? WallpaperScope.surface(context, surface, header: true)
                  : null,
              subtitle: tr(_subtitles[index]),
              scrollBehavior: _behaviors[index],
              blurred: true,
              // Miuix replaces color alpha with blurTintAlpha when blurred.
              blurTintAlpha: wallpaper
                  ? (MediaQuery.highContrastOf(context) ? 1 : 0)
                  : .55,
            ),
      content: (padding) {
        final insets = padding.copyWith(bottom: shellPadding.bottom);
        final page = switch (index) {
          0 => HomePage(padding: insets),
          1 => SearchPage(
            padding: insets,
            snackbarHost: _snackbarHost,
            navigationAction: layout.showNavigationMenu
                ? _navigationMenu()
                : null,
          ),
          2 => LibraryPage(
            padding: insets,
            tabNotifier: _tabNotifier,
            snackbarHost: _snackbarHost,
          ),
          _ => SettingsPage(padding: insets, snackbarHost: _snackbarHost),
        };
        return MiuixScrollBehaviorListener(
          // A small/absent toolbar must not continue snapping the list using
          // the old large-title expansion after rotation or an IME change.
          behavior: hideTopBar || compactHeader
              ? MiuixExitUntilCollapsedScrollBehavior(
                  state: _behaviors[index].state,
                  canScroll: () => false,
                )
              : _behaviors[index],
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: index == 0
                    ? 1440
                    : index == 1
                    ? 1060
                    : 960,
              ),
              child: page,
            ),
          ),
        );
      },
    );
  }

  Widget _rail(AdaptiveLayout layout, bool wallpaper) => SafeArea(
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
          key: const ValueKey('app-navigation-rail'),
          colors: MiuixNavigationRailColors(
            // Share the shell wallpaper without an opaque full-height slab.
            background: wallpaper ? Colors.transparent : colors.surface,
            content: colors.onSurfaceContainer,
            indicator: indicator,
            divider: colors.dividerLine,
          ),
          state: expandable ? _railState : null,
          defaultWindowInsetsPadding: false,
          showDivider: false,
          iconSize: 24,
          itemVerticalPadding: layout.compactHeight ? 4 : 12,
          expandContentDescription: tr('展开导航'),
          collapseContentDescription: tr('收起导航'),
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: contentHeight),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _titles.length; i++)
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: expandable ? 0 : 8,
                      ),
                      child: DecoratedBox(
                        // The classic (controller-free) Miuix rail supplies
                        // semantics but no selected indicator of its own.
                        decoration: ShapeDecoration(
                          color: !expandable && _tab == i
                              ? indicator
                              : Colors.transparent,
                          shape: const MiuixSquircleBorder(cornerRadius: 20),
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: MiuixNavigationRailItem(
                            key: ValueKey('navigation-rail-$i'),
                            selected: _tab == i,
                            onPressed: () => _switchTab(i),
                            icon: Icon(GlassNavigationBar.icons[i]),
                            label: tr(_titles[i]),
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

  Widget _dock(AdaptiveLayout layout) {
    if (layout.keyboardVisible) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: PlayerService.instance.currentTrack,
      builder: (context, track, _) {
        if (track == null && !layout.showBottomNavigation) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            layout.showBottomNavigation ? 8 : 4,
            16,
            layout.showBottomNavigation ? 12 : 8,
          ),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: layout.showBottomNavigation ? 520 : 960,
              ),
              child: BackdropGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (track != null)
                      MiniPlayerBar(compact: !layout.showBottomNavigation),
                    if (track != null && layout.showBottomNavigation)
                      const SizedBox(height: 8),
                    if (layout.showBottomNavigation)
                      GlassNavigationBar(index: _tab, onSelected: _switchTab),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ThemeWallpaper(
      child: AdaptiveDetailWorkspace(
        active: _tab == 2,
        masterBuilder: _buildShell,
        emptyBuilder: (context) => Material(
          color: MiuixTheme.of(context).colors.surface,
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.library_music_outlined,
                      size: 56,
                      color: MiuixTheme.of(context)
                          .colors
                          .onSurfaceVariantSummary,
                    ),
                    const SizedBox(height: 20),
                    Text(
                      tr('我的音乐库'),
                      style: MiuixTheme.of(context).textStyles.title3,
                    ),
                    const SizedBox(height: 12),
                    Text(tr('选择一个项目查看详情'), textAlign: TextAlign.center),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShell(BuildContext context) {
    final wallpaper = WallpaperScope.activeOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: bakaSystemBarStyle(MiuixTheme.of(context).brightness),
      child: Material(
        color: wallpaper
            ? Colors.transparent
            : MiuixTheme.of(context).colors.surface,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final layout = AdaptiveLayout.of(context);
            return AdaptiveLayoutScope(
              layout: layout,
              // Root popup host stays full-window; only ordinary content is
              // resized. Keep the Row/Expanded/RetainedTabView ancestry stable.
              child: MiuixScaffold(
                containerColor: wallpaper ? Colors.transparent : null,
                content: (_) => Padding(
                  padding: layout.bodyInsets,
                  child: MediaQuery.removePadding(
                    context: context,
                    removeLeft: true,
                    removeRight: true,
                    removeBottom: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (layout.showRail)
                          _rail(layout, wallpaper)
                        else if (layout.isLandscape &&
                            layout.showNavigationMenu &&
                            _tab != 1)
                          // Keep navigation beside the page without reserving
                          // a header row. Search embeds this in its input row.
                          SafeArea(
                            bottom: false,
                            left: false,
                            right: false,
                            child: Align(
                              alignment: AlignmentDirectional.topStart,
                              widthFactor: 1,
                              child: _navigationMenu(),
                            ),
                          )
                        else
                          const SizedBox.shrink(),
                        Expanded(
                          child: MiuixScaffold(
                            containerColor: wallpaper
                                ? Colors.transparent
                                : null,
                            contentWindowInsets: EdgeInsets.zero,
                            snackbarHost: MiuixSnackbarHost(
                              state: _snackbarHost,
                            ),
                            bottomBar: _dock(layout),
                            content: (padding) => RetainedTabView(
                              key: const ValueKey('app-retained-pages'),
                              index: _tab,
                              children: [
                                for (var i = 0; i < 4; i++)
                                  _page(context, i, padding, layout, wallpaper),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
