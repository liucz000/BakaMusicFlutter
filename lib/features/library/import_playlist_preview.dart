import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../widgets/baka_card.dart';
import '../../widgets/track_artwork.dart';

/// A flow layout: actions grow with text and remain scrollable on small screens.
class ImportPlaylistPreview extends StatelessWidget {
  const ImportPlaylistPreview({
    super.key,
    required this.sheet,
    required this.busy,
    required this.saved,
    required this.onSave,
    required this.onOpen,
    required this.onContinue,
  });

  final Map<String, dynamic> sheet;
  final bool busy, saved;
  final VoidCallback onSave, onOpen, onContinue;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final count = (sheet['musicList'] as List).length;
    final total = (sheet['worksNum'] as num?)?.toInt() ?? count;
    final artist = sheet['artist']?.toString().trim() ?? '';
    final description = sheet['description']?.toString().trim() ?? '';
    final summary = theme.textStyles.body2.copyWith(
      color: theme.colors.onSurfaceVariantSummary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('歌单已解析', style: theme.textStyles.title3),
        const SizedBox(height: 20),
        BakaCard(
          insideMargin: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TrackArtwork(
                    url: sheet['artwork'] as String?,
                    size: 80,
                    radius: 18,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sheet['title'] as String,
                          style: theme.textStyles.title4,
                        ),
                        const SizedBox(height: 8),
                        Text('$count 首歌曲', style: theme.textStyles.body2),
                        if (artist.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(artist, style: summary),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (total > count) ...[
                const SizedBox(height: 16),
                Text(
                  '来源标注 $total 首，本次取得 $count 首。部分歌曲可能未返回或已去重。',
                  style: summary,
                ),
              ],
              if (description.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(description, style: summary),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        BakaCard(
          insideMargin: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MiuixButton(
                key: const ValueKey('import-save'),
                onPressed: busy || saved ? null : onSave,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                child: Text(
                  saved
                      ? '已保存到音乐库'
                      : busy
                      ? '正在保存…'
                      : '保存到音乐库',
                ),
              ),
              const SizedBox(height: 12),
              MiuixButton(
                key: const ValueKey('import-open'),
                onPressed: busy ? null : onOpen,
                child: const Text('打开歌单'),
              ),
              const SizedBox(height: 12),
              MiuixButton(
                key: const ValueKey('import-continue'),
                onPressed: busy ? null : onContinue,
                child: const Text('继续导入'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
