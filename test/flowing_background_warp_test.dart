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

img.Image _referenceWarp(img.Image source, int width, int height) {
  const horizontal = [-0.2351, 0.2135, 0.9221, 0.9221, 1.3027, 1.2351];
  const vertical = [-0.0967, 0.1851, 0.4, 0.6, 1.0, 1.0];
  final output = img.Image(width: width, height: height);
  final sourceWidth = source.width.toDouble();
  final sourceHeight = source.height.toDouble();
  double distort(double position, List<double> controlPoints) {
    final grid = position * 5;
    final first = grid.floor().clamp(0, 5);
    final second = (first + 1).clamp(0, 5);
    final fraction = grid - first;
    final start = controlPoints[first];
    final end = controlPoints[second];
    return position + (start + (end - start) * fraction - position) * 1.5;
  }

  for (var row = 0; row < height; row++) {
    final verticalPosition = row / height;
    for (var column = 0; column < width; column++) {
      final horizontalPosition = column / width;
      final sourceColumn =
          (distort(horizontalPosition, horizontal).clamp(0.0, 1.0) *
          (sourceWidth - 1));
      final sourceRow =
          (distort(verticalPosition, vertical).clamp(0.0, 1.0) *
          (sourceHeight - 1));
      final firstColumn = sourceColumn.floor();
      final firstRow = sourceRow.floor();
      final secondColumn = (firstColumn + 1).clamp(0, source.width - 1);
      final secondRow = (firstRow + 1).clamp(0, source.height - 1);
      final horizontalBlend = sourceColumn - firstColumn;
      final verticalBlend = sourceRow - firstRow;
      final topLeft = source.getPixel(firstColumn, firstRow);
      final topRight = source.getPixel(secondColumn, firstRow);
      final bottomLeft = source.getPixel(firstColumn, secondRow);
      final bottomRight = source.getPixel(secondColumn, secondRow);
      num channel(int index) {
        final top =
            topLeft[index] +
            (topRight[index] - topLeft[index]) * horizontalBlend;
        final bottom =
            bottomLeft[index] +
            (bottomRight[index] - bottomLeft[index]) * horizontalBlend;
        return (top + (bottom - top) * verticalBlend).round();
      }

      output.setPixelRgb(column, row, channel(0), channel(1), channel(2));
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
  for (final channels in [3, 4]) {
    for (final dimensions in [
      (1, 1, 1, 1),
      (1, 7, 19, 31),
      (7, 1, 31, 19),
      (11, 17, 7, 23),
      (17, 11, 23, 7),
      (7, 13, 150, 150),
      (150, 150, 600, 600),
      (5, 9, 1, 41),
      (9, 5, 41, 1),
    ]) {
      test(
        'warp matches bilinear sampling: channels=$channels $dimensions',
        () {
          final (sourceWidth, sourceHeight, width, height) = dimensions;
          final source = _source(sourceWidth, sourceHeight, channels);
          final before = source.getBytes().toList();
          final expected = _referenceWarp(source, width, height);
          final actual = debugSampleFlowingWarpToSize(source, width, height);
          expect(actual.width, expected.width);
          expect(actual.height, expected.height);
          expect(actual.numChannels, expected.numChannels);
          expect(actual.getBytes(), orderedEquals(expected.getBytes()));
          expect(source.getBytes(), orderedEquals(before));
        },
      );
    }
  }

  test('warp reuses four source pixel views across the whole output', () {
    final source = _ObservedImage();
    debugSampleFlowingWarpToSize(source, 600, 600);
    expect(source.allocatingReads, 4);
    expect(source.reusedReads, 600 * 600 * 4);
  });

  test('warp enlarges a gradient without nearest-neighbor stripes', () {
    final source = img.Image(width: 2, height: 2);
    source.setPixelRgb(0, 0, 0, 0, 64);
    source.setPixelRgb(1, 0, 255, 0, 64);
    source.setPixelRgb(0, 1, 0, 255, 64);
    source.setPixelRgb(1, 1, 255, 255, 64);
    final output = debugSampleFlowingWarpToSize(source, 600, 600);
    final horizontal = [
      for (var column = 0; column < output.width; column++)
        output.getPixel(column, 300).r.toInt(),
    ];
    final vertical = [
      for (var row = 0; row < output.height; row++)
        output.getPixel(300, row).g.toInt(),
    ];
    for (final samples in [horizontal, vertical]) {
      expect(samples.toSet().length, greaterThan(100));
      for (var index = 1; index < samples.length; index++) {
        expect(
          (samples[index] - samples[index - 1]).abs(),
          lessThanOrEqualTo(3),
        );
      }
    }
    expect(output.every((pixel) => pixel.b == 64), isTrue);
  });

  const measure = bool.fromEnvironment('BAKA_FLOWING_BENCHMARK');
  test('warp host timing comparison', () {
    final source = _source(150, 150, 3);
    for (final size in [150, 600]) {
      final timings = <String, List<int>>{'reference': [], 'production': []};
      var checksum = 0;
      for (var round = 0; round < 10; round++) {
        final planners = [
          ('reference', _referenceWarp),
          ('production', debugSampleFlowingWarpToSize),
        ];
        for (final (label, planner)
            in round.isEven ? planners : planners.reversed) {
          final stopwatch = Stopwatch()..start();
          final output = planner(source, size, size);
          stopwatch.stop();
          checksum += output.getPixel(size ~/ 2, size ~/ 2).r.toInt();
          if (round >= 3) timings[label]!.add(stopwatch.elapsedMicroseconds);
        }
      }
      for (final entry in timings.entries) {
        entry.value.sort();
        debugPrint(
          'warp ${size}x$size ${entry.key}: '
          'medianUs=${entry.value[entry.value.length ~/ 2]} checksum=$checksum',
        );
      }
    }
  }, skip: !measure);
}
