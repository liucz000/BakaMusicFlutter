import 'package:flutter/material.dart';

import 'track_artwork.dart';

/// Presentation only: each source retains its own identity and playback actions.
class MusicTrackRow extends StatelessWidget {
  const MusicTrackRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.surface,
    this.maxTitleLines = 1,
    this.isCurrent = false,
    this.isLocated = false,
    this.currentColor,
    this.currentLabel,
    this.animateArrival = true,
    this.compact = false,
  });

  final String title;
  final Widget? subtitle, leading, trailing;
  final VoidCallback? onTap;
  final bool selected;
  final Color? surface;
  final int maxTitleLines;
  final bool isCurrent, isLocated;
  final Color? currentColor;
  final String? currentLabel;
  final bool animateArrival;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final title = Text(
      this.title,
      maxLines: maxTitleLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: isCurrent
            ? currentColor ?? colors.primary
            : selected
            ? colors.primary
            : colors.onSurface,
      ),
    );
    final row = Material(
      color: isLocated
          ? Color.alphaBlend(
              (currentColor ?? colors.primary).withValues(alpha: .11),
              surface ?? Colors.transparent,
            )
          : surface ?? Colors.transparent,
      animationDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : currentColor != null
          ? const Duration(milliseconds: 350)
          : kThemeChangeDuration,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            compact ? 5 : 10,
            4,
            compact ? 5 : 10,
          ),
          child: Row(
            children: [
              leading ?? const TrackArtwork(size: 50),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (isCurrent)
                      Row(
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            size: 14,
                            color: currentColor ?? colors.primary,
                            semanticLabel: currentLabel,
                          ),
                          const SizedBox(width: 5),
                          Expanded(child: title),
                        ],
                      )
                    else
                      title,
                    if (subtitle != null) ...[
                      const SizedBox(height: 5),
                      DefaultTextStyle(
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.onSurfaceVariant,
                        ),
                        child: subtitle!,
                      ),
                    ],
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
    if (currentColor == null ||
        !animateArrival ||
        MediaQuery.disableAnimationsOf(context)) {
      return row;
    }
    // Rounded Material surfaces do not interpolate their background color.
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: row.color),
      duration: const Duration(milliseconds: 350),
      builder: (context, color, child) => Material(
        color: color,
        borderRadius: row.borderRadius,
        clipBehavior: row.clipBehavior,
        child: child,
      ),
      child: row.child,
    );
  }
}
