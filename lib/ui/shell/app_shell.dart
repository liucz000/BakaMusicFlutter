import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../features/home/home_page.dart';
import '../../features/library/library_page.dart';
import '../../features/search/search_page.dart';
import '../../features/settings/settings_page.dart';
import '../../services/player_service.dart';
import '../../services/workspace_service.dart';
import '../../widgets/baka_menu.dart';
import '../../widgets/glass_dock.dart';
import '../../widgets/mini_player_bar.dart';
import '../adaptive/adaptive_layout.dart';
import '../adaptive/adaptive_detail_workspace.dart';
import 'retained_tab_view.dart';
import 'scroll_navigation.dart';
import 'workspace_page_scaffold.dart';
import 'workspace_content_body.dart';
import 'workspace_navigation_rail.dart';
import '../system_bars.dart';
import '../wallpaper/theme_wallpaper.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tab = 0;
  final _scrollNavigation = ScrollNavigationController();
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
    _scrollNavigation.dispose();
    _tabNotifier.dispose();
    _railState.dispose();
    for (final behavior in _behaviors) {
      behavior.state.dispose();
    }
    super.dispose();
  }

  void _switchTab(int index) {
    if (index == _tab) return;
    _scrollNavigation.reveal();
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
    // Keep the portrait search header independent of keyboard visibility.
    final compactHeader = index == 1
        ? layout.searchCompactHeader
        : layout.compactHeader;
    return WorkspacePageScaffold(
      title: tr(_titles[index]),
      subtitle: tr(_subtitles[index]),
      compactHeader: compactHeader,
      scrollBehavior: _behaviors[index],
      navigationIcon: layout.showNavigationMenu ? _navigationMenu() : null,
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
        return Center(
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
        );
      },
    );
  }

  Widget _dock(AdaptiveLayout layout) {
    final player = PlayerService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        player.currentTrack,
        player.queueNotifier,
        if (player.workspace != null) player.workspace!,
      ]),
      builder: (context, _) {
        final showPlayer =
            player.currentTrack.value != null ||
            player.hasSavedQueue(WorkspaceMode.online);
        if (!showPlayer && !layout.showBottomNavigation) {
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
                child: layout.showBottomNavigation
                    ? ScrollNavigationDock(
                        hasPlayer: showPlayer,
                        controller: _scrollNavigation,
                        icon: GlassNavigationBar.icons[_tab],
                        label: _titles[_tab],
                        player: showPlayer
                            ? Builder(
                                builder: (context) => Padding(
                                  padding: EdgeInsets.only(
                                    bottom:
                                        8 * (1 - DockCollapseScope.of(context)),
                                  ),
                                  child: const MiniPlayerBar(),
                                ),
                              )
                            : const SizedBox.shrink(),
                        navigation: GlassNavigationBar(
                          index: _tab,
                          onSelected: _switchTab,
                        ),
                      )
                    : const MiniPlayerBar(compact: true),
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
    final bottomSafeArea = MediaQuery.viewPaddingOf(context).bottom;
    final extendBottom = Theme.of(context).platform == TargetPlatform.iOS;
    final bodyBottom = extendBottom ? 0.0 : bottomSafeArea;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: bakaSystemBarStyle(MiuixTheme.of(context).brightness),
      child: Material(
        color: wallpaper
            ? Colors.transparent
            : MiuixTheme.of(context).colors.surface,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final layout = AdaptiveLayout.of(context);
            return NotificationListener<ScrollNotification>(
              onNotification: _scrollNavigation.onNotification,
              child: AdaptiveLayoutScope(
                layout: layout,
                // Root popup host stays full-window; only ordinary content is
                // resized. Keep the Row/Expanded/RetainedTabView ancestry stable.
                child: MiuixScaffold(
                  containerColor: wallpaper ? Colors.transparent : null,
                  content: (_) => Padding(
                    padding: layout.bodyInsets.copyWith(bottom: bodyBottom),
                    child: MediaQuery.removePadding(
                      context: context,
                      removeLeft: true,
                      removeRight: true,
                      removeBottom: true,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (layout.showRail)
                            WorkspaceNavigationRail(
                              layout: layout,
                              state: _railState,
                              index: _tab,
                              labels: _titles,
                              icons: GlassNavigationBar.icons,
                              onSelected: _switchTab,
                            )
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
                              // iOS content paints beneath the home indicator;
                              // only the floating controls reserve its inset.
                              bottomBar: Padding(
                                padding: EdgeInsets.only(
                                  bottom: extendBottom ? bottomSafeArea : 0,
                                ),
                                child: _dock(layout),
                              ),
                              content: (padding) => WorkspaceContentBody(
                                padding: padding,
                                bottomOffset: bodyBottom,
                                child: RetainedTabView(
                                  key: const ValueKey('app-retained-pages'),
                                  index: _tab,
                                  children: [
                                    for (var i = 0; i < 4; i++)
                                      Builder(
                                        builder: (context) => _page(
                                          context,
                                          i,
                                          EdgeInsets.only(
                                            bottom:
                                                WorkspaceDockInsets.bottomOf(
                                                  context,
                                                ),
                                          ),
                                          layout,
                                          wallpaper,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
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
