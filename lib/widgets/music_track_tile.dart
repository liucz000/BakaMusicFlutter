import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart' show MiuixTheme;

import '../data/model/models.dart';
import 'batch_selection.dart';
import 'current_track_locator.dart';
import 'music_video_badge.dart';
import 'track_artwork.dart';
import 'saved_track_artwork.dart';
import 'music_track_row.dart';
import 'quality_abbreviation.dart';

/// Show one per-track badge in DB > VN > HR > SQ > HQ order. Source-wide
/// capabilities are not proof that a track is available at that quality.
String? trackQualityBadge(Track track) {
  if (track.isLocal) {
    return localQualityAbbreviation(track.raw['localQuality']);
  }
  final q = track.raw['qualities'];
  final source = track.raw['source'];
  final qualityRank = _qualityBadgeRank(q);
  final sourceRank = _qualityBadgeRank(source);
  final rank = qualityRank < sourceRank ? qualityRank : sourceRank;
  return rank < 5 ? const ['DB', 'VN', 'HR', 'SQ', 'HQ'][rank] : null;
}

// Only the strongest known key matters. Avoid building a combined key set for
// each visible row, but retain key stringification and ignore metadata values.
int _qualityBadgeRank(Object? metadata) {
  var best = 5;
  if (metadata is Map) {
    for (final key in metadata.keys) {
      final rank = switch (key.toString()) {
        'dolby' => 0,
        'vinyl' => 1,
        'hires' || 'flac24bit' => 2,
        'flac' => 3,
        '320k' => 4,
        _ => 5,
      };
      if (rank < best) best = rank;
    }
  }
  return best;
}

class MusicTrackTile extends StatelessWidget {
  const MusicTrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.onMore,
    this.onLongPress,
    this.leading,
    this.subtitle,
    this.trailing,
    this.selected = false,
    this.selecting = false,
    this.selectionEnabled = true,
    this.onToggleSelected,
    this.onSelectRange,
    this.surface,
    this.compact = false,
  });
  final Track track;
  final VoidCallback? onTap;
  final VoidCallback? onMore;
  final VoidCallback? onLongPress;
  final Widget? leading, subtitle, trailing;
  final bool selected;
  final bool selecting, selectionEnabled;
  final VoidCallback? onToggleSelected;
  final VoidCallback? onSelectRange;
  final Color? surface;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final colors = Theme.of(context).colorScheme;
    final badge = trackQualityBadge(track);
    final selectionColor = MiuixTheme.of(context).colors.primary;
    final presentation = CurrentTrackPresentation.maybeOf(context);
    final row = MusicTrackRow(
      compact: compact,
      title: track.title,
      isCurrent: presentation?.isCurrent(track) ?? false,
      isLocated: !selecting && (presentation?.isLocated(track) ?? false),
      currentColor: presentation == null ? null : selectionColor,
      currentLabel: tr('当前播放'),
      animateArrival: !selecting,
      onTap: selecting ? (selectionEnabled ? onToggleSelected : null) : onTap,
      selected: selected,
      surface: selecting && selected
          ? Color.alphaBlend(
              selectionColor.withValues(alpha: .18),
              surface ?? colors.surface,
            )
          : surface,
      leading: IgnorePointer(
        ignoring: selecting,
        child:
            leading ??
            (track.isLocal
                ? SavedTrackArtwork(track: track, size: 50)
                : TrackArtwork(url: track.artwork, size: 50, radius: 12)),
      ),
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
      trailing: selecting
          ? const SizedBox.shrink()
          : trailing ??
                (onMore == null
                    ? null
                    : IconButton(
                        tooltip: tr('歌曲选项'),
                        onPressed: onMore,
                        icon: const Icon(Icons.more_vert_rounded, size: 21),
                      )),
    );
    return selecting
        ? BatchSelectionGesture(
            enabled: selectionEnabled,
            onRangeSelect: onSelectRange,
            child: Semantics(
              selected: selected,
              enabled: selectionEnabled,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: selected
                      ? Border.all(color: selectionColor.withValues(alpha: .65))
                      : null,
                ),
                child: row,
              ),
            ),
          )
        : onLongPress == null
        ? row
        : GestureDetector(
            behavior: HitTestBehavior.translucent,
            onLongPress: onLongPress,
            child: TooltipTheme(
              // Artwork play-button tooltips must not consume the row's hold.
              data: TooltipTheme.of(context)
                  .copyWith(triggerMode: TooltipTriggerMode.manual),
              child: row,
            ),
          );
  }
}
