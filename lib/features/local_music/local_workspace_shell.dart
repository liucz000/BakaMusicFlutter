import 'package:flutter/material.dart';

import '../../widgets/glass_dock.dart';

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
    const labels = ['听听', '曲库', '歌单', '设置'];
    const icons = [
      Icons.headphones_rounded,
      Icons.library_music_rounded,
      Icons.queue_music_rounded,
      Icons.settings_rounded,
    ];
    return PopScope(
      canPop: _selected == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _select(0);
      },
      child: Material(
        color: Colors.transparent,
        child: Column(
          children: [
            Expanded(
              child: LocalPlaybackIntent(
                revision: _playIntentRevision,
                child: IndexedStack(
                  index: _selected,
                  children: [
                    for (var index = 0; index < labels.length; index++)
                      TickerMode(
                        enabled: index == _selected,
                        child: _visited.contains(index)
                            ? widget.pageBuilder(context, index, _select)
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: BackdropGroup(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          widget.miniPlayer,
                          GlassNavigationBar(
                            index: _selected,
                            onSelected: _select,
                            itemLabels: labels,
                            itemIcons: icons,
                            itemKeyPrefix: 'local-tab-',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
