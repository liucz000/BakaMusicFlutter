import 'dart:math' as math;

import 'package:baka_music/lyric/lyric_viewport.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _ReferenceMetrics extends LyricViewportMetrics {
  _ReferenceMetrics({super.estimatedLineHeight});

  @override
  double centerBeforePadding(int index) {
    if (lineCount == 0) return 0;
    final safeIndex = index.clamp(0, lineCount - 1);
    var result = 0.0;
    for (var row = 0; row < safeIndex; row++) {
      result += heightAt(row);
    }
    return result + heightAt(safeIndex) / 2;
  }
}

class _CountingMetrics extends LyricViewportMetrics {
  int heightReads = 0;

  @override
  double heightAt(int index) {
    heightReads++;
    return super.heightAt(index);
  }
}

void _expectGeometry(
  LyricViewportMetrics actual,
  LyricViewportMetrics expected,
) {
  expect(actual.lineCount, expected.lineCount);
  for (final index in [-3, 0, 1, 31, 99, 199, 900]) {
    expect(
      actual.centerBeforePadding(index),
      expected.centerBeforePadding(index),
    );
    for (final viewport in [0.0, 260.0, 650.5]) {
      final top = actual.topPaddingFor(viewport);
      expect(top, expected.topPaddingFor(viewport));
      expect(
        actual.bottomPaddingFor(viewport),
        expected.bottomPaddingFor(viewport),
      );
      expect(
        actual.offsetFor(
          index: index,
          viewportHeight: viewport,
          topPadding: top,
        ),
        expected.offsetFor(
          index: index,
          viewportHeight: viewport,
          topPadding: top,
        ),
      );
      for (final fraction in [0.0, .3, 1.0]) {
        final anchor = LyricViewportAnchor(index, fraction);
        expect(
          actual.offsetForAnchor(
            anchor: anchor,
            viewportHeight: viewport,
            topPadding: top,
          ),
          expected.offsetForAnchor(
            anchor: anchor,
            viewportHeight: viewport,
            topPadding: top,
          ),
        );
      }
    }
  }
}

void main() {
  test('forward traversal extends each prefix only once', () {
    final metrics = _CountingMetrics()..reset(20000);
    for (var row = 0; row < metrics.lineCount; row++) {
      metrics.centerBeforePadding(row);
    }
    expect(metrics.heightReads, metrics.lineCount * 2 - 1);
  });

  test('interlude resizing and invalid input cannot leave cached space', () {
    final actual = LyricViewportMetrics()..reset(200);
    final expected = _ReferenceMetrics()..reset(200);
    _expectGeometry(actual, expected);
    for (final (row, height) in [
      (99, 72.3),
      (99, 93.7),
      (199, 85.5),
      (199, 0.0),
      (31, 72.3),
      (31, double.nan),
      (0, 72.3),
      (0, double.infinity),
      (99, 72.3),
      (99, -1.0),
    ]) {
      expect(
        actual.setInterludeSpace(row, height, shiftPrevious: false),
        expected.setInterludeSpace(row, height, shiftPrevious: false),
      );
      _expectGeometry(actual, expected);
    }
  });

  test(
    'repeated targets reuse prefixes and only recompute a changed suffix',
    () {
      final metrics = _CountingMetrics()..reset(20000);
      metrics.centerBeforePadding(19000);
      expect(metrics.heightReads, 19001);
      metrics.heightReads = 0;
      for (var query = 0; query < 240; query++) {
        metrics.centerBeforePadding(19000 - query % 32);
      }
      expect(metrics.heightReads, 240);
      metrics.recordHeight(18000, 80);
      metrics.heightReads = 0;
      metrics.centerBeforePadding(19000);
      expect(metrics.heightReads, 1001);
      metrics.recordHeight(19000, 80);
      metrics.heightReads = 0;
      metrics.centerBeforePadding(19000);
      expect(metrics.heightReads, 1);
      metrics.setInterludeSpace(18500, 72, shiftPrevious: false);
      metrics.heightReads = 0;
      metrics.centerBeforePadding(19000);
      expect(metrics.heightReads, 501);
      metrics.setInterludeSpace(18500, 72, shiftPrevious: true);
      metrics.heightReads = 0;
      metrics.centerBeforePadding(19000);
      expect(metrics.heightReads, 1);
      metrics.setInterludeSpace(-1, 0, shiftPrevious: false);
      metrics.heightReads = 0;
      metrics.centerBeforePadding(19000);
      expect(metrics.heightReads, 501);
      metrics.invalidate();
      metrics.heightReads = 0;
      metrics.centerBeforePadding(19000);
      expect(metrics.heightReads, 19001);
    },
  );

  test(
    'prefix geometry preserves original accumulation and interlude layout',
    () {
      final actual = LyricViewportMetrics(estimatedLineHeight: 63.7)
        ..reset(200);
      final expected = _ReferenceMetrics(estimatedLineHeight: 63.7)..reset(200);
      for (var row = 0; row < 200; row++) {
        final height = 37.1 + row * .17;
        actual.recordHeight(row, height);
        expected.recordHeight(row, height);
      }
      _expectGeometry(actual, expected);
      for (final index in [99, 0, 199, 31, -1, 250]) {
        for (final shift in [false, true]) {
          actual.setInterludeSpace(index, 72.3, shiftPrevious: shift);
          expected.setInterludeSpace(index, 72.3, shiftPrevious: shift);
          _expectGeometry(actual, expected);
        }
      }
    },
  );

  test('measurement changes invalidate exactly the affected geometry', () {
    final actual = LyricViewportMetrics()..reset(200);
    final expected = _ReferenceMetrics()..reset(200);
    _expectGeometry(actual, expected);
    for (final row in [199, 99, 31, 0, 99]) {
      actual.recordHeight(row, 87.6 + row);
      expected.recordHeight(row, 87.6 + row);
      _expectGeometry(actual, expected);
      expect(actual.recordHeight(row, 87.7 + row), isFalse);
      expect(expected.recordHeight(row, 87.7 + row), isFalse);
      _expectGeometry(actual, expected);
    }
    actual.updateLayoutSignature('390@1');
    expected.updateLayoutSignature('390@1');
    _expectGeometry(actual, expected);
    actual.recordHeight(0, 120.3);
    expected.recordHeight(0, 120.3);
    _expectGeometry(actual, expected);
    actual.updateLayoutSignature('844@1.6');
    expected.updateLayoutSignature('844@1.6');
    _expectGeometry(actual, expected);
    for (final count in [0, 1, 300, 2]) {
      actual.reset(count);
      expected.reset(count);
      _expectGeometry(actual, expected);
    }
  });

  test('mixed updates never reuse stale measured or interlude prefixes', () {
    final random = math.Random(219);
    final actual = LyricViewportMetrics()..reset(200);
    final expected = _ReferenceMetrics()..reset(200);
    for (var step = 0; step < 150; step++) {
      switch (random.nextInt(4)) {
        case 0:
          final row = random.nextInt(200);
          final height = 20 + random.nextDouble() * 180;
          actual.recordHeight(row, height);
          expected.recordHeight(row, height);
        case 1:
          final row = random.nextInt(202) - 1;
          final height = random.nextDouble() * 100;
          final shift = random.nextBool();
          actual.setInterludeSpace(row, height, shiftPrevious: shift);
          expected.setInterludeSpace(row, height, shiftPrevious: shift);
        case 2:
          actual.invalidate();
          expected.invalidate();
        case 3:
          final row = random.nextInt(200);
          actual.centerBeforePadding(row);
          expected.centerBeforePadding(row);
      }
      _expectGeometry(actual, expected);
    }
  });

  test('viewport prefix host measurement', () {
    for (final count in [200, 2000, 10000]) {
      final actual = LyricViewportMetrics()..reset(count);
      final expected = _ReferenceMetrics()..reset(count);
      for (var row = 0; row < count; row++) {
        final height = 40.1 + (row % 17) * .3;
        actual.recordHeight(row, height);
        expected.recordHeight(row, height);
      }
      double run(LyricViewportMetrics metrics) {
        var sum = 0.0;
        for (var query = 0; query < 240; query++) {
          sum += metrics.centerBeforePadding(count - 1 - query % 32);
        }
        return sum;
      }

      for (var warmup = 0; warmup < 3; warmup++) {
        expect(run(actual), run(expected));
      }
      final before = <int>[];
      final after = <int>[];
      final referenceResult = run(expected);
      void measure(LyricViewportMetrics metrics, List<int> samples) {
        final watch = Stopwatch()..start();
        final result = run(metrics);
        watch.stop();
        samples.add(watch.elapsedMicroseconds);
        expect(result, referenceResult);
      }

      for (var sample = 0; sample < 7; sample++) {
        if (sample.isEven) {
          measure(expected, before);
          measure(actual, after);
        } else {
          measure(actual, after);
          measure(expected, before);
        }
      }
      before.sort();
      after.sort();
      debugPrint(
        'lyric viewport $count rows, 240 queries: '
        'reference ${before[3]} us, production ${after[3]} us (median of 7)',
      );
    }
  }, skip: !const bool.fromEnvironment('BAKA_LYRIC_PREFIX_BENCHMARK'));
}
