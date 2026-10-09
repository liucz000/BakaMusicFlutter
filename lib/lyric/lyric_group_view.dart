import 'package:flutter/material.dart';

import 'lyric_line_scale.dart';
import 'lyric_viewport_edge_blur.dart';
import 'native_lyric_timeline.dart';

class LyricGroupView extends StatefulWidget {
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
    this.alignment = TextAlign.left,
    this.onUnmount,
    this.onHeightChanged,
  });
  final NativeLyricGroup group;
  final List<double> heights;
  final Widget Function(int) lineBuilder;
  final bool active, playing, motionEnabled;
  final NativeLyricSpringParameters parameters;
  final int resumeRevision;
  final TextAlign alignment;
  final VoidCallback? onUnmount;
  final ValueChanged<double>? onHeightChanged;
  @override
  State<LyricGroupView> createState() => _LyricGroupViewState();
}

class _LyricGroupViewState extends State<LyricGroupView>
    with SingleTickerProviderStateMixin {
  double get _target => widget.active || !widget.playing ? 0 : 80;
  late final AnimationController _slide = AnimationController.unbounded(
    vsync: this,
    value: _target,
  );
  bool _settleOpacity = false;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _slide.addListener(_reportHeight);
  }

  void _reportHeight() {
    final slide = !widget.motionEnabled || _reduced ? _target : _slide.value;
    final progress = NativeLyricMath.backgroundMotion(slide, 1);
    var height = widget.heights[widget.group.main];
    for (final row in widget.group.backgrounds) {
      height +=
          widget.heights[row.line] *
          (row.before ? progress : (widget.active ? 1 : 0));
    }
    widget.onHeightChanged?.call(height);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) _slide.value = _target;
  }

  @override
  void didUpdateWidget(covariant LyricGroupView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _settleOpacity = oldWidget.resumeRevision != widget.resumeRevision;
    if (!widget.motionEnabled ||
        _reduced ||
        _settleOpacity ||
        widget.group.backgrounds.isEmpty) {
      _slide.value = _target;
    } else if (oldWidget.active != widget.active ||
        oldWidget.playing != widget.playing ||
        oldWidget.parameters != widget.parameters ||
        oldWidget.motionEnabled != widget.motionEnabled) {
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
    widget.onUnmount?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final before = widget.group.backgrounds.where((row) => row.before).toList();
    final after = widget.group.backgrounds.where((row) => !row.before).toList();
    final beforeTotal = before.fold<double>(
      0,
      (sum, row) => sum + widget.heights[row.line],
    );
    final afterTotal = after.fold<double>(
      0,
      (sum, row) => sum + widget.heights[row.line],
    );
    final rows = <int, Widget>{
      for (final index in [
        widget.group.main,
        ...widget.group.backgrounds.map((row) => row.line),
      ])
        index: SizedBox(
          height: widget.heights[index],
          child: LyricLineScale(
            active: widget.active,
            playing: widget.playing,
            background: index != widget.group.main,
            enabled: widget.motionEnabled,
            alignment: widget.alignment,
            resumeRevision: widget.resumeRevision,
            child: LyricEdgeBlurLine(
              active: widget.active,
              child: Opacity(
                opacity: NativeLyricMath.lineAlpha(
                  false,
                  widget.active,
                  index != widget.group.main,
                  1,
                ),
                child: widget.lineBuilder(index),
              ),
            ),
          ),
        ),
    };
    final reduced = !widget.motionEnabled || _reduced;
    return AnimatedBuilder(
      animation: _slide,
      builder: (context, _) {
        final slide = reduced ? _target : _slide.value;
        final progress = NativeLyricMath.backgroundMotion(slide, 1);
        final beforeHeight = beforeTotal * progress;
        final afterHeight = widget.active ? afterTotal : 0.0;
        widget.onHeightChanged?.call(
          widget.heights[widget.group.main] + beforeHeight + afterHeight,
        );
        final children = <Widget>[];
        var top = beforeHeight - beforeTotal;
        for (final row in [...before, ...after]) {
          if (!row.before && row == after.first) {
            top = beforeHeight + widget.heights[widget.group.main];
          }
          children.add(
            Positioned(
              key: ValueKey(row.line),
              top: top,
              left: 0,
              right: 0,
              child: LyricBackgroundMotion(
                before: row.before,
                height: widget.heights[row.line],
                active: widget.active,
                slide: row.before ? slide : -slide,
                alignment: widget.alignment,
                settleOpacity: reduced || _settleOpacity,
                child: rows[row.line]!,
              ),
            ),
          );
          top += widget.heights[row.line];
        }
        children.add(
          Padding(
            padding: EdgeInsets.only(top: beforeHeight, bottom: afterHeight),
            child: rows[widget.group.main],
          ),
        );
        return Stack(clipBehavior: Clip.none, children: children);
      },
    );
  }
}

class LyricBackgroundMotion extends StatelessWidget {
  const LyricBackgroundMotion({
    super.key,
    required this.child,
    required this.before,
    required this.height,
    required this.active,
    required this.slide,
    required this.alignment,
    required this.settleOpacity,
  });
  final Widget child;
  final bool before, active, settleOpacity;
  final double height, slide;
  final TextAlign alignment;

  @override
  Widget build(BuildContext context) {
    final horizontal = switch (alignment) {
      TextAlign.right => 1.0,
      TextAlign.center => 0.0,
      _ => -1.0,
    };
    return IgnorePointer(
      ignoring: !active,
      child: ExcludeSemantics(
        excluding: !active,
        child: AnimatedOpacity(
          opacity: active ? 1 : 0,
          duration: settleOpacity
              ? Duration.zero
              : const Duration(milliseconds: 300),
          curve: Curves.ease,
          child: Transform.translate(
            offset: Offset(0, slide * height / 100),
            child: Transform.scale(
              scale: NativeLyricMath.backgroundMotion(slide, 0),
              alignment: Alignment(horizontal, before ? 1 : -1),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
