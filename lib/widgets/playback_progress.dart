import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../services/player_service.dart';

/// Only the progress surface subscribes to playback position updates.
class PlaybackProgress extends StatelessWidget {
  const PlaybackProgress({super.key, this.circular = false});

  final bool circular;

  @override
  Widget build(BuildContext context) {
    final player = PlayerService.instance;
    final colors = MiuixTheme.of(context).colors;
    return RepaintBoundary(
      child: ValueListenableBuilder(
        valueListenable: player.currentTrack,
        builder: (context, track, _) => StreamBuilder<Duration?>(
          stream: player.durationStream,
          initialData: player.duration,
          builder: (context, duration) => StreamBuilder<Duration>(
            stream: player.positionStream,
            initialData: player.position,
            builder: (context, position) {
              final total =
                  duration.data?.inMilliseconds ?? track?.durationMs ?? 0;
              final value = track == null || total <= 0
                  ? 0.0
                  : ((position.data?.inMilliseconds ?? 0) / total).clamp(
                      0.0,
                      1.0,
                    );
              final background = colors.onSurface.withValues(alpha: .10);
              if (circular) {
                return CircularProgressIndicator(
                  value: value,
                  strokeWidth: 3,
                  strokeCap: StrokeCap.round,
                  color: colors.primary,
                  backgroundColor: background,
                );
              }
              return LinearProgressIndicator(
                value: value,
                minHeight: 2.5,
                borderRadius: BorderRadius.circular(2),
                color: colors.primary.withValues(alpha: .8),
                backgroundColor: background,
                stopIndicatorRadius: 0,
                trackGap: 0,
              );
            },
          ),
        ),
      ),
    );
  }
}
