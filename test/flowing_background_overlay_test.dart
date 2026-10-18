import 'package:baka_music/player/flowing_background.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void _referenceOverlay(
  img.Image source,
  int red,
  int green,
  int blue,
  int opacity,
) {
  final alpha = opacity / 255.0;
  for (final pixel in source) {
    source.setPixelRgba(
      pixel.x,
      pixel.y,
      (pixel.r * (1 - alpha) + red * alpha).round(),
      (pixel.g * (1 - alpha) + green * alpha).round(),
      (pixel.b * (1 - alpha) + blue * alpha).round(),
      255,
    );
  }
}

img.Image _source(
  int width,
  int height, {
  int channels = 3,
  img.Format format = img.Format.uint8,
  bool palette = false,
}) {
  final source = img.Image(
    width: width,
    height: height,
    numChannels: channels,
    format: format,
    withPalette: palette,
  );
  if (palette) {
    for (var index = 0; index < 256; index++) {
      source.palette!.setRgba(index, index, 255 - index, index ~/ 2, index);
    }
  }
  for (final pixel in source) {
    if (palette) {
      source.setPixelIndex(pixel.x, pixel.y, (pixel.x + pixel.y * 17) % 256);
    } else {
      final scale = format == img.Format.uint16 ? 257 : 1;
      final fractional = format == img.Format.float32 ? 0.375 : 0;
      source.setPixelRgba(
        pixel.x,
        pixel.y,
        ((pixel.x + pixel.y * 17) % 256) * scale + fractional,
        ((255 - pixel.x + pixel.y * 37) % 256) * scale + fractional,
        ((pixel.x * 71 + pixel.y * 7) % 256) * scale + fractional,
        (pixel.x * 19 + pixel.y * 31) % 256,
      );
    }
  }
  return source;
}

void _expectEquivalent(img.Image source, (int, int, int) color, int opacity) {
  final expected = img.Image.from(source);
  final actual = img.Image.from(source);
  _referenceOverlay(expected, color.$1, color.$2, color.$3, opacity);
  debugApplyFlowingOverlay(actual, color.$1, color.$2, color.$3, opacity);
  expect(actual.getBytes(), orderedEquals(expected.getBytes()));
  expect(actual.width, expected.width);
  expect(actual.height, expected.height);
  expect(actual.numChannels, expected.numChannels);
  expect(actual.format, expected.format);
  if (actual.hasPalette) {
    expect(actual.palette!.toUint8List(), expected.palette!.toUint8List());
  }
}

void main() {
  for (final channels in [1, 2, 3, 4]) {
    for (final color in [(0, 0, 0), (255, 255, 255), (17, 129, 237)]) {
      test('overlay matches every uint8 channel: $channels $color', () {
        for (var opacity = 0; opacity < 256; opacity++) {
          _expectEquivalent(
            _source(256, 2, channels: channels),
            color,
            opacity,
          );
        }
      });
    }
  }

  for (final dimensions in [(1, 1), (1, 31), (37, 1), (11, 17), (600, 600)]) {
    test('production overlays preserve all pixels at $dimensions', () {
      final source = _source(dimensions.$1, dimensions.$2);
      _expectEquivalent(source, (0, 0, 0), 79);
      _expectEquivalent(source, (255, 255, 255), 79);
    });
  }

  for (final format in [img.Format.uint16, img.Format.float32]) {
    test('non-uint8 overlay preserves existing rounding for $format', () {
      for (final channels in [1, 2, 3, 4]) {
        for (final opacity in [0, 79, 128, 255]) {
          _expectEquivalent(
            _source(17, 11, channels: channels, format: format),
            (17, 129, 237),
            opacity,
          );
        }
      }
    });
  }

  test('palette image preserves its existing indexed write behavior', () {
    for (final opacity in [0, 79, 128, 255]) {
      _expectEquivalent(_source(256, 2, palette: true), (
        17,
        129,
        237,
      ), opacity);
    }
  });

  test('overlay host measurement', () {
    for (final value in [0, 255]) {
      final source = _source(600, 600);
      void legacy(img.Image image) =>
          _referenceOverlay(image, value, value, value, 79);
      void production(img.Image image) =>
          debugApplyFlowingOverlay(image, value, value, value, 79);
      void run(void Function(img.Image) operation) {
        for (var iteration = 0; iteration < 5; iteration++) {
          operation(source);
        }
      }

      for (var warmup = 0; warmup < 3; warmup++) {
        run(legacy);
        run(production);
      }
      final before = <int>[];
      final after = <int>[];
      void measure(void Function(img.Image) operation, List<int> samples) {
        final watch = Stopwatch()..start();
        run(operation);
        watch.stop();
        samples.add(watch.elapsedMicroseconds);
      }

      for (var sample = 0; sample < 7; sample++) {
        if (sample.isEven) {
          measure(legacy, before);
          measure(production, after);
        } else {
          measure(production, after);
          measure(legacy, before);
        }
      }
      before.sort();
      after.sort();
      debugPrint(
        'overlay 600x600 color=$value, 5 passes: '
        'reference ${before[3]} us, production ${after[3]} us (median of 7)',
      );
    }
  }, skip: !const bool.fromEnvironment('BAKA_FLOWING_OVERLAY_BENCHMARK'));
}
