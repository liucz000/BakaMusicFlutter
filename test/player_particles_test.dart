import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/player/player_particles.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'dust retains phase through pause, lifecycle and reduced motion',
    (tester) async {
      Future<void> show({
        bool playing = true,
        bool reduced = false,
        bool ticker = true,
        Color color = Colors.red,
      }) => tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: TickerMode(
              enabled: ticker,
              child: Center(
                child: SizedBox(
                  width: 360,
                  height: 192,
                  child: PlayerParticles(isPlaying: playing, color: color),
                ),
              ),
            ),
          ),
        ),
      );
      PlayerParticlePainter painter() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((widget) => widget.painter)
          .whereType<PlayerParticlePainter>()
          .single;
      await show();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      final phase = painter().phase.value;
      expect(phase, greaterThan(0));
      await show(playing: false);
      await tester.pump(const Duration(seconds: 2));
      expect(painter().phase.value, phase);
      await show(reduced: true);
      await tester.pump(const Duration(seconds: 2));
      expect(painter().phase.value, phase);
      await show(ticker: false);
      await tester.pump(const Duration(seconds: 2));
      expect(painter().phase.value, phase);
      await show(color: Colors.blue);
      await tester.pump(const Duration(milliseconds: 600));
      expect(painter().color, Colors.blue);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(painter().phase.value, greaterThan(phase));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final paused = painter().phase.value;
      await tester.pump(const Duration(seconds: 2));
      expect(painter().phase.value, paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(painter().phase.value, greaterThan(paused));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dust changes painted frames and never intercepts transport taps',
    (tester) async {
      const boundaryKey = ValueKey('particle-preview');
      var taps = 0;
      for (final background in [
        const Color(0xff773f42),
        const Color(0xffddd5c5),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: boundaryKey,
                child: SizedBox(
                  width: 390,
                  height: 208,
                  child: ColoredBox(
                    color: background,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Center(
                          child: IconButton(
                            onPressed: () => taps++,
                            icon: const Icon(
                              Icons.pause,
                              color: Colors.white,
                              size: 42,
                            ),
                          ),
                        ),
                        PlayerParticles(isPlaying: true, color: background),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        Future<List<int>> capture(String suffix) async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(boundaryKey),
          );
          return (await tester.runAsync(() async {
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            const directory = String.fromEnvironment('player.qaDirectory');
            if (directory.isNotEmpty) {
              final file = File(
                '$directory/dust-${background.toARGB32()}-$suffix.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
            }
            return bytes!.buffer.asUint8List();
          }))!;
        }

        await tester.pump();
        final first = await capture('start');
        await tester.pump(const Duration(seconds: 3));
        final second = await capture('moving');
        expect(second, isNot(orderedEquals(first)));
        await tester.tap(find.byType(IconButton));
      }
      expect(taps, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
