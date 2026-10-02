import 'package:flutter/material.dart';

import 'package:flutter_miuix/miuix.dart';

import '../../widgets/glass_dock.dart';
import '../../widgets/baka_menu.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../ui/shell/workspace_navigation_rail.dart';

import '../../l10n/app_locale.dart';
import 'local_playback_intent.dart';

/// Builds only visited local pages and keeps their editing/scroll state alive.
class LocalWorkspaceShell extends StatefulWidget {
  const LocalWorkspaceShell({
    super.key,
    required this.pageBuilder,
    required this.miniPlayer,
  });
  final Widget Function(BuildContext, int, ValueChanged<int>) pageBuilder;
  final Widget miniPlayer;

  @override
  State<LocalWorkspaceShell> createState() => _LocalWorkspaceShellState();
}

class _LocalWorkspaceShellState extends State<LocalWorkspaceShell> {
  int _selected = 0;
  int _playIntentRevision = 0;
  final _visited = <int>{0};
  final _railState = MiuixNavigationRailState(
    initialValue: MiuixNavigationRailValue.expanded,
  );
  static const _labels = ['听听', '曲库', '歌单', '设置'];
  static const _icons = [
    Icons.headphones_rounded,
    Icons.library_music_rounded,
    Icons.queue_music_rounded,
    Icons.settings_rounded,
  ];

  @override
  void dispose() {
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
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selected = index;
      _playIntentRevision++;
      _visited.add(index);
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final layout = AdaptiveLayout.of(context);
    return PopScope(
      canPop: _selected == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(0);
      },
      child: AdaptiveLayoutScope(
        layout: layout,
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: layout.bodyInsets,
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
                    child: Column(
                      children: [
                        Expanded(
                          child: LocalPlaybackIntent(
                            revision: _playIntentRevision,
                            child: IndexedStack(
                              index: _selected,
                              children: [
                                for (
                                  var index = 0;
                                  index < _labels.length;
                                  index++
                                )
                                  TickerMode(
                                    enabled: index == _selected,
                                    child: _visited.contains(index)
                                        ? widget.pageBuilder(
                                            context,
                                            index,
                                            _select,
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (!layout.keyboardVisible)
                          Padding(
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
                                  maxWidth: layout.showBottomNavigation
                                      ? 520
                                      : 960,
                                ),
                                child: BackdropGroup(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      widget.miniPlayer,
                                      if (layout.showBottomNavigation)
                                        GlassNavigationBar(
                                          index: _selected,
                                          onSelected: _select,
                                          itemLabels: _labels,
                                          itemIcons: _icons,
                                          itemKeyPrefix: 'local-tab-',
                                        ),
                                    ],
                                  ),
                                ),
                              ),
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
      ),
    );
  }
}
