import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:baka_music/services/audio_interruption_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('resumes only when an interruption ended with should-resume', () async {
    var playing = true;
    final calls = <String>[];
    final policy = AudioInterruptionPolicy(
      () => playing,
      () async {
        calls.add('pause');
        playing = false;
      },
      () async {
        calls.add('resume');
        playing = true;
      },
    );

    await policy.handle(
      AudioInterruptionEvent(true, AudioInterruptionType.unknown),
    );
    await policy.handle(
      AudioInterruptionEvent(false, AudioInterruptionType.pause),
    );

    expect(calls, ['pause', 'resume']);
    expect(playing, isTrue);
    expect(policy.active, isFalse);
  });

  test('unknown end and a paused player do not resume', () async {
    var playing = false;
    var resumes = 0;
    final policy = AudioInterruptionPolicy(
      () => playing,
      () async {},
      () async => resumes++,
    );

    await policy.handle(
      AudioInterruptionEvent(true, AudioInterruptionType.unknown),
    );
    await policy.handle(
      AudioInterruptionEvent(false, AudioInterruptionType.unknown),
    );

    expect(resumes, 0);
    expect(policy.active, isFalse);
  });

  test('user pause during an interruption cancels recovery', () async {
    var playing = true;
    final pauseEntered = Completer<void>();
    final releasePause = Completer<void>();
    var resumes = 0;
    final policy = AudioInterruptionPolicy(() => playing, () async {
      playing = false;
      pauseEntered.complete();
      await releasePause.future;
    }, () async => resumes++);

    final begin = policy.handle(
      AudioInterruptionEvent(true, AudioInterruptionType.unknown),
    );
    await pauseEntered.future;
    policy.userPaused();
    releasePause.complete();
    await begin;
    await policy.handle(
      AudioInterruptionEvent(false, AudioInterruptionType.pause),
    );

    expect(resumes, 0);
  });

  test('events are serialized and duplicate begins are idempotent', () async {
    var playing = true;
    final entered = Completer<void>();
    final release = Completer<void>();
    var pauses = 0;
    final policy = AudioInterruptionPolicy(() => playing, () async {
      pauses++;
      playing = false;
      entered.complete();
      await release.future;
    }, () async => playing = true);

    final first = policy.handle(
      AudioInterruptionEvent(true, AudioInterruptionType.unknown),
    );
    final second = policy.handle(
      AudioInterruptionEvent(true, AudioInterruptionType.unknown),
    );
    await entered.future;
    release.complete();
    await Future.wait([first, second]);
    expect(pauses, 1);
    expect(policy.active, isTrue);
  });
}
