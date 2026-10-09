import 'dart:ui' as ui;

import 'package:baka_music/lyric/lyric_group_effect.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'mobile viewport disables old row blur without replacing content',
    (tester) async {
      Future<void> show(bool enabled) => tester.pumpWidget(
        MaterialApp(
          home: LyricGroupEffect(
            blur: 5,
            blurEnabled: enabled,
            resumeRevision: 0,
            child: const Text('retained lyric'),
          ),
        ),
      );
      await show(true);
      final ink = tester.element(find.text('retained lyric'));
      expect(
        tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
        isTrue,
      );
      await show(false);
      expect(
        tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
        isFalse,
      );
      expect(tester.element(find.text('retained lyric')), same(ink));
      expect(tester.binding.transientCallbackCount, 0);
    },
  );
  testWidgets(
    'opacity and blur retarget independently and settle without replacing ink',
    (tester) async {
      Future<void> show(
        double opacity,
        double blur, {
        int revision = 0,
        bool reduced = false,
      }) => tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: LyricGroupEffect(
              opacity: opacity,
              blur: blur,
              resumeRevision: revision,
              child: const Text('保留歌词'),
            ),
          ),
        ),
      );
      Opacity opacityWidget() =>
          tester.widget<Opacity>(find.byType(Opacity).first);
      await show(.85, 0);
      final ink = tester.element(find.text('保留歌词'));
      expect(opacityWidget().opacity, .85);
      await show(.2, 0);
      await tester.pump(const Duration(milliseconds: 200));
      final midpoint = opacityWidget().opacity;
      expect(midpoint, inExclusiveRange(.2, .85));
      await show(.2, 5);
      expect(opacityWidget().opacity, midpoint);
      await tester.pump(const Duration(milliseconds: 200));
      expect(opacityWidget().opacity, .2);
      expect(tester.element(find.text('保留歌词')), same(ink));
      await show(.85, 5);
      await tester.pump(const Duration(milliseconds: 100));
      final interrupted = opacityWidget().opacity;
      await show(.2, 5);
      expect(opacityWidget().opacity, interrupted);
      await show(.2, 5, revision: 1);
      expect(opacityWidget().opacity, .2);
      expect(tester.binding.transientCallbackCount, 0);
      await show(.85, 0, revision: 1);
      await tester.pump(const Duration(milliseconds: 100));
      await show(.85, 0, revision: 1, reduced: true);
      expect(opacityWidget().opacity, .85);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
  test(
    'native blur uses group indexes, compact distance and buffered interval',
    () {
      for (final compact in [false, true]) {
        expect(NativeLyricMath.groupBlur(8, 8, 10, false, false, compact), 0);
        expect(NativeLyricMath.groupBlur(1, 8, 10, true, false, compact), 0);
        expect(NativeLyricMath.groupBlur(1, 8, 10, false, true, compact), 0);
        expect(NativeLyricMath.groupBlur(100, 8, 10, false, false, compact), 5);
      }
      expect(NativeLyricMath.groupBlur(5, 8, 10, false, false, false), 1.5);
      expect(
        NativeLyricMath.groupBlur(6, 8, 10, false, false, true),
        closeTo(1.2, .00001),
      );
      expect(NativeLyricMath.groupBlur(13, 8, 10, false, false, false), 1.5);
    },
  );

  for (final theme in [Brightness.light, Brightness.dark]) {
    testWidgets('group filter retargets, restores and preserves taps: $theme', (
      tester,
    ) async {
      var taps = 0;
      Future<void> show(
        double blur, {
        int revision = 0,
        bool reduced = false,
      }) => tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: theme),
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Center(
              child: LyricGroupEffect(
                blur: blur,
                resumeRevision: revision,
                child: GestureDetector(
                  onTap: () => taps++,
                  child: const SizedBox(
                    width: 240,
                    height: 90,
                    child: Text('直接点击歌词'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      ImageFiltered filter() =>
          tester.widget<ImageFiltered>(find.byType(ImageFiltered));
      final stateFinder = find.byType(GestureDetector).last;
      await show(0);
      final originalElement = tester.element(stateFinder);
      expect(filter().enabled, isFalse);
      await show(5);
      await tester.pump(const Duration(milliseconds: 200));
      expect(filter().enabled, isTrue);
      expect(
        filter().imageFilter,
        isNot(ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5)),
      );
      final halfway = filter().imageFilter;
      await show(0);
      expect(filter().imageFilter, halfway);
      await tester.pump(const Duration(milliseconds: 400));
      expect(filter().enabled, isFalse);
      expect(tester.element(stateFinder), same(originalElement));
      await show(5);
      await tester.pump(const Duration(milliseconds: 100));
      await show(0, revision: 1);
      await tester.pump();
      expect(filter().enabled, isFalse);
      expect(tester.element(stateFinder), same(originalElement));
      await show(5, revision: 1);
      await tester.pump(const Duration(milliseconds: 100));
      await show(5, revision: 1, reduced: true);
      await tester.pump();
      expect(filter().imageFilter, ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5));
      expect(tester.binding.transientCallbackCount, 0);
      await show(5, revision: 1);
      await show(0, revision: 1);
      await tester.pump(const Duration(milliseconds: 100));
      await show(0, revision: 2);
      expect(filter().enabled, isFalse);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.tap(find.text('直接点击歌词'));
      expect(taps, 1);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }
}
