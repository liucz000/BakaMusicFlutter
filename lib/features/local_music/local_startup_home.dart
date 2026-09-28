import 'package:flutter/material.dart';

import '../../l10n/strings.dart';

import '../../services/player_service.dart';
import 'android_local_music_page.dart';
import '../queue/player_queue_presenter.dart';
import 'local_workspace_shell.dart';
import 'local_listen_page.dart';
import 'local_settings_page.dart';

/// Android local preview shell, sharing the application-lifetime player.
class LocalStartupHome extends StatelessWidget {
  const LocalStartupHome({super.key});
  @override
  Widget build(BuildContext context) {
    final player = PlayerService.instance;
    return LocalWorkspaceShell(
      pageBuilder: (context, index, select) => switch (index) {
        0 => LocalListenPage(onOpenLibrary: () => select(1)),
        1 => const AndroidLocalMusicPage(root: true),
        2 => const AndroidLocalMusicPage(root: true, playlists: true),
        _ => LocalSettingsPage(onOpenLibrary: () => select(1)),
      },
      miniPlayer: SafeArea(
        top: false,
        bottom: false,
        child: ValueListenableBuilder(
          valueListenable: player.currentTrack,
          builder: (context, track, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (track != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              StreamBuilder<bool>(
                stream: player.playingStream,
                initialData: player.isPlaying,
                builder: (context, snapshot) => Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: tr('上一曲'),
                      onPressed: track == null ? null : player.previous,
                      icon: const Icon(Icons.skip_previous),
                    ),
                    IconButton(
                      tooltip: tr(snapshot.data == true ? '暂停' : '播放'),
                      onPressed: track == null ? null : player.togglePlayPause,
                      icon: Icon(
                        snapshot.data == true ? Icons.pause : Icons.play_arrow,
                      ),
                    ),
                    IconButton(
                      tooltip: tr('下一曲'),
                      onPressed: track == null ? null : () => player.next(),
                      icon: const Icon(Icons.skip_next),
                    ),
                    IconButton(
                      tooltip: tr('播放队列'),
                      onPressed: () =>
                          openPlayerQueue(context, localWorkspace: true),
                      icon: const Icon(Icons.queue_music_rounded),
                    ),
                  ],
                ),
              ),
              ValueListenableBuilder<String?>(
                valueListenable: player.playbackError,
                builder: (context, error, _) => error == null
                    ? const SizedBox()
                    : Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(tr('本地播放失败，请检查来源或重新扫描。')),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
