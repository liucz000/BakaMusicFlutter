import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../data/model/models.dart';
import 'music_video_badge.dart';
import 'track_artwork.dart';
import 'saved_track_artwork.dart';
import 'music_track_row.dart';

/// Show one factual badge, capped at HR; source-wide capabilities are not proof
/// that an individual track is available at that quality.
String? trackQualityBadge(Track track) {
  if (track.isLocal) {
    final value = track.raw['localQuality'];
    return const {'HR', 'SQ', 'HQ'}.contains(value) ? value as String : null;
  }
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
      'dts',
      'atmos',
      'atmos_plus',
      'atmos_pro',
      'atmos_ultra',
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
    this.leading,
    this.subtitle,
    this.trailing,
    this.selected = false,
    this.surface,
  });
  final Track track;
  final VoidCallback? onTap;
  final VoidCallback? onMore;
  final Widget? leading, subtitle, trailing;
  final bool selected;
  final Color? surface;
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final colors = Theme.of(context).colorScheme;
    final badge = trackQualityBadge(track);
    return MusicTrackRow(
      title: track.title,
      onTap: onTap,
      selected: selected,
      surface: surface,
      leading:
          leading ??
          (track.isLocal
              ? SavedTrackArtwork(track: track, size: 50)
              : TrackArtwork(url: track.artwork, size: 50, radius: 12)),
      subtitle: Row(
        children: [
          if (badge != null)
            Container(
              margin: const EdgeInsets.only(right: 6),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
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
            child:
                subtitle ??
                Text(
                  [
                    track.artists.join(' / '),
                    if (track.album?.isNotEmpty ?? false) track.album!,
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
      trailing:
          trailing ??
          (onMore == null
              ? null
              : IconButton(
                  tooltip: tr('歌曲选项'),
                  onPressed: onMore,
                  icon: const Icon(Icons.more_vert_rounded, size: 21),
                )),
    );
  }
}
