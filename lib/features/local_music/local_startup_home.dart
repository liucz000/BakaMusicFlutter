import 'package:flutter/material.dart';

import '../../services/android_local_directory.dart';
import '../../services/android_local_music_runtime.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../widgets/mini_player_bar.dart';
import '../../services/player_service.dart';
import 'android_local_music_page.dart';
import 'local_workspace_shell.dart';
import 'local_listen_page.dart';
import 'local_settings_page.dart';

/// Android local preview shell, sharing the application-lifetime player.
class LocalStartupHome extends StatelessWidget {
  const LocalStartupHome({super.key});
  @override
  Widget build(BuildContext context) {
    final player = PlayerService.instance;
    return ThemeWallpaper(
      child: LocalWorkspaceShell(
        pageBuilder: (context, index, select) => switch (index) {
          0 => LocalListenPage(
            session: AndroidLocalMusicRuntime.open(),
            onOpenLibrary: () => select(1),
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
        miniPlayer: ValueListenableBuilder(
          valueListenable: player.currentTrack,
          builder: (context, track, _) => track?.isLocal != true
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsets.only(
                    bottom: AdaptiveLayout.of(context).showBottomNavigation
                        ? 8
                        : 0,
                  ),
                  child: MiniPlayerBar(
                    localWorkspace: true,
                    compact: !AdaptiveLayout.of(context).showBottomNavigation,
                  ),
                ),
        ),
      ),
    );
  }
}
