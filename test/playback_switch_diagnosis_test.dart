// Regression coverage for immediate silence and request-scoped playback intent.
import 'dart:async';
import 'dart:io';

import 'support/v2_fixture.dart';

import 'package:audio_service/audio_service.dart';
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
  Completer<void>? loadGate;
  Completer<void>? loadEntered;
  Duration cursor = Duration.zero;
  Duration? loadedPosition;
  @override
  Duration get position => cursor;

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
    loadedPosition = initialPosition;
    loadEntered?.complete();
    await loadGate?.future;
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
  String? lastPreferred;

  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) {
    lastPreferred = preferred;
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
    })().timeout(
      const Duration(seconds: 3),
      onTimeout: () => throw StateError(
        'Resolver request $index not entered; observed ${requests.length}',
      ),
    );
    return requests[index];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'switch immediately, preserve intent and reject stale requests',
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
      // Registry locators can exceed the native download task ID limit. Music
      // selected by ID must keep the same platform name as list selections.
      const pluginId = 'test.switch-diagnosis';
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        pluginId,
        v2Fixture(
          id: 'test.switch-diagnosis',
          capabilities: ['entities.get', 'auth.status', 'auth.logout'],
          prelude: 'let release;let started=false;const finished=new Set();',
          handlers: r"""
        entities:{get:async({entity:t})=>{if(String(t.id).startsWith('slow-')&&!finished.has(t.id)){started=true;await new Promise(r=>{release=r;});finished.add(t.id);}return t;}},
        auth:{status:()=>started,logout:()=>{started=false;release();return true}}
      """,
        ),
      );
      final audio = _Audio();
      final handler = BakaAudioHandler(audioPlayer: audio);
      final resolver = _Resolver(bridge);
      PlayerService.init(handler, bridge, resolver: resolver);
      final service = PlayerService.instance;
      final intents = <bool>[];
      final intentSubscription = service.playingStream.listen(intents.add);
      addTearDown(() async {
        await service.clearQueue();
        await intentSubscription.cancel();
        await audio.dispose();
        await db.database.close();
        await directory.delete(recursive: true);
      });
      final tracks = [
        for (var id = 1; id <= 3; id++)
          Track(providerId: 'test.switch-diagnosis', id: id, title: 'Song $id'),
      ];
      final initial = service.playQueue(tracks);
      (await resolver.request(0)).succeed();
      await initial;
      expect(audio.audible, isTrue);
      expect(audio.installed, 'https://example.test/1');

      // New selection silences the old source before the resolver is entered.
      final beforePause = audio.pauses;
      final switching = service.playAt(1);
      final second = await resolver.request(1);
      expect(service.currentTrack.value?.id, 2);
      expect(handler.metadataTrack.value?.id, 1);
      expect(audio.installed, 'https://example.test/1');
      expect(audio.audible, isFalse);
      expect(service.isPlaying, isTrue); // Pending play intent, not old audio.
      expect(audio.pauses, beforePause + 1);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.loading,
      );
      expect(handler.playbackState.value.playing, isTrue);
      second.succeed();
      await switching;
      expect(audio.installed, 'https://example.test/2');
      expect(audio.pauses, beforePause + 2);

      // Resolution failure remains silent even when a previous source is installed.
      final failing = service.playAt(2);
      (await resolver.request(2)).result
          .completeError(StateError('source failed'));
      await failing;
      expect(service.playbackError.value, contains('source failed'));
      expect(service.currentTrack.value?.id, 3);
      expect(handler.metadataTrack.value?.id, 2);
      expect(audio.installed, 'https://example.test/2');
      expect(audio.audible, isFalse);

      // Pause during resolution changes the pending intent, not only old audio.
      final pausedSelection = service.playAt(0);
      final fourth = await resolver.request(3);
      await service.togglePlayPause();
      expect(audio.audible, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      expect(intents.last, isFalse);
      fourth.succeed();
      await pausedSelection;
      expect(audio.audible, isFalse);
      expect(service.isPlaying, isFalse);
      await handler.play();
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

      // System play/pause while resolving never revives the old source.
      final resumeSelection = service.playAt(1);
      final resume = await resolver.request(7);
      await handler.pause();
      expect(service.isPlaying, isFalse);
      await handler.play();
      expect(service.isPlaying, isTrue);
      expect(audio.audible, isFalse);
      resume.succeed();
      await resumeSelection;
      expect(audio.installed, 'https://example.test/2');
      expect(audio.audible, isTrue);

      // A pause after URL resolution but during native load is also retained.
      audio.loadGate = Completer<void>();
      audio.loadEntered = Completer<void>();
      final loadingSelection = service.playAt(2);
      (await resolver.request(8)).succeed();
      await audio.loadEntered!.future;
      await handler.pause();
      audio.loadGate!.complete();
      await loadingSelection;
      expect(audio.audible, isFalse);
      audio.loadEntered = null;
      audio.loadGate = null;

      // After failure, system play retries the selected song, not the old URL.
      final failedAgain = service.playAt(0);
      (await resolver.request(9)).result.completeError(StateError('retry me'));
      await failedAgain;
      final retry = handler.play();
      final retrySource = await resolver.request(10);
      expect(audio.audible, isFalse);
      expect(retrySource.track.id, 1);
      retrySource.succeed();
      await retry;
      expect(audio.installed, 'https://example.test/1');

      Future<void> waitForId() async {
        await (() async {
          while (await bridge.callProviderCapability(
                'test.switch-diagnosis',
                'auth.status',
                {},
              ) !=
              true) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
        })().timeout(const Duration(seconds: 3));
      }

      // Slow ID lookup is part of the same request lifetime as list selection.
      final slowId = service.playById(pluginId, 'slow-selection');
      await waitForId();
      expect(audio.audible, isFalse);
      final newer = service.playAt(1);
      (await resolver.request(11)).succeed();
      await newer;
      await bridge.callProviderCapability(
        'test.switch-diagnosis',
        'auth.logout',
        {},
      );
      await slowId;
      expect(service.currentTrack.value?.id, 2);
      expect(service.queueLength, 3);
      expect(resolver.requests.length, 12);

      final slowStop = service.playById(pluginId, 'slow-stop');
      await waitForId();
      await handler.stop(); // System stop must invalidate the request too.
      await bridge.callProviderCapability(
        'test.switch-diagnosis',
        'auth.logout',
        {},
      );
      await slowStop;
      expect(audio.audible, isFalse);
      expect(service.queueLength, 3);
      expect(resolver.requests.length, 12);

      // Pause in ID lookup carries through to native source loading.
      final pausedId = service.playById(pluginId, 'slow-paused');
      await waitForId();
      await handler.pause();
      await bridge.callProviderCapability(
        'test.switch-diagnosis',
        'auth.logout',
        {},
      );
      (await resolver.request(12)).succeed();
      await pausedId;
      expect(service.currentTrack.value?.id, 'slow-paused');
      expect(service.currentTrack.value?.providerId, 'test.switch-diagnosis');
      expect(
        service.currentTrack.value?.toPluginJson()['providerId'],
        'test.switch-diagnosis',
      );
      expect(service.queueLength, 4);
      expect(audio.audible, isFalse);
      expect(service.isPlaying, isFalse);

      // ID entry retains its existing error reporting contract.
      final badId = service.playById(pluginId, 'slow-paused');
      final badIdExpectation = expectLater(badId, throwsStateError);
      (await resolver.request(13)).result
          .completeError(StateError('bad ID source'));
      await badIdExpectation;
      expect(audio.audible, isFalse);
      expect(service.queueLength, 4);

      // Applying effects reloads the same selection and actual quality, and
      // carries position and paused intent through the asynchronous resolver.
      final ready = service.playAt(0);
      (await resolver.request(14)).succeed();
      await ready;
      await handler.pause();
      audio.cursor = const Duration(seconds: 17);
      final selected = service.currentTrack.value;
      final pausedReload = service.reloadAudioEffects();
      (await resolver.request(15)).succeed();
      await pausedReload;
      expect(service.currentTrack.value?.id, selected?.id);
      expect(audio.loadedPosition, const Duration(seconds: 17));
      expect(audio.audible, isFalse);
      expect(resolver.lastPreferred, '128k');
      await handler.play();
      final playingReload = service.reloadAudioEffects();
      (await resolver.request(16)).succeed();
      await playingReload;
      expect(audio.audible, isTrue);
      expect(service.currentTrack.value?.id, selected?.id);
    },
  );
}
