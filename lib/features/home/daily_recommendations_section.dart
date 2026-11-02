import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/strings.dart';
import '../../services/plugin_discovery.dart';
import '../../widgets/track_artwork.dart';

class DailyRecommendationsSection extends StatelessWidget {
  const DailyRecommendationsSection({
    super.key,
    required this.daily,
    required this.loading,
    required this.compact,
    required this.onRetry,
    required this.onPlay,
    required this.onOpen,
  });
  final DailyRecommendations? daily;
  final bool loading, compact;
  final VoidCallback onRetry, onPlay, onOpen;

  Future<void> _connect(BuildContext context) async {
    final url = Uri.tryParse(daily?.connectUrl ?? '');
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty) {
      return;
    }
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      /* Offer the same destination without exposing a technical error. */
    }
    await Clipboard.setData(ClipboardData(text: url.toString()));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('连接网址已复制，请在浏览器中打开'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final state = daily?.state;
    final ready = state == 'ready' && daily!.tracks.isNotEmpty;
    final url = Uri.tryParse(daily?.connectUrl ?? '');
    final connect =
        (state == 'unconfigured' || state == 'login_required') &&
        url?.scheme == 'https' &&
        url!.host.isNotEmpty &&
        url.userInfo.isEmpty;
    final account = daily?.accountName ?? tr('音乐账号');
    final summary = loading
        ? tr('正在准备今天的音乐…')
        : switch (state) {
            'ready' => tr('{0} · 为你推荐', [daily!.date ?? '']),
            'unconfigured' => tr('连接{0}，开启你的每日推荐', [account]),
            'login_required' => tr('重新连接{0}，继续收听每日推荐', [account]),
            'blocked' => tr('此账号暂时无法使用每日推荐'),
            'updating' => tr('今日推荐正在更新，稍后再来听听'),
            _ => tr('今日推荐暂时无法加载，请重试'),
          };
    return Padding(
      key: const ValueKey('home-daily-recommendations'),
      padding: EdgeInsets.only(top: compact ? 14 : 24, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  daily?.title ?? tr('每日推荐'),
                  style: TextStyle(
                    fontSize: compact ? 20 : 23,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.5,
                  ),
                ),
              ),
              if (ready)
                TextButton(
                  key: const ValueKey('daily-view-all'),
                  onPressed: onOpen,
                  child: Text(tr('查看全部')),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            summary,
            style: TextStyle(
              fontSize: 12,
              color: colors.onSurfaceVariantSummary,
            ),
          ),
          const SizedBox(height: 16),
          if (loading)
            const LinearProgressIndicator(minHeight: 2)
          else if (ready) ...[
            for (final track in daily!.tracks.take(compact ? 2 : 3))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    TrackArtwork(
                      url: track.artwork,
                      size: compact ? 40 : 48,
                      radius: 12,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            track.artists.join(' / '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.onSurfaceVariantSummary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            MiuixButton(
              key: const ValueKey('daily-play-all'),
              onPressed: onPlay,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.play_arrow_rounded, size: 19),
                  const SizedBox(width: 6),
                  Text(tr('播放全部')),
                ],
              ),
            ),
          ] else if (connect)
            MiuixButton(
              onPressed: () => _connect(context),
              child: Text(
                state == 'login_required' ? tr('重新连接') : tr('连接{0}', [account]),
              ),
            )
          else if (state != 'blocked')
            TextButton(onPressed: onRetry, child: Text(tr('重新加载'))),
        ],
      ),
    );
  }
}
