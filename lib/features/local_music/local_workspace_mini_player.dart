import 'package:flutter/material.dart';

import '../../services/player_service.dart';
import '../../services/workspace_service.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../ui/shell/scroll_navigation.dart';
import '../../widgets/mini_player_bar.dart';

/// Remote metadata is visible here only for the explicitly retained current song.
class LocalWorkspaceMiniPlayer extends StatelessWidget {
  const LocalWorkspaceMiniPlayer({super.key});

  static bool isVisible(PlayerService player) {
    final track = player.currentTrack.value;
    return track == null
        ? player.hasSavedQueue(WorkspaceMode.local)
        : track.isLocal || player.continuingCurrentInLocal;
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        player.currentTrack,
        player.queueNotifier,
        if (player.workspace != null) player.workspace!,
      ]),
      builder: (context, _) {
        if (!isVisible(player)) {
          return const SizedBox.shrink();
        }
        final bottomNavigation = AdaptiveLayout.of(context)
            .showBottomNavigation;
        return Padding(
          padding: EdgeInsets.only(
            bottom: bottomNavigation
                ? 8 * (1 - DockCollapseScope.of(context))
                : 0,
          ),
          child: MiniPlayerBar(
            localWorkspace: true,
            compact: !bottomNavigation,
          ),
        );
      },
    );
  }
}
