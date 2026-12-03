import 'dart:async';

import 'package:baka_music/lyric/lyric_clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'pending seek freezes old samples and completion resumes the clock',
    (tester) async {
      final positions = StreamController<Duration>(sync: true);
      final seeks = StreamController<Duration>(sync: true);
      final state = ValueNotifier<({Duration position, bool pending})?>(null);
      final clock = LyricClock();
      clock.bind(
        positionStream: positions.stream,
        playingStream: const Stream.empty(),
        seekStream: seeks.stream,
        seekState: state,
        initialPlaying: true,
        initialPosition: const Duration(seconds: 10),
      );
      clock.start(tester);
      state.value = (position: const Duration(seconds: 30), pending: true);
      positions.add(const Duration(seconds: 10));
      seeks.add(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 2));
      expect(clock.position.value, const Duration(seconds: 30));
      clock.setLyricsVisible(false);
      state.value = (
        position: const Duration(milliseconds: 29900),
        pending: false,
      );
      expect(clock.position.value, const Duration(milliseconds: 29900));
      expect(clock.lyricPosition.value, const Duration(seconds: 30));
      clock.setLyricsVisible(true);
      expect(clock.lyricPosition.value, clock.position.value);
      positions.add(const Duration(seconds: 31));
      expect(clock.position.value, const Duration(seconds: 31));
      clock.dispose();
      state.value = (position: Duration.zero, pending: true);
      state.dispose();
      unawaited(positions.close());
      unawaited(seeks.close());
    },
  );

  test(
    'binding follows pending seeks without replaying completed seek history',
    () {
      final state = ValueNotifier<({Duration position, bool pending})?>((
        position: const Duration(seconds: 5),
        pending: false,
      ));
      final clock = LyricClock();
      void bind(Duration initial) => clock.bind(
        positionStream: const Stream.empty(),
        playingStream: const Stream.empty(),
        seekState: state,
        initialPosition: initial,
      );
      bind(const Duration(seconds: 20));
      expect(clock.position.value, const Duration(seconds: 20));
      state.value = (position: const Duration(seconds: 30), pending: true);
      bind(const Duration(seconds: 20));
      expect(clock.position.value, const Duration(seconds: 30));
      state.value = null;
      bind(const Duration(seconds: 40));
      expect(clock.position.value, const Duration(seconds: 40));
      clock.dispose();
      state.dispose();
    },
  );

  test('hidden lyrics stop notifying while audio position and offsets stay current', () {
    final positions = StreamController<Duration>(sync: true);
    final playing = StreamController<bool>(sync: true);
    final offset = ValueNotifier(0);
    final clock = LyricClock();
    clock.bind(
      positionStream: positions.stream,
      playingStream: playing.stream,
      offsetMs: offset,
    );
    var updates = 0;
    clock.lyricPosition.addListener(() => updates++);
    positions.add(const Duration(seconds: 1));
    expect(updates, 1);
    clock.setLyricsVisible(false);
    for (var i = 2; i < 200; i++) {
      positions.add(Duration(milliseconds: i * 16));
    }
    offset.value = -400;
    expect(updates, 1);
    expect(clock.lyricPosition.value, const Duration(seconds: 1));
    expect(clock.position.value, const Duration(milliseconds: 3184));
    clock.setLyricsVisible(true);
    expect(updates, 2);
    expect(clock.lyricPosition.value, const Duration(milliseconds: 2784));
    clock.setLyricsVisible(true);
    expect(updates, 2);
    positions.add(const Duration(seconds: 1));
    expect(clock.lyricPosition.value, const Duration(milliseconds: 600));
    expect(updates, 3);
    clock.dispose();
    offset.dispose();
    unawaited(positions.close());
    unawaited(playing.close());
  });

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
