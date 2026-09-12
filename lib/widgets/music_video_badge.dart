import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../data/model/models.dart';
import '../rust/bridge.dart';

class MusicVideoBadge extends StatelessWidget {
  const MusicVideoBadge({super.key, required this.track, this.color});
  final Track track;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    if (!RustBridge.isReady) return const SizedBox.shrink();
    final tint = color ?? Theme.of(context).colorScheme.primary;
    return ValueListenableBuilder<int>(
      valueListenable: RustBridge.instance.catalogRevision,
      builder: (context, _, _) {
        if (!RustBridge.instance.canPlayMusicVideo(track)) {
          return const SizedBox.shrink();
        }
        return Semantics(
          label: tr("有 MV"),
          child: Container(
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              border: Border.all(color: tint.withValues(alpha: .65)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              'MV',
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                color: tint,
              ),
            ),
          ),
        );
      },
    );
  }
}
