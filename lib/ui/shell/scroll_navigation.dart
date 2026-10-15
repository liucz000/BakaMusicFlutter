import 'package:flutter/widgets.dart';

class ScrollNavigationController extends ValueNotifier<bool> {
  ScrollNavigationController() : super(true);

  double _distance = 0;

  void reveal() {
    _distance = 0;
    value = true;
  }

  bool onNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical || notification.depth != 0) {
      return false;
    }
    if (notification is ScrollStartNotification) _distance = 0;
    if (notification is! ScrollUpdateNotification ||
        notification.dragDetails == null) {
      return false;
    }
    if (notification.metrics.pixels <= notification.metrics.minScrollExtent) {
      reveal();
      return false;
    }
    final delta = notification.scrollDelta ?? 0;
    if (delta == 0) return false;
    if (_distance.sign != delta.sign) _distance = 0;
    _distance += delta;
    if (_distance >= 28) value = false;
    if (_distance <= -16) value = true;
    return false;
  }
}

class ScrollNavigationBar extends StatelessWidget {
  const ScrollNavigationBar({
    super.key,
    required this.controller,
    required this.child,
  });

  final ScrollNavigationController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: controller,
    child: child,
    builder: (context, visible, child) => TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : Duration(milliseconds: visible ? 300 : 220),
      curve: Curves.easeOutCubic,
      child: IgnorePointer(
        ignoring: !visible,
        child: ExcludeSemantics(excluding: !visible, child: child!),
      ),
      builder: (context, progress, child) => ClipRect(
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: progress,
          child: Opacity(opacity: progress, child: child),
        ),
      ),
    ),
  );
}
