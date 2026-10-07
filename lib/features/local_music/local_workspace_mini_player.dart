import 'package:flutter/material.dart';

import '../../services/player_service.dart';
import '../../services/workspace_service.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../widgets/mini_player_bar.dart';

/// Remote metadata is visible here only for the explicitly retained current song.
class LocalWorkspaceMiniPlayer extends StatelessWidget {
  const LocalWorkspaceMiniPlayer({super.key});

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
        final track = player.currentTrack.value;
        if ((track == null && !player.hasSavedQueue(WorkspaceMode.local)) ||
            (track != null &&
                !track.isLocal &&
                !player.continuingCurrentInLocal)) {
          return const SizedBox.shrink();
        }
        final bottomNavigation = AdaptiveLayout.of(context)
            .showBottomNavigation;
        return Padding(
          padding: EdgeInsets.only(bottom: bottomNavigation ? 8 : 0),
          child: MiniPlayerBar(
            localWorkspace: true,
            compact: !bottomNavigation,
          ),
        );
      },
    );
  }
}
