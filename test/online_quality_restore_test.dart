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
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  int loads = 0, pauses = 0, plays = 0, stops = 0;
  Completer<void>? loadGate;
  Completer<void>? loadEntered;

  @override
  Future<void> pause() async => pauses++;
  @override
  Future<void> play() async => plays++;
  @override
  Future<void> stop() async => stops++;
  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    loads++;
    loadEntered?.complete();
    await loadGate?.future;
    return const Duration(minutes: 3);
  }
}

class _Request {
  _Request(this.track, this.preferred);
  final Track track;
  final String preferred;
  final result = Completer<ResolvedMedia>();
  void succeed(String quality) => result.complete(
    ResolvedMedia(
      requestedTrack: track,
      // A fallback source has a different identity from the selected request.
      resolvedTrack: Track(
        providerId: 'alternate',
        id: track.id,
        title: 'Source',
      ),
      source: MediaSource(url: 'https://example.test/audio'),
      quality: quality,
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
    final request = _Request(track, preferred ?? preferredQuality);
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

void main() => runOnlineQualityRestoreTest();

void runOnlineQualityRestoreTest({bool workspaceQueues = false}) {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('remembered actual quality restores silently and stays identity scoped '
      '(workspaces=$workspaceQueues)', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({
      'playback.preferredQuality': 'master',
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('baka-quality-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final bridge = await RustBridge.ensure({});
    final first = Track(providerId: 'test', id: 1, title: 'First');
    final second = Track(providerId: 'test', id: '1', title: 'Typed identity');
    bridge.playbackQueue({
      'command': 'replace',
      'tracks': [first.toPluginJson(), second.toPluginJson()],
      'index': 0,
    });
    bridge.playbackQueue({
      'command': 'qualityRecord',
      'track': first.toPluginJson(),
      'quality': '320k',
    });
    final saved = bridge.playbackQueue({
      'command': 'queuePersist',
      'key': PlaybackStatePersistence.prefsKey,
      'positionMs': 42000,
    });
    final prefs = await SharedPreferences.getInstance();
    for (final write in saved['writes'] as List) {
      await prefs.setString(write['key'] as String, write['encoded'] as String);
    }
    bridge.playbackQueue({'command': 'clear'});
    expect(
      bridge.playbackQueue({'command': 'snapshot'})['lastPlayedQuality'],
      isNull,
    );
    WorkspaceService? policy;
    if (workspaceQueues) {
      await prefs.setString(
        WorkspaceService.preferenceKey,
        jsonEncode({
          'version': 1,
          'onlineUnlocked': true,
          'startupMode': 'online',
          'lastMode': 'online',
        }),
      );
      await prefs.setString(
        PlaybackStatePersistence.queueOwnerPrefsKey,
        jsonEncode({'version': 1, 'workspace': 'online'}),
      );
      policy = WorkspaceService.native(bridge);
      await policy.restore();
    }
    final audio = _Audio();
    final resolver = _Resolver(bridge);
    PlayerService.init(
      BakaAudioHandler(audioPlayer: audio),
      bridge,
      resolver: resolver,
      workspace: policy,
      workspaceQueues: workspaceQueues,
    );
    final player = PlayerService.instance;
    addTearDown(() async {
      await player.clearQueue();
      await audio.dispose();
      policy?.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    });
    await player.restoreFromPrefs();
    expect(player.currentTrack.value!.id, 1);
    expect(player.lastPlayedQualityNotifier.value, '320k');
    expect(player.activeQualityNotifier.value, isNull);
    expect(player.preferredQuality, 'master');
    expect(resolver.requests, isEmpty);
    expect([audio.loads, audio.plays, audio.pauses, audio.stops], [0, 0, 0, 0]);
    await player.setPreferredQuality('flac');
    expect(player.lastPlayedQualityNotifier.value, '320k');
    await player.reorder(0, 1);
    expect(player.currentTrack.value!.id, 1);
    expect(player.lastPlayedQualityNotifier.value, '320k');

    // Resume requests the remembered tier even after a global preference change.
    final resumed = player.togglePlayPause();
    final resumeRequest = await resolver.request(0);
    expect(resumeRequest.preferred, '320k');
    // If unavailable, normal resolver fallback can supply a different actual tier.
    resumeRequest.succeed('192k');
    await resumed;
    expect(player.lastPlayedQualityNotifier.value, '192k');
    expect(player.activeQualityNotifier.value, '192k');
    expect(player.preferredQuality, 'flac');

    // Equal-looking numeric and string IDs must not share the remembered tier.
    final failing = player.playAt(0);
    final failedRequest = await resolver.request(1);
    expect(failedRequest.preferred, 'flac');
    expect(player.lastPlayedQualityNotifier.value, isNull);
    failedRequest.result.completeError(StateError('source unavailable'));
    await failing;
    expect(player.lastPlayedQualityNotifier.value, isNull);

    // A stale resolver completion cannot overwrite the newly selected track.
    final stale = player.playAt(0);
    final staleRequest = await resolver.request(2);
    final current = player.playAt(1);
    final currentRequest = await resolver.request(3);
    staleRequest.succeed('hires');
    await stale;
    expect(player.lastPlayedQualityNotifier.value, '192k');

    // Resolution is insufficient: retain the old tier until source installation.
    audio.loadEntered = Completer<void>();
    audio.loadGate = Completer<void>();
    currentRequest.succeed('hires');
    await audio.loadEntered!.future.timeout(const Duration(seconds: 3));
    expect(player.lastPlayedQualityNotifier.value, '192k');
    audio.loadGate!.completeError(StateError('audio load failed'));
    await current;
    expect(player.lastPlayedQualityNotifier.value, '192k');

    audio.loadGate = Completer<void>();
    audio.loadEntered = Completer<void>();
    final staleLoad = player.playAt(1);
    (await resolver.request(4)).succeed('hires');
    await audio.loadEntered!.future.timeout(const Duration(seconds: 3));
    final superseding = player.playAt(0);
    final supersedingRequest = await resolver.request(5);
    audio.loadGate!.complete();
    await staleLoad;
    expect(player.lastPlayedQualityNotifier.value, isNull);
    supersedingRequest.result.completeError(StateError('source unavailable'));
    await superseding;

    audio.loadGate = null;
    audio.loadEntered = null;
    final success = player.playAt(1);
    final successfulRequest = await resolver.request(6);
    expect(player.lastPlayedQualityNotifier.value, '192k');
    successfulRequest.succeed('128k');
    await success;
    expect(player.lastPlayedQualityNotifier.value, '128k');
    expect(player.activeQualityNotifier.value, '128k');
    expect(player.preferredQuality, 'flac');
    final persisted = jsonDecode(
      prefs.getString(PlaybackStatePersistence.prefsKey)!,
    );
    expect(persisted['lastPlaybackQuality']['providerId'], 'test');
    expect(persisted['lastPlaybackQuality']['id'], 1);
    expect(persisted['lastPlaybackQuality']['quality'], '128k');
    await player.clearQueue();
    expect(player.lastPlayedQualityNotifier.value, isNull);
  });
}
