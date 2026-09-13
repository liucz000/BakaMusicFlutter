// Characterization of the 2026-09-13 switching defects, NOT desired behavior.
// When implementing the fix, invert the defect assertions described in
// docs/PLAYBACK_SWITCH_DIAGNOSIS.md. No network or audible device is used.
import 'dart:async';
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

class _Audio extends AudioPlayer {
  bool audible = false;
  String? installed;
  int pauses = 0;
  int plays = 0;

  @override
  bool get playing => audible;

  @override
  ProcessingState get processingState =>
      installed == null ? ProcessingState.idle : ProcessingState.ready;

  @override
  Future<void> pause() async {
    pauses++;
    audible = false;
  }

  @override
  Future<void> stop() async => audible = false;

  @override
  Future<void> play() async {
    plays++;
    audible = true;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    installed = (source as UriAudioSource).uri.toString();
    return const Duration(minutes: 3);
  }
}

class _Request {
  _Request(this.track);
  final Track track;
  final result = Completer<ResolvedMedia>();
  void succeed() => result.complete(
    ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(url: 'https://example.test/${track.id}'),
      quality: '128k',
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
    // Wait for entry into the resolver, not an arbitrary network delay.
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
    'characterize switching, failure, pause intent and latest-request guards',
    () async {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp('baka-switch-');
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final db = await LibraryDb.open();
      final bridge = await RustBridge.ensure({});
      final audio = _Audio();
      final handler = BakaAudioHandler(audioPlayer: audio);
      final resolver = _Resolver(bridge);
      PlayerService.init(handler, bridge, resolver: resolver);
      final service = PlayerService.instance;
      addTearDown(() async {
        await service.clearQueue();
        await audio.dispose();
        await db.database.close();
        await directory.delete(recursive: true);
      });
      final tracks = [
        for (var id = 1; id <= 3; id++)
          Track(platform: 'test', id: id, title: 'Song $id'),
      ];
      final initial = service.playQueue(tracks);
      (await resolver.request(0)).succeed();
      await initial;
      expect(audio.audible, isTrue);
      expect(audio.installed, 'https://example.test/1');

      // Defect: selected identity changes before old playback is silenced.
      final beforePause = audio.pauses;
      final switching = service.playAt(1);
      final second = await resolver.request(1);
      expect(service.currentTrack.value?.id, 2);
      expect(handler.metadataTrack.value?.id, 1);
      expect(audio.installed, 'https://example.test/1');
      expect(audio.audible, isTrue);
      expect(audio.pauses, beforePause);
      second.succeed();
      await switching;
      expect(audio.installed, 'https://example.test/2');
      expect(audio.pauses, beforePause + 1);

      // Defect: an unsuccessful selection leaves the old track playing.
      final failing = service.playAt(2);
      (await resolver.request(2)).result
          .completeError(StateError('source failed'));
      await failing;
      expect(service.playbackError.value, contains('source failed'));
      expect(service.currentTrack.value?.id, 3);
      expect(handler.metadataTrack.value?.id, 2);
      expect(audio.installed, 'https://example.test/2');
      expect(audio.audible, isTrue);

      // Defect: pause during resolution does not update the captured autoPlay.
      final pausedSelection = service.playAt(0);
      final fourth = await resolver.request(3);
      await service.togglePlayPause();
      expect(audio.audible, isFalse);
      fourth.succeed();
      await pausedSelection;
      expect(audio.audible, isTrue);

      // Existing protection: stale resolution cannot replace the newest source.
      final staleSelection = service.playAt(1);
      final stale = await resolver.request(4);
      final latestSelection = service.playAt(2);
      final latest = await resolver.request(5);
      latest.succeed();
      await latestSelection;
      final beforeStale = audio.plays;
      stale.succeed();
      await staleSelection;
      expect(audio.installed, 'https://example.test/3');
      expect(audio.plays, beforeStale);
      expect(service.playbackError.value, isNull);

      // Existing protection: explicit stop invalidates pending auto-play.
      final stoppedSelection = service.playAt(0);
      final stopped = await resolver.request(6);
      await service.stop();
      stopped.succeed();
      await stoppedSelection;
      expect(audio.audible, isFalse);
      expect(audio.installed, 'https://example.test/3');
      expect(audio.plays, beforeStale);
    },
  );
}
