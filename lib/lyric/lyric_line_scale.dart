import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/rendering.dart';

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

class LyricLineInk {
  const LyricLineInk(this.scale, this.bright, this.dark);
  final double scale, bright, dark;
}

class LyricLineInkScope extends InheritedWidget {
  const LyricLineInkScope({super.key, required this.ink, required super.child});
  final ValueListenable<LyricLineInk> ink;
  static ValueListenable<LyricLineInk>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LyricLineInkScope>()?.ink;
  @override
  bool updateShouldNotify(LyricLineInkScope oldWidget) => ink != oldWidget.ink;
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
  late final ValueNotifier<LyricLineInk> _ink = ValueNotifier(_settled());
  late final Ticker _ticker = createTicker(_tick);
  NativeLyricScaleSpring? _spring;
  double _springTime = 0;
  double _velocity = 0;
  Duration? _lastTick;
  bool _reduced = false;

  LyricLineInk _settled() => LyricLineInk(
    _target,
    NativeLyricMath.maskAlpha(_target, 0, -1, !widget.active, true),
    NativeLyricMath.maskAlpha(_target, 0, -1, !widget.active, false),
  );

  void _snap() {
    _ticker.stop();
    _spring = null;
    _velocity = 0;
    _lastTick = null;
    _ink.value = _settled();
  }

  void _tick(Duration elapsed) {
    final delta = (elapsed - (_lastTick ?? Duration.zero)).inMicroseconds / 1e6;
    _lastTick = elapsed;
    _springTime += delta;
    final old = _ink.value;
    final spring = _spring;
    final scale = spring?.x(_springTime) ?? old.scale;
    _velocity = spring?.dx(_springTime) ?? 0;
    if (spring?.isDone(_springTime) ?? false) {
      _spring = null;
      _velocity = 0;
    }
    final position = _spring == null ? _target : scale;
    final bright = NativeLyricMath.maskAlpha(
      position,
      old.bright,
      delta,
      !widget.active,
      true,
    );
    final dark = NativeLyricMath.maskAlpha(
      position,
      old.dark,
      delta,
      !widget.active,
      false,
    );
    _ink.value = LyricLineInk(position, bright, dark);
    final target = _settled();
    if (_spring == null && bright == target.bright && dark == target.dark) {
      _ticker.stop();
      _lastTick = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced || !widget.enabled) _snap();
  }

  @override
  void didUpdateWidget(covariant LyricLineScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled ||
        _reduced ||
        oldWidget.resumeRevision != widget.resumeRevision) {
      _snap();
    } else if (oldWidget.active != widget.active ||
        oldWidget.playing != widget.playing ||
        oldWidget.background != widget.background ||
        oldWidget.enabled != widget.enabled) {
      _spring = NativeLyricScaleSpring(
        _ink.value.scale,
        _velocity,
        active: widget.active,
        playing: widget.playing,
        background: widget.background,
      );
      _springTime = 0;
      if (!_ticker.isActive) {
        _lastTick = null;
        _ticker.start();
      }
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _ink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LyricLineInkScope(
    ink: _ink,
    child: _LyricScaleTransform(
      ink: _ink,
      alignment: switch (widget.alignment) {
        TextAlign.right => Alignment.centerRight,
        TextAlign.center => Alignment.center,
        _ => Alignment.centerLeft,
      },
      child: widget.child,
    ),
  );
}

class _LyricScaleTransform extends SingleChildRenderObjectWidget {
  const _LyricScaleTransform({
    required this.ink,
    required this.alignment,
    required super.child,
  });
  final ValueListenable<LyricLineInk> ink;
  final Alignment alignment;

  @override
  RenderTransform createRenderObject(BuildContext context) =>
      _RenderLyricScaleTransform(ink, alignment);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderLyricScaleTransform renderObject,
  ) {
    renderObject.alignment = alignment;
    renderObject.updateInk(ink);
  }
}

class _RenderLyricScaleTransform extends RenderTransform {
  _RenderLyricScaleTransform(this._ink, Alignment alignment)
    : super(transform: Matrix4.identity(), alignment: alignment) {
    _syncScale();
  }
  ValueListenable<LyricLineInk> _ink;
  double? _lastScale;

  void updateInk(ValueListenable<LyricLineInk> ink) {
    if (_ink != ink) {
      if (attached) _ink.removeListener(_syncScale);
      _ink = ink;
      if (attached) _ink.addListener(_syncScale);
    }
    _syncScale();
  }

  void _syncScale() {
    final scale = _ink.value.scale;
    if (_lastScale == scale) return;
    _lastScale = scale;
    transform = Matrix4.diagonal3Values(scale, scale, 1);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _ink.addListener(_syncScale);
    _syncScale();
  }

  @override
  void detach() {
    _ink.removeListener(_syncScale);
    super.detach();
  }
}
