import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'player_seek_slider.dart';
import 'player_time_labels.dart';

/// Owns drag previews so seeking never rebuilds the surrounding player page.
class PlayerProgress extends StatefulWidget {
  const PlayerProgress({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.labelColor,
    this.identity,
  });

  final ValueListenable<Duration> position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Color? labelColor;
  final Object? identity;

  @override
  State<PlayerProgress> createState() => _PlayerProgressState();
}

class _PlayerProgressState extends State<PlayerProgress> {
  double? _previewPositionMs;

  @override
  void didUpdateWidget(PlayerProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position ||
        oldWidget.duration != widget.duration ||
        oldWidget.identity != widget.identity) {
      _previewPositionMs = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds.clamp(0, 0x7fffffffffffffff);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<Duration>(
          valueListenable: widget.position,
          builder: (context, position, _) {
            final shown =
                (_previewPositionMs ?? position.inMilliseconds.toDouble())
                    .clamp(0.0, total.toDouble());
            return PlayerSeekSlider(
              key: ValueKey((widget.position, total, widget.identity)),
              value: total == 0 ? 0 : shown / total,
              color: widget.labelColor?.withValues(alpha: 1),
              onChangeCancel: () {
                if (mounted && _previewPositionMs != null) {
                  setState(() => _previewPositionMs = null);
                }
              },
              onChanged: total == 0
                  ? null
                  : (value) =>
                        setState(() => _previewPositionMs = value * total),
              onChangeEnd: total == 0
                  ? null
                  : (value) {
                      setState(() => _previewPositionMs = null);
                      widget.onSeek(
                        Duration(milliseconds: (value * total).round()),
                      );
                    },
            );
          },
        ),
        PlayerTimeLabels(
          position: widget.position,
          duration: widget.duration,
          previewPositionMs: _previewPositionMs,
          color: widget.labelColor,
        ),
      ],
    );
  }
}
