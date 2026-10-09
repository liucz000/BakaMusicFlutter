import 'dart:io';

import 'package:baka_music/lyric/lyric_browse_scroll_controller.dart';
import 'package:baka_music/lyric/lyric_scroll_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final physics in [
    const ClampingScrollPhysics(),
    const BouncingScrollPhysics(),
  ]) {
    testWidgets('playback shifts preserve live drag with $physics', (
      tester,
    ) async {
      final scroll = LyricBrowseScrollController();
      await tester.pumpWidget(
        MaterialApp(
          home: ListView.builder(
            controller: scroll,
            physics: physics,
            itemExtent: 50,
            itemCount: 100,
            itemBuilder: (context, index) => Text('line $index'),
          ),
        ),
      );
      scroll.jumpTo(600);
      await tester.pump();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(ListView)),
      );
      await gesture.moveBy(const Offset(0, -70));
      await tester.pump(const Duration(milliseconds: 16));
      final position = scroll.position as ScrollPositionWithSingleContext;
      final activity = position.activity;
      expect(activity, isA<DragScrollActivity>());
      final before = scroll.offset;
      scroll.shiftForPlayback(20);
      await tester.pump();
      expect(scroll.offset, closeTo(before + 20, .01));
      expect(position.activity, same(activity));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
      expect(scroll.offset, greaterThan(before + 20));
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
    });

    testWidgets('playback shifts survive inertial ticks with $physics', (
      tester,
    ) async {
      final scroll = LyricBrowseScrollController();
      await tester.pumpWidget(
        MaterialApp(
          home: ListView.builder(
            controller: scroll,
            physics: physics,
            itemExtent: 50,
            itemCount: 100,
            itemBuilder: (context, index) => Text('line $index'),
          ),
        ),
      );
      scroll.jumpTo(600);
      await tester.pump();
      await tester.fling(find.byType(ListView), const Offset(0, -200), 800);
      await tester.pump(const Duration(milliseconds: 16));
      final position = scroll.position as ScrollPositionWithSingleContext;
      final activity = position.activity;
      expect(activity, isA<BallisticScrollActivity>());
      final before = scroll.offset;
      scroll.shiftForPlayback(30);
      await tester.pump(const Duration(milliseconds: 16));
      expect(position.activity, same(activity));
      expect(scroll.offset, greaterThan(before + 30));
      scroll.shiftForPlayback(20);
      final shifted = scroll.offset;
      await tester.pump(const Duration(milliseconds: 16));
      expect(scroll.offset, greaterThan(shifted));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
    });
  }

  testWidgets(
    'natural spring retarget keeps browse displacement and clamps ends',
    (tester) async {
      final scroll = LyricBrowseScrollController();
      final spring = AnimationController.unbounded(vsync: tester);
      final target = ValueNotifier<LyricScrollTarget?>(null);
      var followOffset = 100.0;
      void advance(double next) {
        scroll.shiftForPlayback(next - followOffset);
        followOffset = next;
      }

      spring.addListener(() => advance(spring.value));
      await tester.pumpWidget(
        MaterialApp(
          home: SingleChildScrollView(
            controller: scroll,
            child: const SizedBox(height: 4000),
          ),
        ),
      );
      scroll.jumpTo(400);
      retargetLyricScroll(
        scroll: scroll,
        spring: spring,
        target: target,
        offset: 180,
        anchor: 3,
        animate: true,
        followOffset: followOffset,
        onSettled: advance,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(scroll.offset - followOffset, closeTo(300, .01));
      scroll.shiftForPlayback(40);
      retargetLyricScroll(
        scroll: scroll,
        spring: spring,
        target: target,
        offset: 260,
        anchor: 4,
        animate: true,
        followOffset: followOffset,
        onSettled: advance,
      );
      await tester.pumpAndSettle();
      expect(scroll.offset - followOffset, closeTo(340, .01));
      retargetLyricScroll(
        scroll: scroll,
        spring: spring,
        target: target,
        offset: 300,
        anchor: 4,
        animate: false,
        followOffset: followOffset,
        onSettled: advance,
      );
      expect(scroll.offset, closeTo(640, .01));
      scroll.jumpTo(scroll.position.maxScrollExtent - 5);
      scroll.shiftForPlayback(100);
      expect(scroll.offset, scroll.position.maxScrollExtent);
      scroll.shiftForPlayback(double.nan);
      expect(scroll.offset, scroll.position.maxScrollExtent);
      await tester.pumpWidget(const SizedBox());
      spring.dispose();
      target.dispose();
      scroll.dispose();
    },
  );

  test('production schedules natural follow while browsing and waits for gesture end', () {
    final source = File('lib/player/player_page.dart').readAsStringSync();
    final start = source
        .split('void _enterManualDrag() {')[1]
        .split('void _scheduleBrowseReturn')[0];
    expect(start, isNot(contains('_lyricSpring.stop()')));
    final scheduling = source
        .split('void _scheduleAutoScroll(int index)')[1]
        .split('void _seekToLyricLine')[0];
    expect(scheduling, isNot(contains('_manualMode')));
    expect(source, contains('notification is ScrollStartNotification'));
    expect(source, contains('notification is ScrollEndNotification'));
    expect(source, contains('_scrollController.shiftForPlayback(delta)'));
    expect(source, contains('browsing: false'));
  });
}
