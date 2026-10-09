import 'dart:ui' as ui;

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/lyric_clock.dart';
import 'package:baka_music/lyric/lyric_line_scale.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:baka_music/player/lyric_display_settings.dart';
import 'package:baka_music/player/lyric_palette.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

class _ObservedPosition extends ValueNotifier<Duration> {
  _ObservedPosition() : super(Duration.zero);
  bool get observed => hasListeners;
}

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

void main() {
  for (final frameRate in [60, 120]) {
    testWidgets(
      'release animation reuses original and romanization rasterization at $frameRate Hz',
      (tester) async {
        final clock = LyricClock();
        addTearDown(clock.dispose);
        final line = LyricLine(
          startTime: Duration.zero,
          text: 'original original original',
          words: [
            LyricWord(
              text: 'original original original',
              startTime: Duration.zero,
              duration: const Duration(seconds: 3),
            ),
          ],
          romanization: 'romanization romanization',
          romanizationWords: [
            LyricWord(
              text: 'romanization romanization',
              startTime: Duration.zero,
              duration: const Duration(seconds: 3),
            ),
          ],
        );
        Widget view(bool active) => MaterialApp(
          home: LyricLineScale(
            active: active,
            playing: true,
            background: false,
            alignment: TextAlign.left,
            resumeRevision: 0,
            child: LyricLineTile(
              line: line,
              clock: clock,
              isActive: active,
              display: LyricDisplayOptions(fontSize: 28),
              palette: const LyricPalette(
                current: Colors.white,
                normal: Colors.white38,
                translation: Colors.white54,
              ),
            ),
          ),
        );
        final before = LyricTextTexture.debugRasterizations;
        final layersBefore = LyricTextTexture.debugInkLayers;
        await tester.pumpWidget(view(true));
        final initial = LyricTextTexture.debugRasterizations - before;
        await tester.pumpWidget(view(false));
        final timer = Stopwatch()..start();
        final previousObserver = debugOnRebuildDirtyWidget;
        var rebuilds = 0;
        addTearDown(() => debugOnRebuildDirtyWidget = previousObserver);
        debugOnRebuildDirtyWidget = (element, builtOnce) {
          previousObserver?.call(element, builtOnce);
          if (element.findAncestorWidgetOfExactType<LyricLineTile>() != null) {
            rebuilds++;
          }
        };
        for (var frame = 0; frame < frameRate; frame++) {
          await tester.pump(
            Duration(
              microseconds:
                  ((frame + 1) * 1000000 / frameRate).round() -
                  (frame * 1000000 / frameRate).round(),
            ),
          );
        }
        timer.stop();
        debugOnRebuildDirtyWidget = previousObserver;
        debugPrint('lyric row release: frames=$frameRate rebuilds=$rebuilds');
        expect(rebuilds, 0);
        final total = LyricTextTexture.debugRasterizations - before;
        debugPrint(
          'lyric release: initial=$initial total=$total '
          'layers=${LyricTextTexture.debugInkLayers - layersBefore} '
          'hostMs=${timer.elapsedMilliseconds}',
        );
        expect(total, initial);
        expect(LyricTextTexture.debugInkLayers - layersBefore, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets('paint-only style changes retain the same glyph texture', (
    tester,
  ) async {
    final position = ValueNotifier(Duration.zero);
    addTearDown(position.dispose);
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
    final before = LyricTextTexture.debugRasterizations;
    Future<void> view(Color color, double size) => tester.pumpWidget(
      MaterialApp(
        home: KaraokeText(
          line: line,
          position: position,
          style: TextStyle(fontSize: size, color: color),
          dimColor: color.withValues(alpha: .55),
          brightColor: color.withValues(alpha: .85),
        ),
      ),
    );
    await view(Colors.white, 28);
    final initial = LyricTextTexture.debugRasterizations;
    expect(initial - before, 1);
    await view(Colors.red, 28);
    await view(Colors.blue, 28);
    expect(LyricTextTexture.debugRasterizations, initial);
    await view(Colors.blue, 36);
    expect(LyricTextTexture.debugRasterizations, initial + 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'inactive timed ink sleeps but rebuild after seek updates pixels',
    (tester) async {
      final position = _ObservedPosition();
      addTearDown(position.dispose);
      final key = GlobalKey();
      final line = LyricLine(
        startTime: Duration.zero,
        text: 'AAA',
        words: [
          LyricWord(
            text: 'AAA',
            startTime: const Duration(seconds: 2),
            duration: const Duration(seconds: 2),
          ),
        ],
      );
      Future<void> view({double activity = 0, Duration? frozen}) =>
          tester.pumpWidget(
            MaterialApp(
              home: Center(
                child: RepaintBoundary(
                  key: key,
                  child: SizedBox(
                    width: 240,
                    child: KaraokeText(
                      line: line,
                      position: position,
                      activity: activity,
                      frozenPosition: frozen,
                      style: const TextStyle(fontSize: 32),
                      dimColor: Colors.white.withValues(alpha: .55),
                      brightColor: Colors.white.withValues(alpha: .85),
                    ),
                  ),
                ),
              ),
            ),
          );
      await view();
      expect(position.observed, isFalse);
      final before = await _pixels(tester, key);
      position.value = const Duration(seconds: 5);
      await tester.pump();
      expect(await _pixels(tester, key), before);
      await view();
      final after = await _pixels(tester, key);
      expect(after, isNot(equals(before)));
      expect(position.observed, isFalse);
      await view(activity: 1);
      expect(position.observed, isTrue);
      await view(activity: 1, frozen: const Duration(seconds: 3));
      expect(position.observed, isFalse);
      await view();
      expect(position.observed, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final ratio in [1.0, 3.0]) {
    testWidgets('direct solid tint matches layered ink at DPR $ratio', (
      tester,
    ) async {
      final text = TextPainter(
        text: const TextSpan(
          text: 'AAA',
          style: TextStyle(color: Colors.white, fontSize: 32),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final texture = LyricTextTexture(text, ratio);
      addTearDown(texture.dispose);
      addTearDown(text.dispose);
      Future<List<int>> render(Color color, bool legacy) async =>
          (await tester.runAsync(() async {
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder)
              ..scale(ratio)
              ..translate(.37, 2.15)
              ..scale(.973)
              ..clipRect(Rect.fromLTWH(3, 0, text.width - 6, text.height));
            final bounds = Offset.zero & text.size;
            if (legacy) {
              canvas.saveLayer(bounds.inflate(2), Paint());
              texture.paint(canvas, Offset.zero);
              canvas.drawRect(
                bounds.inflate(2),
                Paint()
                  ..color = color
                  ..blendMode = BlendMode.srcIn,
              );
              canvas.restore();
            } else {
              texture.paint(canvas, Offset.zero, color: color);
            }
            final picture = recorder.endRecording();
            final image = await picture.toImage(
              (240 * ratio).ceil(),
              (100 * ratio).ceil(),
            );
            final data = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            final pixels = data.buffer.asUint8List().toList();
            image.dispose();
            picture.dispose();
            return pixels;
          }))!;
      for (final color in [
        const Color(0x8CAA3344),
        const Color(0xD955AACC),
        Colors.transparent,
      ]) {
        final layered = await render(color, true);
        final direct = await render(color, false);
        var difference = 0;
        for (var index = 0; index < layered.length; index++) {
          final delta = (layered[index] - direct[index]).abs();
          if (delta > difference) difference = delta;
        }
        expect(difference, lessThanOrEqualTo(1));
      }
    });
  }
}
