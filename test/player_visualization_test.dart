import 'dart:async';
import 'dart:typed_data';

import 'package:baka_music/player/player_particles.dart';
import 'package:baka_music/player/player_visualization.dart';
import 'package:baka_music/player/player_visualization_settings.dart';
import 'package:baka_music/services/player_visualization_capture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('paused artwork release stops immediately when hidden', (
    tester,
  ) async {
    final controller = StreamController<PlaybackFftFrame>();
    Future<void> show(bool playing, bool visible) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 320,
            height: 320,
            child: PlayerVisualization(
              options: const PlayerVisualizationOptions(
                style: PlayerVisualizationStyle.cover,
              ),
              isPlaying: playing,
              visible: visible,
              session: 7,
              color: Colors.white,
              capture: (_) => controller.stream,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    }

    await show(true, true);
    controller.add(PlaybackFftFrame(Uint8List(1024)..[2] = 100, 48000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    await show(false, true);
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await show(false, false);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async => controller.close());
  });
  testWidgets('completed capture stops the display clock', (tester) async {
    final controller = StreamController<PlaybackFftFrame>();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 320,
          height: 120,
          child: PlayerVisualization(
            options: const PlayerVisualizationOptions(
              style: PlayerVisualizationStyle.bars,
            ),
            isPlaying: true,
            session: 6,
            color: Colors.white,
            capture: (_) => controller.stream,
          ),
        ),
      ),
    );
    await tester.pump();
    controller.add(PlaybackFftFrame(Uint8List(1024)..[2] = 100, 48000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await controller.close();
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
  testWidgets('off and decorative wave never capture playback audio', (
    tester,
  ) async {
    var subscriptions = 0;
    for (final style in [
      PlayerVisualizationStyle.off,
      PlayerVisualizationStyle.wave,
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerVisualization(
            options: PlayerVisualizationOptions(style: style),
            isPlaying: true,
            session: 42,
            color: Colors.white,
            capture: (_) {
              subscriptions++;
              return const Stream.empty();
            },
          ),
        ),
      );
      await tester.pump();
      expect(subscriptions, 0);
      expect(
        find.byType(PlayerParticles),
        style == PlayerVisualizationStyle.wave ? findsOneWidget : findsNothing,
      );
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'capture follows pause, visibility, lifecycle and session ownership',
    (tester) async {
      var starts = 0;
      var stops = 0;
      final controllers = <StreamController<PlaybackFftFrame>>[];
      Stream<PlaybackFftFrame> capture(int session) {
        starts++;
        final controller = StreamController<PlaybackFftFrame>(
          onCancel: () {
            stops++;
          },
        );
        controllers.add(controller);
        return controller.stream;
      }

      Future<void> show({
        bool playing = true,
        bool visible = true,
        int session = 42,
        bool reduced = false,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: SizedBox(
                width: 320,
                height: 120,
                child: PlayerVisualization(
                  options: const PlayerVisualizationOptions(
                    style: PlayerVisualizationStyle.segmented,
                  ),
                  isPlaying: playing,
                  visible: visible,
                  session: session,
                  color: Colors.white,
                  capture: capture,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }

      await show();
      expect(starts, 1);
      await show(playing: false);
      expect(stops, 1);
      await show();
      expect(starts, 2);
      await show(session: 43);
      expect(starts, 3);
      expect(stops, 2);
      await show(visible: false);
      expect(stops, 3);
      await show(reduced: true);
      expect(starts, 3);
      await show();
      expect(starts, 4);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(stops, 4);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(starts, 5);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(stops, 5);
      await tester.runAsync(() async {
        for (final controller in controllers) {
          await controller.close();
        }
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a covering route retires capture and return restarts it', (
    tester,
  ) async {
    var starts = 0;
    var stops = 0;
    final controller = StreamController<PlaybackFftFrame>.broadcast(
      onListen: () {
        starts++;
      },
      onCancel: () {
        stops++;
      },
    );
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: PlayerVisualization(
          options: const PlayerVisualizationOptions(
            style: PlayerVisualizationStyle.flow,
          ),
          isPlaying: true,
          session: 5,
          color: Colors.white,
          capture: (_) => controller.stream,
        ),
      ),
    );
    await tester.pump();
    expect(starts, 1);
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      ),
    );
    await tester.pumpAndSettle();
    expect(stops, 1);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(starts, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await controller.close();
  });
}
