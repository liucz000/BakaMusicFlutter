import 'package:flutter/material.dart';

enum TrackDownloadIconKind { lyrics, cover }

/// Object + download arrow, drawn on the same 24px grid as menu icons.
/// The surrounding menu label supplies the accessible name.
class TrackDownloadIcon extends StatelessWidget {
  const TrackDownloadIcon(this.kind, {super.key});

  final TrackDownloadIconKind kind;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final color = theme.color ?? Theme.of(context).colorScheme.onSurface;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(theme.size ?? 24),
        painter: _TrackDownloadPainter(
          kind,
          color.withValues(alpha: color.a * (theme.opacity ?? 1)),
        ),
      ),
    );
  }
}

class _TrackDownloadPainter extends CustomPainter {
  const _TrackDownloadPainter(this.kind, this.color);

  final TrackDownloadIconKind kind;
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

    if (kind == TrackDownloadIconKind.lyrics) {
      // Folded lyric sheet; leave the lower-right corner open for the arrow.
      canvas.drawPath(
        Path()
          ..moveTo(11, 21)
          ..lineTo(5, 21)
          ..quadraticBezierTo(3, 21, 3, 19)
          ..lineTo(3, 5)
          ..quadraticBezierTo(3, 3, 5, 3)
          ..lineTo(13, 3)
          ..lineTo(18, 8)
          ..lineTo(18, 10)
          ..moveTo(13, 3)
          ..lineTo(13, 8)
          ..lineTo(18, 8),
        pen,
      );
      for (final y in [11.0, 14.5, 18.0]) {
        canvas.drawLine(Offset(6.5, y), Offset(y == 11 ? 12 : 10, y), pen);
      }
    } else {
      // Square album artwork with a sun and a mountain silhouette.
      canvas.drawPath(
        Path()
          ..moveTo(11, 20)
          ..lineTo(5, 20)
          ..quadraticBezierTo(3, 20, 3, 18)
          ..lineTo(3, 5)
          ..quadraticBezierTo(3, 3, 5, 3)
          ..lineTo(18, 3)
          ..quadraticBezierTo(20, 3, 20, 5)
          ..lineTo(20, 10)
          ..moveTo(3, 16)
          ..lineTo(8, 11)
          ..lineTo(12, 15)
          ..lineTo(14, 13),
        pen,
      );
      canvas.drawCircle(const Offset(14.5, 7.5), 1.3, pen);
    }

    // Shared download sign, without an opaque badge (works on any surface).
    canvas.drawPath(
      Path()
        ..moveTo(18, 13)
        ..lineTo(18, 21)
        ..moveTo(14.5, 17.5)
        ..lineTo(18, 21)
        ..lineTo(21.5, 17.5),
      pen,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TrackDownloadPainter oldDelegate) =>
      kind != oldDelegate.kind || color != oldDelegate.color;
}
