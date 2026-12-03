import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/audio_compatibility.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() => debugDefaultTargetPlatformOverride = null);
  MediaSource source() => MediaSource.fromJson({
    'url': 'http://127.0.0.1/discrete.wav',
    'audioInfo': {'sourceChannels': 12, 'pcmChannels': 12},
    'compatibilitySource': {
      'url': 'http://127.0.0.1/mix.wav',
      'audioInfo': {
        'sourceChannels': 12,
        'pcmChannels': 2,
        'processing': 'unknown-layout-equal-mix',
      },
    },
  });
  test('discrete source succeeds without mixing', () async {
    final input = source();
    final loaded = <MediaSource>[];
    final result = await loadWithAudioCompatibility(
      source: input,
      isCurrent: () => true,
      onAttempt: (_, _) {},
      load: (s) async => loaded.add(s),
    );
    expect(result, same(input));
    expect(loaded, [input]);
  });
  test(
    'renderer and unsupported-format errors retry once and expose reason',
    () async {
      for (final code in [1, 3003, 4005, 5001]) {
        final input = source();
        final reasons = <int?>[];
        var count = 0;
        final result = await loadWithAudioCompatibility(
          source: input,
          isCurrent: () => true,
          onAttempt: (_, reason) => reasons.add(reason),
          load: (_) async {
            if (++count == 1) throw PlayerException(code, 'format', 0);
          },
        );
        expect(count, 2);
        expect(result!.audioInfo['pcmChannels'], 2);
        expect(result.audioInfo['sourceChannels'], 12);
        expect(reasons, [null, code]);
      }
    },
  );
  test(
    'network, source, unexpected and interrupted errors do not downmix',
    () async {
      for (final code in [0, 2, 2001, 2004, 3001]) {
        var count = 0;
        await expectLater(
          loadWithAudioCompatibility(
            source: source(),
            isCurrent: () => true,
            onAttempt: (_, _) {},
            load: (_) async {
              count++;
              throw PlayerException(code, 'error', 0);
            },
          ),
          throwsA(isA<PlayerException>()),
        );
        expect(count, 1);
      }
    },
  );
  for (final decoder in ['baka-ac4-rust', 'rust-eac3-pcm']) {
    test(
      'Darwin codec failures use only the identified $decoder fallback',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        for (final code in [-11828, -11833, -11821]) {
          final input = MediaSource.fromJson({
            'url': 'https://example.test/source.mp4',
            'compatibilitySource': {
              'url': 'http://127.0.0.1/ac4.wav',
              'audioInfo': {'decoder': decoder, 'nativePcmFallback': true},
            },
          });
          var count = 0;
          final selected = await loadWithAudioCompatibility(
            source: input,
            isCurrent: () => true,
            onAttempt: (_, _) {},
            load: (_) async {
              if (++count == 1) throw PlayerException(code, 'unsupported', 0);
            },
          );
          expect(selected, same(input.compatibilitySource));
          expect(count, 2);
          await expectLater(
            loadWithAudioCompatibility(
              source: source(),
              isCurrent: () => true,
              onAttempt: (_, _) {},
              load: (_) async => throw PlayerException(code, 'unsupported', 0),
            ),
            throwsA(isA<PlayerException>()),
          );
        }
      },
    );
    test(
      'Darwin network, protected, interrupted and unknown errors never retry',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        final input = MediaSource.fromJson({
          'url': 'https://example.test/source.mp4',
          'compatibilitySource': {
            'url': 'http://127.0.0.1/ac4.wav',
            'audioInfo': {'decoder': decoder, 'nativePcmFallback': true},
          },
        });
        for (final code in [
          -1004,
          -1009,
          -999,
          -11800,
          -11818,
          -11831,
          -11835,
        ]) {
          var count = 0;
          await expectLater(
            loadWithAudioCompatibility(
              source: input,
              isCurrent: () => true,
              onAttempt: (_, _) {},
              load: (_) async {
                count++;
                throw PlayerException(code, 'failure', 0);
              },
            ),
            throwsA(isA<PlayerException>()),
          );
          expect(count, 1);
        }
      },
    );
  }
  test('platform errors never borrow another sink numeric namespace', () async {
    final input = MediaSource.fromJson({
      'url': 'https://example.test/source',
      'compatibilitySource': {
        'url': 'http://127.0.0.1/native.wav',
        'audioInfo': {'nativePcmFallback': true},
      },
    });
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      for (final code in [1, 3003, 4005, 5001]) {
        expect(isAudioFormatFailure(input.compatibilitySource, code), false);
      }
    }
    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(isAudioFormatFailure(input.compatibilitySource, -11833), true);
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(isAudioFormatFailure(input.compatibilitySource, -11833), false);
  });

  test('stale request never retries or publishes a result', () async {
    var current = true;
    var count = 0;
    final result = await loadWithAudioCompatibility(
      source: source(),
      isCurrent: () => current,
      onAttempt: (_, _) {},
      load: (_) async {
        count++;
        current = false;
        throw PlayerException(1, 'renderer', 0);
      },
    );
    expect(result, null);
    expect(count, 1);
  });
  test('fallback failure terminates, no retry loop', () async {
    var count = 0;
    await expectLater(
      loadWithAudioCompatibility(
        source: source(),
        isCurrent: () => true,
        onAttempt: (_, _) {},
        load: (_) async {
          count++;
          throw PlayerException(1, 'renderer', 0);
        },
      ),
      throwsA(isA<PlayerException>()),
    );
    expect(count, 2);
  });
}
