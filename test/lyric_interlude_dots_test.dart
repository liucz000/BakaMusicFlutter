import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/lyric_interlude_dots.dart';
import 'package:baka_music/lyric/lyric_viewport.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native intro survives catch-up but explicit seek restarts phase', () {
    final timeline = NativeLyricFollowTimeline();
    addTearDown(timeline.dispose);
    timeline.setLines([
      LyricLine(
        startTime: const Duration(seconds: 5),
        lineDuration: const Duration(seconds: 1),
        text: 'verse',
      ),
    ]);
    final intro = timeline.at(Duration.zero).interlude!;
    expect(intro.start, .02);
    expect(intro.end, 4.75);
    expect(
      timeline
          .at(
            const Duration(seconds: 2),
            seeking: true,
            restartInterlude: false,
          )
          .interlude,
      intro,
    );
    expect(
      timeline.at(const Duration(seconds: 3), seeking: true).interlude!.start,
      3.02,
    );
    expect(timeline.at(const Duration(seconds: 5)).interlude, isNull);
    expect(timeline.at(const Duration(seconds: 8)).interlude, isNull);
  });

  test('waiting space shifts prior rows without becoming a lyric anchor', () {
    final metrics = LyricViewportMetrics()..reset(3);
    metrics.recordHeight(0, 40);
    metrics.recordHeight(1, 80);
    metrics.recordHeight(2, 100);
    final top = metrics.topPaddingFor(800);
    final bottom = metrics.bottomPaddingFor(800);
    double offset(int index) =>
        metrics.offsetFor(index: index, viewportHeight: 800, topPadding: top);
    expect(offset(2), 150);
    metrics.setInterludeSpace(1, 50, shiftPrevious: true);
    expect(metrics.lineCount, 3);
    expect(metrics.heightAt(1), 130);
    expect(offset(0), 50);
    expect(offset(1), 110);
    expect(offset(2), 200);
    expect(metrics.topPaddingFor(800), top);
    expect(metrics.bottomPaddingFor(800), bottom);
    metrics.setInterludeSpace(0, 50, shiftPrevious: false);
    expect(offset(0), 0);
    expect(offset(2), 150);
    metrics.setInterludeSpace(-1, 0, shiftPrevious: false);
    expect(metrics.heightAt(0), 40);
    expect(offset(2), 150);
  });

  test('PC dot progress and exit use native audio time', () {
    for (var kind = 1; kind <= 3; kind++) {
      expect(
        NativeLyricMath.interludeMotion(.75, 8, kind),
        closeTo(.125, 1e-9),
      );
      expect(NativeLyricMath.interludeMotion(8.01, 8, kind), 0);
    }
    expect(
      NativeLyricMath.interludeMotion(2, 8, 1),
      closeTo(2 * 3 / 7.25 * .75, 1e-9),
    );
  });

  testWidgets('duet waiting row aligns right and does not intercept taps', (
    tester,
  ) async {
    final position = ValueNotifier(const Duration(seconds: 2));
    addTearDown(position.dispose);
    var taps = 0;
    Future<void> render(TextAlign alignment) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              child: LyricInterludeDots(
                interval: const NativeLyricInterlude(0, .02, 8.02, 0),
                position: position,
                geometry: LyricInterludeGeometry(
                  fontSize: 28,
                  windowHeight: 800,
                  contentWidth: 300,
                ),
                color: Colors.black,
                alignment: alignment,
              ),
            ),
          ),
        ),
      ),
    );
    await render(TextAlign.left);
    final left = tester
        .getCenter(find.byKey(const ValueKey('interlude-dot-0')))
        .dx;
    await render(TextAlign.right);
    final right = tester
        .getCenter(find.byKey(const ValueKey('interlude-dot-0')))
        .dx;
    expect(right - left, greaterThan(180));
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('interlude-dot-0'))),
    );
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'three dots pause without ticker and fit narrow widths reduced=$reduced',
      (tester) async {
        final position = ValueNotifier(Duration.zero);
        addTearDown(position.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Center(
                child: SizedBox(
                  width: 80,
                  child: LyricInterludeDots(
                    interval: const NativeLyricInterlude(0, .02, 8.02, 0),
                    position: position,
                    geometry: LyricInterludeGeometry(
                      fontSize: 48,
                      windowHeight: 800,
                      contentWidth: 80,
                    ),
                    color: Colors.white,
                    alignment: TextAlign.right,
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        Opacity dot(int index) => tester.widget<Opacity>(
          find.byKey(ValueKey('interlude-dot-$index')),
        );
        expect(dot(0).opacity, 0);
        position.value = const Duration(milliseconds: 750);
        await tester.pump();
        expect(dot(0).opacity, closeTo(.125, 1e-9));
        final transform = tester
            .widget<Transform>(find.byType(Transform).last)
            .transform;
        await tester.pump(const Duration(seconds: 10));
        expect(dot(0).opacity, closeTo(.125, 1e-9));
        expect(
          tester.widget<Transform>(find.byType(Transform).last).transform,
          transform,
        );
        expect(tester.binding.transientCallbackCount, 0);
        if (reduced) expect(transform.entry(0, 0), .7);
        position.value = const Duration(seconds: 2);
        await tester.pump();
        expect(dot(0).opacity, greaterThan(dot(1).opacity));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
