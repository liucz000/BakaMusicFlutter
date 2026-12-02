import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:baka_music/player/player_visualization_painter.dart';
import 'package:baka_music/player/player_visualization_settings.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('all spectrum geometries paint in narrow and landscape boxes', () async {
    const output = String.fromEnvironment('player.qaDirectory');
    for (final size in [const Size(320, 160), const Size(640, 96)]) {
      for (final dark in [false, true]) {
        for (final style in PlayerVisualizationStyle.values) {
          final count = style == PlayerVisualizationStyle.cover ? 112 : 64;
          final levels = List.generate(
            count,
            (i) => .1 + .8 * math.pow(math.sin(i * .16), 2),
          );
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          canvas.drawColor(
            dark ? const Color(0xff121212) : const Color(0xffffffff),
            BlendMode.src,
          );
          PlayerVisualizationPainter(
            levels: levels,
            style: style,
            color: dark ? const Color(0xff18ffff) : const Color(0xff3f51b5),
            devicePixelRatio: 2,
            strings: List.generate(
              64,
              (i) => size.height + math.sin(i * .3) * size.height * .7,
            ),
            particles: [size.width, size.height, 5, .8],
          ).paint(canvas, size);
          final picture = recorder.endRecording();
          final image = await picture.toImage(
            size.width.toInt(),
            size.height.toInt(),
          );
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          expect(data, isNotNull);
          if (output.isNotEmpty) {
            final file = File(
              '$output/${style.name}-${dark ? 'dark' : 'light'}-${size.width.toInt()}.png',
            );
            file.parent.createSync(recursive: true);
            file.writeAsBytesSync(data!.buffer.asUint8List());
          }
          image.dispose();
          picture.dispose();
        }
      }
    }
  });

  test('mutable native views always trigger repaint', () {
    final levels = List.filled(64, 0.0);
    PlayerVisualizationPainter painter() => PlayerVisualizationPainter(
      levels: levels,
      style: PlayerVisualizationStyle.flow,
      color: const Color(0xff2196f3),
    );
    final old = painter();
    levels[0] = 1;
    expect(painter().shouldRepaint(old), isTrue);
  });

  test('segmented spectrum quantizes to forty bottom anchored steps', () async {
    final recorder = ui.PictureRecorder();
    PlayerVisualizationPainter(
      levels: List.filled(64, .5),
      style: PlayerVisualizationStyle.segmented,
      color: const Color(0xffffffff),
    ).paint(Canvas(recorder), const Size(832, 520));
    final picture = recorder.endRecording();
    final image = await picture.toImage(832, 520);
    final data = (await image.toByteData())!;
    int alpha(int x, int y) => data.getUint8((y * 832 + x) * 4 + 3);
    // Slot13, column10, vertical pitch13, dash10:20 dashes at half energy.
    expect(alpha(6, 515), greaterThan(0));
    expect(alpha(6, 508), 0);
    expect(alpha(6, 268), greaterThan(0));
    expect(alpha(6, 261), 0);
    expect(alpha(12, 515), 0);
    image.dispose();
    picture.dispose();
  });
}
