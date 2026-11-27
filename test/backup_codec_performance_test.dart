import 'dart:async';

import 'package:baka_music/data/backup/backup_v3.dart';
import 'package:flutter_test/flutter_test.dart';

// Explicit host measurement, with no hardware-dependent pass threshold.
const _benchmark = bool.fromEnvironment('BAKA_BACKUP_BENCHMARK');

Future<T> _measure<T>(String label, FutureOr<T> Function() operation) async {
  final watch = Stopwatch()..start();
  var previous = 0, maxGap = 0, ticks = 0;
  void sample() {
    final now = watch.elapsedMicroseconds;
    final gap = now - previous;
    if (gap > maxGap) maxGap = gap;
    previous = now;
    ticks++;
  }

  final timer = Timer.periodic(
    const Duration(milliseconds: 1),
    (_) => sample(),
  );
  try {
    return await operation();
  } finally {
    sample();
    timer.cancel();
    // ignore: avoid_print
    print(
      '$label: elapsedUs=${watch.elapsedMicroseconds}, '
      'maxEventGapUs=$maxGap, samples=$ticks',
    );
  }
}

void main() {
  for (final count in [6000, 50000]) {
    test(
      'backup codec $count tracks sync versus worker',
      () async {
        final sheets = <Map<String, dynamic>>[
          {
            'ownerId': 'baka',
            'id': 'fixture',
            'title': 'Large backup',
            'musicList': [
              for (var i = 0; i < count; i++)
                {
                  'providerId': 'fixture',
                  'kind': 'music',
                  'id': i.isEven ? i : '$i',
                  'title': 'Song $i',
                  'opaque': {'fields': List.generate(16, (j) => 'field-$i-$j')},
                },
            ],
          },
        ];
        createBackupPayload([], createdAt: 123);
        await createBackupPayloadAsync([], createdAt: 123);
        final reference = await _measure(
          '$count sync create',
          () => createBackupPayload(sheets, createdAt: 123),
        );
        final actual = await _measure(
          '$count worker create',
          () => createBackupPayloadAsync(sheets, createdAt: 123),
        );
        expect(actual, reference);
        final expected = await _measure(
          '$count sync parse',
          () => parseBackupPayload(reference),
        );
        final parsed = await _measure(
          '$count worker parse',
          () => parseBackupPayloadAsync(reference),
        );
        expect(parsed.musicSheets, expected.musicSheets);
      },
      skip: !_benchmark,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
