import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:baka_music/services/audio_interruption_policy.dart';
import 'package:baka_music/services/audio_route_policy.dart';
import 'package:baka_music/services/ios_audio_route.dart';
import 'package:flutter_test/flutter_test.dart';

const lost = IosAudioRouteChange(
  hadExternalOutput: true,
  hasExternalOutput: false,
);

void main() {
  test('first disconnect cancels recovery and pauses synchronously', () async {
    final calls = <String>[];
    final policy = AudioRoutePolicy(
      pause: () async => calls.add('pause'),
      cancelAutomaticResume: () => calls.add('cancel'),
    );
    final result = policy.handle(lost);
    expect(calls, ['cancel', 'pause']);
    await result;
  });

  for (final outputs in [(true, true), (false, true), (false, false)]) {
    test('route snapshot $outputs preserves playback intent', () async {
      final policy = AudioRoutePolicy(
        pause: () async => fail('unexpected pause'),
        cancelAutomaticResume: () => fail('unexpected cancellation'),
      );
      await policy.handle(
        IosAudioRouteChange(
          hadExternalOutput: outputs.$1,
          hasExternalOutput: outputs.$2,
        ),
      );
    });
  }

  test('new disconnect is not delayed by old pause persistence', () async {
    final gate = Completer<void>();
    var pauses = 0;
    var cancelled = 0;
    final policy = AudioRoutePolicy(
      pause: () {
        pauses++;
        return pauses == 1 ? gate.future : Future<void>.value();
      },
      cancelAutomaticResume: () => cancelled++,
    );
    final first = policy.handle(lost);
    await policy.handle(lost);
    expect(pauses, 2);
    expect(cancelled, 2);
    gate.complete();
    await first;
  });

  test(
    'pause failures propagate without poisoning future disconnects',
    () async {
      var pauses = 0;
      final policy = AudioRoutePolicy(
        pause: () {
          if (++pauses == 1) throw StateError('pause failed');
          return Future<void>.value();
        },
        cancelAutomaticResume: () {},
      );
      await expectLater(policy.handle(lost), throwsStateError);
      await policy.handle(lost);
      expect(pauses, 2);
    },
  );

  test(
    'route loss cancels a queued interruption end while already paused',
    () async {
      var playing = true;
      var resumes = 0;
      final interruption = AudioInterruptionPolicy(
        () => playing,
        () async => playing = false,
        () async => resumes++,
      );
      final route = AudioRoutePolicy(
        pause: () async => playing = false,
        cancelAutomaticResume: interruption.userPaused,
      );
      await interruption.handle(
        AudioInterruptionEvent(true, AudioInterruptionType.unknown),
      );
      final end = interruption.handle(
        AudioInterruptionEvent(false, AudioInterruptionType.pause),
      );
      await route.handle(lost);
      await end;
      expect(resumes, 0);
    },
  );

  test(
    'cancellation before a queued begin is processed stays cancelled',
    () async {
      var resumes = 0;
      final interruption = AudioInterruptionPolicy(
        () => true,
        () async {},
        () async => resumes++,
      );
      final begin = interruption.handle(
        AudioInterruptionEvent(true, AudioInterruptionType.unknown),
      );
      interruption.userPaused();
      await begin;
      await interruption.handle(
        AudioInterruptionEvent(false, AudioInterruptionType.pause),
      );
      expect(resumes, 0);
    },
  );
}
