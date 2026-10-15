import 'package:flutter/material.dart';

import '../../widgets/workspace_upgrade_notice.dart';

import '../../services/player_service.dart';
import '../../services/android_local_music_runtime.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import 'local_workspace_mini_player.dart';
import 'android_local_music_page.dart';
import 'local_workspace_shell.dart';
import 'local_listen_page.dart';
import 'local_settings_page.dart';

/// Android local preview shell, sharing the application-lifetime player.
class LocalStartupHome extends StatefulWidget {
  const LocalStartupHome({super.key});
  @override
  State<LocalStartupHome> createState() => _LocalStartupHomeState();
}

class _LocalStartupHomeState extends State<LocalStartupHome> {
  int _searchRequest = 0;
  @override
  Widget build(BuildContext context) {
    final player = PlayerService.instance;
    return ThemeWallpaper(
      child: ListenableBuilder(
        listenable: Listenable.merge([
          player.currentTrack,
          player.queueNotifier,
          if (player.workspace != null) player.workspace!,
        ]),
        builder: (context, _) => LocalWorkspaceShell(
          hasPlayer: LocalWorkspaceMiniPlayer.isVisible(player),
          pageBuilder: (context, index, select) => switch (index) {
            0 => LocalListenPage(
              upgradeNotice: const WorkspaceUpgradeNotice(),
              session: AndroidLocalMusicRuntime.open(),
              onOpenLibrary: () => select(1),
              onSearchLibrary: () {
                setState(() => _searchRequest++);
                select(1);
              },
              onPlay: (session, track) async {
                if (!context.mounted) return;
                final player = PlayerService.instance;
                player.setLocalMediaResolver(session.resolver);
                await player.playQueue([track]);
                if (player.currentTrack.value?.id == track.id &&
                    player.playbackError.value != null) {
                  throw StateError('local_playback_failed');
                }
              },
              onPlayQueue: (tracks) async {
                final session = await AndroidLocalMusicRuntime.open();
                if (!context.mounted) return;
                final player = PlayerService.instance;
                player.setLocalMediaResolver(session.resolver);
                await player.playQueue(tracks);
                if (player.playbackError.value != null) {
                  throw StateError('local_playback_failed');
                }
              },
              onAddDirectory: () async {
                final session = await AndroidLocalMusicRuntime.open();
                if (!context.mounted) return;
                select(1);
                await WidgetsBinding.instance.endOfFrame;
                if (!context.mounted) return;
                await AndroidLocalMusicRuntime.chooseDirectory(session);
              },
            ),
            1 => AndroidLocalMusicPage(
              root: true,
              searchRequest: _searchRequest,
            ),
            2 => const AndroidLocalMusicPage(root: true, playlists: true),
            _ => const LocalSettingsPage(),
          },
          miniPlayer: const LocalWorkspaceMiniPlayer(),
        ),
      ),
    );
  }
}
