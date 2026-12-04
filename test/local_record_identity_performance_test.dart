import 'package:baka_music/features/local_music/local_record_shelf.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// Freeze the original didUpdateWidget comparison as the reference.
bool _reference(List<LocalRecord> a, List<LocalRecord> b) => listEquals(
  a.map((record) => record.identity).toList(),
  b.map((record) => record.identity).toList(),
);

List<LocalRecord> _records(List<Object> ids) => [
  for (final id in ids)
    LocalRecord(
      identity: id,
      title: '$id',
      subtitle: '',
      artwork: (_) => const SizedBox(),
      onOpen: () {},
    ),
];

void main() {
  test(
    'identity order agrees with original comparison across replacements',
    () {
      final sequences = <List<Object>>[
        [],
        [1],
        ['1'],
        [1, 1],
        [1, 2],
        [2, 1],
        [('source', 'album'), ('source', 'other')],
        [('source', 'album'), ('source', 'other')],
      ];
      for (final a in sequences) {
        for (final b in sequences) {
          final left = _records(a), right = _records(b);
          expect(
            localRecordIdentitiesEqual(left, right),
            _reference(left, right),
          );
        }
      }
    },
  );

  test('manual benchmark of the actual 24 album shelf limit', () {
    final a = _records(List.generate(24, (i) => ('source', 'album-$i')));
    final b = _records(List.generate(24, (i) => ('source', 'album-$i')));
    final samples = [<int>[], <int>[]];
    final comparisons = [_reference, localRecordIdentitiesEqual];
    const rounds = 100000;
    int run(int mode) {
      var equal = 0;
      for (var i = 0; i < rounds; i++) {
        if (comparisons[mode](a, b)) equal++;
      }
      return equal;
    }

    for (var mode = 0; mode < 2; mode++) {
      expect(run(mode), rounds);
    }
    for (var sample = 0; sample < 7; sample++) {
      for (final mode in [sample % 2, (sample + 1) % 2]) {
        final clock = Stopwatch()..start();
        final equal = run(mode);
        clock.stop();
        expect(equal, rounds);
        samples[mode].add(clock.elapsedMicroseconds);
      }
    }
    for (final sample in samples) {
      sample.sort();
    }
    debugPrint(
      '24 albums x $rounds comparisons: median original=${samples[0][3]}us, '
      'indexed=${samples[1][3]}us; host comparison only',
    );
  }, skip: !const bool.fromEnvironment('BAKA_RECORD_IDENTITY_BENCHMARK'));
}
