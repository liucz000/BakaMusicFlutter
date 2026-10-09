import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/lyric_interlude_dots.dart';
import 'package:baka_music/lyric/lyric_viewport.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:baka_music/player/lyric_palette.dart';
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

  for (final alignment in [TextAlign.left, TextAlign.right]) {
    for (final width in [80.0, 300.0]) {
      testWidgets('dots align to lyric content edge $alignment width=$width', (
        tester,
      ) async {
        final position = ValueNotifier(const Duration(seconds: 2));
        addTearDown(position.dispose);
        const boundsKey = ValueKey('lyric-content-bounds');
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(),
              child: Center(
                child: SizedBox(
                  key: boundsKey,
                  width: width,
                  child: LyricInterludeDots(
                    interval: const NativeLyricInterlude(0, .02, 8.02, 0),
                    position: position,
                    geometry: LyricInterludeGeometry(
                      fontSize: 48,
                      windowHeight: 800,
                      contentWidth: width,
                    ),
                    color: Colors.white,
                    alignment: alignment,
                  ),
                ),
              ),
            ),
          ),
        );
        final bounds = tester.getRect(find.byKey(boundsKey));
        final first = tester.getRect(
          find.byKey(const ValueKey('interlude-dot-0')),
        );
        final last = tester.getRect(
          find.byKey(const ValueKey('interlude-dot-2')),
        );
        if (alignment == TextAlign.left) {
          expect(
            first.left,
            closeTo(bounds.left + LyricFont.horizontalPadding, .01),
          );
        } else {
          expect(
            last.right,
            closeTo(bounds.right - LyricFont.horizontalPadding, .01),
          );
        }
        expect(first.left, greaterThanOrEqualTo(bounds.left));
        expect(last.right, lessThanOrEqualTo(bounds.right));
        for (final milliseconds in [750, 7900]) {
          position.value = Duration(milliseconds: milliseconds);
          await tester.pump();
          final edge = tester.getRect(
            find.byKey(
              ValueKey(
                alignment == TextAlign.left
                    ? 'interlude-dot-0'
                    : 'interlude-dot-2',
              ),
            ),
          );
          expect(
            alignment == TextAlign.left ? edge.left : edge.right,
            closeTo(
              alignment == TextAlign.left
                  ? bounds.left + LyricFont.horizontalPadding
                  : bounds.right - LyricFont.horizontalPadding,
              .01,
            ),
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('waiting presence animates space and retains frozen exit ink', (
    tester,
  ) async {
    final presence = LyricInterludePresence(vsync: tester);
    addTearDown(presence.dispose);
    final position = ValueNotifier(const Duration(seconds: 2));
    addTearDown(position.dispose);
    final metrics = LyricViewportMetrics()..reset(1);
    metrics.recordHeight(0, 40);
    final geometry = LyricInterludeGeometry(
      fontSize: 28,
      windowHeight: 800,
      contentWidth: 300,
    );
    const interval = NativeLyricInterlude(0, .02, 8.02, 0);
    const spaceKey = ValueKey('waiting-space');
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            height: 300,
            child: AnimatedBuilder(
              animation: presence,
              builder: (context, _) {
                final shown = presence.interval;
                final height = geometry.height * presence.visibility;
                metrics.setInterludeSpace(
                  shown?.nextGroup ?? -1,
                  height,
                  shiftPrevious: false,
                );
                return ListView.builder(
                  itemCount: 1,
                  itemExtentBuilder: (index, _) => metrics.heightAt(index),
                  itemBuilder: (context, index) => Column(
                    children: [
                      LyricInterludeSpace(
                        key: spaceKey,
                        presence: presence,
                        position: position,
                        geometry: geometry,
                        color: Colors.white,
                      ),
                      const SizedBox(height: 40, child: Text('verse')),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    presence.update(interval, position: position.value);
    await tester.pump();
    expect(tester.getSize(find.byKey(spaceKey)).height, 0);
    await tester.pump(const Duration(milliseconds: 125));
    final middle = tester.getSize(find.byKey(spaceKey)).height;
    expect(middle, greaterThan(0));
    expect(middle, lessThan(geometry.height));
    expect(metrics.heightAt(0), closeTo(40 + middle, .01));
    await tester.pump(const Duration(milliseconds: 125));
    expect(tester.getSize(find.byKey(spaceKey)).height, geometry.height);
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
    final dotOpacity = tester
        .widget<Opacity>(find.byKey(const ValueKey('interlude-dot-0')))
        .opacity;
    presence.update(null, position: const Duration(seconds: 3));
    position.value = const Duration(seconds: 9);
    await tester.pump();
    expect(presence.interval, interval);
    expect(presence.frozenPosition, const Duration(seconds: 2));
    expect(tester.getSize(find.byKey(spaceKey)).height, geometry.height);
    expect(
      tester
          .widget<Opacity>(find.byKey(const ValueKey('interlude-dot-0')))
          .opacity,
      dotOpacity,
    );
    await tester.pump(const Duration(milliseconds: 125));
    expect(presence.visibility, greaterThan(0));
    expect(presence.visibility, lessThan(1));
    expect(
      tester.getSize(find.byKey(spaceKey)).height,
      lessThan(geometry.height),
    );
    presence.update(interval, position: const Duration(seconds: 2));
    final reversing = presence.visibility;
    await tester.pump();
    expect(presence.visibility, reversing);
    await tester.pumpAndSettle();
    expect(presence.visibility, 1);
    expect(presence.frozenPosition, isNull);
    presence.update(null, position: position.value);
    await tester.pumpAndSettle();
    expect(presence.interval, isNull);
    expect(find.byType(LyricInterludeDots), findsNothing);
    expect(metrics.heightAt(0), 40);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('seek and reduced-motion snap without leaving waiting ghosts', (
    tester,
  ) async {
    final presence = LyricInterludePresence(vsync: tester);
    addTearDown(presence.dispose);
    const interval = NativeLyricInterlude(0, .02, 8.02, 0);
    presence.update(interval, position: Duration.zero, snap: true);
    expect(presence.visibility, 1);
    presence.update(null, position: const Duration(seconds: 9), snap: true);
    expect(presence.interval, isNull);
    expect(presence.visibility, 0);
    expect(tester.binding.transientCallbackCount, 0);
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
