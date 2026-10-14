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
    await gate.future;
    return ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(url: 'https://example.test/audio'),
      quality: '128k',
    );
  }
}

void main() {
  runWorkspaceQueueStartupTest();
}

void runWorkspaceQueueStartupTest({bool autoplay = true, bool online = true}) {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'workspace startup autoplay=$autoplay online=$online preserves progress',
    () async {
      final local = jsonEncode({
        'queue': [
          {
            'platform': Track.localPlatform,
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
          'workspace': 'online',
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
      expect(player.queueNotifier.value.workspace, WorkspaceMode.online);
      expect(player.queueNotifier.value.currentIndex, 1);
      expect(player.currentTrack.value!.id, 2);
      expect(player.position, const Duration(seconds: 42));
      expect(player.shuffle, true);
      expect(player.loopMode, BakaLoopMode.all);
      expect(resolver.requests, 0);
      expect(audio.loads, 0);
      expect(audio.plays, 0);
      await handler.pause();
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(
          prefs.getString(PlaybackStatePersistence.prefsKey)!,
        )['positionMs'],
        42000,
      );
      expect(prefs.getString(PlaybackStatePersistence.localPrefsKey), local);
      if (online) await policy.switchMode(WorkspaceMode.online);
      expect(player.currentTrack.value!.id, 2);
      expect(player.position, const Duration(seconds: 42));
      expect(resolver.requests, 0);
      player.autoplayAfterWorkspaceStartup();
      player.autoplayAfterWorkspaceStartup();
      expect(audio.plays, 0);
      expect(audio.loads, 0);
      if (!autoplay || !online) {
        expect(resolver.requests, 0);
        await policy.switchMode(WorkspaceMode.online);
        player.autoplayAfterWorkspaceStartup();
        expect(resolver.requests, 0);
        resolver.gate.complete();
        await handler.play();
      } else {
        resolver.gate.complete();
        await audio.played.future.timeout(const Duration(seconds: 3));
      }
      expect(resolver.requests, 1);
      expect(audio.initial, const Duration(seconds: 42));
      expect(audio.plays, 1);
      audio.progress = const Duration(seconds: 57);
      await handler.pause();
      player.autoplayAfterWorkspaceStartup();
      expect(audio.plays, 1);
      expect(
        jsonDecode(
          prefs.getString(PlaybackStatePersistence.prefsKey)!,
        )['positionMs'],
        57000,
      );
      expect(
        jsonDecode(
          prefs.getString(PlaybackStatePersistence.queueOwnerPrefsKey)!,
        )['workspace'],
        'online',
      );
      expect(prefs.getString(PlaybackStatePersistence.localPrefsKey), local);
    },
  );
}
