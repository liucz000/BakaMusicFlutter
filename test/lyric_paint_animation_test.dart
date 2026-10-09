import 'dart:ui' as ui;

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/lyric_clock.dart';
import 'package:baka_music/lyric/lyric_line_scale.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:baka_music/player/lyric_display_settings.dart';
import 'package:baka_music/player/lyric_palette.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<List<int>> _pixels(WidgetTester tester, GlobalKey key) async =>
    (await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final pixels = data.buffer.asUint8List().toList();
      image.dispose();
      return pixels;
    }))!;

Widget _referenceRow({
  required LyricLine line,
  required LyricClock clock,
  required LyricPalette palette,
  required LyricLineInk ink,
  required double activity,
  required Duration frozen,
  required TextAlign alignment,
}) {
  final bright = palette.current.withValues(
    alpha: palette.current.a * ink.bright,
  );
  final dark = palette.current.withValues(alpha: palette.current.a * ink.dark);
  final romanization = LyricLine(
    startTime: line.startTime,
    text: line.romanization!,
    words: line.romanizationWords,
    lineDuration: line.lineDuration,
  );
  final timed = line.romanizationWords.isNotEmpty;
  Widget secondary(Widget child, bool roman) => Opacity(
    opacity:
        NativeLyricMath.secondaryAlpha(bright.a, palette.current.a, roman) /
        (roman && timed ? .6 : 1),
    child: child,
  );
  return Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: LyricFont.horizontalPadding,
      vertical: 16,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        secondary(
          timed
              ? KaraokeText(
                  line: romanization,
                  position: clock.lyricPosition,
                  frozenPosition: frozen,
                  style: LyricFont.romanizationStyle(28, palette.current),
                  textAlign: alignment,
                  dimColor: palette.current.withValues(
                    alpha: palette.current.a * .55,
                  ),
                  brightColor: palette.current.withValues(
                    alpha: palette.current.a * .85,
                  ),
                  activity: activity,
                )
              : NativePlainLyric(
                  line.romanization!,
                  style: LyricFont.romanizationStyle(28, palette.current),
                  textAlign: alignment,
                ),
          true,
        ),
        if (line.hasWordByWord)
          KaraokeText(
            line: line,
            position: clock.lyricPosition,
            frozenPosition: frozen,
            activity: activity,
            style: LyricFont.lineStyle(28, palette.current),
            textAlign: alignment,
            dimColor: dark,
            brightColor: bright,
          )
        else
          NativePlainLyric(
            line.text,
            style: LyricFont.lineStyle(28, bright),
            textAlign: alignment,
          ),
        secondary(
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: NativePlainLyric(
              line.translation!,
              style: LyricFont.translationStyle(28, palette.current),
              textAlign: alignment,
            ),
          ),
          false,
        ),
      ],
    ),
  );
}

class _ObservedPosition extends ValueNotifier<Duration> {
  _ObservedPosition() : super(Duration.zero);
  bool get observed => hasListeners;
}

class _ObservedInk extends ValueNotifier<LyricTextInk> {
  _ObservedInk(super.value);
  bool get observed => hasListeners;
}

void main() {
  testWidgets(
    'plain ink survives inherited style refresh and listener replacement',
    (tester) async {
      final ink = _ObservedInk(
        const LyricTextInk(
          dimColor: Colors.white38,
          brightColor: Colors.red,
          activity: 1,
        ),
      );
      final next = _ObservedInk(
        const LyricTextInk(
          dimColor: Colors.white38,
          brightColor: Colors.green,
          activity: 1,
        ),
      );
      final style = ValueNotifier(
        const TextStyle(fontSize: 24, color: Colors.white),
      );
      addTearDown(ink.dispose);
      addTearDown(next.dispose);
      addTearDown(style.dispose);
      Future<void> show(ValueNotifier<LyricTextInk> source) =>
          tester.pumpWidget(
            MaterialApp(
              home: ValueListenableBuilder<TextStyle>(
                valueListenable: style,
                child: NativePlainLyric(
                  'plain lyric',
                  style: const TextStyle(fontSize: 28),
                  paintInk: source,
                ),
                builder: (context, textStyle, child) =>
                    DefaultTextStyle(style: textStyle, child: child!),
              ),
            ),
          );
      RenderParagraph paragraph() => tester.renderObject<RenderParagraph>(
        find.byElementPredicate(
          (element) =>
              element is RenderObjectElement &&
              element.renderObject is RenderParagraph,
        ),
      );
      Color? color() => (paragraph().text as TextSpan).style?.color;
      await show(ink);
      expect(color(), Colors.red);
      final retained = paragraph();
      ink.value = const LyricTextInk(
        dimColor: Colors.white38,
        brightColor: Colors.blue,
        activity: 1,
      );
      expect(retained.debugNeedsLayout, isFalse);
      await tester.pump();
      expect(color(), Colors.blue);
      style.value = const TextStyle(fontSize: 24, color: Colors.orange);
      await tester.pump();
      expect(paragraph(), same(retained));
      expect(color(), Colors.blue);
      await show(next);
      expect(ink.observed, isFalse);
      expect(color(), Colors.green);
      await tester.pumpWidget(const SizedBox());
      expect(next.observed, isFalse);
      next.value = const LyricTextInk(
        dimColor: Colors.white38,
        brightColor: Colors.black,
        activity: 0,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final timed in [false, true]) {
    for (final alignment in [
      TextAlign.left,
      TextAlign.center,
      TextAlign.right,
    ]) {
      testWidgets(
        'live row matches snapshot ink during release: timed=$timed $alignment',
        (tester) async {
          final clock = LyricClock();
          final liveInk = ValueNotifier(const LyricLineInk(1, .85, .3));
          addTearDown(clock.dispose);
          addTearDown(liveInk.dispose);
          final previousObserver = debugOnRebuildDirtyWidget;
          addTearDown(() => debugOnRebuildDirtyWidget = previousObserver);
          final line = LyricLine(
            startTime: Duration.zero,
            text: 'AAA AAA AAA',
            translation: 'BBB BBB',
            romanization: 'CCC CCC',
            words: timed
                ? [
                    LyricWord(
                      text: 'AAA AAA AAA',
                      startTime: Duration.zero,
                      duration: const Duration(seconds: 3),
                    ),
                  ]
                : null,
            romanizationWords: timed
                ? [
                    LyricWord(
                      text: 'CCC CCC',
                      startTime: Duration.zero,
                      duration: const Duration(seconds: 3),
                    ),
                  ]
                : [],
          );
          const palette = LyricPalette(
            current: Color(0xCCEE5588),
            normal: Color(0x6655BBDD),
            translation: Colors.white54,
          );
          const frozen = Duration(milliseconds: 700);
          clock.lyricPosition.value = frozen;
          final capture = GlobalKey();
          Future<void> show(Widget child) => tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(
                brightness: alignment == TextAlign.right
                    ? Brightness.dark
                    : Brightness.light,
              ),
              home: MediaQuery(
                data: MediaQueryData(
                  devicePixelRatio: alignment == TextAlign.right ? 3 : 1,
                  textScaler: const TextScaler.linear(1.35),
                ),
                child: Directionality(
                  textDirection: alignment == TextAlign.right
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: RepaintBoundary(
                      key: capture,
                      child: SizedBox(width: 260, child: child),
                    ),
                  ),
                ),
              ),
            ),
          );
          Widget live(bool active) => LyricLineInkScope(
            ink: liveInk,
            child: LyricLineTile(
              line: line,
              clock: clock,
              palette: palette,
              isActive: active,
              display: LyricDisplayOptions(fontSize: 28, alignment: alignment),
            ),
          );
          for (final elapsed in [0, 80, 400, 1000]) {
            await show(live(true));
            await show(live(false));
            await tester.pump();
            var rebuilds = 0;
            debugOnRebuildDirtyWidget = (element, builtOnce) {
              previousObserver?.call(element, builtOnce);
              if (element.findAncestorWidgetOfExactType<LyricLineTile>() !=
                  null) {
                rebuilds++;
              }
            };
            await tester.pump(Duration(milliseconds: elapsed));
            liveInk.value = LyricLineInk(
              1,
              .85 - elapsed / 2000,
              .3 + elapsed / 4000,
            );
            final paragraphs = tester.renderObjectList<RenderParagraph>(
              find.byElementPredicate(
                (element) =>
                    element is RenderObjectElement &&
                    element.renderObject is RenderParagraph,
              ),
            );
            expect(
              paragraphs.every((paragraph) => !paragraph.debugNeedsLayout),
              isTrue,
            );
            await tester.pump();
            final livePixels = await _pixels(tester, capture);
            debugOnRebuildDirtyWidget = previousObserver;
            expect(rebuilds, 0);
            await show(
              _referenceRow(
                line: line,
                clock: clock,
                palette: palette,
                ink: liveInk.value,
                activity: NativeLyricMath.motion(elapsed.toDouble(), 1000, 2),
                frozen: frozen,
                alignment: alignment,
              ),
            );
            final referencePixels = await _pixels(tester, capture);
            expect(livePixels.length, referencePixels.length);
            var difference = 0;
            for (var index = 0; index < livePixels.length; index++) {
              final delta = (livePixels[index] - referencePixels[index]).abs();
              if (delta > difference) difference = delta;
            }
            expect(
              difference,
              lessThanOrEqualTo(1),
              reason: 'release at $elapsed ms',
            );
            await tester.pumpWidget(const SizedBox());
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'live ink starts and stops clock subscriptions and replaces its source',
    (tester) async {
      final position = _ObservedPosition();
      final first = _ObservedInk(
        const LyricTextInk(
          dimColor: Colors.white38,
          brightColor: Colors.white,
          activity: 0,
        ),
      );
      final second = _ObservedInk(
        const LyricTextInk(
          dimColor: Colors.white38,
          brightColor: Colors.white,
          activity: 1,
        ),
      );
      addTearDown(position.dispose);
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      final line = LyricLine(
        startTime: Duration.zero,
        text: 'AAA',
        words: [
          LyricWord(
            text: 'AAA',
            startTime: Duration.zero,
            duration: const Duration(seconds: 3),
          ),
        ],
      );
      Future<void> show(ValueNotifier<LyricTextInk> ink, {Duration? frozen}) =>
          tester.pumpWidget(
            MaterialApp(
              home: KaraokeText(
                line: line,
                position: position,
                style: const TextStyle(fontSize: 28),
                dimColor: Colors.white38,
                brightColor: Colors.white,
                paintInk: ink,
                frozenPosition: frozen,
              ),
            ),
          );
      await show(first);
      expect(position.observed, isFalse);
      first.value = const LyricTextInk(
        dimColor: Colors.red,
        brightColor: Colors.blue,
        activity: 1,
      );
      expect(position.observed, isTrue);
      await tester.pump();
      first.value = const LyricTextInk(
        dimColor: Colors.red,
        brightColor: Colors.blue,
        activity: 0,
      );
      expect(position.observed, isFalse);
      await show(second);
      expect(first.observed, isFalse);
      expect(position.observed, isTrue);
      await show(second, frozen: const Duration(seconds: 1));
      expect(position.observed, isFalse);
      await tester.pumpWidget(const SizedBox());
      expect(second.observed, isFalse);
      second.value = const LyricTextInk(
        dimColor: Colors.green,
        brightColor: Colors.blue,
        activity: 0,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
