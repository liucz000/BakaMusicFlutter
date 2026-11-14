import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Keep the seek thumb at vsync while rebuilding text only when its displayed
/// seconds change. Preview, duration and backwards seeks still update at once.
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
  late (int, int) _seconds;

  (int, int) _readSeconds() {
    final total = widget.duration.inMilliseconds;
    final shown =
        (widget.previewPositionMs ??
                widget.position.value.inMilliseconds.toDouble())
            .clamp(0.0, total.toDouble())
            .round();
    return (shown ~/ 1000, (total - shown) ~/ 1000);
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
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(
        _format(_seconds.$1),
        style: TextStyle(fontSize: 12, color: widget.color ?? Colors.white54),
      ),
      Text(
        '-${_format(_seconds.$2)}',
        style: TextStyle(fontSize: 12, color: widget.color ?? Colors.white54),
      ),
    ],
  );
}
