import 'dart:ui' as ui;

import 'package:baka_music/lyric/flutter_lyric_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final ratio in [1.0, 3.0]) {
    test('cached Flutter ink follows fractional lift at DPR $ratio', () async {
      final text = TextPainter(
        text: const TextSpan(
          text: 'Ag',
          style: TextStyle(fontSize: 32, color: Colors.white),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 100);
      final texture = LyricTextTexture(text, ratio);
      addTearDown(text.dispose);
      addTearDown(texture.dispose);
      final centers = <double>[];
      for (final lift in [0.0, .25, .5, .75, 1.0]) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder)..scale(ratio);
        texture.paint(canvas, Offset(8, 8 - lift));
        final picture = recorder.endRecording();
        final image = await picture.toImage(
          (120 * ratio).ceil(),
          (80 * ratio).ceil(),
        );
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        var mass = 0.0, moment = 0.0;
        for (var y = 0; y < image.height; y++) {
          for (var x = 0; x < image.width; x++) {
            final alpha = data.getUint8((y * image.width + x) * 4 + 3);
            mass += alpha;
            moment += y * alpha;
          }
        }
        expect(mass, greaterThan(0));
        centers.add(moment / mass / ratio);
        image.dispose();
        picture.dispose();
      }
      for (var i = 1; i < centers.length; i++) {
        expect(centers[i - 1] - centers[i], closeTo(.25, .06));
      }
    });
  }
}
