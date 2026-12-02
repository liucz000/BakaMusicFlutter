import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../widgets/baka_card.dart';
import 'library_icon_badge.dart';

/// Shared presentation for local and online playlists; owners retain their actions.
class LibraryPlaylistCard extends StatelessWidget {
  const LibraryPlaylistCard({
    super.key,
    required this.title,
    required this.trackCount,
    this.artwork,
    this.endActions = const [],
    this.onOpen,
    this.selected = false,
  });
  final String title;
  final int trackCount;
  final Widget? artwork;
  final List<Widget> endActions;
  final VoidCallback? onOpen;
  final bool selected;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: ShapeDecoration(
        shape: MiuixSquircleBorder(
          cornerRadius: MiuixCardDefaults.cornerRadius,
          side: BorderSide(
            color: selected
                ? MiuixTheme.of(context).colors.primary.withValues(alpha: .65)
                : Colors.transparent,
          ),
        ),
      ),
      child: BakaCard(
        colors: selected
            ? MiuixCardColors(
                color: Color.alphaBlend(
                  MiuixTheme.of(context).colors.primary.withValues(alpha: .22),
                  MiuixTheme.of(context).colors.surface,
                ),
                contentColor: MiuixTheme.of(context).colors.onSurface,
              )
            : null,
        child: MiuixBasicComponent(
          title: title,
          summary: tr('{0} 首歌曲', [trackCount]),
          startAction:
              artwork ??
              const LibraryIconBadge(icon: Icons.queue_music_rounded, size: 48),
          endActions: endActions,
          onClick: onOpen,
        ),
      ),
    ),
  );
}
