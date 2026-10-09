import 'dart:ui' as ui;

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/lyric_clock.dart';
import 'package:baka_music/lyric/lyric_line_scale.dart';
import 'package:baka_music/lyric/lyric_subline_opacity.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:baka_music/player/lyric_display_settings.dart';
import 'package:baka_music/player/lyric_palette.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final timedRomanization in [false, true]) {
    testWidgets(
      'secondary roles retain sizes, ink and shared release: timed=$timedRomanization',
      (tester) async {
        final clock = LyricClock();
        addTearDown(clock.dispose);
        final mainWords = [
          LyricWord(
            text: 'original',
            startTime: Duration.zero,
            duration: const Duration(seconds: 1),
          ),
        ];
        final line = LyricLine(
          startTime: Duration.zero,
          text: 'original',
          words: mainWords,
          translation: 'translation',
          romanization: 'romanization',
          romanizationWords: timedRomanization
              ? [
                  LyricWord(
                    text: 'romanization',
                    startTime: Duration.zero,
                    duration: const Duration(seconds: 1),
                  ),
                ]
              : [],
        );
        const color = Color(0x80FFFFFF);
        Widget view(
          bool active, {
          double size = 23,
          int revision = 0,
          bool reduced = false,
          bool plain = false,
        }) => MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: LyricLineScale(
              active: active,
              playing: true,
              background: false,
              alignment: TextAlign.left,
              resumeRevision: revision,
              child: LyricLineTile(
                line: line,
                clock: clock,
                isActive: active,
                nonDynamic: plain,
                resumeRevision: revision,
                display: LyricDisplayOptions(fontSize: size),
                palette: const LyricPalette(
                  current: color,
                  normal: Colors.white38,
                  translation: Colors.white54,
                ),
              ),
            ),
          ),
        );
        Finder mainInk() => find.byWidgetPredicate(
          (widget) => widget is KaraokeText && widget.line.text == 'original',
        );
        void check(double size, {bool plain = false}) {
          final roles = tester
              .widgetList<LyricSecondaryOpacity>(
                find.byType(LyricSecondaryOpacity),
              )
              .toList();
          expect(roles, hasLength(2));
          final primary = plain
              ? color.a
              : tester.widget<KaraokeText>(mainInk()).effectiveBrightColor.a;
          for (final role in roles) {
            expect(
              role.wordTimed,
              role.romanization && timedRomanization && !plain,
            );
            final opacity = tester
                .renderObject<RenderOpacity>(
                  find
                      .descendant(
                        of: find.byWidget(role),
                        matching: find.byElementPredicate(
                          (element) =>
                              element is RenderObjectElement &&
                              element.renderObject is RenderOpacity,
                        ),
                      )
                      .first,
                )
                .opacity;
            expect(
              color.a * opacity,
              closeTo(
                primary * (role.romanization ? (role.wordTimed ? 1 : .6) : .7),
                1e-6,
              ),
            );
          }
          final translation = tester.widget<NativePlainLyric>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is NativePlainLyric && widget.text == 'translation',
            ),
          );
          expect(translation.style.fontSize, closeTo(size * .8, 1e-6));
          expect(translation.style.color, color);
          final romanFinder = find.byWidgetPredicate(
            (widget) =>
                widget is NativePlainLyric && widget.text == 'romanization',
          );
          if (!plain && timedRomanization) {
            final roman = tester.widget<KaraokeText>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is KaraokeText && widget.line.text == 'romanization',
              ),
            );
            expect(roman.style.fontSize, closeTo(size * .7, 1e-6));
            expect(roman.style.color, color);
            expect(
              roman.effectiveDimColor,
              color.withValues(alpha: color.a * .55),
            );
            expect(
              roman.effectiveBrightColor,
              color.withValues(alpha: color.a * .85),
            );
            expect(roman.line.words, same(line.romanizationWords));
            expect(roman.position, same(clock.lyricPosition));
            expect(
              roman.frozenPosition,
              tester.widget<KaraokeText>(mainInk()).frozenPosition,
            );
          } else {
            final roman = tester.widget<NativePlainLyric>(romanFinder);
            expect(roman.style.fontSize, closeTo(size * .7, 1e-6));
            expect(roman.style.color, color);
          }
          if (!plain) {
            expect(tester.widget<KaraokeText>(mainInk()).style.fontSize, size);
          }
          expect(find.byType(LyricSublineOpacity), findsNothing);
        }

        await tester.pumpWidget(view(true));
        check(23);
        final element = tester.element(mainInk());
        await tester.pumpWidget(view(false));
        for (var frameIndex = 0; frameIndex < 12; frameIndex++) {
          await tester.pump(const Duration(milliseconds: 16));
          check(23);
        }
        await tester.pumpWidget(view(true));
        check(23);
        expect(tester.element(mainInk()), same(element));
        await tester.pumpAndSettle();
        for (final size in [16.0, 36.0]) {
          await tester.pumpWidget(
            view(false, size: size, revision: 1, reduced: true),
          );
          check(size);
        }
        await tester.pumpWidget(view(false, plain: true));
        await tester.pumpAndSettle();
        check(23, plain: true);
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets('romanization sweeps on its own clock with reduced motion', (
    tester,
  ) async {
    final clock = LyricClock();
    addTearDown(clock.dispose);
    final boundaryKey = GlobalKey();
    final line = LyricLine(
      startTime: Duration.zero,
      text: 'original',
      words: [
        LyricWord(
          text: 'original',
          startTime: Duration.zero,
          duration: const Duration(seconds: 1),
        ),
      ],
      romanization: 'AAAA',
      romanizationWords: [
        LyricWord(
          text: 'AAAA',
          startTime: const Duration(seconds: 2),
          duration: const Duration(seconds: 2),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Center(
            child: RepaintBoundary(
              key: boundaryKey,
              child: SizedBox(
                width: 300,
                child: LyricLineTile(
                  line: line,
                  clock: clock,
                  isActive: true,
                  nonDynamic: false,
                  display: LyricDisplayOptions(fontSize: 36),
                  palette: const LyricPalette(
                    current: Colors.white,
                    normal: Colors.white38,
                    translation: Colors.white54,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Future<int> inkAt(int milliseconds) async {
      clock.lyricPosition.value = Duration(milliseconds: milliseconds);
      await tester.pump();
      return (await tester.runAsync(() async {
        final boundary =
            boundaryKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        var alpha = 0;
        for (
          var byteIndex = 3;
          byteIndex < data.lengthInBytes;
          byteIndex += 4
        ) {
          alpha += data.getUint8(byteIndex);
        }
        image.dispose();
        return alpha;
      }))!;
    }

    final before = await inkAt(1500);
    expect(await inkAt(2000), before);
    final middle = await inkAt(3000);
    final complete = await inkAt(4000);
    expect(middle, greaterThan(before));
    expect(complete, greaterThan(middle));
    expect(await inkAt(4500), complete);
    expect(await inkAt(1500), before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('transparent base is safe and secondary opacity adds no ticker', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LyricSecondaryOpacity(
          primaryAlpha: 0,
          baseAlpha: 0,
          romanization: false,
          child: Text('secondary'),
        ),
      ),
    );
    expect(tester.renderObject<RenderOpacity>(find.byType(Opacity)).opacity, 0);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });
}
