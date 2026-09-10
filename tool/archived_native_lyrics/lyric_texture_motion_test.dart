import 'package:baka_music/data/lyric/lyric_line.dart';
// Requires cargo build -p baka-ffi --features native-lyric-renderer.
import 'package:baka_music/lyric/native_lyric_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final ratio in [1.0, 3.0]) {
    test('native cached glyphs follow subpixel lift at DPR $ratio', () {
      final scene = NativeLyricScene(
        line: LyricLine(
          startTime: Duration.zero,
          text: 'Ag',
          words: [
            LyricWord(
              startTime: Duration.zero,
              duration: const Duration(seconds: 1),
              text: 'Ag',
            ),
          ],
        ),
        style: const TextStyle(fontSize: 32),
        width: 100,
        textScaler: TextScaler.noScaling,
        direction: TextDirection.ltr,
        ratio: ratio,
      );
      addTearDown(scene.dispose);
      final centers = <double>[];
      for (final lift in [0.0, .25, .5, .75, 1.0]) {
        final data = scene.pixels(
          const Duration(seconds: 2),
          Colors.white,
          Colors.white,
          lift,
          1,
        );
        var mass = 0.0, moment = 0.0;
        for (var y = 0; y < scene.pixelHeight; y++) {
          for (var x = 0; x < scene.pixelWidth; x++) {
            final alpha = data[(y * scene.pixelWidth + x) * 4 + 3];
            mass += alpha;
            moment += y * alpha;
          }
        }
        expect(mass, greaterThan(0));
        centers.add(moment / mass / ratio);
      }
      for (var i = 1; i < centers.length; i++) {
        expect(centers[i - 1] - centers[i], closeTo(.25, .06));
      }
    });
  }
}
