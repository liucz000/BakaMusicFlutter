import 'package:flutter/material.dart';

import 'native_lyric_timeline.dart';

class LyricLineScale extends StatefulWidget {
  const LyricLineScale({
    super.key,
    required this.child,
    required this.active,
    required this.playing,
    required this.background,
    required this.alignment,
    required this.resumeRevision,
    this.enabled = true,
  });
  final Widget child;
  final bool active, playing, background, enabled;
  final TextAlign alignment;
  final int resumeRevision;
  @override
  State<LyricLineScale> createState() => _LyricLineScaleState();
}

class _LyricLineScaleState extends State<LyricLineScale>
    with SingleTickerProviderStateMixin {
  double get _target => NativeLyricMath.lineScale(
    0,
    1,
    0,
    widget.active,
    widget.playing,
    widget.background,
    2,
  );
  late final AnimationController _scale = AnimationController.unbounded(
    vsync: this,
    value: _target,
  );
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) _scale.value = _target;
  }

  @override
  void didUpdateWidget(covariant LyricLineScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled ||
        _reduced ||
        oldWidget.resumeRevision != widget.resumeRevision) {
      _scale.value = _target;
    } else if (oldWidget.active != widget.active ||
        oldWidget.playing != widget.playing ||
        oldWidget.background != widget.background ||
        oldWidget.enabled != widget.enabled) {
      _scale.animateWith(
        NativeLyricScaleSpring(
          _scale.value,
          _scale.isAnimating ? _scale.velocity : 0,
          active: widget.active,
          playing: widget.playing,
          background: widget.background,
        ),
      );
    }
  }

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _scale,
    child: widget.child,
    builder: (context, child) => Transform.scale(
      scale: !widget.enabled || _reduced ? _target : _scale.value,
      alignment: switch (widget.alignment) {
        TextAlign.right => Alignment.centerRight,
        TextAlign.center => Alignment.center,
        _ => Alignment.centerLeft,
      },
      child: child,
    ),
  );
}
