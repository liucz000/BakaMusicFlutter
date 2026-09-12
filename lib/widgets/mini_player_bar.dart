import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../features/queue/player_queue_page.dart';
import '../player/player_navigation.dart';
import '../services/player_service.dart';
import 'track_artwork.dart';
import 'glass_dock.dart';
import 'playback_progress.dart';

class MiniPlayerBar extends StatelessWidget {
  const MiniPlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final player = PlayerService.instance;
    final colors = MiuixTheme.of(context).colors;
    return GlassDockSurface(
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(32),
        clipBehavior: Clip.antiAlias,
        child: ValueListenableBuilder(
          valueListenable: player.currentTrack,
          builder: (context, current, _) => InkWell(
            onTap: current == null ? null : () => openPlayerPage(context),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
                  child: Row(
                    children: [
                      TrackArtwork(url: current?.artwork, size: 48, radius: 24),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              current?.title ?? tr("让音乐开始"),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: colors.onSurface,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              current?.artists.join(' / ') ??
                                  tr("从搜索或音乐库选择一首歌"),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.onSurfaceVariantSummary,
                              ),
                            ),
                            const SizedBox(height: 5),
                            const PlaybackProgress(),
                          ],
                        ),
                      ),
                      StreamBuilder<bool>(
                        stream: player.playingStream,
                        initialData: player.isPlaying,
                        builder: (_, snapshot) => IconButton(
                          tooltip: snapshot.data == true ? tr("暂停") : tr("播放"),
                          onPressed: current == null
                              ? null
                              : player.togglePlayPause,
                          icon: Icon(
                            snapshot.data == true
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 30,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: tr("播放队列"),
                        icon: const Icon(Icons.queue_music_rounded),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PlayerQueuePage(),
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
    );
  }
}
