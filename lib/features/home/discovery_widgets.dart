import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../plugins/plugin_display_name.dart';
import '../../services/plugin_discovery.dart';
import '../../ui/adaptive/adaptive_sheet.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../widgets/track_artwork.dart';
import '../../widgets/baka_category_tab.dart';

String discoveryTagTitle(Map<String, dynamic>? tag) =>
    tag == null || tag['id'] == '' ? tr('默认推荐') : tag['title'].toString();

Future<Map<String, dynamic>?> chooseDiscoveryTag(
  BuildContext context,
  RecommendationSession session,
) => showAppAdaptiveSheet<Map<String, dynamic>>(
  context,
  builder: (context) => AdaptiveSheetBody(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('歌单分类'),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: tr('关闭'),
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          Text(
            tr('选一种心情，让音乐陪你'),
            style: TextStyle(
              color: MiuixTheme.of(context).colors.onSurfaceVariantSummary,
            ),
          ),
          for (final group in [
            DiscoveryGroup(tr('发现'), [
              {'id': '', 'title': tr('默认推荐')},
              ...session.pinned,
            ]),
            ...session.groups,
            DiscoveryGroup(
              tr('其他分类'),
              session.all
                  .where(
                    (tag) =>
                        !session.pinned.any(
                          (item) => item['id'] == tag['id'],
                        ) &&
                        !session.groups.any(
                          (group) => group.items.any(
                            (item) => item['id'] == tag['id'],
                          ),
                        ),
                  )
                  .toList(),
            ),
          ])
            if (group.items.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 22, bottom: 10),
                child: Text(
                  group.title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in group.items)
                    BakaFilterChip(
                      label: Text(discoveryTagTitle(tag)),
                      selected: session.selected['id'] == tag['id'],
                      onSelected: (_) => Navigator.pop(context, tag),
                    ),
                ],
              ),
            ],
        ],
      ),
    ),
  ),
);

class DiscoveryTags extends StatelessWidget {
  const DiscoveryTags({
    super.key,
    required this.session,
    required this.onSelected,
    required this.onChoose,
  });
  final RecommendationSession session;
  final ValueChanged<Map<String, dynamic>> onSelected;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: BakaCategoryTab(
              icon: const Icon(Icons.tune_rounded, size: 17),
              label: Text(tr('全部分类')),
              selected: false,
              onSelected: (_) => onChoose(),
            ),
          ),
          for (final tag in [
            session.selected,
            ...session.pinned.where(
              (tag) => tag['id'] != session.selected['id'],
            ),
          ])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: BakaCategoryTab(
                label: Text(discoveryTagTitle(tag)),
                selected: tag['id'] == session.selected['id'],
                onSelected: (_) => onSelected(tag),
              ),
            ),
        ],
      ),
    ),
  );
}

/// Presentation of optional provider metadata; raw references remain untouched.
class DiscoveryMetadata {
  DiscoveryMetadata(MusicEntity entity) {
    final raw = entity.raw;
    int? count(List<String> keys) {
      for (final key in keys) {
        final value = raw[key];
        if (value is! num && value is! String) continue;
        final number = num.tryParse(
          value.toString().replaceAll(',', '').trim(),
        );
        if (number != null &&
            number.isFinite &&
            number >= 0 &&
            number == number.truncateToDouble() &&
            number <= 9007199254740991) {
          return number.toInt();
        }
      }
      return null;
    }

    String shortCount(int value) {
      if (activeLanguage == 'en') {
        final divisor = value >= 1000000000
            ? 1000000000
            : value >= 1000000
            ? 1000000
            : value >= 1000
            ? 1000
            : 1;
        if (divisor == 1) return '$value';
        final number = (value / divisor)
            .toStringAsFixed(1)
            .replaceFirst(RegExp(r'\.0$'), '');
        return '$number${divisor == 1000000000
            ? 'B'
            : divisor == 1000000
            ? 'M'
            : 'K'}';
      }
      final divisor = value >= 100000000
          ? 100000000
          : value >= 10000
          ? 10000
          : 1;
      if (divisor == 1) return '$value';
      final number = (value / divisor)
          .toStringAsFixed(1)
          .replaceFirst(RegExp(r'\.0$'), '');
      return divisor == 100000000 ? tr('{0}亿', [number]) : tr('{0}万', [number]);
    }

    final listeners = count(['listenCount', 'listenerCount']);
    final plays = count(['playCount', 'play_count', 'listennum', 'playcnt']);
    countLabel = listeners != null
        ? shortCount(listeners)
        : plays != null
        ? shortCount(plays)
        : null;
    popularity = listeners != null
        ? tr('{0}人听过', [shortCount(listeners)])
        : plays != null
        ? tr('{0}次播放', [shortCount(plays)])
        : null;
    // Some providers already supply a compact count or a chart heat label.
    final heat = raw['playCount'];
    if (popularity == null &&
        heat is String &&
        heat.trim().isNotEmpty &&
        heat.length <= 40 &&
        num.tryParse(heat.trim().replaceAll(',', '')) == null &&
        !const ['NaN', 'Infinity', '-Infinity'].contains(heat.trim())) {
      countLabel = heat.trim();
      popularity = tr('热度 {0}', [heat.trim()]);
    }
  }

  String? popularity, countLabel;
}

class _DiscoveryCover extends StatelessWidget {
  const _DiscoveryCover({
    required this.entity,
    required this.size,
    required this.radius,
  });
  final MusicEntity entity;
  final double size, radius;

  @override
  Widget build(BuildContext context) {
    final metadata = DiscoveryMetadata(entity);
    return Stack(
      children: [
        TrackArtwork(url: entity.artwork, size: size, radius: radius),
        if (metadata.countLabel != null)
          Positioned(
            right: 6,
            bottom: 6,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: size - 12),
              child: Tooltip(
                message: metadata.popularity!,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x73000000),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    metadata.countLabel!,
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.3),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class DiscoverySheetCard extends StatelessWidget {
  const DiscoverySheetCard({
    super.key,
    required this.entity,
    required this.size,
    required this.onTap,
    this.compact = false,
  });
  final MusicEntity entity;
  final double size;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: entity.title,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _DiscoveryCover(entity: entity, size: size, radius: 12),
              SizedBox(height: compact ? 8 : 10),
              Text(
                entity.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DiscoveryChartTile extends StatelessWidget {
  const DiscoveryChartTile({
    super.key,
    required this.entity,
    required this.index,
    required this.onTap,
    this.compact = false,
  });
  final MusicEntity entity;
  final int index;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: WallpaperScope.surface(context, colors.surfaceContainer),
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  child: Text(
                    '${index + 1}'.padLeft(2, '0'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: index < 3
                          ? colors.primary
                          : colors.onSurfaceVariantSummary,
                    ),
                  ),
                ),
                _DiscoveryCover(
                  entity: entity,
                  size: compact ? 48 : 64,
                  radius: 14,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entity.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        entity.description.isEmpty
                            ? pluginDisplayName(entity.providerId)
                            : entity.description,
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
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: colors.onSurfaceVariantSummary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DiscoveryHero extends StatelessWidget {
  const DiscoveryHero({
    super.key,
    required this.entity,
    required this.tag,
    required this.onTap,
    this.title,
    this.description,
  });
  final MusicEntity? entity;
  final String tag;
  final VoidCallback? onTap;
  final String? title, description;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return Material(
      color: WallpaperScope.surface(context, colors.surfaceContainer),
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final size = (bounds.maxWidth * .34).clamp(76.0, 160.0);
              if (MediaQuery.textScalerOf(context).scale(25) > 35) {
                return Row(
                  children: [
                    TrackArtwork(url: entity?.artwork, size: size, radius: 22),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tag,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.primary,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            title ?? entity?.title ?? tr('正在寻找好音乐…'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (description?.isNotEmpty == true) ...[
                            Text(
                              description!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.onSurfaceVariantSummary,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          Text(
                            tr('探索这张歌单 →'),
                            style: TextStyle(
                              color: colors.primary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tag,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.primary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          title ?? tr('循着心情\n发现好音乐'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 25,
                            fontWeight: FontWeight.w800,
                            height: 1.3,
                            letterSpacing: -.7,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          description ?? entity?.title ?? tr('正在寻找好音乐…'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariantSummary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          tr('探索这张歌单 →'),
                          style: TextStyle(
                            color: colors.primary,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Transform.rotate(
                    angle: .055,
                    child: TrackArtwork(
                      url: entity?.artwork,
                      size: size,
                      radius: 22,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
