import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/audio_effects_settings.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  bool fail = false;
  int loads = 0;
  Duration? initial;
  @override
  Duration get position => const Duration(seconds: 42);
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> play() async {}
  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    loads++;
    initial = initialPosition;
    if (fail) throw StateError('Audio effect source reload failed');
    return const Duration(minutes: 3);
  }
}

class _Resolver extends QualityResolver {
  _Resolver(super.bridge);
  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) async => ResolvedMedia(
    requestedTrack: track,
    resolvedTrack: track,
    source: MediaSource(url: 'https://example.test/music.wav'),
    quality: '128k',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'failed effect activation remains retryable and retains playback position',
    () async {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp(
        'baka-effects-reload-',
      );
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final db = await LibraryDb.open();
      final bridge = await RustBridge.ensure({});
      final audio = _Audio();
      PlayerService.init(
        BakaAudioHandler(audioPlayer: audio),
        bridge,
        resolver: _Resolver(bridge),
      );
      final player = PlayerService.instance;
      final settings = AudioEffectsSettings(
        command: (request) async => {
          'preferences': request['preferences'] ?? {'equalizerEnabled': false},
        },
      )..onApplied = player.reloadAudioEffects;
      try {
        await settings.open('fixture');
        await player.playQueue([
          Track(providerId: 'test', id: 1, title: 'Music'),
        ]);
        expect(player.playbackError.value, isNull);
        await player.handler.pause();
        audio.fail = true;
        await expectLater(
          settings.change('equalizerEnabled', true),
          throwsStateError,
        );
        expect(
          player.playbackError.value,
          contains('Audio effect source reload failed'),
        );
        audio.fail = false;
        final previousLoads = audio.loads;
        await settings.change('equalizerEnabled', true);
        expect(audio.loads, previousLoads + 1);
        expect(player.playbackError.value, isNull);
        expect(audio.initial, const Duration(seconds: 42));
        expect(player.currentTrack.value?.id, 1);
        expect(player.isPlaying, isFalse);
      } finally {
        await player.clearQueue();
        await audio.dispose();
        settings.preferences.dispose();
        settings.available.dispose();
        await db.database.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
