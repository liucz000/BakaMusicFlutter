import 'dart:ui' as ui;

import 'package:baka_music/lyric/lyric_viewport_edge_blur.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'edge profile is symmetric continuous and restricted to short bands',
    () {
      for (final height in [100.0, 400.0, 800.0]) {
        final band = NativeLyricMath.edgeBlur(0, height, 1);
        expect(band, lessThanOrEqualTo(48));
        expect(NativeLyricMath.edgeBlur(height / 2, height, 0), 0);
        var previous = 1.4;
        for (var index = 0; index <= 100; index++) {
          final position = band * index / 100;
          final blur = NativeLyricMath.edgeBlur(position, height, 0);
          expect(blur, lessThanOrEqualTo(previous + 1e-9));
          expect((blur - previous).abs(), lessThan(.025));
          expect(
            blur,
            closeTo(
              NativeLyricMath.edgeBlur(height - position, height, 0),
              1e-9,
            ),
          );
          previous = blur;
        }
      }
    },
  );

  testWidgets(
    'shader pixels blur only edges with continuously falling strength',
    (tester) async {
      final capture = await tester.runAsync(() async {
        final program = await ui.FragmentProgram.fromAsset(
          'shaders/lyric_edge_blur.frag',
        );
        final shader = program.fragmentShader();
        final inputRecorder = ui.PictureRecorder();
        final inputCanvas = Canvas(inputRecorder);
        inputCanvas.drawRect(
          const Rect.fromLTWH(0, 0, 100, 400),
          Paint()..color = Colors.black,
        );
        inputCanvas.drawRect(
          const Rect.fromLTWH(100, 0, 100, 400),
          Paint()..color = Colors.white,
        );
        final inputPicture = inputRecorder.endRecording();
        final input = await inputPicture.toImage(200, 400);
        inputPicture.dispose();
        shader
          ..setFloat(0, 200)
          ..setFloat(1, 400)
          ..setFloat(2, NativeLyricMath.edgeBlur(0, 400, 1))
          ..setFloat(3, NativeLyricMath.edgeBlur(0, 400, 0))
          ..setImageSampler(0, input);
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(
          const Rect.fromLTWH(0, 0, 200, 400),
          Paint()..shader = shader,
        );
        final picture = recorder.endRecording();
        final output = await picture.toImage(200, 400);
        final bytes = await output.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        output.dispose();
        picture.dispose();
        shader.dispose();
        input.dispose();
        return bytes!;
      });
      int red(int y) => capture!.getUint8((y * 200 + 99) * 4);
      expect(red(200), 0);
      expect(red(1), greaterThan(0));
      expect(red(398), greaterThan(0));
      expect(red(31), lessThan(red(1)));
      for (var y = 3; y < 31; y++) {
        expect(red(y), lessThanOrEqualTo(red(y - 1) + 1));
      }
    },
  );

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'edge toggle retains child and taps without another ticker: $brightness',
      (tester) async {
        final inkKey = GlobalKey();
        var taps = 0;
        Future<void> show(bool enabled, Size size) => tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Center(
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: LyricViewportEdgeBlur(
                  enabled: enabled,
                  child: GestureDetector(
                    key: inkKey,
                    behavior: HitTestBehavior.opaque,
                    onTap: () => taps++,
                    child: const Text('lyric'),
                  ),
                ),
              ),
            ),
          ),
        );
        await show(true, const Size(300, 500));
        final original = inkKey.currentContext;
        if (!ui.ImageFilter.isShaderFilterSupported) {
          expect(
            tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
            isFalse,
          );
        }
        await show(false, const Size(500, 300));
        expect(inkKey.currentContext, same(original));
        expect(
          tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
          isFalse,
        );
        await tester.tap(find.text('lyric'));
        expect(taps, 1);
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
