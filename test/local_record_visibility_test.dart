import 'dart:math';

import 'package:baka_music/features/local_music/local_record_shelf.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _original(int count, double page) => [
  for (var i = 0; i < count; i++)
    if ((i - page).abs() <= 2.5) i,
]..sort((a, b) => (b - page).abs().compareTo((a - page).abs()));

void main() {
  test('bounded sleeve lookup preserves visibility and exact paint order', () {
    final random = Random(1947);
    for (final count in [0, 1, 2, 5, 200, 50000]) {
      for (final page in [
        -3.0,
        -0.5,
        0.0,
        0.5,
        1.0,
        2.5,
        3.0,
        count - 1.0,
        count + 2.5,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        for (var i = 0; i < 100; i++) random.nextDouble() * (count + 6) - 3,
      ]) {
        final actual = localRecordVisibleIndices(count, page);
        expect(actual, _original(count, page), reason: '$count / $page');
        expect(actual.length, lessThanOrEqualTo(6));
      }
    }
  });

  test('sleeve lookup host measurement', () {
    for (final count in [200, 2000, 50000]) {
      final before = <int>[];
      final after = <int>[];
      int measure(List<int> Function(int, double) lookup) {
        var total = 0;
        final watch = Stopwatch()..start();
        for (var frame = 0; frame < 120; frame++) {
          total += lookup(count, count / 2 + frame / 120).length;
        }
        watch.stop();
        expect(total, greaterThan(0));
        return watch.elapsedMicroseconds;
      }

      for (var round = 0; round < 10; round++) {
        late int a, b;
        if (round.isEven) {
          a = measure(_original);
          b = measure(localRecordVisibleIndices);
        } else {
          b = measure(localRecordVisibleIndices);
          a = measure(_original);
        }
        if (round >= 3) {
          before.add(a);
          after.add(b);
        }
      }
      before.sort();
      after.sort();
      // ignore: avoid_print
      print('sleeves $count, 120 frames: ${before[3]} -> ${after[3]} us');
    }
  }, skip: !const bool.fromEnvironment('BAKA_SHELF_BENCHMARK'));
}
