import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/widgets/playback_progress.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  final positions = StreamController<Duration>.broadcast(sync: true);
  final durations = StreamController<Duration?>.broadcast(sync: true);
  int subscriptions = 0, cancellations = 0;
  late final _observedPositions = Stream<Duration>.multi((controller) {
    subscriptions++;
    final subscription = positions.stream.listen(
      controller.addSync,
      onError: controller.addErrorSync,
      onDone: controller.closeSync,
    );
    controller.onCancel = () {
      cancellations++;
      return subscription.cancel();
    };
  }, isBroadcast: true);

  @override
  Stream<Duration> get positionStream => _observedPositions;
  @override
  Stream<Duration?> get durationStream => durations.stream;
  @override
  Duration get position => Duration.zero;
  @override
  Duration? get duration => const Duration(seconds: 100);
  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    await positions.close();
    await durations.close();
    await super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Audio audio;
  late PlayerService player;
  late Directory directory;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    directory = await Directory.systemTemp.createTemp('baka-progress-stream-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    audio = _Audio();
    PlayerService.init(
      BakaAudioHandler(audioPlayer: audio),
      await RustBridge.ensure({}),
    );
    player = PlayerService.instance;
  });
  tearDownAll(() async {
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  testWidgets(
    'progress rebuilds keep one position subscription and live data',
    (tester) async {
      final initialSubscriptions = audio.subscriptions;
      final initialCancellations = audio.cancellations;
      player.currentTrack.value = Track(
        providerId: 'fixture',
        id: 1,
        title: 'Song',
      );
      late StateSetter rebuild;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                // Exercise a real parent rebuild, not canonical const reuse.
                // ignore: prefer_const_constructors
                return PlaybackProgress();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      for (var frame = 0; frame < 40; frame++) {
        rebuild(() {});
        await tester.pump(const Duration(milliseconds: 16));
      }
      audio.positions.add(const Duration(seconds: 50));
      await tester.pump();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .5,
      );
      audio.durations.add(const Duration(seconds: 200));
      await tester.pump();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .25,
      );
      expect(audio.subscriptions - initialSubscriptions, 1);
      expect(audio.cancellations - initialCancellations, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(audio.cancellations - initialCancellations, 1);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'listeners remain independent and read the latest resume override',
    () async {
      final first = <Duration>[];
      final second = <Duration>[];
      final firstSubscription = player.positionStream.listen(first.add);
      final secondSubscription = player.positionStream.listen(second.add);
      audio.positions.add(const Duration(seconds: 3));
      await Future<void>.delayed(Duration.zero);
      expect(first, [const Duration(seconds: 3)]);
      expect(second, first);
      await firstSubscription.cancel();
      await player.stop(resumePosition: const Duration(seconds: 42));
      audio.positions.add(const Duration(seconds: 4));
      await Future<void>.delayed(Duration.zero);
      expect(first, [const Duration(seconds: 3)]);
      expect(second, [const Duration(seconds: 3), const Duration(seconds: 42)]);
      await secondSubscription.cancel();
    },
  );
}
