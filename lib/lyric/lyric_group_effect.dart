import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class LyricGroupEffect extends StatefulWidget {
  const LyricGroupEffect({
    super.key,
    required this.blur,
    required this.child,
    required this.resumeRevision,
    this.opacity = 1,
    this.blurEnabled = true,
  });
  final double blur, opacity;
  final bool blurEnabled;
  final Widget child;
  final int resumeRevision;

  @override
  State<LyricGroupEffect> createState() => _LyricGroupEffectState();
}

class _LyricGroupEffectState extends State<LyricGroupEffect>
    with TickerProviderStateMixin {
  late double _start = widget.blur;
  late double _end = widget.blur;
  late double _opacityStart = widget.opacity;
  late double _opacityEnd = widget.opacity;
  bool _reduced = false;
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
    value: 1,
  );
  late final AnimationController _opacityAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
    value: 1,
  );
  late final Listenable _effects = Listenable.merge([
    _animation,
    _opacityAnimation,
  ]);
  static const _ease = Cubic(.25, .1, .25, 1);
  double get _opacity => ui.lerpDouble(
    _opacityStart,
    _opacityEnd,
    _ease.transform(_opacityAnimation.value),
  )!;
  double get _blur =>
      ui.lerpDouble(_start, _end, _ease.transform(_animation.value))!;

  void _snap() {
    _animation.stop();
    _start = _end = widget.blur;
    _animation.value = 1;
    _opacityAnimation.stop();
    _opacityStart = _opacityEnd = widget.opacity;
    _opacityAnimation.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) _snap();
  }

  @override
  void didUpdateWidget(covariant LyricGroupEffect oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_reduced || oldWidget.resumeRevision != widget.resumeRevision) {
      _snap();
    } else {
      if (oldWidget.blur != widget.blur) {
        _start = _blur;
        _end = widget.blur;
        _animation.forward(from: 0);
      }
      if (oldWidget.opacity != widget.opacity) {
        _opacityStart = _opacity;
        _opacityEnd = widget.opacity;
        _opacityAnimation.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    _opacityAnimation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _effects,
    child: widget.child,
    builder: (context, child) {
      final blur = _reduced ? widget.blur : _blur;
      return Opacity(
        opacity: _reduced ? widget.opacity : _opacity,
        child: ImageFiltered(
          enabled: widget.blurEnabled && blur > 0,
          imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: child,
        ),
      );
    },
  );
}
