import 'dart:math' as math;

import 'package:flutter/rendering.dart';

import 'player_visualization_settings.dart';

/// Paints native spectrum/motion output. Particle and string positions are pixels.
class PlayerVisualizationPainter extends CustomPainter {
  const PlayerVisualizationPainter({
    required this.levels,
    required this.style,
    required this.color,
    this.strings = const [],
    this.particles = const [],
    this.peaks = const [],
    this.rainbow = false,
    this.phase = 0,
    this.devicePixelRatio = 1,
    this.heightScale = 1,
  });

  final List<double> levels;
  final PlayerVisualizationStyle style;
  final Color color;
  final List<double> strings;
  final List<double> particles;
  final List<double> peaks;
  final bool rainbow;
  final double phase;
  final double devicePixelRatio;
  final double heightScale;

  double _level(int i) =>
      i < levels.length && levels[i].isFinite ? levels[i].clamp(0.0, 1.0) : 0;
  double get _dpr => devicePixelRatio > 0 ? devicePixelRatio : 1;
  Color _alpha(Color c, double a) => c.withValues(alpha: c.a * a);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || levels.isEmpty) return;
    if (rainbow) canvas.saveLayer(Offset.zero & size, Paint());
    switch (style) {
      case PlayerVisualizationStyle.flow:
        _flow(canvas, size);
      case PlayerVisualizationStyle.mirrored:
        _mirrored(canvas, size);
      case PlayerVisualizationStyle.particles:
        for (var i = 0; i + 3 < particles.length; i += 4) {
          canvas.drawCircle(
            Offset(particles[i] / _dpr, particles[i + 1] / _dpr),
            particles[i + 2] / _dpr,
            Paint()..color = _alpha(color, particles[i + 3].clamp(0, 1)),
          );
        }
      case PlayerVisualizationStyle.strings:
      case PlayerVisualizationStyle.bars:
      case PlayerVisualizationStyle.segmented:
        _columns(canvas, size);
      case PlayerVisualizationStyle.ripple:
        _ripple(canvas, size);
      case PlayerVisualizationStyle.cover:
        _cover(canvas, size);
      case PlayerVisualizationStyle.off:
      case PlayerVisualizationStyle.wave:
        break;
    }
    if (rainbow) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..blendMode = BlendMode.srcIn
          ..shader = const LinearGradient(
            colors: [
              Color(0xffff5252),
              Color(0xffffa726),
              Color(0xffffee58),
              Color(0xff66bb6a),
              Color(0xff26c6da),
              Color(0xff5c6bc0),
              Color(0xffab47bc),
            ],
          ).createShader(Offset.zero & size),
      );
      canvas.restore();
    }
  }

  void _flow(Canvas canvas, Size size) {
    if (levels.length < 2) return;
    Offset point(int i) {
      i = i.clamp(0, levels.length - 1);
      return Offset(
        i * size.width / (levels.length - 1),
        size.height * (1 - _level(i)),
      );
    }

    final path = Path()..moveTo(point(0).dx, point(0).dy);
    for (var i = 0; i < levels.length - 1; i++) {
      final start = point(i), end = point(i + 1);
      final c1 = start + (end - point(i - 1)) / 6;
      final c2 = end - (point(i + 2) - start) / 6;
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);
    }
    path.lineTo(size.width, size.height);
    path.lineTo(0, size.height);
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_alpha(color, 0), _alpha(color, .65)],
        ).createShader(Offset.zero & size),
    );
  }

  void _mirrored(Canvas canvas, Size size) {
    final slot = size.width / levels.length;
    final width = math.max(slot * .38, .75);
    final axis = size.height * .55, maximum = size.height * .43;
    final brush = Paint()
      ..shader =
          LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              _alpha(color, .62),
              const Color(0xffffffff).withValues(alpha: .86),
              _alpha(color, .62),
            ],
            stops: const [0, .5, 1],
          ).createShader(
            Rect.fromLTRB(0, axis - maximum, size.width, axis + maximum),
          );
    for (var i = 0; i < levels.length; i++) {
      final half = 1.1 + maximum * math.sqrt(_level(i));
      final x = (i + .5) * slot;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            x - width * .7,
            axis - half - 1,
            x + width * .7,
            axis + half + 1,
          ),
          Radius.circular(width / 2),
        ),
        Paint()..color = _alpha(color, .12),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(x - width / 2, axis - half, x + width / 2, axis + half),
          Radius.circular(width / 2),
        ),
        brush,
      );
    }
  }

  void _columns(Canvas canvas, Size size) {
    final slot = size.width / 64, width = size.width / 64 / 1.3;
    final paint = Paint()..color = _alpha(color, 180 / 255);
    for (var i = 0; i < 64; i++) {
      final x = i * slot + (slot - width) / 2;
      if (style == PlayerVisualizationStyle.strings) {
        final y = i < strings.length ? strings[i] / _dpr : size.height / 2;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y - 2 / _dpr, width, 4 / _dpr),
            Radius.circular(10 / _dpr),
          ),
          paint,
        );
      } else if (style == PlayerVisualizationStyle.segmented) {
        final step = size.height / 40, thickness = size.height / 40 / 1.3;
        final count = (_level(i) * 40).toInt();
        for (var block = 0; block < count; block++) {
          final y = size.height - block * step - thickness;
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, width, thickness),
              Radius.circular(5 / _dpr),
            ),
            paint,
          );
        }
        if (i < peaks.length && peaks[i] / _dpr < size.height - .001 / _dpr) {
          final y = peaks[i] / _dpr;
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, width, math.min(thickness, size.height - y)),
              Radius.circular(5 / _dpr),
            ),
            Paint()..color = color,
          );
        }
      } else {
        final height = _level(i) * size.height;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, size.height - height, width, height),
            Radius.circular(10 / _dpr),
          ),
          paint,
        );
      }
    }
  }

  void _ripple(Canvas canvas, Size size) {
    final inset = 2.5 / _dpr, span = math.max(0.0, size.height - 5 / _dpr);
    Offset point(int i) =>
        Offset(i * size.width / 63, inset + span * (1 - _level(i)));
    var previous = point(0);
    final path = Path()..moveTo(previous.dx, previous.dy);
    for (var i = 1; i < 64; i++) {
      final p = point(i), middle = (p + previous) / 2;
      if (i == 1) {
        path.lineTo(middle.dx, middle.dy);
      } else {
        path.quadraticBezierTo(previous.dx, previous.dy, middle.dx, middle.dy);
      }
      previous = p;
    }
    path.lineTo(previous.dx, previous.dy);
    canvas.drawPath(
      path,
      Paint()
        ..color = _alpha(color, 180 / 255)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5 / _dpr
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  // Adapted from RawS Music, Copyright 2024–2026 RawSMusic Contributors,
  // Apache-2.0, via the reference artwork spectrum drawing contract.
  void _cover(Canvas canvas, Size size) {
    final count = (size.width / 3.2).round().clamp(
      math.min(72, levels.length),
      levels.length,
    );
    final slot = size.width / count,
        width = (size.width / count * .34).clamp(.55, 1.15);
    final halo = math.min(width * 1.32, slot * .58);
    final axis = size.height * .535;
    final maximum = math.min(size.height * .465, size.height - axis - 1);
    final brush = Paint()
      ..shader =
          LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              for (final a in [.70, .88, .98, .88, .70])
                const Color(0xffffffff).withValues(alpha: a * .96),
            ],
            stops: const [0, .37, .5, .63, 1],
          ).createShader(
            Rect.fromLTRB(0, axis - maximum, size.width, axis + maximum),
          );
    for (var i = 0; i < count; i++) {
      final start = (i * levels.length / count).floor();
      final end = ((i + 1) * levels.length / count).ceil().clamp(
        start + 1,
        levels.length,
      );
      var peak = 0.0, sum = 0.0;
      for (var j = start; j < end; j++) {
        final v = _level(j);
        peak = math.max(peak, v);
        sum += v * v;
      }
      final sampled = peak * .76 + math.sqrt(sum / (end - start)) * .24;
      final shaped = math
          .pow(((sampled - .006) / .994).clamp(0, 1), .96)
          .toDouble();
      final half =
          1 + math.max(0, maximum - 1) * (shaped * heightScale).clamp(0, 1);
      final x = (i + .5) * slot;
      if (shaped > .01) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x - halo / 2, axis - half - .5, halo, half * 2 + 1),
            Radius.circular(halo / 2),
          ),
          Paint()..color = const Color(0xffffffff).withValues(alpha: .07 * .96),
        );
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x - width / 2, axis - half, width, half * 2),
          Radius.circular(width / 2),
        ),
        brush,
      );
    }
    canvas.drawLine(
      Offset(0, axis),
      Offset(size.width, axis),
      Paint()
        ..color = const Color(0xffffffff).withValues(alpha: .16)
        ..strokeWidth = .7
        ..strokeCap = StrokeCap.round,
    );
  }

  // Native typed views are reused and mutated between display frames.
  @override
  bool shouldRepaint(covariant PlayerVisualizationPainter oldDelegate) => true;
}
