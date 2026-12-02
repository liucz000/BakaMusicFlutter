import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../services/library_service.dart';
import '../../widgets/baka_card.dart';
import 'library_stat_card.dart';
import 'library_icon_badge.dart';

String formatLibraryListenedTime(int milliseconds) {
  final minutes = milliseconds ~/ 60000;
  if (minutes < 60) return tr('{0} 分钟', [minutes]);
  return minutes % 60 == 0
      ? tr('{0} 小时', [minutes ~/ 60])
      : tr('{0} 小时 {1} 分', [minutes ~/ 60, minutes % 60]);
}

/// The original Library overview, used by both music workspaces.
class LibraryOverviewSections extends StatelessWidget {
  const LibraryOverviewSections({
    super.key,
    this.favoriteCount,
    required this.historyCount,
    required this.stats,
    required this.onFavorites,
    required this.onHistory,
    required this.playlistActions,
    required this.playlists,
    this.playlistCount,
    this.playlistHeading,
    this.favoritesSelected = false,
    this.historySelected = false,
    this.onCreatePlaylist,
  });
  final Widget? playlistHeading;
  final int? favoriteCount;
  final int historyCount;
  final int? playlistCount;
  final ListeningStatsSummary stats;
  final VoidCallback onFavorites, onHistory;
  final VoidCallback? onCreatePlaylist;
  final List<Widget> playlistActions, playlists;
  final bool favoritesSelected, historySelected;
  // Keep online playlists as direct ListView children so they remain lazy and
  // scroll-to-item uses the actual card, rather than one giant overview child.
  List<Widget> buildItems(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return [
      const SizedBox(height: 16),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: LibraryStatCard(
                label: tr("我喜欢"),
                selected: favoritesSelected,
                value: favoriteCount == null
                    ? null
                    : tr("{0} 首", [favoriteCount]),
                icon: Icons.favorite_rounded,
                onPressed: onFavorites,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: LibraryStatCard(
                label: tr("最近播放"),
                selected: historySelected,
                value: tr("{0} 首", [historyCount]),
                icon: Icons.history_rounded,
                onPressed: onHistory,
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 24, 4, 10),
        child: Text(tr("听歌统计"), style: theme.textStyles.title3),
      ),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: LibraryStatCard(
                icon: Icons.play_circle_outline_rounded,
                value: tr("{0} 次", [stats.totalPlayCount]),
                label: tr("累计播放"),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: LibraryStatCard(
                icon: Icons.timer_outlined,
                value: formatLibraryListenedTime(stats.totalListenedMs),
                label: tr("累计聆听"),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      BakaCard(
        child: MiuixBasicComponent(
          title: stats.topTrack?.title ?? tr("还没有最常播放的歌曲"),
          summary: stats.topTrack == null
              ? tr("开始播放后，这里会显示真实统计")
              : '${stats.topTrack!.artists.join(' / ')} · '
                    '${tr("播放 {0} 次 · ", [stats.topTrackPlayCount])}'
                    '${tr("共 {0} 首", [stats.uniqueTrackCount])}',
          startAction: const LibraryIconBadge(
            icon: Icons.equalizer_rounded,
            size: 48,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 24, 4, 10),
        child:
            playlistHeading ??
            Row(
              children: [
                Expanded(
                  child: Text(tr("我的歌单"), style: theme.textStyles.title3),
                ),
                ...playlistActions,
              ],
            ),
      ),
      if ((playlistCount ?? playlists.length) == 0)
        BakaCard(
          insideMargin: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('把喜欢的歌曲，放在一起。'), style: theme.textStyles.subtitle),
              const SizedBox(height: 8),
              Text(tr('在歌曲菜单中选择加入歌单，慢慢整理自己的收藏。')),
              if (onCreatePlaylist != null) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onCreatePlaylist,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(tr('创建歌单')),
                ),
              ],
            ],
          ),
        )
      else
        ...playlists,
    ];
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: buildItems(context),
  );
}
