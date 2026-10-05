import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:baka_music/services/audio_mixing_settings.dart';
import 'package:baka_music/services/mixing_audio_player.dart';
import 'package:baka_music/services/audio_route_policy.dart';
import 'package:baka_music/services/ios_audio_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<AudioSessionConfiguration> configurations;
  late List<bool> activations;
  late AudioMixingSettings settings;
  var rejectFocus = false;
  var failConfiguration = false;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    configurations = [];
    activations = [];
    rejectFocus = false;
    failConfiguration = false;
    settings = AudioMixingSettings(
      platform: TargetPlatform.android,
      configure: (config) async {
        configurations.add(config);
        if (failConfiguration) {
          failConfiguration = false;
          throw StateError('configuration failed');
        }
      },
      setActive: (active) async {
        activations.add(active);
        return !rejectFocus;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
  });

  test('default is off and normal playback requests focus', () async {
    await settings.restore();
    expect(settings.enabled.value, isFalse);
    expect(
      configurations.single.avAudioSessionCategoryOptions,
      AVAudioSessionCategoryOptions.none,
    );
    expect(await settings.activateMusic(), isTrue);
    expect(activations, [true]);
  });

  test(
    'enable releases current focus, persists and skips future focus requests',
    () async {
      settings.isMusicPlaying = () => true;
      await settings.setEnabled(true);
      expect(settings.enabled.value, isTrue);
      expect(activations, [false]);
      expect(await settings.activateMusic(), isTrue);
      expect(await settings.activateMusic(), isTrue);
      expect(activations, [false]);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          AudioMixingSettings.preferenceKey,
        ),
        isTrue,
      );
      await settings.setEnabled(false);
      expect(activations, [false, true]);
      expect(settings.enabled.value, isFalse);
    },
  );

  test('restore enabled policy before first playback', () async {
    SharedPreferences.setMockInitialValues({
      AudioMixingSettings.preferenceKey: true,
    });
    await settings.restore();
    expect(settings.enabled.value, isTrue);
    await settings.activateMusic();
    expect(activations, [false]);
  });

  for (final invalid in <Object>[
    'true',
    1,
    1.5,
    <String>['true'],
  ]) {
    test(
      'mistyped mixing restores exclusive focus without rewriting: $invalid',
      () async {
        SharedPreferences.setMockInitialValues({
          AudioMixingSettings.preferenceKey: invalid,
        });
        await settings.restore();
        expect(settings.enabled.value, isFalse);
        expect(
          configurations.single.avAudioSessionCategoryOptions,
          AVAudioSessionCategoryOptions.none,
        );
        expect(activations, isEmpty);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.get(AudioMixingSettings.preferenceKey), invalid);
        expect(await settings.activateMusic(), isTrue);
        expect(activations, [true]);
        await settings.setEnabled(true);
        expect(settings.enabled.value, isTrue);
        expect(prefs.get(AudioMixingSettings.preferenceKey), true);
      },
    );
  }

  test('mistyped mixing does not hide an OS configuration failure', () async {
    SharedPreferences.setMockInitialValues({
      AudioMixingSettings.preferenceKey: 'true',
    });
    failConfiguration = true;
    await expectLater(settings.restore(), throwsStateError);
    expect(settings.enabled.value, isFalse);
    expect(
      (await SharedPreferences.getInstance()).get(
        AudioMixingSettings.preferenceKey,
      ),
      'true',
    );
    await settings.restore();
    expect(settings.enabled.value, isFalse);
  });

  test(
    'turning off while paused does not acquire focus or resume playback',
    () async {
      await settings.setEnabled(true);
      await settings.setEnabled(false);
      expect(activations, [false]);
      await settings.activateMusic();
      expect(activations, [false, true]);
    },
  );

  test(
    'iOS retains active playback category and activates a mixing session',
    () async {
      final ios = AudioMixingSettings(
        platform: TargetPlatform.iOS,
        configure: (config) async => configurations.add(config),
        setActive: (active) async {
          activations.add(active);
          return true;
        },
      );
      await ios.setEnabled(true);
      expect(
        configurations.single.avAudioSessionCategory,
        AVAudioSessionCategory.playback,
      );
      expect(
        configurations.single.avAudioSessionCategoryOptions,
        AVAudioSessionCategoryOptions.mixWithOthers,
      );
      expect(activations, isEmpty);
      await ios.activateMusic();
      expect(activations, [true]);
      await ios.setEnabled(false);
      expect(
        configurations.last.avAudioSessionCategoryOptions,
        AVAudioSessionCategoryOptions.none,
      );
      expect(activations, [true]);
    },
  );

  test('failed configuration rolls back and a later change succeeds', () async {
    failConfiguration = true;
    await expectLater(settings.setEnabled(true), throwsStateError);
    expect(settings.enabled.value, isFalse);
    expect(
      configurations.last.avAudioSessionCategoryOptions,
      AVAudioSessionCategoryOptions.none,
    );
    expect(
      (await SharedPreferences.getInstance()).getBool(
        AudioMixingSettings.preferenceKey,
      ),
      isFalse,
    );
    await settings.setEnabled(true);
    expect(settings.enabled.value, isTrue);
  });

  test('denied focus when disabling retains mixing preference', () async {
    await settings.setEnabled(true);
    settings.isMusicPlaying = () => true;
    rejectFocus = true;
    await expectLater(settings.setEnabled(false), throwsStateError);
    expect(settings.enabled.value, isTrue);
    expect(activations, [false, true, false]);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        AudioMixingSettings.preferenceKey,
      ),
      isTrue,
    );
  });

  test(
    'rapid changes are serialized and playback waits for their application',
    () async {
      final gate = Completer<void>();
      final calls = <bool>[];
      final policy = AudioMixingSettings(
        platform: TargetPlatform.android,
        configure: (_) => gate.future,
        setActive: (value) async {
          calls.add(value);
          return true;
        },
      );
      final enabling = policy.setEnabled(true);
      final disabling = policy.setEnabled(false);
      final playing = policy.activateMusic();
      await Future<void>.delayed(Duration.zero);
      expect(calls, isEmpty);
      gate.complete();
      await Future.wait([enabling, disabling, playing]);
      expect(policy.enabled.value, isFalse);
      expect(calls, [false, true]);
    },
  );

  test('denied session activation never starts the audio player', () async {
    rejectFocus = true;
    final player = MixingAudioPlayer(settings: settings);
    await player.play();
    expect(player.playing, isFalse);
    expect(activations, [true]);
    await player.dispose();
    await player.play();
    expect(activations, [true]);
  });

  for (final operation in ['pause', 'stop', 'dispose']) {
    test('$operation cancels playback awaiting session activation', () async {
      final gate = Completer<bool>();
      final requested = Completer<void>();
      final policy = AudioMixingSettings(
        platform: TargetPlatform.android,
        configure: (_) async {},
        setActive: (_) {
          requested.complete();
          return gate.future;
        },
      );
      final player = MixingAudioPlayer(settings: policy);
      final playing = player.play();
      await requested.future;
      switch (operation) {
        case 'pause':
          await player.pause();
        case 'stop':
          await player.stop();
        case 'dispose':
          await player.dispose();
      }
      gate.complete(true);
      await playing;
      expect(player.playing, isFalse);
      if (operation != 'dispose') await player.dispose();
    });
  }

  test('iOS route loss cancels play awaiting session activation', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final gate = Completer<bool>();
    final requested = Completer<void>();
    final settings = AudioMixingSettings(
      platform: TargetPlatform.iOS,
      configure: (_) async {},
      setActive: (_) {
        requested.complete();
        return gate.future;
      },
    );
    final player = MixingAudioPlayer(settings: settings);
    final route = AudioRoutePolicy(
      pause: player.pause,
      cancelAutomaticResume: () {},
    );
    final playing = player.play();
    await requested.future;
    expect(player.playing, isFalse);
    await route.handle(
      const IosAudioRouteChange(
        hadExternalOutput: true,
        hasExternalOutput: false,
      ),
    );
    gate.complete(true);
    await playing;
    expect(player.playing, isFalse);
    await player.dispose();
  });
}
