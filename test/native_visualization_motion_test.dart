import 'dart:typed_data';

import 'package:baka_music/player/native_visualization_motion.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('live FFI maps all spectrum styles with finite borrowed output', () {
    final motion = NativeVisualizationMotion();
    addTearDown(motion.dispose);
    for (var style = 2; style <= 9; style++) {
      final fft = Uint8List(style == 4 ? 512 : 1024);
      for (var i = 0; i < fft.length; i++) {
        fft[i] = (i * 73) & 255;
      }
      for (var frame = 0; frame < 60; frame++) {
        final levels = motion.update(fft, 44100, style, 1 / 60, 1080, 600);
        expect(levels.length, style == 9 ? 112 : 64);
        expect(levels.every((x) => x.isFinite && x >= 0 && x <= 1), isTrue);
        expect(motion.strings, hasLength(64));
        expect(motion.strings.every((x) => x >= 2 && x <= 598), isTrue);
        expect(motion.particles.length % 4, 0);
        expect(motion.particles.every((x) => x.isFinite), isTrue);
        expect(motion.peaks, hasLength(64));
        expect(
          motion.peaks.every((x) => x.isFinite && x >= 0 && x <= 600),
          isTrue,
        );
      }
      expect(motion.levels.any((x) => x > 0), isTrue);
      if (style == 5) expect(motion.particles, isNotEmpty);
    }
  });

  test('borrowed levels retain identity and captures advance separately', () {
    final motion = NativeVisualizationMotion();
    addTearDown(motion.dispose);
    final fft = Uint8List.fromList(List.filled(512, 64));
    final levels = motion.update(fft, 44100, 4, 1 / 60, 400, 200);
    final first = levels[0];
    expect(identical(levels, motion.levels), isTrue);
    motion.update(Uint8List(0), 44100, 4, 1 / 60, 400, 200, newCapture: false);
    expect(levels[0], first);
    motion.update(fft, 44100, 4, 1 / 60, 400, 200);
    expect(levels[0], greaterThan(first));
    motion.reset();
    expect(levels.every((x) => x == 0), isTrue);
    expect(motion.particles, isEmpty);
    expect(motion.peaks, isEmpty);
  });

  test('native validation fails without poisoning subsequent frames', () {
    final motion = NativeVisualizationMotion();
    addTearDown(motion.dispose);
    final fft = Uint8List(1024);
    for (final (seconds, width, height) in [
      (double.nan, 400.0, 200.0),
      (1 / 60, double.infinity, 200.0),
      (1 / 60, 400.0, double.nan),
      (1 / 60, -1.0, 200.0),
    ]) {
      expect(
        () => motion.update(fft, 44100, 7, seconds, width, height),
        throwsStateError,
      );
    }
    expect(motion.update(fft, 44100, 7, 1 / 60, 400, 200), everyElement(0.0));
    expect(
      () => motion.update(Uint8List(32769), 44100, 7, 1 / 60, 400, 200),
      throwsArgumentError,
    );
  });

  test('dispose releases once and further updates fail predictably', () {
    final motion = NativeVisualizationMotion();
    motion.update(Uint8List(1024), 44100, 3, 1 / 60, 400, 200);
    motion.dispose();
    motion.dispose();
    motion.reset();
    expect(
      () => motion.update(Uint8List(0), 44100, 3, 1 / 60, 400, 200),
      throwsStateError,
    );
  });
}
