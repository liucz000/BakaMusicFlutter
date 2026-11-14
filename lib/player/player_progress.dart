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
  });

  final ValueListenable<Duration> position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Color? labelColor;

  @override
  State<PlayerProgress> createState() => _PlayerProgressState();
}

class _PlayerProgressState extends State<PlayerProgress> {
  double? _previewPositionMs;

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds;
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
              value: total == 0 ? 0 : shown / total,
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
