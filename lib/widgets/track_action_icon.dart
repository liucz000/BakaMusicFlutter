import 'package:flutter/material.dart';

enum TrackActionIconKind { playNext, searchLyrics }

/// Action-specific vectors matching the download icons' 24px grid and stroke.
/// The menu label supplies semantics; artwork inherits size, color and opacity.
class TrackActionIcon extends StatelessWidget {
  const TrackActionIcon(this.kind, {super.key});

  final TrackActionIconKind kind;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final color = theme.color ?? Theme.of(context).colorScheme.onSurface;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(theme.size ?? 24),
        painter: _TrackActionPainter(
          kind,
          color.withValues(alpha: color.a * (theme.opacity ?? 1)),
        ),
      ),
    );
  }
}

class _TrackActionPainter extends CustomPainter {
  const _TrackActionPainter(this.kind, this.color);

  final TrackActionIconKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (kind) {
      case TrackActionIconKind.playNext:
        // Current playback above two queued tracks. A bent arrow inserts at
        // the first queued row, rather than implying an immediate skip.
        canvas.drawPath(
          Path()
            ..moveTo(3, 3)
            ..lineTo(7, 5.5)
            ..lineTo(3, 8)
            ..close(),
          pen,
        );
        canvas.drawLine(const Offset(10, 5.5), const Offset(15, 5.5), pen);
        canvas.drawLine(const Offset(3, 13), const Offset(11, 13), pen);
        canvas.drawLine(const Offset(3, 20), const Offset(18, 20), pen);
        canvas.drawPath(
          Path()
            ..moveTo(21, 4)
            ..lineTo(21, 11)
            ..quadraticBezierTo(21, 13, 19, 13)
            ..lineTo(15, 13)
            ..moveTo(18, 10)
            ..lineTo(15, 13)
            ..lineTo(18, 16),
          pen,
        );
      case TrackActionIconKind.searchLyrics:
        // Same folded lyric sheet as lyric download, with a magnifier instead
        // of an arrow. The open corner keeps both silhouettes legible at 20px.
        canvas.drawPath(
          Path()
            ..moveTo(10, 21)
            ..lineTo(5, 21)
            ..quadraticBezierTo(3, 21, 3, 19)
            ..lineTo(3, 5)
            ..quadraticBezierTo(3, 3, 5, 3)
            ..lineTo(13, 3)
            ..lineTo(18, 8)
            ..lineTo(18, 9)
            ..moveTo(13, 3)
            ..lineTo(13, 8)
            ..lineTo(18, 8),
          pen,
        );
        for (final y in [11.0, 14.5, 18.0]) {
          canvas.drawLine(Offset(6.5, y), Offset(9, y), pen);
        }
        canvas.drawCircle(const Offset(16, 15), 4, pen);
        canvas.drawLine(const Offset(19, 18), const Offset(22, 21), pen);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TrackActionPainter oldDelegate) =>
      kind != oldDelegate.kind || color != oldDelegate.color;
}
