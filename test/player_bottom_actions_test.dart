import 'dart:async';

import 'package:baka_music/services/audio_effects_settings.dart';
import 'package:baka_music/services/hpx_settings.dart';

import 'package:baka_music/player/player_bottom_actions.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('effects reflect every committed effect and headphone toggle', (
    tester,
  ) async {
    final effects = AudioEffectsSettings.instance.preferences;
    final headphones = HpxSettings.instance.preferences;
    final savedEffects = effects.value;
    final savedHeadphones = headphones.value;
    addTearDown(() {
      effects.value = savedEffects;
      headphones.value = savedHeadphones;
    });
    effects.value = {};
    headphones.value = {'enabled': false};
    final loop = ValueNotifier(BakaLoopMode.off);
    final shuffle = ValueNotifier(false);
    addTearDown(loop.dispose);
    addTearDown(shuffle.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerBottomActions(
            quality: const Text('AUTO'),
            loopMode: loop,
            shuffle: shuffle,
            onCycleMode: () async {},
            onEffects: () {},
            onSecondary: null,
            onQueue: () {},
          ),
        ),
      ),
    );
    IconButton button() => tester.widget<IconButton>(
      find.byKey(const ValueKey('player-audio-effects')),
    );
    expect(button().isSelected, false);
    expect(button().color, Colors.white60);
    for (final key in [
      'equalizerEnabled',
      'hallEnabled',
      'reverbEnabled',
      'compressorEnabled',
      'loudnessEnabled',
    ]) {
      effects.value = {key: true};
      await tester.pump();
      expect(button().isSelected, true, reason: key);
      expect(button().color, Colors.white);
      effects.value = {key: false};
      await tester.pump();
      expect(button().isSelected, false, reason: key);
    }
    headphones.value = {'enabled': true};
    await tester.pump();
    expect(button().isSelected, true);
    effects.value = {'hallEnabled': true};
    headphones.value = {'enabled': false};
    await tester.pump();
    expect(button().isSelected, true);
    effects.value = {};
    await tester.pump();
    expect(button().isSelected, false);
  });

  for (final local in [false, true]) {
    for (final width in [280.0, 720.0]) {
      testWidgets('five stable action positions local=$local width=$width', (
        tester,
      ) async {
        final loop = ValueNotifier(BakaLoopMode.off);
        final shuffle = ValueNotifier(false);
        addTearDown(loop.dispose);
        addTearDown(shuffle.dispose);
        var effects = 0, secondary = 0, queue = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              backgroundColor: const Color(0xff243445),
              body: Center(
                child: SizedBox(
                  width: width,
                  child: PlayerBottomActions(
                    quality: const Text('FLAC'),
                    loopMode: loop,
                    shuffle: shuffle,
                    onCycleMode: () async {},
                    onEffects: () => effects++,
                    onSecondary: () => secondary++,
                    onQueue: () => queue++,
                    localWorkspace: local,
                  ),
                ),
              ),
            ),
          ),
        );
        final centers = [
          tester.getCenter(find.text('FLAC')).dx,
          for (final key in [
            'player-playback-mode',
            'player-audio-effects',
            'player-secondary-action',
            'player-queue-action',
          ])
            tester.getCenter(find.byKey(ValueKey(key))).dx,
        ];
        for (var i = 1; i < centers.length; i++) {
          expect(centers[i] - centers[i - 1], closeTo(width / 5, .1));
        }
        expect(
          centers[2],
          closeTo(tester.getCenter(find.byType(PlayerBottomActions)).dx, .1),
        );
        for (final key in [
          'player-audio-effects',
          'player-secondary-action',
          'player-queue-action',
        ]) {
          await tester.tap(find.byKey(ValueKey(key)));
        }
        expect([effects, secondary, queue], [1, 1, 1]);
        expect(find.byIcon(Icons.shuffle_rounded), findsNothing);
        loop.value = BakaLoopMode.all;
        await tester.pump();
        expect(find.byIcon(Icons.repeat_rounded), findsOneWidget);
        loop.value = BakaLoopMode.one;
        await tester.pump();
        expect(find.byIcon(Icons.repeat_one_rounded), findsOneWidget);
        shuffle.value = true;
        await tester.pump();
        expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
        expect(find.byIcon(Icons.repeat_one_rounded), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('one activation while native mode change is pending', (
    tester,
  ) async {
    final loop = ValueNotifier(BakaLoopMode.off);
    final shuffle = ValueNotifier(false);
    addTearDown(loop.dispose);
    addTearDown(shuffle.dispose);
    final pending = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerBottomActions(
            quality: const Text('AUTO'),
            loopMode: loop,
            shuffle: shuffle,
            onCycleMode: () {
              calls++;
              return pending.future;
            },
            onEffects: () {},
            onSecondary: null,
            onQueue: () {},
          ),
        ),
      ),
    );
    final button = find.byKey(const ValueKey('player-playback-mode'));
    await tester.tap(button);
    await tester.pump();
    await tester.tap(button);
    expect(calls, 1);
    pending.completeError(StateError('fixture failure'));
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(button).onPressed, isNotNull);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
