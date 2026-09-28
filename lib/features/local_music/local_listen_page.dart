import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../widgets/baka_card.dart';
import 'local_playback_button.dart';

class LocalListenPage extends StatelessWidget {
  const LocalListenPage({super.key, required this.onOpenLibrary});
  final VoidCallback onOpenLibrary;

  @override
  Widget build(BuildContext context) => MiuixScaffold(
    topBar: MiuixSmallTopAppBar(title: tr('听听')),
    content: (padding) => AdaptivePageBody(
      padding: padding,
      builder: (context, insets) => ValueListenableBuilder<PlayerQueueSnapshot>(
        valueListenable: PlayerService.instance.queueNotifier,
        builder: (context, queue, _) => ListView(
          padding: insets + const EdgeInsets.all(16),
          children: [
            Text(
              tr('留一点时间给喜欢的声音'),
              style: MiuixTheme.of(context).textStyles.title3,
            ),
            const SizedBox(height: 24),
            if (queue.current != null)
              BakaCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('继续听'),
                        style: MiuixTheme.of(context).textStyles.title3,
                      ),
                      const SizedBox(height: 8),
                      Text(queue.current!.title),
                      Text(tr('队列共 {0} 首', [queue.tracks.length])),
                      LocalPlaybackButton(
                        playing: PlayerService.instance.playingStream,
                        initialPlaying: PlayerService.instance.isPlaying,
                        onToggle: PlayerService.instance.togglePlayPause,
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            BakaCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('本地音乐'),
                      style: MiuixTheme.of(context).textStyles.title3,
                    ),
                    MiuixTextButton(tr('打开曲库'), onPressed: onOpenLibrary),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
