import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'native_lyric_timeline.dart';
import 'flutter_lyric_text.dart';

class LyricSecondaryOpacity extends StatelessWidget {
  const LyricSecondaryOpacity({
    super.key,
    required this.primaryAlpha,
    required this.baseAlpha,
    required this.romanization,
    this.wordTimed = false,
    required this.child,
    this.paintInk,
  });
  final double primaryAlpha, baseAlpha;
  final ValueListenable<LyricTextInk>? paintInk;
  final bool romanization;
  final bool wordTimed;
  final Widget child;

  double get opacity =>
      NativeLyricMath.secondaryAlpha(
        paintInk?.value.brightColor.a ?? primaryAlpha,
        baseAlpha,
        romanization,
      ) /
      (romanization && wordTimed ? .6 : 1);

  @override
  Widget build(BuildContext context) => paintInk == null
      ? Opacity(opacity: opacity, child: child)
      : _LyricLiveOpacity(ink: paintInk!, opacity: () => opacity, child: child);
}

class _LyricLiveOpacity extends SingleChildRenderObjectWidget {
  const _LyricLiveOpacity({
    required this.ink,
    required this.opacity,
    required super.child,
  });
  final Listenable ink;
  final ValueGetter<double> opacity;

  @override
  RenderOpacity createRenderObject(BuildContext context) =>
      _RenderLyricLiveOpacity(ink, opacity);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderLyricLiveOpacity renderObject,
  ) => renderObject.update(ink, opacity);
}

class _RenderLyricLiveOpacity extends RenderOpacity {
  _RenderLyricLiveOpacity(this._ink, this._opacity)
    : super(opacity: _opacity());
  Listenable _ink;
  ValueGetter<double> _opacity;

  void update(Listenable ink, ValueGetter<double> opacity) {
    if (_ink != ink) {
      if (attached) _ink.removeListener(_syncOpacity);
      _ink = ink;
      if (attached) _ink.addListener(_syncOpacity);
    }
    _opacity = opacity;
    _syncOpacity();
  }

  void _syncOpacity() => opacity = _opacity();

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _ink.addListener(_syncOpacity);
    _syncOpacity();
  }

  @override
  void detach() {
    _ink.removeListener(_syncOpacity);
    super.detach();
  }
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
