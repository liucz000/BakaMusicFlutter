import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/player/flowing_artwork_surface.dart';
import 'package:baka_music/player/flowing_background.dart';
import 'package:baka_music/player/player_appearance_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ui.Image> _artwork() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 64, 64),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(64, 64), [
        const Color(0xffda673c),
        const Color(0xff304f81),
      ]),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(64, 64);
  picture.dispose();
  return image;
}

void main() {
  testWidgets('flow dither is subtle, neutral and stable across time', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final program = await FlowingArtworkSurface.loadProgram();
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xff808080), BlendMode.src);
      final picture = recorder.endRecording();
      final artwork = await picture.toImage(8, 8);
      picture.dispose();
      final shader = program.fragmentShader();
      try {
        for (final pixelRatio in [1.0, 2.0, 3.0]) {
          Future<List<int>> render(double seconds) async {
            final recorder = ui.PictureRecorder();
            FlowingArtworkPainter(
              shader,
              artwork,
              AlwaysStoppedAnimation(seconds),
              pixelRatio: pixelRatio,
            ).paint(Canvas(recorder), const Size(128, 128));
            final picture = recorder.endRecording();
            final image = await picture.toImage(128, 128);
            final bytes = await image.toByteData();
            image.dispose();
            picture.dispose();
            return bytes!.buffer.asUint8List().toList();
          }

          final initial = await render(0);
          expect(await render(12), initial);
          final levels = <int>[];
          for (var row = 56; row < 72; row++) {
            for (var column = 56; column < 72; column++) {
              final offset = (row * 128 + column) * 4;
              final red = initial[offset];
              expect(red, inInclusiveRange(127, 129));
              expect(initial[offset + 1], red);
              expect(initial[offset + 2], red);
              expect(initial[offset + 3], 255);
              levels.add(red);
            }
          }
          expect(levels.toSet().length, greaterThan(1));
          expect(
            levels.reduce((sum, value) => sum + value) / levels.length,
            closeTo(128, 0.15),
          );
        }
      } finally {
        shader.dispose();
        artwork.dispose();
      }
    });
  });

  testWidgets(
    'cover transition keeps old artwork painted while route is hidden',
    (tester) async {
      final directory = (await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'baka-flowing-',
        );
        final image = await _artwork();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        for (final name in ['first', 'second']) {
          final file = File.fromUri(directory.uri.resolve('$name.png'));
          await file.writeAsBytes(png!.buffer.asUint8List());
          await FlowingBackground.preload(file.uri.toString());
        }
        await FlowingArtworkSurface.loadProgram();
        return directory;
      }))!;
      Future<void> show(
        String name, {
        bool visible = true,
        bool reduced = false,
        PlayerBackgroundStyle style = PlayerBackgroundStyle.flowing,
      }) => tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: TickerMode(
              enabled: visible,
              child: FlowingBackground(
                artworkUrl: directory.uri.resolve('$name.png').toString(),
                isPlaying: false,
                style: style,
              ),
            ),
          ),
        ),
      );
      try {
        await show('first');
        await tester.runAsync(() async {});
        await tester.pump(const Duration(milliseconds: 600));
        await show('second');
        await tester.runAsync(() async {});
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(FlowingArtworkSurface), findsNWidgets(2));
        final outgoingOpacity = tester.widget<Opacity>(
          find
              .ancestor(
                of: find.byType(FlowingArtworkSurface).first,
                matching: find.byType(Opacity),
              )
              .first,
        );
        expect(outgoingOpacity.opacity, 1);
        await show('second', visible: false);
        await tester.pump(const Duration(seconds: 2));
        expect(find.byType(FlowingArtworkSurface), findsNWidgets(2));
        await show('second');
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(FlowingArtworkSurface), findsOneWidget);
        await show('first', reduced: true);
        await tester.pump();
        expect(find.byType(FlowingArtworkSurface), findsOneWidget);
        expect(tester.takeException(), isNull);
        await show(
          'first',
          reduced: true,
          style: PlayerBackgroundStyle.coverSoft,
        );
        await tester.pump();
        expect(find.byType(RawImage), findsOneWidget);
        expect(
          tester
              .widget<FlowingArtworkSurface>(find.byType(FlowingArtworkSurface))
              .flowing,
          false,
        );
        await show('first', reduced: true);
        await tester.runAsync(() async {});
        await tester.pump();
        expect(find.byType(RawImage), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => directory.delete(recursive: true));
      }
    },
  );

  testWidgets(
    'desktop flow shader paints changing opaque artwork at any aspect',
    (tester) async {
      await tester.runAsync(() async {
        final program = await ui.FragmentProgram.fromAsset(
          'shaders/player_flowing.frag',
        );
        final image = await _artwork();
        final shader = program.fragmentShader();
        try {
          for (final size in [const Size(48, 96), const Size(96, 48)]) {
            Future<List<int>> render(double seconds) async {
              final recorder = ui.PictureRecorder();
              FlowingArtworkPainter(
                shader,
                image,
                AlwaysStoppedAnimation(seconds),
              ).paint(Canvas(recorder), size);
              final picture = recorder.endRecording();
              final frame = await picture.toImage(
                size.width.toInt(),
                size.height.toInt(),
              );
              final bytes = await frame.toByteData();
              frame.dispose();
              picture.dispose();
              return bytes!.buffer.asUint8List().toList();
            }

            final initial = await render(0);
            final moving = await render(12);
            expect(moving, isNot(equals(initial)));
            expect(await render(12), moving);
            for (var offset = 3; offset < moving.length; offset += 4) {
              expect(moving[offset], 255);
            }
            expect(
              moving.where((value) => value != 255 && value != 0),
              isNotEmpty,
            );
          }
        } finally {
          shader.dispose();
          image.dispose();
        }
      });
    },
  );

  testWidgets(
    'surface owns artwork through asynchronous loading and replacement',
    (tester) async {
      await tester.runAsync(FlowingArtworkSurface.loadProgram);
      final image = (await tester.runAsync(_artwork))!;
      await tester.pumpWidget(
        MaterialApp(
          home: FlowingArtworkSurface(
            image: image,
            seconds: const AlwaysStoppedAnimation(0),
          ),
        ),
      );
      image.dispose();
      await tester.runAsync(() async {
        await ui.FragmentProgram.fromAsset('shaders/player_flowing.frag');
      });
      await tester.pump();
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint && widget.painter is FlowingArtworkPainter,
        ),
        findsOneWidget,
      );
      final replacement = (await tester.runAsync(_artwork))!;
      await tester.pumpWidget(
        MaterialApp(
          home: FlowingArtworkSurface(
            image: replacement,
            seconds: const AlwaysStoppedAnimation(3),
          ),
        ),
      );
      replacement.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
