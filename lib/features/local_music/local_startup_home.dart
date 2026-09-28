import 'package:flutter/material.dart';

import '../../l10n/strings.dart';

import '../../services/player_service.dart';
import 'android_local_music_page.dart';
import '../queue/player_queue_presenter.dart';

/// Minimal Android local entry for integration testing; the four-tab shell is pending.
class LocalStartupHome extends StatelessWidget {
  const LocalStartupHome({super.key});
  @override
  Widget build(BuildContext context) {
    final player = PlayerService.instance;
    return Material(
      child: Column(
        children: [
          const Expanded(child: AndroidLocalMusicPage(root: true)),
          SafeArea(
            top: false,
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
                          onPressed: track == null
                              ? null
                              : player.togglePlayPause,
                          icon: Icon(
                            snapshot.data == true
                                ? Icons.pause
                                : Icons.play_arrow,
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
        ],
      ),
    );
  }
}
