// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Original symmetric five-stroke waveform, sharing the toolbar's icon weight.
class AudioEffectsIcon extends StatelessWidget {
  const AudioEffectsIcon({
    super.key,
    this.color,
    this.size = 24,
    this.active = false,
  });
  final Color? color;
  final double size;
  final bool active;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: _WavePainter(
        color ??
            (active
                ? Theme.of(context).colorScheme.primary
                : IconTheme.of(context).color ??
                      Theme.of(context).colorScheme.onSurface),
      ),
    ),
  );
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = size.width / 11
      ..strokeCap = StrokeCap.round;
    const heights = [.24, .55, .85, .55, .24];
    for (var i = 0; i < heights.length; i++) {
      final x = size.width * (.14 + i * .18);
      final half = size.height * heights[i] / 2;
      canvas.drawLine(
        Offset(x, size.height / 2 - half),
        Offset(x, size.height / 2 + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter oldDelegate) => color != oldDelegate.color;
}
