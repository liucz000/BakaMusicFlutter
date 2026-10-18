import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

class LyricGeometryRevision extends ValueNotifier<int> {
  LyricGeometryRevision() : super(0);
  bool _pending = false;
  bool _disposed = false;
  void invalidate() {
    if (_disposed) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_pending) return;
      _pending = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _pending = false;
        if (!_disposed) value++;
      });
    } else {
      value++;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// A visual position within a laid-out line, independent of wrapping/height.
@immutable
class LyricViewportAnchor {
  const LyricViewportAnchor(this.index, this.fraction);

  final int index;
  final double fraction;
}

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
  List<double> _prefixHeights = [0];
  Object? _layoutSignature;
  int _leadingIndex = -1;
  double _leadingHeight = 0;
  bool _shiftForInterlude = false;

  bool setInterludeSpace(
    int index,
    double height, {
    required bool shiftPrevious,
  }) {
    if (index < 0 || index >= lineCount || !height.isFinite || height <= 0) {
      index = -1;
      height = 0;
      shiftPrevious = false;
    }
    if (_leadingIndex == index &&
        (_leadingHeight - height).abs() < .01 &&
        _shiftForInterlude == shiftPrevious) {
      return false;
    }
    if (_leadingIndex != index || _leadingHeight != height) {
      _invalidatePrefixFrom(_leadingIndex);
      _invalidatePrefixFrom(index);
    }
    _leadingIndex = index;
    _leadingHeight = height;
    _shiftForInterlude = shiftPrevious;
    return true;
  }

  double _baseHeightAt(int index) => index < 0 || index >= _heights.length
      ? estimatedLineHeight
      : (_heights[index] ?? estimatedLineHeight);

  int get lineCount => _heights.length;

  void reset(int lineCount) {
    _heights = List<double?>.filled(lineCount, null);
    _prefixHeights = [0];
    _leadingIndex = -1;
    _leadingHeight = 0;
    _shiftForInterlude = false;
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
    _prefixHeights = [0];
    for (var i = 0; i < _heights.length; i++) {
      _heights[i] = null;
    }
  }

  bool recordHeight(int index, double height) {
    if (index < 0 || index >= _heights.length || height <= 0) return false;
    final previous = _heights[index];
    if (previous != null && (previous - height).abs() < 0.5) return false;
    _heights[index] = height;
    _invalidatePrefixFrom(index);
    return true;
  }

  void _invalidatePrefixFrom(int index) {
    if (index >= 0 && index + 1 < _prefixHeights.length) {
      _prefixHeights.length = index + 1;
    }
  }

  double heightAt(int index) {
    if (index < 0 || index >= _heights.length) return estimatedLineHeight;
    return _baseHeightAt(index) + (index == _leadingIndex ? _leadingHeight : 0);
  }

  double centerBeforePadding(int index) {
    if (_heights.isEmpty) return 0;
    final safeIndex = index.clamp(0, _heights.length - 1);
    while (_prefixHeights.length <= safeIndex) {
      final row = _prefixHeights.length - 1;
      _prefixHeights.add(_prefixHeights.last + heightAt(row));
    }
    return _prefixHeights[safeIndex] + heightAt(safeIndex) / 2;
  }

  double topPaddingFor(double viewportHeight) {
    return (viewportHeight * anchorFraction - _baseHeightAt(0) / 2).clamp(
      0.0,
      double.infinity,
    );
  }

  double bottomPaddingFor(double viewportHeight) {
    if (_heights.isEmpty) return viewportHeight / 2;
    return (viewportHeight * (1 - anchorFraction) -
            _baseHeightAt(_heights.length - 1) / 2)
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
            (_leadingIndex < 0 || _leadingIndex > index
                ? 0
                : _leadingHeight * (_leadingIndex == index ? .5 : 1)) +
            (_shiftForInterlude ? _leadingHeight : 0) -
            viewportHeight * anchorFraction)
        .clamp(0.0, double.infinity);
  }

  LyricViewportAnchor? anchorAt({
    required double offset,
    required double viewportHeight,
    required double topPadding,
  }) {
    if (_heights.isEmpty || viewportHeight <= 0) return null;
    var remaining = offset + viewportHeight * anchorFraction - topPadding;
    for (var i = 0; i < _heights.length; i++) {
      final height = heightAt(i);
      if (remaining < height || i == _heights.length - 1) {
        return LyricViewportAnchor(i, (remaining / height).clamp(0.0, 1.0));
      }
      remaining -= height;
    }
    return null;
  }

  double offsetForAnchor({
    required LyricViewportAnchor anchor,
    required double viewportHeight,
    required double topPadding,
  }) {
    if (_heights.isEmpty || viewportHeight <= 0) return 0;
    final index = anchor.index.clamp(0, _heights.length - 1);
    return (topPadding +
            centerBeforePadding(index) +
            heightAt(index) * (anchor.fraction - .5) -
            viewportHeight * anchorFraction)
        .clamp(0.0, double.infinity);
  }

  @visibleForTesting
  List<double?> get debugHeights => List.unmodifiable(_heights);
}
