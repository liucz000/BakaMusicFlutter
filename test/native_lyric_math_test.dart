import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:baka_music/data/lyric/lyric_line.dart';

void main() {
  test(
    'native timeline retains earliest overlapping main vocal and handles seeks',
    () {
      final timeline = NativeLyricTimeline();
      timeline.setLines([
        LyricLine(
          startTime: const Duration(seconds: 1),
          lineDuration: const Duration(seconds: 3),
          text: 'main',
        ),
        LyricLine(
          startTime: const Duration(seconds: 2),
          lineDuration: const Duration(seconds: 1),
          text: 'bg',
          isBG: true,
        ),
      ]);
      expect(timeline.at(const Duration(milliseconds: 2500)).active, {0, 1});
      expect(timeline.at(const Duration(milliseconds: 2500)).anchor, 0);
      expect(timeline.at(Duration.zero).anchor, -1);
      timeline.setLines([]);
      expect(timeline.at(Duration.zero).active, isEmpty);
      timeline.dispose();
      timeline.dispose();
    },
  );
  test('native anchors hold through gaps while active flags stay empty', () {
    final timeline = NativeLyricTimeline();
    addTearDown(timeline.dispose);
    timeline.setLines([
      LyricLine(
        startTime: const Duration(seconds: 1),
        lineDuration: const Duration(seconds: 2),
        text: 'first',
      ),
      LyricLine(
        startTime: const Duration(seconds: 4),
        lineDuration: const Duration(seconds: 2),
        text: 'second',
      ),
    ]);
    for (final (time, anchor, active) in [
      (0, -1, <int>{}),
      (1000, 0, {0}),
      (3000, 0, <int>{}),
      (3999, 0, <int>{}),
      (4000, 1, {1}),
      (6000, 1, <int>{}),
      (20000, 1, <int>{}),
      (3500, 0, <int>{}),
      (-500, -1, <int>{}),
    ]) {
      final frame = timeline.at(Duration(milliseconds: time));
      expect(frame.anchor, anchor, reason: 'anchor at $time ms');
      expect(frame.active, active, reason: 'active at $time ms');
    }
  });
  test('native motion is deterministic at timing boundaries', () {
    expect(NativeLyricMath.motion(-1, 1000, 0), closeTo(0, .00001));
    expect(NativeLyricMath.motion(1000, 1000, 0), closeTo(1, .00001));
    expect(NativeLyricMath.motion(500, 1000, 1), closeTo(1, .00001));
    expect(NativeLyricMath.motion(1100, 1000, 1), 0);
  });
  test('ruby survives the native wire contract', () {
    final line = LyricLine.fromAmll({
      'time': 1,
      'endTime': 2,
      'lrc': '空',
      'hasWordTimeline': true,
      'words': [
        {
          'text': '空',
          'startTime': 1,
          'endTime': 2,
          'ruby': [
            {'text': 'そら', 'startTime': 1, 'endTime': 2},
          ],
        },
      ],
    });
    expect(line.words!.single.ruby.single.text, 'そら');
  });
  test('word-timed romanization survives the native wire contract', () {
    final line = LyricLine.fromAmll({
      'time': 1,
      'endTime': 2,
      'lrc': '空',
      'romanization': 'sora',
      'hasRomanizationWordTimeline': true,
      'romanizationWords': [
        {'text': 'sora', 'startTime': 1, 'endTime': 2},
      ],
    });
    expect(line.romanizationWords.single.text, 'sora');
    expect(line.romanizationWords.single.duration, const Duration(seconds: 1));
  });
}
