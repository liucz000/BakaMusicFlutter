import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Retain elapsed time beside the seek preview, as in the glow player.
/// Position ticks rebuild text only when the displayed second changes.
class PlayerTimeLabels extends StatefulWidget {
  const PlayerTimeLabels({
    super.key,
    required this.position,
    required this.duration,
    this.previewPositionMs,
    this.color,
  });

  final ValueListenable<Duration> position;
  final Duration duration;
  final double? previewPositionMs;
  final Color? color;

  @override
  State<PlayerTimeLabels> createState() => _PlayerTimeLabelsState();
}

class _PlayerTimeLabelsState extends State<PlayerTimeLabels> {
  late (int, int, int?) _seconds;

  (int, int, int?) _readSeconds() {
    final total = widget.duration.inMilliseconds.clamp(0, 0x7fffffffffffffff);
    final elapsed = widget.position.value.inMilliseconds.clamp(0, total);
    final preview = widget.previewPositionMs;
    return (
      elapsed ~/ 1000,
      preview == null ? (total - elapsed) ~/ 1000 : total ~/ 1000,
      preview == null
          ? null
          : (preview.isFinite ? preview : 0).clamp(0, total).toInt() ~/ 1000,
    );
  }

  @override
  void initState() {
    super.initState();
    _seconds = _readSeconds();
    widget.position.addListener(_onPosition);
  }

  void _onPosition() {
    final next = _readSeconds();
    if (next != _seconds) setState(() => _seconds = next);
  }

  @override
  void didUpdateWidget(PlayerTimeLabels oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) {
      oldWidget.position.removeListener(_onPosition);
      widget.position.addListener(_onPosition);
    }
    _seconds = _readSeconds();
  }

  @override
  void dispose() {
    widget.position.removeListener(_onPosition);
    super.dispose();
  }

  static String _format(int seconds) {
    final minutesAndSeconds =
        '${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}:'
        '${(seconds % 60).toString().padLeft(2, '0')}';
    final hours = seconds ~/ 3600;
    return hours == 0 ? minutesAndSeconds : '$hours:$minutesAndSeconds';
  }

  @override
  Widget build(BuildContext context) {
    final foreground =
        widget.color?.withValues(alpha: 1) ??
        Theme.of(context).colorScheme.onSurface;
    final preview = _seconds.$3;
    return Row(
      children: [
        Expanded(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  _format(_seconds.$1),
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  style: TextStyle(
                    fontSize: 14,
                    color: foreground.withValues(
                      alpha: preview == null ? .72 : .48,
                    ),
                  ),
                ),
              ),
              if (preview != null) ...[
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    _format(preview),
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    style: TextStyle(
                      fontSize: 14,
                      color: foreground.withValues(alpha: .82),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${preview == null ? '-' : ''}${_format(_seconds.$2)}',
          maxLines: 1,
          style: TextStyle(
            fontSize: 14,
            color: foreground.withValues(alpha: .72),
          ),
        ),
      ],
    );
  }
}
