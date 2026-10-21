import 'package:flutter/material.dart';

/// A quiet handover for live track changes, distinct from directional swipes.
/// Covered/frozen routes synchronize immediately instead of replaying history.
class MiniPlayerTrackTransition extends StatefulWidget {
  const MiniPlayerTrackTransition({
    super.key,
    required this.contentKey,
    required this.child,
    this.animate = true,
  });

  final Object? contentKey;
  final Widget child;
  final bool animate;

  @override
  State<MiniPlayerTrackTransition> createState() =>
      _MiniPlayerTrackTransitionState();
}

class _MiniPlayerTrackTransitionState extends State<MiniPlayerTrackTransition>
    with SingleTickerProviderStateMixin {
  late final _handover =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 280),
        value: 1,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && _outgoing != null) {
          setState(() => _outgoing = null);
        }
      });
  Widget? _outgoing;
  bool _ready = false;
  bool _visible = false;
  bool _reducedMotion = false;
  int _visibilityEpoch = 0;

  void _finish() {
    _outgoing = null;
    _handover.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    final visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    if (!visible || _reducedMotion) _finish();
    if (visible == _visible) return;
    _visible = visible;
    _ready = false;
    final epoch = ++_visibilityEpoch;
    if (visible) {
      // A retained route may rebuild with a newer song on its first frame back.
      // Only changes after that frame qualify as live handovers.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && epoch == _visibilityEpoch) _ready = true;
      });
    }
  }

  @override
  void didUpdateWidget(MiniPlayerTrackTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate || widget.contentKey == null) {
      _finish();
    } else if (widget.contentKey != oldWidget.contentKey) {
      if (_visible &&
          _ready &&
          !_reducedMotion &&
          oldWidget.contentKey != null) {
        if (_handover.isAnimating) {
          // Do not restart with a song that has not finished entering. Resolve
          // rapid updates to the actual selection instead of replaying a tail.
          _finish();
        } else {
          _outgoing = oldWidget.child;
          _handover.forward(from: 0);
        }
      } else {
        _finish();
      }
    }
  }

  @override
  void dispose() {
    _handover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _handover,
    builder: (context, _) {
      final outgoing = _outgoing;
      if (outgoing == null) return widget.child;
      final progress = Curves.easeInOutCubic.transform(_handover.value);
      return ClipRect(
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: FractionalTranslation(
                    translation: Offset(0, -progress),
                    child: outgoing,
                  ),
                ),
              ),
            ),
            // Both rows stay opaque and exactly one row-height apart. They
            // share a moving edge, never the same pixels as in a crossfade.
            FractionalTranslation(
              translation: Offset(0, 1 - progress),
              child: widget.child,
            ),
          ],
        ),
      );
    },
  );
}
