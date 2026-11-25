import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

List<LyricLine> _lines(int count) => [
  for (var i = 0; i < count; i++)
    LyricLine(
      text: 'line $i',
      startTime: Duration(seconds: i * 4),
      lineDuration: const Duration(seconds: 3),
    ),
];

void main() {
  test(
    'equal flags reuse immutable sets; seeks and documents refresh them',
    () {
      final timeline = NativeLyricFollowTimeline()..setLines(_lines(3));
      addTearDown(timeline.dispose);
      final first = timeline.at(Duration.zero);
      final next = timeline.at(const Duration(milliseconds: 100));
      expect(identical(first.active, next.active), isTrue);
      expect(identical(first.hot, next.hot), isTrue);
      expect(() => next.active.clear(), throwsUnsupportedError);
      expect(() => next.hot.add(99), throwsUnsupportedError);
      final ended = timeline.at(const Duration(seconds: 3));
      expect(ended.hot, isEmpty);
      expect(first.hot, {0});
      final seek = timeline.at(const Duration(seconds: 4), seeking: true);
      expect(seek.active, {1});
      expect(seek.hot, {1});
      expect(first.active, {0});
      expect(timeline.at(Duration.zero, seeking: true).active, {0});
      timeline.setLines(_lines(1));
      expect(timeline.at(Duration.zero).active, {0});
      timeline.setLines([]);
      expect(timeline.at(Duration.zero).active, isEmpty);
      timeline.setLines(_lines(3));
      expect(timeline.at(const Duration(seconds: 8), seeking: true).active, {
        2,
      });
    },
  );

  test('follow host measurement', () {
    for (final count in [200, 2000, 20000]) {
      final timeline = NativeLyricFollowTimeline()..setLines(_lines(count));
      addTearDown(timeline.dispose);
      final samples = <int>[];
      for (var round = 0; round < 10; round++) {
        timeline.at(Duration.zero, seeking: true);
        final watch = Stopwatch()..start();
        for (var frame = 1; frame <= 120; frame++) {
          final value = timeline.at(Duration(microseconds: frame * 8333));
          if (!value.active.contains(0)) fail('missing active line');
        }
        watch.stop();
        if (round >= 3) samples.add(watch.elapsedMicroseconds);
      }
      samples.sort();
      // ignore: avoid_print
      print('follow $count lines, 120 frames: ${samples[3]} us');
    }
  }, skip: !const bool.fromEnvironment('BAKA_FOLLOW_BENCHMARK'));
}
