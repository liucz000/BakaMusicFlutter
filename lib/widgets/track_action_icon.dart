import 'package:flutter/material.dart';

enum TrackActionIconKind {
  favorite,
  favoriteFilled,
  addToPlaylist,
  playNext,
  download,
  searchLyrics,
  searchCover,
}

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
      case TrackActionIconKind.favorite:
      case TrackActionIconKind.favoriteFilled:
        final heart = Path()
          ..moveTo(12, 21)
          ..cubicTo(9, 18.5, 3, 14, 3, 8)
          ..cubicTo(3, 2.5, 9, 1.5, 12, 6)
          ..cubicTo(15, 1.5, 21, 2.5, 21, 8)
          ..cubicTo(21, 14, 15, 18.5, 12, 21)
          ..close();
        if (kind == TrackActionIconKind.favoriteFilled) {
          canvas.drawPath(heart, Paint()..color = color);
        }
        canvas.drawPath(heart, pen);
      case TrackActionIconKind.addToPlaylist:
        for (final y in [4.0, 10.0, 16.0]) {
          canvas.drawLine(Offset(3, y), Offset(y == 4 ? 21 : 12, y), pen);
        }
        canvas.drawLine(const Offset(17, 13), const Offset(17, 21), pen);
        canvas.drawLine(const Offset(13, 17), const Offset(21, 17), pen);
      case TrackActionIconKind.download:
        canvas.drawPath(
          Path()
            ..moveTo(12, 3)
            ..lineTo(12, 16)
            ..moveTo(7, 11)
            ..lineTo(12, 16)
            ..lineTo(17, 11)
            ..moveTo(3, 16)
            ..lineTo(3, 21)
            ..lineTo(21, 21)
            ..lineTo(21, 16),
          pen,
        );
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
      case TrackActionIconKind.searchCover:
        // Both search objects reserve the upper-right corner for the same
        // magnifier. Downloads keep their arrow in the lower-right corner.
        canvas.drawPath(
          Path()
            ..moveTo(9, 3)
            ..lineTo(5, 3)
            ..quadraticBezierTo(3, 3, 3, 5)
            ..lineTo(3, 19)
            ..quadraticBezierTo(3, 21, 5, 21)
            ..lineTo(18, 21)
            ..quadraticBezierTo(20, 21, 20, 19)
            ..lineTo(20, 14),
          pen,
        );
        if (kind == TrackActionIconKind.searchLyrics) {
          for (final y in [11.0, 14.5, 18.0]) {
            canvas.drawLine(Offset(6.5, y), Offset(y == 11 ? 10 : 15, y), pen);
          }
        } else {
          canvas.drawCircle(const Offset(7, 8), 1.3, pen);
          canvas.drawPath(
            Path()
              ..moveTo(3, 17)
              ..lineTo(8, 12)
              ..lineTo(13, 17)
              ..lineTo(16, 14)
              ..lineTo(20, 18),
            pen,
          );
        }
        canvas.drawCircle(const Offset(16, 6), 4, pen);
        canvas.drawLine(const Offset(19, 9), const Offset(22, 12), pen);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TrackActionPainter oldDelegate) =>
      kind != oldDelegate.kind || color != oldDelegate.color;
}
