import 'package:flutter/painting.dart';

/// A small per-viewport cache. Retains heights, never native paragraphs.
class CollectionHeaderMetrics {
  final _heights =
      <(String, TextStyle, TextDirection, TextScaler, int, double), double>{};

  int get cachedMeasurements => _heights.length;

  void clear() => _heights.clear();

  double height({
    required String text,
    required TextStyle style,
    required TextDirection direction,
    required TextScaler scaler,
    required int maxLines,
    required double width,
  }) {
    final key = (text, style, direction, scaler, maxLines, width);
    final cached = _heights.remove(key);
    if (cached != null) {
      _heights[key] = cached;
      return cached;
    }
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: maxLines,
      ellipsis: '…',
    );
    try {
      painter.layout(maxWidth: width);
      final height = painter.height;
      if (_heights.length == 8) _heights.remove(_heights.keys.first);
      _heights[key] = height;
      return height;
    } finally {
      painter.dispose();
    }
  }
}
