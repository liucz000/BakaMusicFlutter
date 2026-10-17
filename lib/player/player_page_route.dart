import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/adaptive/adaptive_display_region.dart';

class PlayerPageRoute extends PageRouteBuilder<void> {
  PlayerPageRoute({required WidgetBuilder builder, bool reduceMotion = false})
    : super(
        settings: const RouteSettings(name: 'player'),
        opaque: false,
        pageBuilder: (context, animation, secondaryAnimation) =>
            AdaptiveDisplayRegion(builder: builder),
        transitionDuration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 420),
        reverseTransitionDuration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 320),
      );

  AnimationController get dragController => controller!;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _PlayerPageTransition(route: this, child: child);
}

class _PlayerPageTransition extends StatefulWidget {
  const _PlayerPageTransition({required this.route, required this.child});

  final PlayerPageRoute route;
  final Widget child;

  @override
  State<_PlayerPageTransition> createState() => _PlayerPageTransitionState();
}

class _PlayerPageTransitionState extends State<_PlayerPageTransition>
    with WidgetsBindingObserver {
  static const _screen = MethodChannel('cc.baka.music/screen');
  BorderRadius? _corners;
  bool _interactive = false;
  bool _dragging = false;
  bool _settling = false;
  double _height = 1;
  NavigatorState? _predictiveNavigator;

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (defaultTargetPlatform != TargetPlatform.android ||
        backEvent.isButtonEvent ||
        _dragging ||
        _predictiveNavigator != null ||
        !widget.route.popGestureEnabled ||
        !_begin()) {
      return false;
    }
    _predictiveNavigator = widget.route.navigator;
    widget.route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (_predictiveNavigator == null) return;
    widget.route.handleUpdateBackGestureProgress(
      progress: 1 - backEvent.progress,
    );
  }

  @override
  void handleCancelBackGesture() => unawaited(_finishPredictiveBack(true));

  @override
  void handleCommitBackGesture() => unawaited(_finishPredictiveBack(false));

  Future<void> _finishPredictiveBack(bool cancelled) async {
    final navigator = _predictiveNavigator;
    if (navigator == null) return;
    _predictiveNavigator = null;
    try {
      await _end(cancelled ? 0 : 1000, cancelled: cancelled);
      if (!widget.route.isActive) await widget.route.completed;
    } finally {
      navigator.didStopUserGesture();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_readCorners());
  }

  @override
  void didChangeMetrics() => unawaited(_readCorners());

  Future<void> _readCorners() async {
    if (defaultTargetPlatform != TargetPlatform.android || kIsWeb) return;
    try {
      final radii = await _screen.invokeListMethod<num>('roundedCorners');
      if (!mounted || radii == null || radii.length != 4) return;
      setState(() {
        _corners = BorderRadius.only(
          topLeft: Radius.circular(radii[0].toDouble()),
          topRight: Radius.circular(radii[1].toDouble()),
          bottomRight: Radius.circular(radii[2].toDouble()),
          bottomLeft: Radius.circular(radii[3].toDouble()),
        );
      });
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  bool _begin() {
    if (_settling ||
        !widget.route.isCurrent ||
        widget.route.popDisposition != RoutePopDisposition.pop ||
        widget.route.dragController.isAnimating ||
        widget.route.popGestureInProgress) {
      return false;
    }
    _dragging = true;
    setState(() => _interactive = true);
    return true;
  }

  void _update(double delta) {
    if (!_dragging || !widget.route.isCurrent) return;
    widget.route.dragController.value =
        (widget.route.dragController.value - delta / _height).clamp(0.0, 1.0);
  }

  Future<void> _end(double velocity, {bool cancelled = false}) async {
    if (!_dragging) return;
    _dragging = false;
    if (!widget.route.isCurrent) return;
    _settling = true;
    final controller = widget.route.dragController;
    final dismiss =
        !cancelled &&
        velocity > -700 &&
        (velocity > 700 || controller.value < .78);
    if (dismiss && widget.route.isCurrent) {
      await widget.route.navigator!.maybePop();
      if (!mounted || !widget.route.isCurrent) return;
    }
    try {
      await controller
          .animateTo(
            1,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          )
          .orCancel;
      if (mounted) setState(() => _interactive = false);
    } on TickerCanceled {
      return;
    } finally {
      _settling = false;
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0) {
      if (!_dragging) _begin();
      _update(-notification.overscroll);
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      if (!_dragging &&
          notification.metrics.pixels < notification.metrics.minScrollExtent &&
          notification.dragDetails!.delta.dy > 0) {
        _begin();
      }
      _update(notification.dragDetails!.delta.dy);
    } else if (notification is ScrollEndNotification && _dragging) {
      unawaited(_end(0));
    }
    return false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      _height = bounds.maxHeight;
      return AnimatedBuilder(
        animation: widget.route.animation!,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) => _begin(),
          onVerticalDragUpdate: (details) => _update(details.delta.dy),
          onVerticalDragEnd: (details) =>
              unawaited(_end(details.velocity.pixelsPerSecond.dy)),
          onVerticalDragCancel: () => unawaited(_end(0, cancelled: true)),
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: widget.child,
          ),
        ),
        builder: (context, child) {
          final progress = widget.route.animation!.value;
          final offset =
              MediaQuery.disableAnimationsOf(context) && !_interactive
              ? 0.0
              : _interactive
              ? 1 - progress
              : 1 - Curves.easeOutCubic.transform(progress);
          final mobile =
              defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS;
          final corners =
              _corners ??
              (mobile && offset > 0
                  ? BorderRadius.circular(28)
                  : BorderRadius.zero);
          return FractionalTranslation(
            key: const ValueKey('player-page-slide'),
            translation: Offset(0, offset),
            child: ClipRRect(
              key: const ValueKey('player-page-corners'),
              borderRadius: corners,
              child: child,
            ),
          );
        },
      );
    },
  );
}
