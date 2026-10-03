import 'package:flutter/material.dart';

/// Slides complete, opaque pages (including their own app bars), retaining state.
/// Retargets from current positions when another tab is pressed mid-transition.
class RetainedTabView extends StatefulWidget {
  const RetainedTabView({
    super.key,
    required this.index,
    required this.children,
    this.duration = const Duration(milliseconds: 460),
  });
  final int index;
  final List<Widget> children;
  final Duration duration;
  @override
  State<RetainedTabView> createState() => _RetainedTabViewState();
}

class _RetainedTabViewState extends State<RetainedTabView>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: widget.duration,
  )..addStatusListener(_settled);
  final Map<int, double> _starts = {}, _ends = {};

  // Mount on first selection and retain state thereafter.
  final Set<int> _mounted = {};
  bool _reduced = false;
  double get _t => Curves.easeInOutCubicEmphasized.transform(_motion.value);
  double _offset(int i) => _starts[i]! + (_ends[i]! - _starts[i]!) * _t;
  @override
  void initState() {
    super.initState();
    _mounted.add(widget.index);
    _starts[widget.index] = 0;
    _ends[widget.index] = 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(RetainedTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _motion.duration = widget.duration;
    // 切到还没挂载的页面时必须先挂上它，否则下面按 _starts 算的位移没有子树。
    _mounted.add(widget.index);
    if (oldWidget.index == widget.index) return;
    final current = {for (final i in _starts.keys) i: _offset(i)};
    final direction =
        (widget.index > oldWidget.index ? 1.0 : -1.0) *
        (Directionality.of(context) == TextDirection.rtl ? -1 : 1);
    _motion.stop();
    _starts.clear();
    _ends.clear();
    if (_reduced) {
      _starts[widget.index] = 0;
      _ends[widget.index] = 0;
      return;
    }
    for (final entry in current.entries) {
      if (entry.value.abs() < .999 || entry.key == widget.index) {
        _starts[entry.key] = entry.value;
        _ends[entry.key] = entry.key == widget.index ? 0 : -direction;
      }
    }
    _starts.putIfAbsent(widget.index, () => direction);
    _ends[widget.index] = 0;
    _motion.forward(from: 0);
  }

  void _settled(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    setState(() {
      _starts
        ..clear()
        ..[widget.index] = 0;
      _ends
        ..clear()
        ..[widget.index] = 0;
    });
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: _motion,
        builder: (context, _) => Stack(
          fit: StackFit.expand,
          children: [
            for (var i = 0; i < widget.children.length; i++)
              if (_mounted.contains(i))
                Offstage(
                  key: ValueKey(i),
                  offstage: !_starts.containsKey(i),
                  child: TickerMode(
                    enabled: _starts.containsKey(i),
                    child: ExcludeSemantics(
                      excluding: i != widget.index,
                      child: IgnorePointer(
                        ignoring: i != widget.index || _motion.isAnimating,
                        child: ExcludeFocus(
                          excluding: i != widget.index,
                          child: Transform.translate(
                            offset: Offset(
                              (_starts.containsKey(i) ? _offset(i) : 0) *
                                  constraints.maxWidth,
                              0,
                            ),
                            child: RepaintBoundary(
                              child: _RetainedPageFrame(
                                active: i == widget.index,
                                child: widget.children[i],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else
                // 还没轮到挂载：只留一个占位，页面子树根本不进树。
                SizedBox.shrink(key: ValueKey('pending-$i')),
          ],
        ),
      ),
    ),
  );
}

/// A hidden/outgoing tab keeps its previous viewport and configuration. In a
/// master-detail shell the active page width changes when switching tabs;
/// laying out hidden lists at that new width would clamp their scroll offsets.
class _RetainedPageFrame extends StatefulWidget {
  const _RetainedPageFrame({required this.active, required this.child});
  final bool active;
  final Widget child;
  @override
  State<_RetainedPageFrame> createState() => _RetainedPageFrameState();
}

class _RetainedPageFrameState extends State<_RetainedPageFrame> {
  ({Size size, MediaQueryData media, Widget child})? _frame;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      if (widget.active || _frame == null) {
        _frame = (
          size: bounds.biggest,
          media: MediaQuery.of(context),
          child: widget.child,
        );
      }
      final frame = _frame!;
      return OverflowBox(
        alignment: AlignmentDirectional.topStart,
        minWidth: frame.size.width,
        maxWidth: frame.size.width,
        minHeight: frame.size.height,
        maxHeight: frame.size.height,
        child: MediaQuery(data: frame.media, child: frame.child),
      );
    },
  );
}
