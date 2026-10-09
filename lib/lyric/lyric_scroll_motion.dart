import 'package:flutter/material.dart';

import 'native_lyric_timeline.dart';

void retargetLyricScroll({
  required ScrollController scroll,
  required AnimationController spring,
  required ValueNotifier<LyricScrollTarget?> target,
  required double offset,
  required int anchor,
  required bool animate,
  NativeLyricSpringParameters parameters = const NativeLyricSpringParameters(),
  double? followOffset,
  ValueChanged<double>? onSettled,
}) {
  if (!scroll.hasClients) return;
  final previous = target.value;
  if (animate &&
      spring.isAnimating &&
      previous != null &&
      previous.anchor == anchor &&
      previous.parameters == parameters &&
      (previous.offset - offset).abs() < .5) {
    return;
  }
  final start = followOffset ?? scroll.offset;
  final distance = (start - offset).abs();
  if (animate && distance < .5 && !spring.isAnimating) return;
  target.value = LyricScrollTarget(
    offset,
    anchor,
    animate,
    parameters: parameters,
  );
  if (animate) {
    final velocity = spring.isAnimating ? spring.velocity : 0.0;
    spring.animateWith(
      NativeLyricSpring(start, offset, velocity, parameters: parameters),
    );
  } else {
    spring.stop();
    if (onSettled != null) {
      onSettled(offset);
    } else if (distance >= .5) {
      scroll.jumpTo(offset);
    }
  }
}

class LyricScrollTarget {
  const LyricScrollTarget(
    this.offset,
    this.anchor,
    this.animate, {
    this.parameters = const NativeLyricSpringParameters(),
  });
  final double offset;
  final int anchor;
  final bool animate;
  final NativeLyricSpringParameters parameters;
}

/// Layout stays in the list; only the painted row follows its own spring.
/// Manual scrolling cancels the offset so gestures and hit testing stay aligned.
class LyricScrollMotion extends StatefulWidget {
  const LyricScrollMotion({
    super.key,
    required this.scroll,
    required this.target,
    required this.index,
    required this.enabled,
    required this.child,
  });
  final ScrollController scroll;
  final ValueNotifier<LyricScrollTarget?> target;
  final int index;
  final bool enabled;
  final Widget child;
  @override
  State<LyricScrollMotion> createState() => _LyricScrollMotionState();
}

class _LyricScrollMotionState extends State<LyricScrollMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController.unbounded(
    vsync: this,
  );
  bool _following = false;
  @override
  void initState() {
    super.initState();
    widget.target.addListener(_retarget);
    if (widget.target.value != null) _retarget();
  }

  @override
  void didUpdateWidget(covariant LyricScrollMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target != widget.target) {
      oldWidget.target.removeListener(_retarget);
      widget.target.addListener(_retarget);
    }
    if (!widget.enabled) {
      _motion.stop();
      _following = false;
    }
  }

  void _retarget() {
    final target = widget.target.value;
    if (target == null || !widget.scroll.hasClients) return;
    if (!widget.enabled || !target.animate) {
      _motion.stop();
      setState(() => _following = false);
      return;
    }
    final start = _following ? _motion.value : widget.scroll.offset;
    final velocity = _motion.isAnimating ? _motion.velocity : 0.0;
    _following = true;
    _motion.animateWith(
      NativeLyricSpring(
        start,
        target.offset,
        velocity,
        parameters: target.parameters,
        delay: NativeLyricMath.motion(
          (widget.index - target.anchor).toDouble(),
          1,
          3,
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.target.removeListener(_retarget);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([_motion, widget.scroll]),
    child: widget.child,
    builder: (context, child) => Transform.translate(
      offset: Offset(
        0,
        widget.enabled && _following && widget.scroll.hasClients
            ? widget.scroll.offset - _motion.value
            : 0,
      ),
      child: child,
    ),
  );
}
