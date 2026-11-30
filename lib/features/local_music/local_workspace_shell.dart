import 'package:flutter/material.dart';

import 'package:flutter_miuix/miuix.dart';

import '../../widgets/glass_dock.dart';
import '../../widgets/baka_menu.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../ui/shell/workspace_navigation_rail.dart';
import '../../ui/shell/workspace_content_body.dart';
import '../../ui/shell/retained_tab_view.dart';
import '../../ui/shell/scroll_navigation.dart';

import '../../l10n/app_locale.dart';
import 'local_playback_intent.dart';

/// Builds only visited local pages and keeps their editing/scroll state alive.
class LocalWorkspaceShell extends StatefulWidget {
  const LocalWorkspaceShell({
    super.key,
    required this.pageBuilder,
    required this.miniPlayer,
    this.hasPlayer = true,
  });
  final Widget Function(BuildContext, int, ValueChanged<int>) pageBuilder;
  final Widget miniPlayer;
  final bool hasPlayer;

  @override
  State<LocalWorkspaceShell> createState() => _LocalWorkspaceShellState();
}

class _LocalWorkspaceShellState extends State<LocalWorkspaceShell> {
  LocalHistoryEntry? _tabHistory;
  ModalRoute<dynamic>? _route;
  int _selected = 0;
  final _scrollNavigation = ScrollNavigationController();
  int _playIntentRevision = 0;
  final _railState = MiuixNavigationRailState(
    initialValue: MiuixNavigationRailValue.expanded,
  );
  static const _labels = ['首页', '音乐', '音乐库', '设置'];
  static const _icons = [
    Icons.home_rounded,
    Icons.music_note_rounded,
    Icons.library_music_rounded,
    Icons.settings_rounded,
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(route, _route)) {
      final old = _tabHistory;
      _tabHistory = null;
      _route = route;
      old?.remove();
      _syncTabHistory();
    }
  }

  void _syncTabHistory() {
    if (_selected == 0) {
      final entry = _tabHistory;
      _tabHistory = null;
      entry?.remove();
    } else if (_tabHistory == null && _route != null) {
      late final LocalHistoryEntry entry;
      entry = LocalHistoryEntry(
        onRemove: () {
          if (!identical(_tabHistory, entry)) return;
          _tabHistory = null;
          if (mounted) _select(0);
        },
      );
      _tabHistory = entry;
      _route!.addLocalHistoryEntry(entry);
    }
    // LocalHistoryEntry changes do not emit NavigationNotification on their
    // own. Refresh the enclosing NavigatorPopHandler after route state and
    // popup vetoes have settled so system back can reach this tab history.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _route?.isCurrent != true) return;
      NavigationNotification(
        canHandlePop:
            _route!.canPop ||
            _route!.popDisposition == RoutePopDisposition.doNotPop,
      ).dispatch(context);
    });
  }

  @override
  void dispose() {
    _scrollNavigation.dispose();
    final entry = _tabHistory;
    _tabHistory = null;
    entry?.remove();
    _railState.dispose();
    super.dispose();
  }

  Widget _navigationMenu() => BakaMenu<int>(
    tooltip: tr('导航'),
    selected: _selected,
    items: [
      for (var i = 0; i < _labels.length; i++)
        BakaMenuItem(i, tr(_labels[i]), icon: _icons[i]),
    ],
    onSelected: _select,
    child: const SizedBox.square(
      dimension: 48,
      child: Icon(Icons.menu_rounded),
    ),
  );

  void _select(int index) {
    if (index == _selected) return;
    _scrollNavigation.reveal();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selected = index;
      _playIntentRevision++;
    });
    _syncTabHistory();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final layout = AdaptiveLayout.of(context);
    final bottomSafeArea = MediaQuery.viewPaddingOf(context).bottom;
    final extendBottom = Theme.of(context).platform == TargetPlatform.iOS;
    final bodyBottom = extendBottom ? 0.0 : bottomSafeArea;
    // The popup host owns the full window and applies IME avoidance once.
    // Tab back navigation uses route history so a blocked dialog/menu back
    // cannot also switch tabs or discard this workspace's base route.
    return NotificationListener<ScrollNotification>(
      onNotification: _scrollNavigation.onNotification,
      child: MiuixScaffold(
        containerColor: Colors.transparent,
        contentWindowInsets: EdgeInsets.zero,
        content: (_) => AdaptiveLayoutScope(
          layout: layout,
          child: Material(
            color: Colors.transparent,
            child: Padding(
              padding: layout.bodyInsets.copyWith(bottom: bodyBottom),
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: true,
                removeRight: true,
                removeBottom: true,
                // Keep this ancestry stable when navigation changes so visited
                // pages retain their editors, scroll positions and intent scope.
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (layout.showRail)
                      WorkspaceNavigationRail(
                        layout: layout,
                        state: _railState,
                        index: _selected,
                        labels: _labels,
                        icons: _icons,
                        onSelected: _select,
                        railKey: const ValueKey('local-navigation-rail'),
                        itemKeyPrefix: 'local-navigation-rail-',
                      )
                    else if (layout.showNavigationMenu)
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
                        containerColor: Colors.transparent,
                        contentWindowInsets: EdgeInsets.zero,
                        content: (padding) => WorkspaceContentBody(
                          padding: padding,
                          bottomOffset: bodyBottom,
                          child: LocalPlaybackIntent(
                            revision: _playIntentRevision,
                            child: RetainedTabView(
                              index: _selected,
                              children: [
                                for (
                                  var index = 0;
                                  index < _labels.length;
                                  index++
                                )
                                  Builder(
                                    builder: (context) => widget.pageBuilder(
                                      context,
                                      index,
                                      _select,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        bottomBar: Padding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            layout.showBottomNavigation ? 8 : 4,
                            16,
                            // Keep controls above the iOS home indicator while
                            // the page viewport paints through to the bottom.
                            (layout.showBottomNavigation ? 12 : 8) +
                                (extendBottom ? bottomSafeArea : 0),
                          ),
                          child: Center(
                            heightFactor: 1,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: layout.showBottomNavigation
                                    ? 520
                                    : 960,
                              ),
                              child: BackdropGroup(
                                child: layout.showBottomNavigation
                                    ? ScrollNavigationDock(
                                        hasPlayer: widget.hasPlayer,
                                        controller: _scrollNavigation,
                                        icon: _icons[_selected],
                                        label: _labels[_selected],
                                        player: widget.miniPlayer,
                                        navigation: GlassNavigationBar(
                                          index: _selected,
                                          onSelected: _select,
                                          itemLabels: _labels,
                                          itemIcons: _icons,
                                          itemKeyPrefix: 'local-tab-',
                                        ),
                                      )
                                    : widget.miniPlayer,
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
          ),
        ),
      ),
    );
  }
}
