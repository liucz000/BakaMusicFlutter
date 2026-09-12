import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../data/model/models.dart';
import 'music_video_badge.dart';
import 'track_artwork.dart';

/// Show one factual badge, capped at HR; source-wide capabilities are not proof
/// that an individual track is available at that quality.
String? trackQualityBadge(Track track) {
  final q = track.raw['qualities'];
  final source = track.raw['source'];
  final keys = <String>{
    if (q is Map) ...q.keys.map((k) => k.toString()),
    if (source is Map) ...source.keys.map((k) => k.toString()),
  };
  if (keys.any(
    const {
      'hires',
      'flac24bit',
      'master',
      'vinyl',
      'dolby',
      'atmos',
      'atmos_plus',
    }.contains,
  )) {
    return 'HR';
  }
  if (keys.contains('flac')) return 'SQ';
  if (keys.contains('320k')) return 'HQ';
  return null;
}

class MusicTrackTile extends StatelessWidget {
  const MusicTrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.onMore,
    this.selected = false,
    this.surface,
  });
  final Track track;
  final VoidCallback onTap;
  final VoidCallback? onMore;
  final bool selected;
  final Color? surface;
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final colors = Theme.of(context).colorScheme;
    final badge = trackQualityBadge(track);
    return Material(
      color: surface ?? Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
            children: [
              TrackArtwork(url: track.artwork, size: 50, radius: 12),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: selected ? colors.primary : colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        if (badge != null)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: colors.primary.withValues(alpha: .65),
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              badge,
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: colors.primary,
                              ),
                            ),
                          ),
                        MusicVideoBadge(track: track),
                        Expanded(
                          child: Text(
                            [
                              track.artists.join(' / '),
                              if (track.album?.isNotEmpty ?? false)
                                track.album!,
                            ].where((v) => v.isNotEmpty).join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (onMore != null)
                IconButton(
                  tooltip: tr("歌曲选项"),
                  onPressed: onMore,
                  icon: const Icon(Icons.more_vert_rounded, size: 21),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
