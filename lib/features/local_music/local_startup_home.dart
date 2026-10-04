import 'package:flutter/material.dart';

import '../../services/android_local_directory.dart';
import '../../services/player_service.dart';
import '../../services/android_local_music_runtime.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import 'local_workspace_mini_player.dart';
import 'android_local_music_page.dart';
import 'local_workspace_shell.dart';
import 'local_listen_page.dart';
import 'local_settings_page.dart';

/// Android local preview shell, sharing the application-lifetime player.
class LocalStartupHome extends StatelessWidget {
  const LocalStartupHome({super.key});
  @override
  Widget build(BuildContext context) {
    return ThemeWallpaper(
      child: LocalWorkspaceShell(
        pageBuilder: (context, index, select) => switch (index) {
          0 => LocalListenPage(
            session: AndroidLocalMusicRuntime.open(),
            onOpenLibrary: () => select(1),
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
            onAddDirectory: () async {
              final session = await AndroidLocalMusicRuntime.open();
              if (!context.mounted) return;
              select(1);
              await WidgetsBinding.instance.endOfFrame;
              if (!context.mounted) return;
              await AndroidLocalDirectory().chooseAndScan(session);
            },
          ),
          1 => const AndroidLocalMusicPage(root: true),
          2 => const AndroidLocalMusicPage(root: true, playlists: true),
          _ => LocalSettingsPage(onOpenLibrary: () => select(1)),
        },
        miniPlayer: const LocalWorkspaceMiniPlayer(),
      ),
    );
  }
}
