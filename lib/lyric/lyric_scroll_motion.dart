import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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
  final trajectory = animate
      ? NativeLyricScrollSimulation(
          start,
          offset,
          spring.isAnimating ? spring.velocity : 0,
          acceleration: spring.isAnimating
              ? previous?.trajectory?.ddx(
                      (spring.lastElapsedDuration?.inMicroseconds ?? 0) /
                          1000000,
                    ) ??
                    0
              : 0,
          parameters: parameters,
        )
      : null;
  target.value = LyricScrollTarget(
    offset,
    anchor,
    animate,
    parameters: parameters,
    trajectory: trajectory,
  );
  if (animate) {
    spring.animateWith(trajectory!);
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
    this.trajectory,
  });
  final double offset;
  final int anchor;
  final bool animate;
  final NativeLyricSpringParameters parameters;
  final NativeLyricScrollSimulation? trajectory;
}

/// Layout stays in the list; only the painted row follows its own trajectory.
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
  int? _anchor;
  NativeLyricScrollSimulation? _trajectory;
  late Listenable _translationChanges = Listenable.merge([
    _motion,
    widget.scroll,
  ]);
  @override
  void initState() {
    super.initState();
    widget.target.addListener(_retarget);
    if (widget.target.value != null) _retarget();
  }

  @override
  void didUpdateWidget(covariant LyricScrollMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scroll != widget.scroll) {
      _translationChanges = Listenable.merge([_motion, widget.scroll]);
    }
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
    final acceleration = _motion.isAnimating
        ? _trajectory?.ddx(
                (_motion.lastElapsedDuration?.inMicroseconds ?? 0) / 1000000,
              ) ??
              0.0
        : 0.0;
    // Choreograph the first departure only. Reapplying the row delay to layout
    // corrections or a moving row repeatedly brakes the visible text.
    final delay =
        _anchor != target.anchor &&
            velocity.abs() < .25 &&
            acceleration.abs() < .25
        ? NativeLyricMath.motion(
            (widget.index - target.anchor).toDouble(),
            (start - target.offset).abs(),
            3,
          )
        : 0.0;
    _anchor = target.anchor;
    _following = true;
    _trajectory = NativeLyricScrollSimulation(
      start,
      target.offset,
      velocity,
      acceleration: acceleration,
      parameters: target.parameters,
      delay: delay,
    );
    _motion.animateWith(_trajectory!);
  }

  @override
  void dispose() {
    widget.target.removeListener(_retarget);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _LyricScrollTransform(
    changes: _translationChanges,
    translation: _translation,
    child: widget.child,
  );

  double _translation() =>
      widget.enabled && _following && widget.scroll.hasClients
      ? widget.scroll.offset - _motion.value
      : 0;
}

class _LyricScrollTransform extends SingleChildRenderObjectWidget {
  const _LyricScrollTransform({
    required this.changes,
    required this.translation,
    required super.child,
  });

  final Listenable changes;
  final ValueGetter<double> translation;

  @override
  RenderTransform createRenderObject(BuildContext context) =>
      _RenderLyricScrollTransform(changes, translation);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderLyricScrollTransform renderObject,
  ) => renderObject.update(changes, translation);
}

class _RenderLyricScrollTransform extends RenderTransform {
  _RenderLyricScrollTransform(this._changes, this._translation)
    : super(transform: Matrix4.identity()) {
    _syncTranslation();
  }

  Listenable _changes;
  ValueGetter<double> _translation;
  double? _lastTranslation;

  void update(Listenable changes, ValueGetter<double> translation) {
    if (_changes != changes) {
      if (attached) _changes.removeListener(_syncTranslation);
      _changes = changes;
      if (attached) _changes.addListener(_syncTranslation);
    }
    _translation = translation;
    _syncTranslation();
  }

  void _syncTranslation() {
    final next = _translation();
    if (next == _lastTranslation) return;
    _lastTranslation = next;
    transform = Matrix4.translationValues(0, next, 0);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _changes.addListener(_syncTranslation);
    _syncTranslation();
  }

  @override
  void detach() {
    _changes.removeListener(_syncTranslation);
    super.detach();
  }
}
