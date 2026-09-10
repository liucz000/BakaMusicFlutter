import 'dart:async';

import 'package:baka_music/lyric/lyric_clock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'native clock extrapolates at playback speed and bounds stale samples',
    () {
      final sync = DateTime(2026);
      for (final speed in [.5, 1.0, 2.0, 3.0]) {
        expect(
          extrapolatePosition(
            lastPosition: const Duration(seconds: 10),
            lastSync: sync,
            now: sync.add(const Duration(milliseconds: 200)),
            isPlaying: true,
            speed: speed,
          ),
          Duration(milliseconds: 10000 + (200 * speed).round()),
        );
      }
      expect(
        extrapolatePosition(
          lastPosition: const Duration(seconds: 10),
          lastSync: sync,
          now: sync.add(const Duration(seconds: 5)),
          isPlaying: true,
          speed: 2,
        ),
        const Duration(seconds: 11),
      );
    },
  );
  testWidgets('paused clock schedules no animation frames', (tester) async {
    final positions = StreamController<Duration>(sync: true);
    final playing = StreamController<bool>(sync: true);
    final clock = LyricClock();
    clock.bind(positionStream: positions.stream, playingStream: playing.stream);
    clock.start(tester);
    expect(tester.binding.transientCallbackCount, 0);
    playing.add(true);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    playing.add(false);
    await tester.pump();
    final paused = clock.position.value;
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(clock.position.value, paused);
    positions.add(const Duration(seconds: 20));
    expect(clock.position.value, const Duration(seconds: 20));
    clock.dispose();
    unawaited(positions.close());
    unawaited(playing.close());
    await tester.pump();
  });
}
