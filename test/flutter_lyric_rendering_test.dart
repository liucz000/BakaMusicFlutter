import 'dart:ui' as ui;

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

class _ObservedPosition extends ValueNotifier<Duration> {
  _ObservedPosition() : super(Duration.zero);

  bool get isObserved => hasListeners;
}

void main() {
  testWidgets('sustain halo follows duration and reduced motion removes it', (
    tester,
  ) async {
    final position = ValueNotifier(Duration.zero);
    final key = GlobalKey();
    Future<List<int>> render(int milliseconds, {bool reduced = false}) async {
      position.value = Duration(milliseconds: milliseconds ~/ 2);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 240,
                  child: KaraokeText(
                    line: LyricLine(
                      startTime: Duration.zero,
                      text: 'A',
                      words: [
                        LyricWord(
                          text: 'A',
                          startTime: Duration.zero,
                          duration: Duration(milliseconds: milliseconds),
                        ),
                      ],
                    ),
                    position: position,
                    style: const TextStyle(fontSize: 48),
                    textAlign: TextAlign.center,
                    dimColor: const Color(0x44FFFFFF),
                    brightColor: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return (await tester.runAsync(() async {
        final image =
            await (key.currentContext!.findRenderObject()
                    as RenderRepaintBoundary)
                .toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        final alpha = [
          for (var i = 3; i < data!.lengthInBytes; i += 4) data.getUint8(i),
        ];
        image.dispose();
        return alpha;
      }))!;
    }

    final short = await render(1000);
    final long = await render(3000);
    expect(long, isNot(equals(short)));
    expect(
      long.reduce((a, b) => a + b),
      greaterThan(short.reduce((a, b) => a + b)),
    );
    // Timing-relative masks and the crisp foreground stay identical when all
    // emphasis is disabled, independent of sustain duration.
    final reducedShort = await render(1000, reduced: true);
    final reducedLong = await render(3000, reduced: true);
    expect(reducedLong, reducedShort);
    await tester.pumpWidget(const SizedBox());
    position.dispose();
  });

  testWidgets('only live animated ink subscribes to the lyric clock', (
    tester,
  ) async {
    final position = _ObservedPosition();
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
    Future<void> show({required bool active, Duration? frozen}) =>
        tester.pumpWidget(
          MaterialApp(
            home: KaraokeText(
              line: line,
              position: position,
              style: const TextStyle(fontSize: 32),
              dimColor: Colors.grey,
              brightColor: active ? Colors.white : Colors.grey,
              activity: active ? 1 : 0,
              frozenPosition: frozen,
            ),
          ),
        );
    await show(active: false);
    expect(position.isObserved, isFalse);
    await show(active: true);
    expect(position.isObserved, isTrue);
    await show(active: true, frozen: const Duration(seconds: 1));
    expect(position.isObserved, isFalse);
    await show(active: true);
    expect(position.isObserved, isTrue);
    await show(active: false);
    expect(position.isObserved, isFalse);
    await tester.pumpWidget(const SizedBox());
    position.dispose();
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      'Flutter ink is visible, centered and releases once: $direction',
      (tester) async {
        final position = ValueNotifier(Duration.zero);
        final key = GlobalKey();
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
        Future<List<int>> pixels(
          Color dim,
          Color bright,
          double activity,
        ) async {
          await tester.pumpWidget(
            Directionality(
              textDirection: direction,
              child: MediaQuery(
                data: const MediaQueryData(disableAnimations: true),
                child: Center(
                  child: RepaintBoundary(
                    key: key,
                    child: SizedBox(
                      width: 300,
                      child: KaraokeText(
                        line: line,
                        position: position,
                        style: const TextStyle(fontSize: 32),
                        textAlign: TextAlign.center,
                        dimColor: dim,
                        brightColor: bright,
                        activity: activity,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          return (await tester.runAsync(() async {
            final image =
                await (key.currentContext!.findRenderObject()
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            final result = bytes!.buffer.asUint8List().toList();
            image.dispose();
            return result;
          }))!;
        }

        const dim = Color(0x66FFFFFF);
        final before = await pixels(dim, dim, 0);
        position.value = const Duration(milliseconds: 2500);
        final after = await pixels(dim, dim, 0);
        expect(after, before);
        final ink = <int>[];
        for (var i = 3; i < before.length; i += 4) {
          expect(before[i], lessThanOrEqualTo(0x66));
          if (before[i] > 0) ink.add(((i - 3) ~/ 4) % 300);
        }
        expect(ink, isNotEmpty);
        ink.sort();
        expect((ink.first + ink.last) / 2, closeTo(150, 2));
        final active = await pixels(dim, Colors.cyan, 1);
        expect(active, isNot(equals(before)));
        await tester.pumpWidget(const SizedBox());
        position.dispose();
      },
    );
  }

  testWidgets(
    'wrapped ruby and mixed scripts survive resize, seek and replacement',
    (tester) async {
      final position = ValueNotifier(Duration.zero);
      final line = LyricLine(
        startTime: Duration.zero,
        text: '日本語 hello مرحبا',
        words: [
          LyricWord(
            text: '日本語',
            startTime: Duration.zero,
            duration: const Duration(seconds: 2),
            ruby: [
              LyricWord(
                text: 'にほんご',
                startTime: Duration.zero,
                duration: const Duration(seconds: 2),
              ),
            ],
          ),
          LyricWord(
            text: 'hello',
            startTime: const Duration(seconds: 2),
            duration: const Duration(seconds: 2),
          ),
          LyricWord(
            text: 'مرحبا',
            startTime: const Duration(seconds: 4),
            duration: const Duration(seconds: 2),
          ),
        ],
      );
      for (final width in [320.0, 90.0, 240.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: width,
                child: KaraokeText(
                  line: line,
                  position: position,
                  style: const TextStyle(fontSize: 28),
                  dimColor: Colors.grey,
                  brightColor: Colors.white,
                ),
              ),
            ),
          ),
        );
        position.value = const Duration(seconds: 3);
        await tester.pump();
        position.value = Duration.zero;
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byType(Texture), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
      position.dispose();
    },
  );
}
