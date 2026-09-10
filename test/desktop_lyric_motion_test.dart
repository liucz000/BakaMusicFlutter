import 'dart:ffi';

import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
