import 'dart:io';

import 'package:baka_music/lyric/lyric_scroll_motion.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _rowTransforms() => find.descendant(
  of: find.byType(LyricScrollMotion),
  matching: find.byElementPredicate(
    (element) =>
        element is RenderObjectElement &&
        element.renderObject is RenderTransform,
  ),
);

double _translationOf(WidgetTester tester, Finder finder) {
  final render = tester.renderObject<RenderTransform>(finder);
  final matrix = Matrix4.identity();
  render.applyPaintTransform(render.child!, matrix);
  return matrix.storage[13];
}

void main() {
  testWidgets(
    'paint-only scroll motion preserves taps, disabling and controller replacement',
    (tester) async {
      final firstScroll = ScrollController();
      final nextScroll = ScrollController();
      final firstTarget = ValueNotifier<LyricScrollTarget?>(null);
      final nextTarget = ValueNotifier<LyricScrollTarget?>(null);
      addTearDown(firstScroll.dispose);
      addTearDown(nextScroll.dispose);
      addTearDown(firstTarget.dispose);
      addTearDown(nextTarget.dispose);
      var taps = 0;
      final rowKey = GlobalKey();
      Future<void> show(
        ScrollController scroll,
        ValueNotifier<LyricScrollTarget?> target, {
        bool enabled = true,
      }) => tester.pumpWidget(
        MaterialApp(
          home: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                const SizedBox(height: 200),
                LyricScrollMotion(
                  scroll: scroll,
                  target: target,
                  index: 4,
                  enabled: enabled,
                  child: GestureDetector(
                    onTap: () => taps++,
                    behavior: HitTestBehavior.opaque,
                    child: SizedBox(
                      key: rowKey,
                      height: 100,
                      child: const Text('seek row'),
                    ),
                  ),
                ),
                const SizedBox(height: 1500),
              ],
            ),
          ),
        ),
      );
      await show(firstScroll, firstTarget);
      firstTarget.value = const LyricScrollTarget(200, 1, true);
      firstScroll.jumpTo(40);
      await tester.pump(const Duration(milliseconds: 16));
      final transforms = _rowTransforms();
      final render = tester.renderObject<RenderTransform>(transforms);
      expect(_translationOf(tester, transforms), greaterThan(0));
      expect(
        tester.getTopLeft(find.byKey(rowKey)).dy,
        closeTo(
          200 - firstScroll.offset + _translationOf(tester, transforms),
          .01,
        ),
      );
      await tester.tapAt(tester.getCenter(find.byKey(rowKey)));
      expect(taps, 1);
      await show(firstScroll, firstTarget, enabled: false);
      expect(_translationOf(tester, transforms), 0);
      firstScroll.jumpTo(80);
      await tester.pump();
      expect(_translationOf(tester, transforms), 0);
      await show(nextScroll, nextTarget);
      expect(tester.renderObject<RenderTransform>(transforms), same(render));
      expect(firstScroll.hasClients, isFalse);
      nextTarget.value = const LyricScrollTarget(200, 1, true);
      nextScroll.jumpTo(120);
      await tester.pump(const Duration(milliseconds: 16));
      final translation = _translationOf(tester, transforms);
      expect(translation, greaterThan(0));
      firstTarget.value = const LyricScrollTarget(0, 0, false);
      expect(_translationOf(tester, transforms), translation);
      nextTarget.value = const LyricScrollTarget(120, 1, false);
      await tester.pump();
      expect(_translationOf(tester, transforms), 0);
      await tester.pumpWidget(const SizedBox());
      nextTarget.value = const LyricScrollTarget(0, 0, true);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  for (final frameRate in [60, 120]) {
    testWidgets(
      'scroll springs update row placement without rebuilding row widgets at $frameRate Hz',
      (tester) async {
        final scroll = ScrollController();
        final target = ValueNotifier<LyricScrollTarget?>(null);
        final previousObserver = debugOnRebuildDirtyWidget;
        var rebuilds = 0;
        addTearDown(() {
          debugOnRebuildDirtyWidget = previousObserver;
          target.dispose();
          scroll.dispose();
        });
        await tester.pumpWidget(
          MaterialApp(
            home: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  for (var index = 0; index < 12; index++)
                    LyricScrollMotion(
                      scroll: scroll,
                      target: target,
                      index: index,
                      enabled: true,
                      child: const SizedBox(height: 100),
                    ),
                ],
              ),
            ),
          ),
        );
        debugOnRebuildDirtyWidget = (element, builtOnce) {
          previousObserver?.call(element, builtOnce);
          if (element.findAncestorWidgetOfExactType<LyricScrollMotion>() !=
              null) {
            rebuilds++;
          }
        };
        target.value = const LyricScrollTarget(200, 3, true);
        for (var frame = 0; frame < frameRate; frame++) {
          scroll.jumpTo((frame + 1) * 200 / frameRate);
          await tester.pump(
            Duration(
              microseconds:
                  ((frame + 1) * 1000000 / frameRate).round() -
                  (frame * 1000000 / frameRate).round(),
            ),
          );
        }
        debugPrint(
          'lyric scroll: rows=12 frames=$frameRate rebuilds=$rebuilds',
        );
        expect(rebuilds, 0);
        debugOnRebuildDirtyWidget = previousObserver;
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets('newly mounted rows join an already published scroll target', (
    tester,
  ) async {
    final scroll = ScrollController();
    final target = ValueNotifier<LyricScrollTarget?>(null);
    Widget view(bool showRow) => MaterialApp(
      home: SingleChildScrollView(
        controller: scroll,
        child: Column(
          children: [
            if (showRow)
              LyricScrollMotion(
                scroll: scroll,
                target: target,
                index: 4,
                enabled: true,
                child: const SizedBox(height: 200),
              ),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    );
    await tester.pumpWidget(view(false));
    scroll.jumpTo(20);
    target.value = const LyricScrollTarget(200, 1, true);
    await tester.pumpWidget(view(true));
    scroll.jumpTo(40);
    await tester.pump(const Duration(milliseconds: 16));
    final transform = _rowTransforms();
    expect(_translationOf(tester, transform), closeTo(20, .01));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    target.dispose();
    scroll.dispose();
  });
  testWidgets('measurements preserve the live scroll and delayed row springs', (
    tester,
  ) async {
    final scroll = ScrollController();
    final target = ValueNotifier<LyricScrollTarget?>(null);
    final spring = AnimationController.unbounded(vsync: tester);
    spring.addListener(() {
      if (scroll.hasClients) scroll.jumpTo(spring.value);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          controller: scroll,
          child: Column(
            children: [
              LyricScrollMotion(
                scroll: scroll,
                target: target,
                index: 4,
                enabled: true,
                child: const SizedBox(height: 200, child: Text('row')),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      ),
    );
    void follow(double offset, {bool animate = true}) => retargetLyricScroll(
      scroll: scroll,
      spring: spring,
      target: target,
      offset: offset,
      anchor: 1,
      animate: animate,
    );
    follow(200);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(scroll.offset, inExclusiveRange(0, 200));
    final before = scroll.offset;
    final velocity = spring.velocity;
    final previous = target.value;
    follow(200);
    expect(target.value, same(previous));
    expect(spring.velocity, closeTo(velocity, .001));
    const adaptive = NativeLyricSpringParameters(stiffness: 220, damping: 32.6);
    retargetLyricScroll(
      scroll: scroll,
      spring: spring,
      target: target,
      offset: 200,
      anchor: 1,
      animate: true,
      parameters: adaptive,
    );
    expect(target.value, isNot(same(previous)));
    expect(target.value!.parameters, adaptive);
    expect(spring.velocity, closeTo(velocity, .001));
    follow(225);
    expect(scroll.offset, closeTo(before, .001));
    expect(spring.velocity, closeTo(velocity, .001));
    expect(spring.isAnimating, isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(scroll.offset, greaterThan(before));
    expect(scroll.offset, lessThan(225));
    final transform = _rowTransforms();
    expect(_translationOf(tester, transform), greaterThan(0));
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(225, .5));
    expect(_translationOf(tester, transform), closeTo(0, .5));
    follow(225, animate: false);
    await tester.pump();
    expect(target.value!.animate, isFalse);
    expect(_translationOf(tester, transform), 0);
    await tester.pumpWidget(const SizedBox());
    spring.dispose();
    target.dispose();
    scroll.dispose();
  });

  testWidgets('explicit reflow settles even while already near its target', (
    tester,
  ) async {
    final scroll = ScrollController();
    final target = ValueNotifier<LyricScrollTarget?>(null);
    final spring = AnimationController.unbounded(vsync: tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          controller: scroll,
          child: const SizedBox(height: 2000),
        ),
      ),
    );
    scroll.jumpTo(100);
    target.value = const LyricScrollTarget(100, 1, true);
    retargetLyricScroll(
      scroll: scroll,
      spring: spring,
      target: target,
      offset: 100.1,
      anchor: 1,
      animate: false,
    );
    expect(target.value!.animate, isFalse);
    expect(spring.isAnimating, isFalse);
    expect(scroll.offset, 100);
    await tester.pumpWidget(const SizedBox());
    spring.dispose();
    target.dispose();
    scroll.dispose();
  });

  testWidgets('layout corrections keep row motion moving without a new delay', (
    tester,
  ) async {
    final scroll = ScrollController();
    final target = ValueNotifier<LyricScrollTarget?>(null);
    final spring = AnimationController.unbounded(vsync: tester);
    spring.addListener(() => scroll.jumpTo(spring.value));
    await tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          controller: scroll,
          child: Column(
            children: [
              LyricScrollMotion(
                scroll: scroll,
                target: target,
                index: 4,
                enabled: true,
                child: const SizedBox(height: 100),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      ),
    );
    void follow(double offset, {int anchor = 1}) => retargetLyricScroll(
      scroll: scroll,
      spring: spring,
      target: target,
      offset: offset,
      anchor: anchor,
      animate: true,
    );
    follow(200);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    for (var correction = 1; correction <= 4; correction++) {
      final oldCurve = target.value!.trajectory!;
      final elapsed = spring.lastElapsedDuration!.inMicroseconds / 1000000;
      final position = spring.value;
      final speed = spring.velocity;
      final acceleration = oldCurve.ddx(elapsed);
      final rowBefore =
          scroll.offset - _translationOf(tester, _rowTransforms());
      follow(200.0 + correction * 5);
      final newCurve = target.value!.trajectory!;
      expect(newCurve.x(0), closeTo(position, .001));
      expect(newCurve.dx(0), closeTo(speed, .001));
      expect(newCurve.ddx(0), closeTo(acceleration, .001));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final rowAfter = scroll.offset - _translationOf(tester, _rowTransforms());
      expect(rowAfter, greaterThan(rowBefore));
    }
    final rowBefore = scroll.offset - _translationOf(tester, _rowTransforms());
    follow(260, anchor: 2);
    await tester.pump();
    final rowAtRetarget =
        scroll.offset - _translationOf(tester, _rowTransforms());
    expect(rowAtRetarget, closeTo(rowBefore, .001));
    await tester.pump(const Duration(milliseconds: 16));
    final rowAfter = scroll.offset - _translationOf(tester, _rowTransforms());
    expect(rowAfter, greaterThan(rowBefore));
    await tester.pumpAndSettle();
    expect(scroll.offset, closeTo(260, .001));
    expect(_translationOf(tester, _rowTransforms()), closeTo(0, .001));
    await tester.pumpWidget(const SizedBox());
    spring.dispose();
    target.dispose();
    scroll.dispose();
  });

  test(
    'auto-follow uses frame layout and measurements do not force-settle',
    () {
      final source = File('lib/player/player_page.dart').readAsStringSync();
      final scheduling = source
          .split('void _scheduleAutoScroll(int index)')[1]
          .split('void _seekToLyricLine')[0];
      expect(scheduling, contains('addPostFrameCallback'));
      expect(scheduling, isNot(contains('Timer(')));
      expect(scheduling, contains('revision != _autoScrollRevision'));
      final measuring = source
          .split('void _onLineMeasured(int index, double height)')[1]
          .split('void _scheduleAutoScroll')[0];
      expect(measuring, contains('animate: _initialLyricPositioned'));
      expect(measuring, contains('_lyricGeometry.invalidate()'));
      expect(measuring, contains('Timer(Duration.zero'));
      expect(measuring, isNot(contains('Duration(milliseconds: 16)')));
      expect(measuring, isNot(contains('animate: false')));
    },
  );
}
