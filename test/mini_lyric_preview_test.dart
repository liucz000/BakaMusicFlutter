import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:baka_music/lyric/lyric_interlude_dots.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:baka_music/player/lyric_display_settings.dart';
import 'package:baka_music/player/mini_lyric_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ValueNotifier<Duration> position;
  late List<LyricLine> lines;
  var taps = 0;

  setUp(() {
    position = ValueNotifier(Duration.zero);
    lines = [
      LyricLine(
        startTime: Duration.zero,
        text: 'The first sentence',
        translation: '第一句译文',
        romanization: 'dai ichi',
      ),
      LyricLine(
        startTime: const Duration(seconds: 3),
        text: 'The next sentence',
      ),
      LyricLine(
        startTime: const Duration(seconds: 6),
        text: 'One more sentence',
        translation: '又一句译文',
      ),
    ];
    taps = 0;
  });
  tearDown(() => position.dispose());

  Future<void> show(
    WidgetTester tester,
    int index, {
    bool compact = false,
    bool reserveSpace = false,
    bool reduced = false,
    bool tickerEnabled = true,
    double scale = 1,
    double width = 320,
    LyricDisplayOptions display = const LyricDisplayOptions(),
    NativeLyricInterlude? interlude,
  }) => tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          disableAnimations: reduced,
          textScaler: TextScaler.linear(scale),
        ),
        child: Scaffold(
          backgroundColor: const Color(0xFF17191D),
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TickerMode(
                    enabled: tickerEnabled,
                    child: MiniLyricPreview(
                      lines: lines,
                      lineIndex: index,
                      position: position,
                      onTap: () => taps++,
                      display: display,
                      compact: compact,
                      reserveSpace: reserveSpace,
                      interlude: interlude,
                    ),
                  ),
                  const SizedBox(key: ValueKey('transport'), height: 48),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  for (final scale in [1.0, 1.6, 2.0]) {
    for (final secondary in [false, true]) {
      testWidgets(
        'reserved preview survives empty and rich lyrics scale=$scale secondary=$secondary',
        (tester) async {
          final rich = LyricLine(
            startTime: Duration.zero,
            text: 'Song',
            translation: 'Translation',
            romanization: 'Reading',
            words: [
              LyricWord(
                startTime: Duration.zero,
                duration: const Duration(seconds: 3),
                text: 'Song',
                ruby: [
                  LyricWord(
                    startTime: Duration.zero,
                    duration: const Duration(seconds: 3),
                    text: 'Reading',
                  ),
                ],
              ),
            ],
          );
          final display = LyricDisplayOptions(
            translation: secondary,
            romaji: secondary,
          );
          Rect? original;
          for (final document in <List<LyricLine>>[
            [],
            [LyricLine(startTime: Duration.zero, text: 'Plain')],
            [rich],
            [],
          ]) {
            lines = document;
            await show(
              tester,
              0,
              compact: true,
              reserveSpace: true,
              reduced: true,
              scale: scale,
              display: display,
            );
            final bounds = tester.getRect(find.byType(MiniLyricPreview));
            original ??= bounds;
            expect(bounds, original);
            if (document.isEmpty) expect(find.byType(InkWell), findsNothing);
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }

  for (final compact in [false, true]) {
    testWidgets(
      'preview follows singing line while scroll holds overlap: $compact',
      (tester) async {
        final timeline = NativeLyricFollowTimeline();
        addTearDown(timeline.dispose);
        lines = [
          LyricLine(
            startTime: Duration.zero,
            lineDuration: const Duration(seconds: 4),
            text: 'Previous',
          ),
          LyricLine(
            startTime: const Duration(seconds: 2),
            lineDuration: const Duration(seconds: 4),
            text: 'Current',
          ),
          LyricLine(
            startTime: const Duration(seconds: 3),
            lineDuration: const Duration(seconds: 4),
            text: 'Backing',
            isBG: true,
          ),
        ];
        timeline.setLines(lines);
        await show(
          tester,
          timeline.at(Duration.zero).currentLine,
          compact: compact,
        );
        for (final ms in [1000, 2000, 3000, 4000]) {
          position.value = Duration(milliseconds: ms);
          final frame = timeline.at(position.value);
          expect(frame.anchor, 0);
          await show(tester, frame.currentLine, compact: compact);
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text(ms < 2000 ? 'Previous' : 'Current'), findsOneWidget);
          expect(find.text('Backing'), findsNothing);
          if (ms >= 2000) expect(find.text('Previous'), findsNothing);
        }
        position.value = const Duration(seconds: 1);
        await show(
          tester,
          timeline.at(position.value, seeking: true).currentLine,
          compact: compact,
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Previous'), findsOneWidget);
        expect(find.text('Current'), findsNothing);
      },
    );

    testWidgets('waiting dots retain preview bounds and taps: $compact', (
      tester,
    ) async {
      final timeline = NativeLyricFollowTimeline();
      addTearDown(timeline.dispose);
      lines = [
        LyricLine(
          startTime: const Duration(seconds: 5),
          lineDuration: const Duration(seconds: 1),
          text: 'First',
        ),
        LyricLine(
          startTime: const Duration(seconds: 14),
          lineDuration: const Duration(seconds: 1),
          text: 'Second',
          isDuet: true,
        ),
      ];
      timeline.setLines(lines);
      await show(tester, 0, compact: compact, reduced: true);
      final bounds = tester.getRect(find.byType(MiniLyricPreview));
      final transport = tester.getRect(find.byKey(const ValueKey('transport')));
      final intro = timeline.at(Duration.zero).interlude!;
      await show(tester, 0, compact: compact, reduced: true, interlude: intro);
      expect(find.byType(LyricInterludeDots), findsOneWidget);
      expect(find.text('First'), findsNothing);
      expect(tester.getRect(find.byType(MiniLyricPreview)), bounds);
      expect(
        tester.getRect(find.byKey(const ValueKey('transport'))),
        transport,
      );
      position.value = const Duration(seconds: 2);
      await tester.pump();
      expect(
        tester
            .widget<LyricInterludeDots>(find.byType(LyricInterludeDots))
            .interval,
        intro,
      );
      expect(tester.binding.transientCallbackCount, 0);
      await tester.tap(find.byType(MiniLyricPreview));
      expect(taps, 1);
      position.value = const Duration(seconds: 5);
      await show(
        tester,
        0,
        compact: compact,
        reduced: true,
        interlude: timeline.at(position.value).interlude,
      );
      expect(find.byType(LyricInterludeDots), findsNothing);
      expect(find.text('First'), findsOneWidget);
      position.value = const Duration(seconds: 7);
      await show(
        tester,
        0,
        compact: compact,
        reduced: true,
        interlude: timeline.at(position.value).interlude,
      );
      final dots = tester.widget<LyricInterludeDots>(
        find.byType(LyricInterludeDots),
      );
      expect(dots.alignment, TextAlign.right);
      expect(dots.interval.nextLine, 1);
      expect(find.text('First'), findsNothing);
      position.value = const Duration(seconds: 14);
      await show(
        tester,
        1,
        compact: compact,
        reduced: true,
        interlude: timeline.at(position.value).interlude,
      );
      expect(find.byType(LyricInterludeDots), findsNothing);
      expect(find.text('Second'), findsOneWidget);
      expect(timeline.at(const Duration(seconds: 16)).interlude, isNull);
      expect(tester.getRect(find.byType(MiniLyricPreview)), bounds);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('waiting dots breathe from position and freeze while paused', (
    tester,
  ) async {
    const interval = NativeLyricInterlude(1, 0, 12, 1);
    await show(tester, 0, interlude: interval);
    position.value = const Duration(seconds: 3);
    await tester.pump();
    final dot = find.byKey(const ValueKey('interlude-dot-0'));
    final opacity = tester.widget<Opacity>(dot).opacity;
    final rect = tester.getRect(dot);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<Opacity>(dot).opacity, opacity);
    expect(tester.getRect(dot), rect);
    expect(tester.binding.transientCallbackCount, 0);
    position.value = const Duration(milliseconds: 3750);
    await tester.pump();
    expect(tester.widget<Opacity>(dot).opacity, isNot(opacity));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('seeking within waiting updates phase without duplicate dots', (
    tester,
  ) async {
    await show(tester, 0, interlude: const NativeLyricInterlude(1, 0, 12, 1));
    position.value = const Duration(seconds: 3);
    await tester.pump();
    await show(
      tester,
      0,
      interlude: const NativeLyricInterlude(1, 3.02, 12, 1),
    );
    expect(find.byType(LyricInterludeDots), findsOneWidget);
    expect(
      tester
          .widget<LyricInterludeDots>(find.byType(LyricInterludeDots))
          .interval
          .start,
      3.02,
    );
    expect(tester.binding.transientCallbackCount, 0);
    await show(tester, 1);
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text(lines[1].text), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 360));
    expect(find.byType(LyricInterludeDots), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('waiting dots fit narrow large type and honor alignment', (
    tester,
  ) async {
    for (final compact in [false, true]) {
      for (final alignment in [
        TextAlign.left,
        TextAlign.center,
        TextAlign.right,
      ]) {
        await show(
          tester,
          0,
          compact: compact,
          reduced: true,
          width: 90,
          scale: 2,
          interlude: const NativeLyricInterlude(1, 0, 12, 1),
          display: LyricDisplayOptions(
            alignment: alignment,
            translation: false,
            romaji: false,
          ),
        );
        final dots = tester.widget<LyricInterludeDots>(
          find.byType(LyricInterludeDots),
        );
        expect(dots.alignment, alignment);
        position.value = const Duration(seconds: 3);
        await tester.pump();
        final bounds = tester.getRect(find.byType(MiniLyricPreview));
        for (var index = 0; index < 3; index++) {
          final rect = tester.getRect(
            find.byKey(ValueKey('interlude-dot-$index')),
          );
          expect(rect.left, greaterThanOrEqualTo(bounds.left));
          expect(rect.right, lessThanOrEqualTo(bounds.right));
          expect(rect.top, greaterThanOrEqualTo(bounds.top));
          expect(rect.bottom, lessThanOrEqualTo(bounds.bottom));
        }
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('new document removes outgoing waiting dots immediately', (
    tester,
  ) async {
    await show(tester, 0, interlude: const NativeLyricInterlude(1, 0, 12, 1));
    lines = [LyricLine(startTime: Duration.zero, text: 'Replacement')];
    await show(tester, 0);
    expect(find.byType(LyricInterludeDots), findsNothing);
    expect(find.text('Replacement'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
    'compact lyrics default left and preserve alignment preferences',
    (tester) async {
      for (final alignment in [null, TextAlign.center, TextAlign.right]) {
        await show(
          tester,
          0,
          compact: true,
          display: LyricDisplayOptions(alignment: alignment),
        );
        for (final value in [
          lines[0].text,
          lines[0].translation!,
          lines[0].romanization!,
        ]) {
          expect(
            tester.widget<Text>(find.text(value)).textAlign,
            alignment ?? TextAlign.left,
          );
        }
      }
      lines = [LyricLine(startTime: Duration.zero, text: 'Duet', isDuet: true)];
      await show(tester, 0, compact: true, reduced: true);
      expect(tester.widget<Text>(find.text('Duet')).textAlign, TextAlign.right);
    },
  );

  for (final timed in [false, true]) {
    testWidgets('portrait lyric sublines stay grouped: timed=$timed', (
      tester,
    ) async {
      for (final scale in [1.0, 1.6]) {
        for (final text in [
          'Short',
          'A longer sentence that wraps onto two lines',
        ]) {
          lines = [
            LyricLine(
              startTime: Duration.zero,
              text: text,
              romanization: 'romaji',
              translation: 'translation',
              words: timed
                  ? [
                      LyricWord(
                        text: text,
                        startTime: Duration.zero,
                        duration: const Duration(seconds: 4),
                      ),
                    ]
                  : null,
            ),
          ];
          await show(tester, 0, reduced: true, scale: scale, width: 240);
          final original = tester.getRect(
            timed ? find.byType(KaraokeText) : find.text(text),
          );
          final romanization = tester.getRect(find.text('romaji'));
          final translation = tester.getRect(find.text('translation'));
          expect(original.top - romanization.bottom, closeTo(4, .01));
          expect(translation.top - original.bottom, closeTo(4, .01));
          expect(tester.takeException(), isNull);
        }
      }
    });
  }

  double opacity(WidgetTester tester, String sentence) => tester
      .widget<Opacity>(
        find.ancestor(of: find.text(sentence), matching: find.byType(Opacity)),
      )
      .opacity;

  for (final compact in [false, true]) {
    testWidgets(
      'line handoff paints both sides without moving controls: $compact',
      (tester) async {
        await show(tester, 0, compact: compact);
        final original = tester.getRect(find.text(lines[0].text));
        final preview = tester.getRect(find.byType(MiniLyricPreview));
        expect(
          find.descendant(
            of: find.byType(MiniLyricPreview),
            matching: find.byType(Icon),
          ),
          findsNothing,
        );
        expect(tester.getSize(find.text(lines[0].text)).width, preview.width);
        final transport = tester.getRect(
          find.byKey(const ValueKey('transport')),
        );
        expect(opacity(tester, lines[0].text), 1);
        expect(tester.binding.transientCallbackCount, 0);

        await show(tester, 1, compact: compact);
        expect(tester.getRect(find.text(lines[0].text)), original);
        expect(opacity(tester, lines[0].text), 1);
        expect(opacity(tester, lines[1].text), 0);
        expect(tester.getRect(find.byType(MiniLyricPreview)), preview);
        await tester.pump(const Duration(milliseconds: 72));
        final entering = tester.getRect(find.text(lines[1].text));
        final outgoing = tester.getRect(find.text(lines[0].text));
        expect(entering.top, greaterThanOrEqualTo(outgoing.bottom));
        expect(entering.top - outgoing.top, closeTo(preview.height - 16, .001));
        expect(opacity(tester, lines[0].text), inExclusiveRange(0, 1));
        expect(opacity(tester, lines[1].text), inExclusiveRange(0, 1));
        expect(
          tester.getRect(find.text(lines[0].text)).top,
          lessThan(original.top),
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('transport'))),
          transport,
        );

        await tester.pump(const Duration(milliseconds: 108));
        expect(find.text(lines[0].text), findsOneWidget);
        expect(find.text(lines[1].text), findsOneWidget);
        expect(
          tester.getRect(find.text(lines[1].text)).top -
              tester.getRect(find.text(lines[0].text)).top,
          closeTo(preview.height - 16, .001),
        );
        await tester.pump(const Duration(milliseconds: 192));
        expect(find.text(lines[0].text), findsNothing);
        expect(opacity(tester, lines[1].text), 1);
        expect(
          tester.getRect(find.text(lines[1].text)).top,
          lessThan(entering.top),
        );
        expect(tester.getRect(find.byType(MiniLyricPreview)), preview);
        expect(tester.binding.transientCallbackCount, 0);
        await tester.tap(find.byType(MiniLyricPreview));
        expect(taps, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'interrupted entrance keeps its painted position and alpha: $compact',
      (tester) async {
        await show(tester, 0, compact: compact);
        await show(tester, 1, compact: compact);
        await tester.pump(const Duration(milliseconds: 64));
        final before = tester.getRect(find.text(lines[1].text));
        final alpha = opacity(tester, lines[1].text);
        await show(tester, 2, compact: compact);
        expect(
          tester.getRect(find.text(lines[1].text)).top,
          closeTo(before.top, .001),
        );
        expect(opacity(tester, lines[1].text), closeTo(alpha, .001));
        await tester.pump(const Duration(milliseconds: 32));
        expect(
          tester.getRect(find.text(lines[1].text)).top,
          lessThan(before.top),
        );
        expect(opacity(tester, lines[1].text), lessThan(alpha));
        // A backwards seek targets that sentence directly, without replaying
        // each intervening sentence or leaving an old layer alive.
        await show(tester, 0, compact: compact);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(lines[0].text), findsOneWidget);
        expect(find.text(lines[1].text), findsNothing);
        expect(find.text(lines[2].text), findsNothing);
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('outgoing sentences are absent from accessibility', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(tester, 0);
    await show(tester, 1);
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text(lines[0].text), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('The first sentence')), findsNothing);
    expect(find.bySemanticsLabel(RegExp('The next sentence')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('reduced motion clears an active transition and keeps tapping', (
    tester,
  ) async {
    await show(tester, 0);
    await show(tester, 1);
    await tester.pump(const Duration(milliseconds: 60));
    await show(tester, 1, reduced: true);
    expect(find.text(lines[0].text), findsNothing);
    expect(find.text(lines[1].text), findsOneWidget);
    expect(find.byType(AnimatedSwitcher), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    await show(tester, 2, reduced: true);
    await tester.tap(find.byType(MiniLyricPreview));
    expect(taps, 1);
    expect(find.text(lines[1].text), findsNothing);
  });

  testWidgets('hidden preview resumes at the current sentence without replay', (
    tester,
  ) async {
    await show(tester, 0);
    await show(tester, 1);
    await tester.pump(const Duration(milliseconds: 60));
    await show(tester, 2, tickerEnabled: false);
    expect(tester.binding.transientCallbackCount, 0);
    await show(tester, 2);
    expect(find.text(lines[1].text), findsNothing);
    expect(opacity(tester, lines[2].text), 1);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('a new document cannot retain the previous song', (tester) async {
    await show(tester, 0);
    await show(tester, 1);
    await tester.pump(const Duration(milliseconds: 60));
    lines = [LyricLine(startTime: Duration.zero, text: 'A different song')];
    await show(tester, 0);
    expect(find.text('The first sentence'), findsNothing);
    expect(find.text('The next sentence'), findsNothing);
    expect(opacity(tester, 'A different song'), 1);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('repeated text follows sentence identity, not text equality', (
    tester,
  ) async {
    lines = [
      LyricLine(startTime: Duration.zero, text: 'Again'),
      LyricLine(startTime: const Duration(seconds: 3), text: 'Again'),
    ];
    await show(tester, 0);
    await show(tester, 1);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('Again'), findsNWidgets(2));
    await tester.pump(const Duration(milliseconds: 360));
    expect(find.text('Again'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('display changes do not restart the sentence transition', (
    tester,
  ) async {
    await show(tester, 0);
    await show(
      tester,
      0,
      display: const LyricDisplayOptions(
        fontSize: 30,
        alignment: TextAlign.right,
        translation: false,
        romaji: false,
      ),
    );
    expect(find.text(lines[0].text), findsOneWidget);
    expect(find.text(lines[0].translation!), findsNothing);
    expect(find.text(lines[0].romanization!), findsNothing);
    expect(opacity(tester, lines[0].text), 1);
    expect(tester.binding.transientCallbackCount, 0);
  });

  for (final compact in [true, false]) {
    testWidgets(
      'long timed lyrics and large type remain inside the window: $compact',
      (tester) async {
        final longText = List.filled(30, 'Long lyric 长句').join(' ');
        lines = [
          LyricLine(
            startTime: Duration.zero,
            text: longText,
            translation: longText,
            romanization: longText,
            romanizationWords: [
              LyricWord(
                text: longText,
                startTime: Duration.zero,
                duration: const Duration(seconds: 4),
              ),
            ],
            words: [
              LyricWord(
                text: longText,
                startTime: Duration.zero,
                duration: const Duration(seconds: 4),
              ),
            ],
          ),
        ];
        await show(tester, 0, compact: compact, scale: 1.6, width: 240);
        expect(tester.takeException(), isNull);
        final preview = tester.getRect(find.byType(MiniLyricPreview));
        final timed = tester.widgetList<KaraokeText>(find.byType(KaraokeText));
        expect(timed, hasLength(2));
        expect(timed.last.maxLines, compact ? 1 : 2);
        for (final element in find.byType(KaraokeText).evaluate()) {
          final rect = tester.getRect(find.byWidget(element.widget));
          expect(rect.top, greaterThanOrEqualTo(preview.top));
          expect(rect.bottom, lessThanOrEqualTo(preview.bottom));
          expect(rect.right, lessThanOrEqualTo(preview.right));
        }
        position.value = const Duration(seconds: 2);
        await tester.pump();
        expect(tester.getRect(find.byType(MiniLyricPreview)), preview);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'rotation reflows timed text without replaying the current line',
    (tester) async {
      final text = List.filled(8, 'Long lyric').join(' ');
      lines = [
        LyricLine(
          startTime: Duration.zero,
          text: text,
          words: [
            LyricWord(
              text: text,
              startTime: Duration.zero,
              duration: const Duration(seconds: 4),
            ),
          ],
        ),
      ];
      await show(tester, 0);
      final portrait = tester.getSize(find.byType(KaraokeText));
      final state = tester.state(find.byType(KaraokeText));
      await show(tester, 0, compact: true);
      expect(tester.state(find.byType(KaraokeText)), same(state));
      expect(
        tester.getSize(find.byType(KaraokeText)).height,
        lessThan(portrait.height),
      );
      expect(tester.binding.transientCallbackCount, 0);
      await show(tester, 0);
      expect(tester.getSize(find.byType(KaraokeText)), portrait);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
