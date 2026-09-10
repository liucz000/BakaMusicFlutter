// Pure-Dart artwork accent extraction. The function returns an ARGB integer so
// it can run inside the Flowing background worker isolate without dart:ui.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

int extractArtworkAccentArgb(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('cover decode failed');
  return extractArtworkAccentFromImage(decoded);
}

int extractArtworkAccentFromImage(img.Image source) {
  final sample = img.copyResize(
    source,
    width: 48,
    height: 48,
    interpolation: img.Interpolation.average,
  );
  final buckets = <int, _ColorBucket>{};

  for (final pixel in sample) {
    final alpha = pixel.a.toDouble() / 255;
    if (alpha < 0.25) continue;
    final r = pixel.r.toDouble();
    final g = pixel.g.toDouble();
    final b = pixel.b.toDouble();
    final maximum = math.max(r, math.max(g, b));
    final minimum = math.min(r, math.min(g, b));
    final saturation = maximum == 0 ? 0.0 : (maximum - minimum) / maximum;
    final luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;

    // Quantization keeps nearby shades in one population bucket. Saturated
    // colors are preferred as accents, while a monochrome cover still yields
    // its real dominant gray through the non-zero base weight.
    final key =
        (r.toInt() >> 4) << 8 | (g.toInt() >> 4) << 4 | (b.toInt() >> 4);
    final edgePenalty = luminance < 0.035 || luminance > 0.965 ? 0.35 : 1.0;
    final score = alpha * (0.35 + saturation * 0.65) * edgePenalty;
    (buckets[key] ??= _ColorBucket()).add(r, g, b, alpha, score);
  }

  if (buckets.isEmpty) return 0xff808080;
  final winner = buckets.values.reduce((a, b) => a.score >= b.score ? a : b);
  final r = (winner.red / winner.weight).round().clamp(0, 255);
  final g = (winner.green / winner.weight).round().clamp(0, 255);
  final b = (winner.blue / winner.weight).round().clamp(0, 255);
  return 0xff000000 | r << 16 | g << 8 | b;
}

class _ColorBucket {
  double red = 0;
  double green = 0;
  double blue = 0;
  double weight = 0;
  double score = 0;

  void add(double r, double g, double b, double alpha, double pixelScore) {
    red += r * alpha;
    green += g * alpha;
    blue += b * alpha;
    weight += alpha;
    score += pixelScore;
  }
}
