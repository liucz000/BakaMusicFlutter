import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/player/player_particles.dart';
import 'package:baka_music/player/player_appearance_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(PlayerParticles.preload);

  testWidgets('120 Hz ticks only repaint distinct 30 FPS wave frames', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PlayerParticles(isPlaying: true, color: Colors.red),
      ),
    );
    await tester.pump();
    final painter = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((widget) => widget.painter)
        .whereType<PlayerParticlePainter>()
        .single;
    var repaints = 0;
    void changed() => repaints++;
    painter.phase.addListener(changed);
    for (var tick = 0; tick < 120; tick++) {
      await tester.pump(const Duration(microseconds: 8333));
    }
    expect(repaints, inInclusiveRange(29, 30));
    expect(painter.phase.value, closeTo(1 / 3, .012));
    painter.phase.removeListener(changed);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'wave wraps after 90 frames and uses luminous low-chroma highlights',
    () {
      expect(PlayerParticlePainter.frameAt(0), 0);
      expect(PlayerParticlePainter.frameAt(89.5 / 90), 89);
      expect(PlayerParticlePainter.frameAt(1), 0);
      final tint = HSVColor.fromColor(
        PlayerParticlePainter.tintFor(const Color(0xffff0000)),
      );
      expect(tint.saturation, closeTo(.035, .005));
      expect(tint.value, closeTo(.99, .005));
      for (final cover in [
        Colors.black,
        Colors.white,
        Colors.red,
        Colors.blue,
        Colors.green,
        Colors.yellow,
      ]) {
        final tint = PlayerParticlePainter.tintFor(cover);
        expect(tint.computeLuminance(), greaterThan(.9));
        expect(HSVColor.fromColor(tint).saturation, lessThan(.04));
        final flowing = PlayerParticlePainter.strengthFor(
          cover,
          PlayerBackgroundStyle.flowing,
        );
        final soft = PlayerParticlePainter.strengthFor(
          cover,
          PlayerBackgroundStyle.coverSoft,
        );
        expect(flowing, greaterThan(soft));
        // Worst possible opaque white backdrop after the player's black scrim.
        final surface = Color.alphaBlend(const Color(0x66000000), Colors.white);
        final core = Color.alphaBlend(tint.withValues(alpha: flowing), surface);
        final contrast =
            (core.computeLuminance() + .05) /
            (surface.computeLuminance() + .05);
        expect(contrast, greaterThan(2.5));
      }
    },
  );

  testWidgets('rendered frames match independently decoded PAG alpha masks', (
    tester,
  ) async {
    await tester.runAsync(() async {
      Future<ui.Image> decode(Uint8List bytes) async {
        final codec = await ui.instantiateImageCodec(bytes);
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      }

      final asset = await rootBundle.load('assets/player/player_wave_mask.png');
      final mask = await decode(
        asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
      );
      const color = Color(0xff783e41);
      const style = PlayerBackgroundStyle.coverSoft;
      final strength = PlayerParticlePainter.strengthFor(color, style);
      for (final frame in [0, 1, 2, 45, 89]) {
        final reference = await decode(
          await File(
            'test/fixtures/player_wave/alpha-${frame.toString().padLeft(3, '0')}.png',
          ).readAsBytes(),
        );
        final referenceBytes = (await reference.toByteData())!.buffer
            .asUint8List();
        reference.dispose();
        final recorder = ui.PictureRecorder();
        PlayerParticlePainter(
          phase: AlwaysStoppedAnimation((frame + .1) / 90),
          color: color,
          style: style,
          mask: mask,
        ).paint(Canvas(recorder), PlayerParticlePainter.frameSize);
        final picture = recorder.endRecording();
        final rendered = await picture.toImage(375, 200);
        picture.dispose();
        final renderedBytes = (await rendered.toByteData())!.buffer
            .asUint8List();
        rendered.dispose();
        var totalError = 0.0;
        var maxError = 0.0;
        for (var pixel = 0; pixel < 375 * 200; pixel++) {
          final expected = referenceBytes[pixel * 4] * strength;
          final difference = (renderedBytes[pixel * 4 + 3] - expected).abs();
          totalError += difference;
          if (difference > maxError) maxError = difference;
        }
        expect(
          totalError / (375 * 200),
          lessThan(.05),
          reason: 'frame $frame alpha mean error',
        );
        expect(
          maxError,
          lessThanOrEqualTo(2),
          reason: 'frame $frame alpha maximum error',
        );
      }
      mask.dispose();
    });
  });

  testWidgets(
    'composited wave remains visible on colored and bright player surfaces',
    (tester) async {
      await tester.runAsync(() async {
        final asset = await rootBundle.load(
          'assets/player/player_wave_mask.png',
        );
        final codec = await ui.instantiateImageCodec(
          asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
        );
        final mask = (await codec.getNextFrame()).image;
        codec.dispose();
        final referenceCodec = await ui.instantiateImageCodec(
          await File('test/fixtures/player_wave/alpha-045.png').readAsBytes(),
        );
        final reference = (await referenceCodec.getNextFrame()).image;
        referenceCodec.dispose();
        final alpha = (await reference.toByteData())!.buffer.asUint8List();
        reference.dispose();
        const covers = [
          Color(0xff111827),
          Color(0xff0088aa),
          Color(0xff8844aa),
          Color(0xffb83240),
          Color(0xffffda30),
          Color(0xffffffff),
        ];
        final boardRecorder = ui.PictureRecorder();
        final board = Canvas(boardRecorder);
        for (var row = 0; row < PlayerBackgroundStyle.values.length; row++) {
          final style = PlayerBackgroundStyle.values[row];
          for (var column = 0; column < covers.length; column++) {
            final cover = covers[column];
            final surface = Color.alphaBlend(const Color(0x66000000), cover);
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder);
            canvas.drawColor(surface, BlendMode.src);
            PlayerParticlePainter(
              phase: const AlwaysStoppedAnimation(.5),
              color: cover,
              style: style,
              mask: mask,
            ).paint(canvas, PlayerParticlePainter.frameSize);
            final picture = recorder.endRecording();
            final image = await picture.toImage(375, 200);
            picture.dispose();
            final pixels = (await image.toByteData())!.buffer.asUint8List();
            var cores = 0;
            var totalContrast = 0.0;
            for (var pixel = 0; pixel < 375 * 200; pixel++) {
              if (alpha[pixel * 4] < 200) continue;
              final offset = pixel * 4;
              final painted = Color.fromARGB(
                255,
                pixels[offset],
                pixels[offset + 1],
                pixels[offset + 2],
              );
              totalContrast +=
                  (painted.computeLuminance() + .05) /
                  (surface.computeLuminance() + .05);
              cores++;
            }
            expect(cores, greaterThan(40));
            expect(
              totalContrast / cores,
              greaterThan(2.2),
              reason: '$style / $cover: actual painted core contrast',
            );
            board.drawImage(
              image,
              Offset(column * 375.0, row * 200.0),
              Paint(),
            );
            image.dispose();
          }
        }
        final picture = boardRecorder.endRecording();
        const directory = String.fromEnvironment('player.qaDirectory');
        if (directory.isNotEmpty) {
          final image = await picture.toImage(2250, 400);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(directory).create(recursive: true);
          await File('$directory/particle-contrast-matrix.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        }
        picture.dispose();
        mask.dispose();
      });
    },
  );
  testWidgets(
    'wave retains phase through pause, style switch, lifecycle and reduced motion',
    (tester) async {
      Future<void> show({
        bool playing = true,
        bool reduced = false,
        bool ticker = true,
        Color color = Colors.red,
        PlayerBackgroundStyle style = PlayerBackgroundStyle.flowing,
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
                  child: PlayerParticles(
                    isPlaying: playing,
                    color: color,
                    style: style,
                  ),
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
      await show(playing: false, style: PlayerBackgroundStyle.coverSoft);
      expect(painter().phase.value, phase);
      expect(painter().style, PlayerBackgroundStyle.coverSoft);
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
      expect(painter().phase.value, isNot(phase));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final paused = painter().phase.value;
      await tester.pump(const Duration(seconds: 2));
      expect(painter().phase.value, paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(painter().phase.value, isNot(paused));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wave changes painted frames and never intercepts transport taps',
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
        await tester.pump(const Duration(milliseconds: 750));
        final second = await capture('moving');
        expect(second, isNot(orderedEquals(first)));
        await tester.tap(find.byType(IconButton));
      }
      expect(taps, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
