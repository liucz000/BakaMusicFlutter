import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:baka_music/player/player_visualization_painter.dart';
import 'package:baka_music/player/player_visualization_settings.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Uint8List> _renderPalette(
  PlayerVisualizationStyle style,
  Color artwork,
) async {
  final recorder = ui.PictureRecorder();
  PlayerVisualizationPainter(
    levels: List.filled(112, .5),
    style: style,
    color: artwork,
    strings: List.filled(64, 260),
    particles: const [416, 260, 20, 1],
    peaks: List.filled(64, 100),
  ).paint(Canvas(recorder), const Size(832, 520));
  final picture = recorder.endRecording();
  final image = await picture.toImage(832, 520);
  final data = await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  );
  final pixels = Uint8List.fromList(data!.buffer.asUint8List());
  image.dispose();
  picture.dispose();
  return pixels;
}

Color _pixel(Uint8List pixels, int x, int y) {
  final offset = (y * 832 + x) * 4;
  return Color.fromARGB(
    pixels[offset + 3],
    pixels[offset],
    pixels[offset + 1],
    pixels[offset + 2],
  );
}

int _maximumAlpha(Uint8List pixels) {
  var maximum = 0;
  for (var i = 3; i < pixels.length; i += 4) {
    maximum = math.max(maximum, pixels[i]);
  }
  return maximum;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('spectrum paint stays near white with a subtle artwork tint', () async {
    for (final artwork in [const Color(0xffff5722), const Color(0xff2257ff)]) {
      final warm = artwork.r > artwork.b;
      for (final style in [
        PlayerVisualizationStyle.segmented,
        PlayerVisualizationStyle.flow,
        PlayerVisualizationStyle.mirrored,
        PlayerVisualizationStyle.particles,
        PlayerVisualizationStyle.strings,
        PlayerVisualizationStyle.bars,
        PlayerVisualizationStyle.ripple,
      ]) {
        final pixels = await _renderPalette(style, artwork);
        var painted = 0;
        var tinted = 0;
        for (var i = 0; i < pixels.length; i += 4) {
          if (pixels[i + 3] < 64) continue;
          painted++;
          final channels = [pixels[i], pixels[i + 1], pixels[i + 2]];
          final maximum = channels.reduce(math.max);
          final minimum = channels.reduce(math.min);
          expect(maximum, greaterThan(230), reason: style.name);
          expect(maximum - minimum, lessThan(20), reason: style.name);
          expect(
            warm ? pixels[i] >= pixels[i + 2] : pixels[i + 2] >= pixels[i],
            isTrue,
            reason: '${style.name} must retain the artwork hue',
          );
          if ((pixels[i] - pixels[i + 2]).abs() >= 2) tinted++;
        }
        expect(painted, greaterThan(0), reason: style.name);
        expect(tinted, greaterThan(0), reason: style.name);
      }
    }
  });

  test('segmented peaks share the body tint without full opacity', () async {
    for (final artwork in [const Color(0xffff5722), const Color(0xff2257ff)]) {
      final pixels = await _renderPalette(
        PlayerVisualizationStyle.segmented,
        artwork,
      );
      final body = _pixel(pixels, 6, 515);
      final peak = _pixel(pixels, 6, 105);
      expect(body.a, greaterThan(0));
      expect(peak.a, greaterThan(body.a));
      expect(peak.a, lessThan(.95));
      expect(peak.r, closeTo(body.r, .015));
      expect(peak.g, closeTo(body.g, .015));
      expect(peak.b, closeTo(body.b, .015));
      expect(peak.r > peak.b, artwork.r > artwork.b);
    }
  });

  test('cover uses the same soft white for warm and cool artwork', () async {
    final warm = await _renderPalette(
      PlayerVisualizationStyle.cover,
      const Color(0xffff5722),
    );
    final cool = await _renderPalette(
      PlayerVisualizationStyle.cover,
      const Color(0xff2257ff),
    );
    expect(warm, orderedEquals(cool));
    final pixels = [
      for (var i = 0; i < warm.length; i += 4)
        if (warm[i + 3] > 100)
          Color.fromARGB(warm[i + 3], warm[i], warm[i + 1], warm[i + 2]),
    ];
    expect(pixels, isNotEmpty);
    expect(pixels.every((color) => color.r > color.b && color.b > .9), isTrue);
  });

  test('flow and particles remain softer than the spectrum accents', () async {
    const artwork = Color(0xffff5722);
    final flow = _maximumAlpha(
      await _renderPalette(PlayerVisualizationStyle.flow, artwork),
    );
    final particles = _maximumAlpha(
      await _renderPalette(PlayerVisualizationStyle.particles, artwork),
    );
    final accents = _maximumAlpha(
      await _renderPalette(PlayerVisualizationStyle.segmented, artwork),
    );
    expect(flow, greaterThan(0));
    expect(flow, lessThan(particles));
    expect(particles, lessThan(accents));
    expect(accents, lessThan(245));
    for (final softer in [
      PlayerVisualizationStyle.flow,
      PlayerVisualizationStyle.particles,
    ]) {
      expect(
        PlayerVisualizationPainter.strengthFor(softer),
        lessThan(
          PlayerVisualizationPainter.strengthFor(PlayerVisualizationStyle.bars),
        ),
      );
    }
  });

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
