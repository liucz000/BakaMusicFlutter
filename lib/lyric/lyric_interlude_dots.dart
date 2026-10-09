import 'package:flutter/material.dart';

import '../player/lyric_palette.dart';
import 'native_lyric_timeline.dart';

class LyricInterludeGeometry {
  LyricInterludeGeometry({
    required this.fontSize,
    required double windowHeight,
    required this.contentWidth,
  }) : diameter = (windowHeight * .01).clamp(fontSize * .5, fontSize * 3);
  final double fontSize, contentWidth, diameter;
  double get margin => fontSize * .4;
  double get verticalPadding => contentWidth * .025;
  double get dotBoxHeight => diameter + verticalPadding * 2;
  double get height => dotBoxHeight + margin * 2;
  double get width => diameter * 3 + (4 + fontSize * .25) * 2;
}

class LyricInterludePresence extends ChangeNotifier {
  LyricInterludePresence({required TickerProvider vsync})
    : _animation = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 250),
      ) {
    _animation.addListener(notifyListeners);
    _animation.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && _target == null) {
        interval = null;
        frozenPosition = null;
        notifyListeners();
      }
    });
  }

  final AnimationController _animation;
  NativeLyricInterlude? _target;
  NativeLyricInterlude? interval;
  Duration? frozenPosition;
  Duration _lastPosition = Duration.zero;
  double get visibility => Curves.ease.transform(_animation.value);

  void update(
    NativeLyricInterlude? next, {
    required Duration position,
    bool snap = false,
  }) {
    if (next == _target) {
      if (next != null) _lastPosition = position;
      if (!snap ||
          (!_animation.isAnimating &&
              interval == next &&
              frozenPosition == null &&
              _animation.value == (next == null ? 0 : 1))) {
        return;
      }
    }
    _target = next;
    if (snap) {
      _animation.stop();
      interval = next;
      frozenPosition = null;
      _lastPosition = position;
      _animation.value = next == null ? 0 : 1;
    } else if (next != null) {
      if (interval?.nextGroup != next.nextGroup) _animation.value = 0;
      interval = next;
      frozenPosition = null;
      _lastPosition = position;
      _animation.forward();
    } else {
      frozenPosition = _lastPosition;
      _animation.reverse();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }
}

class LyricInterludeSpace extends StatelessWidget {
  const LyricInterludeSpace({
    super.key,
    required this.presence,
    required this.position,
    required this.geometry,
    required this.color,
    this.alignment = TextAlign.left,
  });

  final LyricInterludePresence presence;
  final ValueNotifier<Duration> position;
  final LyricInterludeGeometry geometry;
  final Color color;
  final TextAlign alignment;

  @override
  Widget build(BuildContext context) {
    final interval = presence.interval;
    if (interval == null) return const SizedBox.shrink();
    return SizedBox(
      height: geometry.height * presence.visibility,
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minHeight: geometry.height,
        maxHeight: geometry.height,
        child: Opacity(
          opacity: presence.visibility,
          child: LyricInterludeDots(
            interval: interval,
            frozenPosition: presence.frozenPosition,
            position: position,
            geometry: geometry,
            color: color,
            alignment: alignment,
          ),
        ),
      ),
    );
  }
}

class LyricInterludeDots extends StatelessWidget {
  const LyricInterludeDots({
    super.key,
    required this.interval,
    required this.position,
    required this.geometry,
    required this.color,
    this.alignment = TextAlign.left,
    this.frozenPosition,
  });
  final NativeLyricInterlude interval;
  final ValueNotifier<Duration> position;
  final LyricInterludeGeometry geometry;
  final Color color;
  final TextAlign alignment;
  final Duration? frozenPosition;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: ValueListenableBuilder<Duration>(
        valueListenable: position,
        builder: (context, position, _) {
          position = frozenPosition ?? position;
          final elapsed =
              position.inMicroseconds / 1000000 + .02 - interval.start;
          final duration = interval.end - interval.start;
          final scale = MediaQuery.disableAnimationsOf(context)
              ? .7
              : NativeLyricMath.interludeMotion(elapsed, duration, 0);
          return SizedBox(
            height: geometry.height,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: LyricFont.horizontalPadding,
              ),
              child: Align(
                alignment: alignment == TextAlign.right
                    ? Alignment.centerRight
                    : alignment == TextAlign.center
                    ? Alignment.center
                    : Alignment.centerLeft,
                child: Transform.scale(
                  scale: scale,
                  alignment: alignment == TextAlign.right
                      ? Alignment.centerRight
                      : alignment == TextAlign.center
                      ? Alignment.center
                      : Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(
                      width: geometry.width,
                      height: geometry.dotBoxHeight,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: geometry.verticalPadding,
                        ),
                        child: Row(
                          children: [
                            for (var index = 0; index < 3; index++) ...[
                              Opacity(
                                key: ValueKey('interlude-dot-$index'),
                                opacity: NativeLyricMath.interludeMotion(
                                  elapsed,
                                  duration,
                                  index + 1,
                                ),
                                child: Container(
                                  width: geometry.diameter,
                                  height: geometry.diameter,
                                  decoration: BoxDecoration(
                                    color: color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                              if (index < 2)
                                SizedBox(width: 4 + geometry.fontSize * .25),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}
