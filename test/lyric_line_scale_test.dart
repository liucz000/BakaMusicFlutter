import 'package:baka_music/lyric/lyric_line_scale.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final frameRate in [60, 120]) {
    testWidgets(
      'scale spring does not rebuild its transform at $frameRate Hz',
      (tester) async {
        Future<void> show(bool active) => tester.pumpWidget(
          MaterialApp(
            home: LyricLineScale(
              active: active,
              playing: true,
              background: false,
              alignment: TextAlign.right,
              resumeRevision: 0,
              child: const SizedBox(width: 200, height: 80),
            ),
          ),
        );
        await show(false);
        await show(true);
        final previousObserver = debugOnRebuildDirtyWidget;
        var rebuilds = 0;
        addTearDown(() => debugOnRebuildDirtyWidget = previousObserver);
        debugOnRebuildDirtyWidget = (element, builtOnce) {
          previousObserver?.call(element, builtOnce);
          if (element.findAncestorWidgetOfExactType<LyricLineScale>() != null) {
            rebuilds++;
          }
        };
        for (var frame = 0; frame < frameRate; frame++) {
          await tester.pump(
            Duration(
              microseconds:
                  ((frame + 1) * 1000000 / frameRate).round() -
                  (frame * 1000000 / frameRate).round(),
            ),
          );
        }
        debugPrint('lyric scale: frames=$frameRate rebuilds=$rebuilds');
        expect(rebuilds, 0);
        debugOnRebuildDirtyWidget = previousObserver;
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  test(
    'Rust scale targets and analytic velocity use PC main/background springs',
    () {
      for (final background in [false, true]) {
        final spring = NativeLyricScaleSpring(
          1,
          -.2,
          active: false,
          playing: true,
          background: background,
        );
        expect(spring.target, background ? .75 : .97);
        expect(spring.x(0), 1);
        expect(spring.dx(0), closeTo(-.2, 1e-9));
        const time = .15, step = .00001;
        expect(
          (spring.x(time + step) - spring.x(time - step)) / (2 * step),
          closeTo(spring.dx(time), .00001),
        );
        expect(spring.isDone(5), isTrue);
        final interrupted = NativeLyricScaleSpring(
          spring.x(time),
          spring.dx(time),
          active: true,
          playing: true,
          background: background,
        );
        expect(interrupted.x(0), spring.x(time));
        expect(interrupted.dx(0), closeTo(spring.dx(time), .00001));
        expect(interrupted.target, 1);
        expect(
          NativeLyricScaleSpring(
            .9,
            0,
            active: false,
            playing: false,
            background: background,
          ).target,
          1,
        );
      }
    },
  );
  for (final background in [false, true]) {
    testWidgets(
      'line scale retains ink, pause, right pivot and interruption: $background',
      (tester) async {
        Future<void> show(
          bool active, {
          bool playing = true,
          int revision = 0,
          bool reduced = false,
          bool enabled = true,
        }) => tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Align(
                alignment: Alignment.topLeft,
                child: LyricLineScale(
                  active: active,
                  playing: playing,
                  background: background,
                  enabled: enabled,
                  alignment: TextAlign.right,
                  resumeRevision: revision,
                  child: const SizedBox(
                    key: ValueKey('ink'),
                    width: 200,
                    height: 80,
                  ),
                ),
              ),
            ),
          ),
        );
        Finder transform() => find.descendant(
          of: find.byType(LyricLineScale),
          matching: find.byElementPredicate(
            (element) =>
                element is RenderObjectElement &&
                element.renderObject is RenderTransform,
          ),
        );
        double scale() {
          final render = tester.renderObject<RenderTransform>(transform());
          final matrix = Matrix4.identity();
          render.applyPaintTransform(render.child!, matrix);
          expect(
            matrix.storage[12],
            closeTo(200 * (1 - matrix.storage[0]), .00001),
          );
          return matrix.storage[0];
        }

        await show(false);
        final ink = tester.element(find.byKey(const ValueKey('ink')));
        expect(scale(), background ? .75 : .97);
        expect(
          tester.renderObject<RenderTransform>(transform()).alignment,
          Alignment.centerRight,
        );
        await show(true);
        expect(tester.element(find.byKey(const ValueKey('ink'))), same(ink));
        await tester.pump(const Duration(milliseconds: 80));
        final entering = scale();
        expect(entering, inExclusiveRange(background ? .75 : .97, 1));
        await show(false);
        expect(scale(), closeTo(entering, .00001));
        await tester.pump(const Duration(milliseconds: 16));
        await show(false, playing: false);
        await tester.pumpAndSettle();
        expect(scale(), closeTo(1, .0001));
        await show(false, revision: 1);
        expect(scale(), background ? .75 : .97);
        await show(true, reduced: true);
        expect(scale(), 1);
        await show(false, enabled: false);
        expect(scale(), background ? .75 : .97);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
