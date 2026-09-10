import 'package:flutter/foundation.dart';

/// Variable-height lyric positioning independent from widget build state.
///
/// A lazy ListView does not build distant rows, so GlobalKey/ensureVisible
/// cannot keep following a long song. This cache uses measured heights where
/// available and a stable estimate elsewhere, making every line addressable.
class LyricViewportMetrics {
  LyricViewportMetrics({this.estimatedLineHeight = 64});

  static const double anchorFraction = 7 / 16;

  final double estimatedLineHeight;
  List<double?> _heights = const [];
  Object? _layoutSignature;

  int get lineCount => _heights.length;

  void reset(int lineCount) {
    _heights = List<double?>.filled(lineCount, null);
  }

  /// Invalidates wrapping-dependent measurements when width or text scale
  /// changes. Returns true when an invalidation happened.
  bool updateLayoutSignature(Object signature) {
    if (_layoutSignature == signature) return false;
    _layoutSignature = signature;
    invalidate();
    return true;
  }

  void invalidate() {
    for (var i = 0; i < _heights.length; i++) {
      _heights[i] = null;
    }
  }

  bool recordHeight(int index, double height) {
    if (index < 0 || index >= _heights.length || height <= 0) return false;
    final previous = _heights[index];
    if (previous != null && (previous - height).abs() < 0.5) return false;
    _heights[index] = height;
    return true;
  }

  double heightAt(int index) {
    if (index < 0 || index >= _heights.length) return estimatedLineHeight;
    return _heights[index] ?? estimatedLineHeight;
  }

  double centerBeforePadding(int index) {
    if (_heights.isEmpty) return 0;
    final safeIndex = index.clamp(0, _heights.length - 1);
    var result = 0.0;
    for (var i = 0; i < safeIndex; i++) {
      result += heightAt(i);
    }
    return result + heightAt(safeIndex) / 2;
  }

  double topPaddingFor(double viewportHeight) {
    return (viewportHeight * anchorFraction - heightAt(0) / 2).clamp(
      0.0,
      double.infinity,
    );
  }

  double bottomPaddingFor(double viewportHeight) {
    if (_heights.isEmpty) return viewportHeight / 2;
    return (viewportHeight * (1 - anchorFraction) -
            heightAt(_heights.length - 1) / 2)
        .clamp(0.0, double.infinity);
  }

  double offsetFor({
    required int index,
    required double viewportHeight,
    required double topPadding,
  }) {
    if (_heights.isEmpty || viewportHeight <= 0) return 0;
    return (topPadding +
            centerBeforePadding(index) -
            viewportHeight * anchorFraction)
        .clamp(0.0, double.infinity);
  }

  @visibleForTesting
  List<double?> get debugHeights => List.unmodifiable(_heights);
}
