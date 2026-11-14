import 'package:flutter/material.dart';

import 'realtime_pv_model.dart';

/// Renders the native item-local command buffer. Motion, grid placement,
/// clipping geometry and opacity are evaluated in Rust.
abstract final class RealtimePvGraphicsPainter {
  static Path? clipPath(List<double> frame, int offset) {
    if (frame[offset] == 0) return null;
    final path = Path();
    final count = frame[offset + 1].round();
    for (var i = 0; i < count; i++) {
      final c =
          offset +
          RealtimePvModel.graphicsHeaderSize +
          i * RealtimePvModel.graphicsCommandWidth;
      switch (frame[c].round()) {
        case 1:
          path.addRect(
            Rect.fromLTWH(
              frame[c + 1],
              frame[c + 2],
              frame[c + 3],
              frame[c + 4],
            ),
          );
        case 2:
          path.addOval(
            Rect.fromCircle(
              center: Offset(frame[c + 1], frame[c + 2]),
              radius: frame[c + 3],
            ),
          );
        case 3:
          path.addPolygon(_points(frame, c), true);
      }
    }
    return path;
  }

  static List<Offset> _points(List<double> frame, int c) => [
    for (var j = 0; j < 4; j++)
      Offset(frame[c + 1 + j * 2], frame[c + 2 + j * 2]),
  ];

  static void paintPost(
    Canvas canvas,
    List<double> frame,
    int offset,
    Color accent,
  ) {
    final count = frame[offset + 2].round();
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      final c =
          offset +
          RealtimePvModel.graphicsHeaderSize +
          (RealtimePvModel.graphicsCapacity + i) *
              RealtimePvModel.graphicsCommandWidth;
      paint
        ..color = accent.withValues(alpha: frame[c + 9].clamp(0, 1))
        ..style = frame[c + 10] > 0 ? PaintingStyle.stroke : PaintingStyle.fill
        ..strokeWidth = frame[c + 10];
      switch (frame[c].round()) {
        case 1:
          canvas.drawRect(
            Rect.fromLTWH(
              frame[c + 1],
              frame[c + 2],
              frame[c + 3],
              frame[c + 4],
            ),
            paint,
          );
        case 2:
          canvas.drawCircle(
            Offset(frame[c + 1], frame[c + 2]),
            frame[c + 3],
            paint,
          );
        case 3:
          canvas.drawPath(Path()..addPolygon(_points(frame, c), true), paint);
      }
    }
  }
}
