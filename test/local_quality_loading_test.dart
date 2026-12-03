import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Library extends Fake implements LocalLibraryService {
  @override
  Future<LocalAsset> asset(String id) async => LocalAsset.fromJson({
    'id': id,
    'trackId': 'track',
    'sourceId': 'source',
    'available': true,
    'metadataRevision': 0,
    'observed': {'locator': '/original/song.flac', 'size': 1},
  });

  @override
  Future<LocalAudioMetadata> resolveMetadata(String id) async =>
      LocalAudioMetadata.fromJson({
        'status': 'parsed',
        'title': 'Restored original',
        'artists': [],
        'quality': 'SQ',
      });

  @override
  Future<String?> resolveArtwork(String id) async => null;
}

class _Audio extends AudioPlayer {
  int loads = 0;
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
    return const Duration(seconds: 1);
  }
}

class _Request {
  _Request(this.track);
  final Track track;
  final result = Completer<ResolvedMedia>();
  void complete(String? quality) => result.complete(
    ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: Track.fromJson({
        ...track.toPluginJson(),
        'localQuality': quality,
      }, providerId: track.providerId),
      source: MediaSource(
        url: File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
            .absolute
            .uri
            .toString(),
      ),
      quality: 'local',
    ),
  );
}

class _Resolver extends QualityResolver {
  _Resolver(super.bridge);
  final requests = <_Request>[];
  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) {
    final request = _Request(track);
    requests.add(request);
    return request.result.future;
  }

  Future<_Request> request(int index) async {
    await (() async {
      while (requests.length <= index) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    })().timeout(const Duration(seconds: 3));
    return requests[index];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'restored local quality survives pending playback and remains asset scoped',
    () async {
      const key = 'player.local.state.v1';
      final track = Track(
        providerId: Track.localProviderId,
        id: 'track',
        title: 'Saved queue seed',
        raw: {'assetId': 'asset'},
      );
      SharedPreferences.setMockInitialValues({
        key: jsonEncode({
          'queue': [track.toPluginJson()],
          'index': 0,
        }),
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp(
        'baka-quality-loading-',
      );
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final db = await LibraryDb.open();
      final bridge = await RustBridge.ensureCore();
      final audio = _Audio();
      final resolver = _Resolver(bridge);
      PlayerService.init(
        BakaAudioHandler(audioPlayer: audio),
        bridge,
        resolver: resolver,
        persistenceKey: key,
        localOnlyRestore: true,
      );
      final player = PlayerService.instance;
      player.setLocalMediaResolver(LocalMediaResolver(_Library()));
      final qualities = <Object?>[];
      void observe() =>
          qualities.add(player.currentTrack.value?.raw['localQuality']);
      addTearDown(() async {
        player.currentTrack.removeListener(observe);
        player.setLocalMediaResolver(null);
        await audio.dispose();
        await db.database.close();
        await directory.delete(recursive: true);
      });
      await player.restoreFromPrefs();
      await (() async {
        while (player.currentTrack.value?.raw['localQuality'] != 'SQ') {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      })().timeout(const Duration(seconds: 3));
      expect(player.trackAt(0)!.raw['localQuality'], isNull);
      expect(audio.loads, 0);
      player.currentTrack.addListener(observe);
      final playing = player.togglePlayPause();
      final request = await resolver.request(0);
      // Source preparation still receives the original queue identity and data.
      expect(request.track.raw['localQuality'], isNull);
      expect(player.currentTrack.value!.raw['localQuality'], 'SQ');
      expect(qualities, everyElement('SQ'));
      request.complete('HR');
      await playing;
      expect(player.currentTrack.value!.raw['localQuality'], 'HR');
      expect(qualities, isNot(contains(null)));
      expect(audio.loads, 1);

      // Re-preparation keeps HR while pending, but a completed unknown replaces it.
      qualities.clear();
      final retry = player.playAt(0);
      final retryRequest = await resolver.request(1);
      expect(player.currentTrack.value!.raw['localQuality'], 'HR');
      expect(qualities, everyElement('HR'));
      retryRequest.complete(null);
      await retry;
      expect(player.currentTrack.value!.raw['localQuality'], isNull);

      // Equal track identity with a different original asset cannot reuse its badge.
      player.currentTrack.value = Track.fromJson({
        ...track.toPluginJson(),
        'localQuality': 'HR',
      }, providerId: track.providerId);
      final other = Track.fromJson({
        ...track.toPluginJson(),
        'assetId': 'other-asset',
      }, providerId: track.providerId);
      final switching = player.playQueue([other]);
      final otherRequest = await resolver.request(2);
      expect(player.currentTrack.value!.raw['assetId'], 'other-asset');
      expect(player.currentTrack.value!.raw['localQuality'], isNull);
      otherRequest.result.completeError(StateError('source unavailable'));
      await switching;
      expect(player.currentTrack.value!.raw['localQuality'], isNull);
    },
  );
}
