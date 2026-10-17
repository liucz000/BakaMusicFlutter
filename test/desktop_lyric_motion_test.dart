import 'dart:ffi';

import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('zero lift keeps word phases and timed masks without emphasis', () {
    final frame = NativeLyricFrame(
      [0, 1400000, 0, 0, 40, 20, 0, 40, 0],
      [-2000000, 200000, 0, 1400000, 2000000, 2000000],
    );
    addTearDown(frame.dispose);
    for (final micros in [-1, 0, 500000, 1400000, 2000000, 4000000]) {
      final position = Duration(microseconds: micros);
      frame.update(position, 1.4, 1);
      final masks = frame.masks.asTypedList(5).toList();
      final phases = [
        for (var word = 0; word < 3; word++) frame.motions[word * 3],
      ];
      for (final amplitude in [0.0, -0.0]) {
        for (final activity in [0.0, 1.0]) {
          frame.update(position, amplitude, activity);
          expect(frame.masks.asTypedList(5), masks);
          for (var word = 0; word < 3; word++) {
            expect(frame.motions[word * 3], phases[word]);
            expect(frame.motions[word * 3 + 1], 0);
            expect(frame.motions[word * 3 + 2], 1);
          }
        }
      }
    }
  });

  test('shared Rust lift overlaps short words as a continuous wave', () {
    final frame = NativeLyricFrame([], [0, 200000, 200000, 200000]);
    addTearDown(frame.dispose);
    List<double> at(int micros) {
      frame.update(Duration(microseconds: micros), 1, 1);
      return frame.motions.asTypedList(6).toList();
    }

    final before = at(199999);
    final boundary = at(200000);
    final after = at(200001);
    expect(before[1], closeTo(after[1], .00001));
    expect(boundary[4], closeTo(0, .00001));
    expect(after[4], closeTo(0, .00001));

    final wave = at(400000);
    // A short word keeps easing after its sung interval while the next rises.
    expect(wave[0], 0);
    expect(wave[3], 0);
    expect(wave[1], greaterThan(-1));
    expect(wave[1], lessThan(wave[4]));
    expect(wave[4], lessThan(0));
    expect(at(1200000)[1], -1);
    expect(at(1200000)[4], -1);
    expect(at(400000), wave); // Seeking replays the same envelope.

    frame.update(const Duration(milliseconds: 400), 0, 0);
    expect(frame.motions[1], 0);
    expect(frame.motions[4], 0);
  });
}
