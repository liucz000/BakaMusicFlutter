import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/lyric_clock.dart';
import 'package:baka_music/lyric/lyric_line_scale.dart';
import 'package:baka_music/lyric/lyric_subline_opacity.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:baka_music/player/lyric_palette.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final background in [false, true]) {
    testWidgets(
      'mask follows rendered spring and settles: background=$background',
      (tester) async {
        final clock = LyricClock();
        addTearDown(clock.dispose);
        final line = LyricLine(
          startTime: Duration.zero,
          text: 'sing',
          translation: 'translation',
          romanization: 'romanization',
          words: [
            LyricWord(
              text: 'sing',
              startTime: Duration.zero,
              duration: const Duration(seconds: 1),
            ),
          ],
        );
        Widget view(
          bool active, {
          bool playing = true,
          int revision = 0,
          bool reduced = false,
          bool enabled = true,
          bool plain = false,
        }) => MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: LyricLineScale(
              active: active,
              playing: playing,
              background: background,
              alignment: TextAlign.left,
              resumeRevision: revision,
              enabled: enabled,
              child: LyricLineTile(
                line: line,
                clock: clock,
                isActive: active,
                nonDynamic: plain,
                resumeRevision: revision,
                palette: const LyricPalette(
                  current: Colors.white,
                  normal: Colors.white38,
                  translation: Colors.white54,
                ),
              ),
            ),
          ),
        );
        LyricLineInk ink() => tester
            .widget<LyricLineInkScope>(find.byType(LyricLineInkScope))
            .ink
            .value;
        KaraokeText text() =>
            tester.widget<KaraokeText>(find.byType(KaraokeText));
        void checkInk() {
          final frame = ink();
          final transform = tester.renderObject<RenderTransform>(
            find
                .descendant(
                  of: find.byType(LyricLineScale),
                  matching: find.byElementPredicate(
                    (element) =>
                        element is RenderObjectElement &&
                        element.renderObject is RenderTransform,
                  ),
                )
                .first,
          );
          final matrix = Matrix4.identity();
          transform.applyPaintTransform(transform.child!, matrix);
          expect(matrix.storage[0], frame.scale);
          expect(text().effectiveBrightColor.a, closeTo(frame.bright, 1e-6));
          expect(text().effectiveDimColor.a, closeTo(frame.dark, 1e-6));
          final secondary = tester.widgetList<LyricSecondaryOpacity>(
            find.byType(LyricSecondaryOpacity),
          );
          expect(secondary, hasLength(2));
          for (final row in secondary) {
            final alpha = tester
                .renderObject<RenderOpacity>(
                  find
                      .descendant(
                        of: find.byWidget(row),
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
              alpha,
              closeTo(frame.bright * (row.romanization ? .6 : .7), 1e-6),
            );
            expect(alpha, lessThanOrEqualTo(text().effectiveBrightColor.a));
          }
          expect(find.byType(LyricSublineOpacity), findsNothing);
        }

        await tester.pumpWidget(view(false));
        expect(ink().bright, closeTo(.2, 1e-6));
        checkInk();
        final element = tester.element(find.byType(KaraokeText));
        await tester.pumpWidget(view(true));
        var previous = ink();
        for (var frameIndex = 0; frameIndex < 6; frameIndex++) {
          await tester.pump(const Duration(milliseconds: 16));
          final current = ink();
          expect(
            current.bright,
            closeTo(
              NativeLyricMath.maskAlpha(
                current.scale,
                previous.bright,
                .016,
                false,
                true,
              ),
              1e-6,
            ),
          );
          checkInk();
          previous = current;
        }
        await tester.pumpAndSettle();
        expect(ink().bright, closeTo(1, 1e-6));
        expect(ink().dark, closeTo(.4, 1e-6));
        await tester.pumpWidget(view(false));
        previous = ink();
        for (var frameIndex = 0; frameIndex < 5; frameIndex++) {
          await tester.pump(const Duration(milliseconds: 16));
          final current = ink();
          expect(
            current.bright,
            closeTo(
              NativeLyricMath.maskAlpha(
                current.scale,
                previous.bright,
                .016,
                true,
                true,
              ),
              1e-6,
            ),
          );
          checkInk();
          previous = current;
        }
        expect(text().frozenPosition, isNotNull);
        expect(tester.element(find.byType(KaraokeText)), same(element));
        await tester.pumpWidget(view(true));
        expect(ink().bright, previous.bright);
        await tester.pumpAndSettle();
        await tester.pumpWidget(view(false, playing: false));
        await tester.pumpAndSettle();
        expect(ink().scale, 1);
        expect(ink().bright, closeTo(.4, 1e-6));
        await tester.pumpWidget(view(false, revision: 1));
        expect(ink().bright, closeTo(.2, 1e-6));
        await tester.pumpWidget(view(true, reduced: true));
        expect(ink().bright, 1);
        await tester.pumpWidget(view(false, enabled: false));
        expect(ink().bright, closeTo(.2, 1e-6));
        await tester.pumpAndSettle();
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpWidget(view(false, plain: true));
        expect(find.byType(KaraokeText), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
