import 'package:flutter/material.dart';

import 'native_lyric_timeline.dart';

class LyricSecondaryOpacity extends StatelessWidget {
  const LyricSecondaryOpacity({
    super.key,
    required this.primaryAlpha,
    required this.baseAlpha,
    required this.romanization,
    this.wordTimed = false,
    required this.child,
  });
  final double primaryAlpha, baseAlpha;
  final bool romanization;
  final bool wordTimed;
  final Widget child;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity:
        NativeLyricMath.secondaryAlpha(primaryAlpha, baseAlpha, romanization) /
        (romanization && wordTimed ? .6 : 1),
    child: child,
  );
}

class LyricSublineOpacity extends StatefulWidget {
  const LyricSublineOpacity({
    super.key,
    required this.opacity,
    required this.resumeRevision,
    required this.child,
    this.browsing = false,
  });
  final double opacity;
  final int resumeRevision;
  final Widget child;
  final bool browsing;
  @override
  State<LyricSublineOpacity> createState() => _LyricSublineOpacityState();
}

class _LyricSublineOpacityState extends State<LyricSublineOpacity>
    with SingleTickerProviderStateMixin {
  bool _reduced = false;
  late final AnimationController _opacity = AnimationController.unbounded(
    vsync: this,
    value: widget.opacity,
  );

  void _snap() {
    _opacity.stop();
    _opacity.value = widget.opacity;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) _snap();
  }

  @override
  void didUpdateWidget(covariant LyricSublineOpacity oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_reduced || oldWidget.resumeRevision != widget.resumeRevision) {
      _snap();
    } else if (widget.browsing) {
      _opacity.stop();
    } else if ((oldWidget.opacity != widget.opacity || oldWidget.browsing) &&
        (_opacity.value - widget.opacity).abs() > .0001) {
      _opacity.animateWith(
        NativeLyricSublineSimulation(_opacity.value, widget.opacity),
      );
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _opacity,
    child: widget.child,
    builder: (context, child) => Opacity(
      opacity: _reduced ? widget.opacity : _opacity.value,
      child: child,
    ),
  );
}
