import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/data/lyric/lyric_line.dart';
// Requires cargo build -p baka-ffi --features native-lyric-renderer.
import 'package:baka_music/lyric/native_lyric_text.dart';

void main() {
  for (final frozenMs in [2300, 2500]) {
    test(
      'native released tail has exactly one alpha coverage at $frozenMs',
      () {
        final scene = NativeLyricScene(
          line: LyricLine(
            startTime: Duration.zero,
            text: 'AAA',
            words: [
              for (var i = 0; i < 3; i++)
                LyricWord(
                  text: 'A',
                  startTime: Duration(seconds: i),
                  duration: const Duration(milliseconds: 500),
                ),
            ],
          ),
          style: const TextStyle(fontSize: 32, height: 1.4),
          width: 96,
          textScaler: TextScaler.noScaling,
          direction: TextDirection.ltr,
        );
        addTearDown(scene.dispose);
        const color = Color(0x66FFFFFF);
        final before = scene.pixels(
          const Duration(seconds: -1),
          color,
          color,
          0,
          0,
        );
        final after = scene.pixels(
          Duration(milliseconds: frozenMs),
          color,
          color,
          0,
          0,
        );
        expect(after, before);
        expect(after.any((v) => v > 0), isTrue);
        expect([
          for (var i = 3; i < after.length; i += 4) after[i],
        ], everyElement(lessThanOrEqualTo(0x66)));
      },
    );
  }
}
