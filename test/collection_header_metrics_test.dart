import 'package:baka_music/features/collections/collection_header_metrics.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

class _CountingScaler extends TextScaler {
  final calls = <int>[0];
  @override
  double scale(double fontSize) {
    calls[0]++;
    return fontSize * 1.4;
  }

  @override
  double get textScaleFactor => 1.4;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rebuilds reuse measurements without retaining paragraphs', () {
    final cache = CollectionHeaderMetrics();
    final scaler = _CountingScaler();
    double measure() => cache.height(
      text: 'A long collection title 收藏歌单',
      style: const TextStyle(fontSize: 24, height: 1.2),
      direction: TextDirection.ltr,
      scaler: scaler,
      maxLines: 2,
      width: 300,
    );
    final first = measure();
    expect(scaler.calls.single, greaterThan(0));
    scaler.calls[0] = 0;
    for (var i = 0; i < 100; i++) {
      expect(measure(), first);
    }
    expect(scaler.calls.single, 0);
    expect(cache.cachedMeasurements, 1);
    cache.clear();
    expect(cache.cachedMeasurements, 0);
    expect(measure(), first);
    expect(scaler.calls.single, greaterThan(0));
  });

  test('all layout inputs match uncached measurement and stay bounded', () {
    final cache = CollectionHeaderMetrics();
    for (final width in [160.0, 500.0]) {
      for (final scale in [1.0, 2.0]) {
        for (final direction in TextDirection.values) {
          for (final size in [13.0, 24.0]) {
            for (final lines in [1, 2]) {
              for (final text in ['标题 title العربية ' * 8, 'changed', '']) {
                final style = TextStyle(fontSize: size, height: 1.2);
                final scaler = TextScaler.linear(scale);
                final expected = TextPainter(
                  text: TextSpan(text: text, style: style),
                  textDirection: direction,
                  textScaler: scaler,
                  maxLines: lines,
                  ellipsis: '…',
                )..layout(maxWidth: width);
                try {
                  expect(
                    cache.height(
                      text: text,
                      style: style,
                      direction: direction,
                      scaler: scaler,
                      maxLines: lines,
                      width: width,
                    ),
                    expected.height,
                  );
                } finally {
                  expected.dispose();
                }
                expect(cache.cachedMeasurements, lessThanOrEqualTo(8));
              }
            }
          }
        }
      }
    }
  });
}
