import 'package:baka_music/lyric/lyric_subline_opacity.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native alpha targets and delay match PC CSS', () {
    expect(NativeLyricMath.lineAlpha(true, true, false, 0), .5);
    expect(NativeLyricMath.lineAlpha(true, false, true, 0), .5);
    expect(NativeLyricMath.lineAlpha(false, true, false, 0), .618);
    expect(NativeLyricMath.lineAlpha(false, false, false, 0), .3);
    expect(NativeLyricMath.lineAlpha(false, true, true, 1), .4);
    for (final start in [.3, .618]) {
      final target = start == .3 ? .618 : .3;
      final simulation = NativeLyricSublineSimulation(start, target);
      expect(simulation.x(.249), start);
      expect(simulation.dx(.249), 0);
      expect(
        simulation.x(.35),
        closeTo(start + (target - start) * .8024033877, .00000001),
      );
      expect(simulation.x(.45), target);
      expect(simulation.isDone(.449), isFalse);
      expect(simulation.isDone(.45), isTrue);
    }
  });
  for (final brightness in Brightness.values) {
    testWidgets(
      'subline delay, reversal, browsing and restoration: $brightness',
      (tester) async {
        var taps = 0;
        Future<void> show(
          double opacity, {
          int revision = 0,
          bool reduced = false,
          bool browsing = false,
        }) => tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: LyricSublineOpacity(
                opacity: opacity,
                resumeRevision: revision,
                browsing: browsing,
                child: GestureDetector(
                  onTap: () => taps++,
                  child: const Text('副行'),
                ),
              ),
            ),
          ),
        );
        double alpha() =>
            tester.widget<Opacity>(find.byType(Opacity).first).opacity;
        await show(.3);
        final ink = tester.element(find.text('副行'));
        await show(.618);
        await tester.pump(const Duration(milliseconds: 249));
        expect(alpha(), .3);
        await tester.pump(const Duration(milliseconds: 101));
        expect(
          alpha(),
          closeTo(NativeLyricSublineSimulation(.3, .618).x(.35), .00001),
        );
        final interrupted = alpha();
        await show(.3);
        expect(alpha(), closeTo(interrupted, .00001));
        await tester.pump(const Duration(milliseconds: 249));
        expect(alpha(), closeTo(interrupted, .00001));
        await show(.618, browsing: true);
        final held = alpha();
        await tester.pump(const Duration(milliseconds: 600));
        expect(alpha(), held);
        expect(tester.binding.transientCallbackCount, 0);
        await show(.618);
        await tester.pump(const Duration(milliseconds: 451));
        expect(alpha(), .618);
        await show(.3);
        await tester.pump(const Duration(milliseconds: 300));
        await show(.3, revision: 1);
        expect(alpha(), .3);
        expect(tester.binding.transientCallbackCount, 0);
        await show(.618, revision: 1);
        await tester.pump(const Duration(milliseconds: 300));
        await show(.618, revision: 1, reduced: true);
        expect(alpha(), .618);
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.element(find.text('副行')), same(ink));
        await tester.tap(find.text('副行'));
        expect(taps, 1);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
