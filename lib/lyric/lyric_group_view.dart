import 'package:flutter/material.dart';

import 'native_lyric_timeline.dart';

class LyricGroupView extends StatelessWidget {
  const LyricGroupView({
    super.key,
    required this.group,
    required this.heights,
    required this.lineBuilder,
    required this.active,
    required this.playing,
    required this.parameters,
    required this.resumeRevision,
    this.motionEnabled = true,
  });
  final NativeLyricGroup group;
  final List<double> heights;
  final Widget Function(int) lineBuilder;
  final bool active, playing, motionEnabled;
  final NativeLyricSpringParameters parameters;
  final int resumeRevision;

  @override
  Widget build(BuildContext context) {
    final before = group.backgrounds.where((row) => row.before).toList();
    final after = group.backgrounds.where((row) => !row.before).toList();
    final beforeHeight = active
        ? before.fold<double>(0, (sum, row) => sum + heights[row.line])
        : 0.0;
    final afterHeight = active
        ? after.fold<double>(0, (sum, row) => sum + heights[row.line])
        : 0.0;
    var top = active
        ? 0.0
        : -before.fold<double>(0, (sum, row) => sum + heights[row.line]);
    final children = <Widget>[];
    for (final row in [...before, ...after]) {
      if (!row.before && (after.isNotEmpty && row == after.first)) {
        top = beforeHeight + heights[group.main];
      }
      children.add(
        Positioned(
          key: ValueKey(row.line),
          top: top,
          left: 0,
          right: 0,
          child: LyricBackgroundMotion(
            before: row.before,
            height: heights[row.line],
            active: active,
            playing: playing,
            enabled: motionEnabled,
            parameters: parameters,
            resumeRevision: resumeRevision,
            child: SizedBox(
              height: heights[row.line],
              child: lineBuilder(row.line),
            ),
          ),
        ),
      );
      top += heights[row.line];
    }
    children.add(
      Padding(
        padding: EdgeInsets.only(top: beforeHeight, bottom: afterHeight),
        child: SizedBox(
          height: heights[group.main],
          child: lineBuilder(group.main),
        ),
      ),
    );
    return Stack(clipBehavior: Clip.none, children: children);
  }
}

class LyricBackgroundMotion extends StatefulWidget {
  const LyricBackgroundMotion({
    super.key,
    required this.child,
    required this.before,
    required this.height,
    required this.active,
    required this.playing,
    required this.parameters,
    required this.resumeRevision,
    this.enabled = true,
  });
  final Widget child;
  final bool before, active, playing, enabled;
  final double height;
  final NativeLyricSpringParameters parameters;
  final int resumeRevision;
  @override
  State<LyricBackgroundMotion> createState() => _LyricBackgroundMotionState();
}

class _LyricBackgroundMotionState extends State<LyricBackgroundMotion>
    with SingleTickerProviderStateMixin {
  bool _settleOpacity = false;
  double get _target =>
      widget.active || !widget.playing ? 0 : (widget.before ? 80 : -80);
  late final AnimationController _slide = AnimationController.unbounded(
    vsync: this,
    value: _target,
  );

  @override
  void didUpdateWidget(covariant LyricBackgroundMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    _settleOpacity = oldWidget.resumeRevision != widget.resumeRevision;
    if (!widget.enabled || oldWidget.resumeRevision != widget.resumeRevision) {
      _slide.value = _target;
    } else if (oldWidget.active != widget.active ||
        oldWidget.playing != widget.playing ||
        oldWidget.before != widget.before ||
        oldWidget.parameters != widget.parameters) {
      _slide.animateWith(
        NativeLyricSpring(
          _slide.value,
          _target,
          _slide.isAnimating ? _slide.velocity : 0,
          parameters: widget.parameters,
        ),
      );
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = !widget.enabled || MediaQuery.disableAnimationsOf(context);
    return IgnorePointer(
      ignoring: !widget.active,
      child: ExcludeSemantics(
        excluding: !widget.active,
        child: AnimatedOpacity(
          opacity: widget.active ? 1 : 0,
          duration: reduced || _settleOpacity
              ? Duration.zero
              : const Duration(milliseconds: 300),
          curve: Curves.ease,
          child: AnimatedBuilder(
            animation: _slide,
            child: widget.child,
            builder: (context, child) {
              final slide = reduced ? _target : _slide.value;
              return Transform.translate(
                offset: Offset(0, slide * widget.height / 100),
                child: Transform.scale(
                  scale: NativeLyricMath.backgroundMotion(slide, 0),
                  alignment: widget.before
                      ? Alignment.bottomLeft
                      : Alignment.topLeft,
                  child: child,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
