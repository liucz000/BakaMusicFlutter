import 'package:baka_music/player/flowing_background.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

class _ObservedImage extends img.Image {
  _ObservedImage() : super(width: 150, height: 150);

  int allocatingReads = 0;
  int reusedReads = 0;

  @override
  img.Pixel getPixel(int column, int row, [img.Pixel? pixel]) {
    if (pixel == null) {
      allocatingReads++;
    } else {
      reusedReads++;
    }
    return super.getPixel(column, row, pixel);
  }
}

img.Image _referenceBlur(img.Image source, int radius) {
  final width = source.width, height = source.height;
  final temporary = img.Image(width: width, height: height);
  final output = img.Image(width: width, height: height);
  for (var row = 0; row < height; row++) {
    var red = 0, green = 0, blue = 0, alpha = 0, count = 0;
    for (var column = -radius; column <= radius; column++) {
      final pixel = source.getPixel(column.clamp(0, width - 1), row);
      red += pixel.r.toInt();
      green += pixel.g.toInt();
      blue += pixel.b.toInt();
      alpha += pixel.a.toInt();
      count++;
    }
    for (var column = 0; column < width; column++) {
      temporary.setPixelRgba(
        column,
        row,
        (red / count).round(),
        (green / count).round(),
        (blue / count).round(),
        (alpha / count).round(),
      );
      final outgoing = source.getPixel(
        (column - radius).clamp(0, width - 1),
        row,
      );
      final incoming = source.getPixel(
        (column + radius + 1).clamp(0, width - 1),
        row,
      );
      red += incoming.r.toInt() - outgoing.r.toInt();
      green += incoming.g.toInt() - outgoing.g.toInt();
      blue += incoming.b.toInt() - outgoing.b.toInt();
      alpha += incoming.a.toInt() - outgoing.a.toInt();
    }
  }
  for (var column = 0; column < width; column++) {
    var red = 0, green = 0, blue = 0, alpha = 0, count = 0;
    for (var row = -radius; row <= radius; row++) {
      final pixel = temporary.getPixel(column, row.clamp(0, height - 1));
      red += pixel.r.toInt();
      green += pixel.g.toInt();
      blue += pixel.b.toInt();
      alpha += pixel.a.toInt();
      count++;
    }
    for (var row = 0; row < height; row++) {
      output.setPixelRgba(
        column,
        row,
        (red / count).round(),
        (green / count).round(),
        (blue / count).round(),
        (alpha / count).round(),
      );
      final outgoing = temporary.getPixel(
        column,
        (row - radius).clamp(0, height - 1),
      );
      final incoming = temporary.getPixel(
        column,
        (row + radius + 1).clamp(0, height - 1),
      );
      red += incoming.r.toInt() - outgoing.r.toInt();
      green += incoming.g.toInt() - outgoing.g.toInt();
      blue += incoming.b.toInt() - outgoing.b.toInt();
      alpha += incoming.a.toInt() - outgoing.a.toInt();
    }
  }
  return output;
}

img.Image _source(int width, int height, int channels) {
  final source = img.Image(width: width, height: height, numChannels: channels);
  for (final pixel in source) {
    source.setPixelRgba(
      pixel.x,
      pixel.y,
      (pixel.x * 37 + pixel.y * 17) % 256,
      (pixel.x * 13 + pixel.y * 53) % 256,
      (pixel.x * 71 + pixel.y * 7) % 256,
      (pixel.x * 19 + pixel.y * 31) % 256,
    );
  }
  return source;
}

void main() {
  for (final channels in [1, 2, 3, 4]) {
    for (final dimensions in [(1, 1), (1, 7), (7, 1), (11, 17), (150, 150)]) {
      for (final radius in [0, 1, 24, 30]) {
        test(
          'blur preserves pixels: channels=$channels $dimensions radius=$radius',
          () {
            final source = _source(dimensions.$1, dimensions.$2, channels);
            final before = source.getBytes().toList();
            final expected = _referenceBlur(source, radius);
            final actual = debugFlowingBoxBlurOnce(source, radius);
            expect(actual.width, expected.width);
            expect(actual.height, expected.height);
            expect(actual.numChannels, expected.numChannels);
            expect(actual.getBytes(), orderedEquals(expected.getBytes()));
            expect(source.getBytes(), orderedEquals(before));
          },
        );
      }
    }
  }

  test('blur reuses separate outgoing and incoming source views', () {
    final source = _ObservedImage();
    debugFlowingBoxBlurOnce(source, 30);
    expect(source.allocatingReads, 2);
    expect(source.reusedReads, 150 * (61 + 2 * 150) - 2);
  });

  test('three successive passes preserve the original rounding', () {
    for (final radius in [24, 30]) {
      var expected = _source(11, 17, 4);
      var actual = img.Image.from(expected);
      for (var pass = 0; pass < 3; pass++) {
        expected = _referenceBlur(expected, radius);
        actual = debugFlowingBoxBlurOnce(actual, radius);
        expect(actual.getBytes(), orderedEquals(expected.getBytes()));
      }
    }
  });

  const measure = bool.fromEnvironment('BAKA_FLOWING_BLUR_BENCHMARK');
  test('blur host timing comparison', () {
    final source = _source(150, 150, 3);
    final timings = <String, List<int>>{'reference': [], 'production': []};
    var checksum = 0;
    for (var round = 0; round < 10; round++) {
      final planners = [
        ('reference', _referenceBlur),
        ('production', debugFlowingBoxBlurOnce),
      ];
      for (final (label, planner)
          in round.isEven ? planners : planners.reversed) {
        final stopwatch = Stopwatch()..start();
        for (var iteration = 0; iteration < 10; iteration++) {
          checksum += planner(source, 30).getPixel(75, 75).r.toInt();
        }
        stopwatch.stop();
        if (round >= 3) timings[label]!.add(stopwatch.elapsedMicroseconds);
      }
    }
    for (final entry in timings.entries) {
      entry.value.sort();
      debugPrint(
        'blur 150x150 r=30 runs=10 ${entry.key}: medianUs=${entry.value[3]} checksum=$checksum',
      );
    }
  }, skip: !measure);
}
