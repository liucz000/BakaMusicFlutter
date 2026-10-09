import 'package:flutter/material.dart';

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
  double get width => diameter * 3 + fontSize * .25 * 2 + 12 + fontSize * 1.5;
}

class LyricInterludeDots extends StatelessWidget {
  const LyricInterludeDots({
    super.key,
    required this.interval,
    required this.position,
    required this.geometry,
    required this.color,
    this.alignment = TextAlign.left,
  });
  final NativeLyricInterlude interval;
  final ValueNotifier<Duration> position;
  final LyricInterludeGeometry geometry;
  final Color color;
  final TextAlign alignment;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: ValueListenableBuilder<Duration>(
        valueListenable: position,
        builder: (context, position, _) {
          final elapsed =
              position.inMicroseconds / 1000000 + .02 - interval.start;
          final duration = interval.end - interval.start;
          final scale = MediaQuery.disableAnimationsOf(context)
              ? .7
              : NativeLyricMath.interludeMotion(elapsed, duration, 0);
          return SizedBox(
            height: geometry.height,
            child: Align(
              alignment: alignment == TextAlign.right
                  ? Alignment.centerRight
                  : alignment == TextAlign.center
                  ? Alignment.center
                  : Alignment.centerLeft,
              child: Transform.scale(
                scale: scale,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: geometry.width,
                    height: geometry.dotBoxHeight,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: geometry.fontSize * .75,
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
                            SizedBox(
                              width:
                                  4 + (index < 2 ? geometry.fontSize * .25 : 0),
                            ),
                          ],
                        ],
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
