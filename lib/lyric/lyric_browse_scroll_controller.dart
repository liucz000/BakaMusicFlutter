import 'package:flutter/widgets.dart';

class LyricBrowseScrollController extends ScrollController {
  void shiftForPlayback(double delta) {
    if (!hasClients || !delta.isFinite || delta == 0) return;
    (position as _LyricBrowseScrollPosition).shiftForPlayback(delta);
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _LyricBrowseScrollPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
  );
}

class _LyricBrowseScrollPosition extends ScrollPositionWithSingleContext {
  _LyricBrowseScrollPosition({
    required super.physics,
    required super.context,
    required super.initialPixels,
    required super.keepScrollOffset,
    super.oldPosition,
  });
  double _ballisticShift = 0;

  void shiftForPlayback(double delta) {
    if (!hasPixels || !hasContentDimensions) return;
    final minimum = pixels < minScrollExtent ? pixels : minScrollExtent;
    final maximum = pixels > maxScrollExtent ? pixels : maxScrollExtent;
    final next = (pixels + delta).clamp(minimum, maximum);
    final applied = next - pixels;
    if (applied == 0) return;
    if (activity is BallisticScrollActivity) _ballisticShift += applied;
    correctPixels(next);
    notifyListeners();
  }

  @override
  double setPixels(double newPixels) => super.setPixels(
    activity is BallisticScrollActivity
        ? newPixels + _ballisticShift
        : newPixels,
  );

  @override
  void beginActivity(ScrollActivity? newActivity) {
    _ballisticShift = 0;
    super.beginActivity(newActivity);
  }
}
