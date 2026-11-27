import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

class _Audio extends ControlledAudioPlayer {
  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async => const Duration(minutes: 3);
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
    source: MediaSource(url: 'https://example.test/audio'),
    quality: '320k',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'tap preference persists and routes native queue without changing play-all',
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
        'baka-track-tap-',
      );
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final bridge = await RustBridge.ensure({});
      final audio = _Audio();
      audio.loaded.complete(const Duration(minutes: 3));
      PlayerService.init(
        BakaAudioHandler(audioPlayer: audio),
        bridge,
        resolver: _Resolver(bridge),
      );
      final player = PlayerService.instance;
      addTearDown(() async {
        await player.clearQueue();
        await audio.dispose();
        await (await LibraryDb.open()).database.close();
        await directory.delete(recursive: true);
      });
      final tracks = List.generate(
        3,
        (i) => Track(providerId: 'test', id: i, title: 'Song $i'),
      );
      List<dynamic> ids() =>
          player.queueNotifier.value.tracks.map((t) => t.id).toList();
      await player.restoreFromPrefs();
      expect(player.trackTapBehaviorNotifier.value, TrackTapBehavior.playList);
      await player.playFromList(tracks, startIndex: 1);
      expect(ids(), [0, 1, 2]);
      expect(player.queueNotifier.value.currentIndex, 1);

      await player.setTrackTapBehavior(TrackTapBehavior.playSingle);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PlayerService.trackTapBehaviorKey), 'playSingle');
      await player.clearQueue();
      await player.playFromList(tracks, startIndex: 1);
      expect(ids(), [1]);
      expect(player.queueNotifier.value.currentIndex, 0);
      await player.playFromList(tracks, startIndex: 2);
      expect(ids(), [1, 2]);
      expect(player.queueNotifier.value.currentIndex, 1);
      await player.playFromList(tracks, startIndex: 1);
      expect(ids(), [1, 2]); // Existing entries are selected, not duplicated.
      expect(player.queueNotifier.value.currentIndex, 0);
      expect(player.playbackError.value, isNull);
      expect(audio.plays, 4);

      await player.playFromList([]);
      expect(ids(), [1, 2]);
      await player.playQueue(tracks); // Explicit play-all bypasses single mode.
      expect(ids(), [0, 1, 2]);
      expect(player.queueNotifier.value.currentIndex, 0);
      await player.restoreFromPrefs();
      expect(
        player.trackTapBehaviorNotifier.value,
        TrackTapBehavior.playSingle,
      );
      await player.setTrackTapBehavior(TrackTapBehavior.playList);
      await player.restoreFromPrefs();
      expect(player.trackTapBehaviorNotifier.value, TrackTapBehavior.playList);
      await prefs.setString(PlayerService.trackTapBehaviorKey, 'unknown');
      await player.restoreFromPrefs();
      expect(player.trackTapBehaviorNotifier.value, TrackTapBehavior.playList);
    },
  );
}
