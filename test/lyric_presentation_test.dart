import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:baka_music/lyric/lyric_group_effect.dart';
import 'package:baka_music/lyric/lyric_subline_opacity.dart';
import 'package:baka_music/lyric/lyric_clock.dart';
import 'package:baka_music/lyric/lyric_scroll_motion.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:baka_music/player/lyric_palette.dart';

void main() {
  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'plain main and sublines dim once at group level: $brightness',
      (tester) async {
        final clock = LyricClock();
        addTearDown(clock.dispose);
        final line = LyricLine(
          startTime: Duration.zero,
          text: 'original',
          translation: 'translation',
          romanization: 'romanization',
          words: [
            LyricWord(
              text: 'original',
              startTime: Duration.zero,
              duration: const Duration(seconds: 1),
            ),
          ],
          romanizationWords: [
            LyricWord(
              text: 'romanization',
              startTime: Duration.zero,
              duration: const Duration(seconds: 1),
            ),
          ],
        );
        const palette = LyricPalette(
          current: Colors.white,
          normal: Colors.white38,
          translation: Colors.white54,
        );
        Future<void> show(bool active) => tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: LyricGroupEffect(
              blur: 0,
              resumeRevision: 0,
              opacity: NativeLyricMath.groupOpacity(true, active),
              child: LyricLineTile(
                line: line,
                clock: clock,
                palette: palette,
                isActive: active,
                nonDynamic: true,
              ),
            ),
          ),
        );
        NativePlainLyric plain(String text) => tester.widget<NativePlainLyric>(
          find.byWidgetPredicate(
            (widget) => widget is NativePlainLyric && widget.text == text,
          ),
        );
        await show(true);
        final mainElement = tester.element(
          find.byWidgetPredicate(
            (widget) => widget is NativePlainLyric && widget.text == 'original',
          ),
        );
        expect(find.byType(KaraokeText), findsNothing);
        final sublines = tester.widgetList<LyricSecondaryOpacity>(
          find.byType(LyricSecondaryOpacity),
        );
        expect(sublines, hasLength(2));
        for (final subline in sublines) {
          final opacity = tester.renderObject<RenderOpacity>(
            find
                .descendant(
                  of: find.byWidget(subline),
                  matching: find.byElementPredicate(
                    (element) =>
                        element is RenderObjectElement &&
                        element.renderObject is RenderOpacity,
                  ),
                )
                .first,
          );
          expect(opacity.opacity, subline.romanization ? .6 : .7);
        }
        expect(plain('original').style.color, palette.current);
        expect(plain('translation').style.color, palette.current);
        expect(plain('romanization').style.color, palette.current);
        await show(false);
        await tester.pump(const Duration(milliseconds: 401));
        expect(plain('original').style.color, palette.current);
        expect(plain('translation').style.color, palette.current);
        expect(
          tester
              .renderObject<RenderOpacity>(find.byType(Opacity).first)
              .opacity,
          .2,
        );
        expect(
          tester.element(
            find.byWidgetPredicate(
              (widget) =>
                  widget is NativePlainLyric && widget.text == 'original',
            ),
          ),
          same(mainElement),
        );
        expect(tester.binding.transientCallbackCount, 0);
        await show(true);
        await tester.pump(const Duration(milliseconds: 401));
        expect(
          tester
              .renderObject<RenderOpacity>(find.byType(Opacity).first)
              .opacity,
          .85,
        );
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets('fast line changes release old ink at the desktop rate', (
    tester,
  ) async {
    final clock = LyricClock();
    final lines = [
      for (var index = 0; index < 2; index++)
        LyricLine(
          startTime: Duration(milliseconds: index * 300),
          text: 'line $index',
          words: [
            LyricWord(
              text: 'line $index',
              startTime: Duration(milliseconds: index * 300),
              duration: const Duration(milliseconds: 300),
            ),
          ],
        ),
    ];
    Future<void> show(Set<int> active, {bool reduced = false}) =>
        tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Column(
                children: [
                  for (var index = 0; index < lines.length; index++)
                    LyricLineTile(
                      key: ValueKey(index),
                      line: lines[index],
                      clock: clock,
                      palette: const LyricPalette(
                        current: Colors.white,
                        normal: Colors.white38,
                        translation: Colors.white54,
                      ),
                      isActive: active.contains(index),
                    ),
                ],
              ),
            ),
          ),
        );
    double activity(int index) => tester
        .widget<KaraokeText>(find.byType(KaraokeText).at(index))
        .effectiveActivity;
    await show({0});
    clock.position.value = const Duration(milliseconds: 300);
    await show({1});
    expect(activity(0), 1);
    expect(activity(1), 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(activity(0), closeTo(.4965853, .00001));
    expect(activity(1), 1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(activity(0), closeTo(.1224564, .00001));
    await tester.pump(const Duration(milliseconds: 200));
    expect(activity(0), closeTo(.0301974, .00001));
    expect(
      tester.widget<KaraokeText>(find.byType(KaraokeText).first).frozenPosition,
      const Duration(milliseconds: 300),
    );
    await show({0, 1});
    expect(activity(0), 1);
    expect(activity(1), 1);
    await show({1}, reduced: true);
    expect(activity(0), 0);
    expect(activity(1), 1);
    await tester.pumpWidget(const SizedBox());
    clock.dispose();
  });
  testWidgets(
    'resuming retained lyrics settles missed releases without replacing ink',
    (tester) async {
      final clock = LyricClock();
      addTearDown(clock.dispose);
      final line = LyricLine(
        startTime: Duration.zero,
        text: 'original',
        words: [
          LyricWord(
            startTime: Duration.zero,
            duration: const Duration(seconds: 1),
            text: 'original',
          ),
        ],
      );
      Future<void> show(bool active, int revision) => tester.pumpWidget(
        MaterialApp(
          home: LyricLineTile(
            line: line,
            clock: clock,
            palette: const LyricPalette(
              current: Colors.white,
              normal: Colors.white38,
              translation: Colors.white54,
            ),
            isActive: active,
            resumeRevision: revision,
          ),
        ),
      );
      await show(true, 0);
      final ink = tester.element(find.byType(KaraokeText));
      clock.setLyricsVisible(false);
      clock.position.value = const Duration(seconds: 10);
      clock.setLyricsVisible(true);
      await show(false, 1);
      expect(tester.element(find.byType(KaraokeText)), same(ink));
      expect(
        tester.widget<KaraokeText>(find.byType(KaraokeText)).effectiveActivity,
        0,
      );
      expect(tester.binding.transientCallbackCount, 0);
      await show(true, 1);
      expect(
        tester.widget<KaraokeText>(find.byType(KaraokeText)).effectiveActivity,
        1,
      );
      // Normal visible release keeps its original envelope.
      await show(false, 1);
      await tester.pump(const Duration(milliseconds: 90));
      expect(
        tester.widget<KaraokeText>(find.byType(KaraokeText)).effectiveActivity,
        closeTo(NativeLyricMath.motion(90, 1000, 2), .00001),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('manual scrolling cancels staggered row offsets', (tester) async {
    final scroll = ScrollController();
    final target = ValueNotifier<LyricScrollTarget?>(null);
    Widget view(bool enabled) => MaterialApp(
      home: Scaffold(
        body: ListView(
          controller: scroll,
          children: [
            LyricScrollMotion(
              scroll: scroll,
              target: target,
              index: 2,
              enabled: enabled,
              child: const SizedBox(height: 300, child: Text('row')),
            ),
            const SizedBox(height: 2000),
          ],
        ),
      ),
    );
    await tester.pumpWidget(view(true));
    target.value = const LyricScrollTarget(100, 0, true);
    scroll.jumpTo(100);
    await tester.pump();
    double translation() =>
        tester.getTopLeft(find.text('row')).dy -
        tester.getTopLeft(find.byType(LyricScrollMotion)).dy;
    expect(translation(), closeTo(100, .01));
    await tester.pumpWidget(view(false));
    expect(translation(), 0);
    await tester.pump(const Duration(seconds: 1));
    expect(translation(), 0);
    await tester.pumpWidget(const SizedBox());
    target.dispose();
    scroll.dispose();
  });
  test('native row spring delays and retains velocity', () {
    final spring = NativeLyricSpring(10, 200, 30, delay: .1);
    expect(spring.x(.05), 10);
    expect(spring.dx(.1), closeTo(30, .00001));
    expect(spring.x(3), closeTo(200, .001));
    expect(spring.isDone(3), isTrue);
    expect(NativeLyricMath.motion(1, 1, 3), closeTo(.05, .00001));
    expect(NativeLyricMath.motion(2, 1, 3), closeTo(.05 + .05 / 1.05, .00001));
  });

  testWidgets(
    'romanization is above original; ending preserves and fades karaoke',
    (tester) async {
      final clock = LyricClock();
      final line = LyricLine(
        startTime: Duration.zero,
        text: 'original',
        romanization: 'romanization',
        translation: 'translation',
        words: [
          LyricWord(
            startTime: Duration.zero,
            duration: const Duration(seconds: 1),
            text: 'original',
          ),
        ],
      );
      const palette = LyricPalette(
        current: Colors.white,
        normal: Colors.white38,
        translation: Colors.white54,
      );
      Widget view(bool active) => MaterialApp(
        home: Scaffold(
          body: LyricLineTile(
            line: line,
            clock: clock,
            palette: palette,
            isActive: active,
          ),
        ),
      );
      await tester.pumpWidget(view(true));
      expect(
        tester
            .widget<NativePlainLyric>(
              find.byWidgetPredicate(
                (w) => w is NativePlainLyric && w.text == 'translation',
              ),
            )
            .style
            .color,
        palette.current,
      );
      final karaoke = find.byType(KaraokeText);
      expect(
        tester
            .getTopLeft(
              find.byWidgetPredicate(
                (w) => w is NativePlainLyric && w.text == 'romanization',
              ),
            )
            .dy,
        lessThan(tester.getTopLeft(karaoke).dy),
      );
      expect(
        tester
            .getTopLeft(
              find.byWidgetPredicate(
                (w) => w is NativePlainLyric && w.text == 'translation',
              ),
            )
            .dy,
        greaterThan(tester.getTopLeft(karaoke).dy),
      );
      final element = tester.element(karaoke);
      clock.position.value = const Duration(milliseconds: 850);
      await tester.pumpWidget(view(false));
      await tester.pump(const Duration(milliseconds: 90));
      expect(tester.element(karaoke), same(element));
      expect(
        tester.widget<KaraokeText>(karaoke).effectiveActivity,
        closeTo(NativeLyricMath.motion(90, 1000, 2), .00001),
      );
      clock.position.value = const Duration(milliseconds: 1200);
      await tester.pump(const Duration(milliseconds: 160));
      expect(
        tester.widget<KaraokeText>(karaoke).frozenPosition,
        const Duration(milliseconds: 850),
      );
      expect(
        tester.widget<KaraokeText>(karaoke).effectiveActivity,
        inExclusiveRange(0, 1),
      );
      await tester.pump(const Duration(milliseconds: 160));
      expect(
        tester.widget<KaraokeText>(karaoke).effectiveActivity,
        closeTo(NativeLyricMath.motion(410, 1000, 2), .00001),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        tester.widget<KaraokeText>(karaoke).effectiveActivity,
        closeTo(0, .00001),
      );
      expect(
        tester
            .widget<NativePlainLyric>(
              find.byWidgetPredicate(
                (w) => w is NativePlainLyric && w.text == 'translation',
              ),
            )
            .style
            .color,
        palette.current,
      );
      await tester.pumpWidget(view(true));
      expect(
        tester.widget<KaraokeText>(karaoke).effectiveActivity,
        closeTo(1, .00001),
      );
      expect(tester.widget<KaraokeText>(karaoke).frozenPosition, isNull);
      await tester.pumpWidget(const SizedBox());
      clock.dispose();
    },
  );
}
