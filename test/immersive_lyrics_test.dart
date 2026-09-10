import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:baka_music/player/immersive_controls_controller.dart';
import 'package:baka_music/player/now_playing_layout.dart';

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LyricWord word(String text, int start, int duration) => LyricWord(
    text: text,
    startTime: Duration(milliseconds: start),
    duration: Duration(milliseconds: duration),
  );
  testWidgets(
    'playing hides after inactivity; activity restarts timeout; pause reveals',
    (tester) async {
      final controller = ImmersiveControlsController();
      addTearDown(controller.dispose);
      controller.setPlaying(true);
      await tester.pump(const Duration(seconds: 4));
      expect(controller.visible, isTrue);
      controller.activity();
      await tester.pump(const Duration(seconds: 4));
      expect(controller.visible, isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(controller.visible, isFalse);
      controller.setPlaying(false);
      expect(controller.visible, isTrue);
      await tester.pump(const Duration(seconds: 20));
      expect(controller.visible, isTrue);
    },
  );

  testWidgets(
    'holding a touch keeps controls visible and release rearms timer',
    (tester) async {
      final controller = ImmersiveControlsController();
      addTearDown(controller.dispose);
      controller.setPlaying(true);
      controller.pointerDown();
      await tester.pump(const Duration(seconds: 10));
      expect(controller.visible, isTrue);
      controller.pointerUp();
      await tester.pump(const Duration(seconds: 5));
      expect(controller.visible, isFalse);
      controller.pointerDown();
      expect(controller.visible, isTrue);
      controller.pointerUp();
      controller.setPlaying(false);
    },
  );

  testWidgets('accessibility disables auto hide; disposal cancels timers', (
    tester,
  ) async {
    final controller = ImmersiveControlsController();
    controller.setPlaying(true);
    controller.setEnabled(false);
    await tester.pump(const Duration(seconds: 10));
    expect(controller.visible, isTrue);
    controller.setEnabled(true);
    controller.dispose();
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'collapsing controls releases height and blocks invisible buttons',
    (tester) async {
      var visible = true;
      var taps = 0;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return Scaffold(
                body: Column(
                  children: [
                    const Expanded(child: SizedBox(key: Key('lyrics'))),
                    CollapsingPlayerControls(
                      visible: visible,
                      child: SizedBox(
                        height: 200,
                        child: TextButton(
                          onPressed: () => taps++,
                          child: const Text('Play'),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
      final before = tester.getSize(find.byKey(const Key('lyrics'))).height;
      update(() => visible = false);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const Key('lyrics'))).height,
        before + 200,
      );
      expect(find.text('Play').hitTestable(), findsNothing);
      update(() => visible = true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Play'));
      expect(taps, 1);
    },
  );

  testWidgets(
    'painting clock changes preserve layout and support narrow wrapping',
    (tester) async {
      final position = ValueNotifier(Duration.zero);
      addTearDown(position.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 130,
              child: KaraokeText(
                line: LyricLine(
                  startTime: Duration.zero,
                  text: 'ABCDEFGH',
                  words: [word('ABCDEFGH', 0, 8000)],
                ),
                position: position,
                style: const TextStyle(fontSize: 28),
                dimColor: Colors.white38,
                brightColor: Colors.white,
              ),
            ),
          ),
        ),
      );
      final before = tester.getSize(find.byType(KaraokeText));
      position.value = const Duration(milliseconds: 4500);
      await tester.pump();
      expect(tester.getSize(find.byType(KaraokeText)), before);
      position.value = const Duration(milliseconds: 500);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'rendered highlight brightens progressively and reverses on seek',
    (tester) async {
      final position = ValueNotifier(Duration.zero);
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: key,
                child: ColoredBox(
                  color: Colors.black,
                  child: SizedBox(
                    width: 150,
                    child: KaraokeText(
                      line: LyricLine(
                        startTime: Duration.zero,
                        text: 'ABC DEF',
                        words: [word('ABC', 0, 3000), word('DEF', 4000, 3000)],
                      ),
                      position: position,
                      style: const TextStyle(fontSize: 28),
                      dimColor: Colors.white38,
                      brightColor: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<int> brightnessAt(int ms) async {
        position.value = Duration(milliseconds: ms);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final bytes = (await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          image.dispose();
          return bytes;
        }))!;
        var sum = 0;
        for (var i = 0; i < bytes.lengthInBytes; i += 4) {
          sum += bytes.getUint8(i);
        }
        return sum;
      }

      final start = await brightnessAt(0);
      final middle = await brightnessAt(1500);
      final end = await brightnessAt(7000);
      expect(middle, greaterThan(start));
      expect(end, greaterThan(middle));
      expect(await brightnessAt(0), start);
      await tester.pumpWidget(const SizedBox());
      position.dispose();
    },
  );
}
