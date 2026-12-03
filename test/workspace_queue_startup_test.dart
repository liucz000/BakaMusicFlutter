import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/playback_state_persistence.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  Duration progress = Duration.zero;
  Duration? initial;
  int loads = 0;
  int plays = 0;
  final played = Completer<void>();

  @override
  Duration get position => progress;

  @override
  Future<void> play() async {
    plays++;
    if (!played.isCompleted) played.complete();
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    loads++;
    initial = initialPosition;
    progress = initialPosition ?? Duration.zero;
    return const Duration(minutes: 3);
  }
}

class _Resolver extends QualityResolver {
  _Resolver(super.bridge);
  int requests = 0;
  bool unavailable = false;
  final tracks = <Track>[];
  final gate = Completer<void>();

  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) async {
    requests++;
    tracks.add(track);
    await gate.future;
    if (unavailable) throw StateError('local_source_unavailable');
    return ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(
        url: track.isLocal
            ? File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
                  .absolute
                  .uri
                  .toString()
            : 'https://example.test/audio',
      ),
      quality: '128k',
    );
  }
}

void _expectMigratedDraft(String? actual, String? previous) {
  final old = jsonDecode(previous!) as Map;
  final current = jsonDecode(actual!) as Map;
  expect(current['version'], 2);
  expect(current['checkpointId'], isA<String>());
  expect(current['queue'], [
    for (final item in old['queue'] as List)
      if (item['raw'] is Map)
        {...item['raw'] as Map, 'providerId': item['platform'], 'kind': 'music'}
      else
        item,
  ]);
  for (final key in ['index', 'positionMs', 'loopMode', 'shuffle']) {
    expect(
      current[key],
      old[key] ??
          (key == 'loopMode'
              ? 'off'
              : key == 'shuffle'
              ? false
              : 0),
    );
  }
}

void main() {
  runWorkspaceQueueStartupTest();
}

void runWorkspaceQueueStartupTest({
  bool autoplay = true,
  bool online = true,
  bool localOwner = false,
  bool unavailable = false,
}) {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'workspace startup autoplay=$autoplay online=$online local=$localOwner unavailable=$unavailable',
    () async {
      final local = jsonEncode({
        'queue': [
          {
            'platform': Track.localProviderId,
            'raw': {
              'id': 'local-track',
              'assetId': 'local-asset',
              'title': 'Local',
            },
          },
        ],
        'index': 0,
        'positionMs': 8000,
      });
      SharedPreferences.setMockInitialValues({
        PlaybackStatePersistence.localPrefsKey: local,
        PlaybackStatePersistence.prefsKey: jsonEncode({
          'queue': [
            {
              'platform': 'test',
              'raw': {'id': 1, 'title': 'Online one'},
            },
            {
              'platform': 'test',
              'raw': {'id': 2, 'title': 'Online two'},
            },
          ],
          'index': 1,
          'positionMs': 42000,
          'loopMode': 'all',
          'shuffle': true,
        }),
        PlaybackStatePersistence.queueOwnerPrefsKey: jsonEncode({
          'version': 1,
          'workspace': localOwner ? 'local' : 'online',
        }),
        PlayerService.autoPlayOnStartupKey: autoplay,
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp(
        'baka-queue-startup-',
      );
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final db = await LibraryDb.open();
      final bridge = await RustBridge.ensure({});
      final policy = WorkspaceService.native(bridge, localBootstrap: true);
      await policy.restore();
      await policy.unlock(confirmed: true);
      expect(policy.snapshot!.networkAllowed, false);
      final audio = _Audio();
      final resolver = _Resolver(bridge);
      resolver.unavailable = unavailable;
      final handler = BakaAudioHandler(audioPlayer: audio);
      PlayerService.init(
        handler,
        bridge,
        resolver: resolver,
        workspace: policy,
        workspaceQueues: true,
        localOnlyRestore: true,
      );
      final player = PlayerService.instance;
      addTearDown(() async {
        await player.clearQueue();
        await audio.dispose();
        await db.database.close();
        policy.dispose();
        await directory.delete(recursive: true);
      });
      await player.restoreFromPrefs();
      final owner = localOwner ? WorkspaceMode.local : WorkspaceMode.online;
      final savedPosition = Duration(seconds: localOwner ? 8 : 42);
      final ownerKey = localOwner
          ? PlaybackStatePersistence.localPrefsKey
          : PlaybackStatePersistence.prefsKey;
      final otherKey = localOwner
          ? PlaybackStatePersistence.prefsKey
          : PlaybackStatePersistence.localPrefsKey;
      final prefs = await SharedPreferences.getInstance();
      final otherDraft = prefs.getString(otherKey);
      expect(player.queueNotifier.value.workspace, owner);
      expect(player.queueNotifier.value.currentIndex, localOwner ? 0 : 1);
      expect(player.currentTrack.value!.id, localOwner ? 'local-track' : 2);
      expect(player.position, savedPosition);
      expect(player.shuffle, !localOwner);
      expect(player.loopMode, localOwner ? BakaLoopMode.off : BakaLoopMode.all);
      expect(resolver.requests, 0);
      expect(audio.loads, 0);
      expect(audio.plays, 0);
      await handler.pause();
      expect(
        jsonDecode(prefs.getString(ownerKey)!)['positionMs'],
        savedPosition.inMilliseconds,
      );
      _expectMigratedDraft(prefs.getString(otherKey), otherDraft);
      if (online) await policy.switchMode(WorkspaceMode.online);
      expect(player.currentTrack.value!.id, localOwner ? 'local-track' : 2);
      expect(player.position, savedPosition);
      expect(resolver.requests, 0);
      player.autoplayAfterWorkspaceStartup();
      player.autoplayAfterWorkspaceStartup();
      expect(audio.plays, 0);
      expect(audio.loads, 0);
      if (!autoplay || (!online && !localOwner)) {
        expect(resolver.requests, 0);
        await policy.switchMode(WorkspaceMode.online);
        player.autoplayAfterWorkspaceStartup();
        expect(resolver.requests, 0);
        resolver.gate.complete();
        await handler.play();
      } else if (unavailable) {
        resolver.gate.complete();
        for (
          var attempt = 0;
          attempt < 100 && player.playbackError.value == null;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(
          player.playbackError.value,
          contains('local_source_unavailable'),
        );
        expect(resolver.requests, 1);
        expect(resolver.tracks.single.isLocal, true);
        expect(audio.loads, 0);
        expect(audio.plays, 0);
        expect(player.currentTrack.value!.id, 'local-track');
        expect(player.queueNotifier.value.tracks, hasLength(1));
        expect(player.position, savedPosition);
        _expectMigratedDraft(prefs.getString(otherKey), otherDraft);
        return;
      } else {
        resolver.gate.complete();
        try {
          await audio.played.future.timeout(const Duration(seconds: 3));
        } on TimeoutException {
          fail('Startup playback did not begin: ${player.playbackError.value}');
        }
      }
      expect(player.playbackError.value, isNull);
      expect(resolver.requests, 1);
      expect(resolver.tracks.single.isLocal, localOwner);
      expect(audio.initial, savedPosition);
      expect(audio.plays, 1);
      audio.progress = const Duration(seconds: 57);
      await handler.pause();
      player.autoplayAfterWorkspaceStartup();
      expect(audio.plays, 1);
      final progressKey = localOwner
          ? PlaybackStatePersistence.localProgressPrefsKey
          : PlaybackStatePersistence.progressPrefsKey;
      expect(jsonDecode(prefs.getString(progressKey)!)['positionMs'], 57000);
      final checkpoint = prefs.getString(ownerKey)!;
      expect(
        jsonDecode(prefs.getString(progressKey)!)['checkpointId'],
        jsonDecode(checkpoint)['checkpointId'],
      );
      audio.progress = const Duration(seconds: 58);
      await handler.pause();
      expect(prefs.getString(ownerKey), checkpoint);
      expect(jsonDecode(prefs.getString(progressKey)!)['positionMs'], 58000);
      expect(
        jsonDecode(
          prefs.getString(PlaybackStatePersistence.queueOwnerPrefsKey)!,
        )['workspace'],
        owner.name,
      );
      _expectMigratedDraft(prefs.getString(otherKey), otherDraft);
    },
  );
}
