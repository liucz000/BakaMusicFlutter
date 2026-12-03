import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _LocalStreamHttp extends HttpOverrides {}

class _Audio extends AudioPlayer {
  final processing = StreamController<ProcessingState>.broadcast();
  int stops = 0;
  bool audible = false;
  @override
  Stream<ProcessingState> get processingStateStream => processing.stream;
  final sources = <String>[];
  Duration? initial;
  @override
  bool get playing => audible;
  @override
  Duration get position => const Duration(seconds: 12);
  @override
  Future<void> play() async {
    audible = true;
  }

  @override
  Future<void> pause() async {
    audible = false;
  }

  @override
  Future<void> stop() async {
    stops++;
    audible = false;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    sources.add((source as UriAudioSource).uri.toString());
    initial = initialPosition;
    return const Duration(minutes: 3);
  }
}

class _Resolver extends QualityResolver {
  _Resolver(super.bridge);
  final tracks = <Track>[];
  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) async {
    tracks.add(track);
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

String _saved(String platform, Object id, {String? assetId}) => jsonEncode({
  'queue': [
    {
      'platform': platform,
      'raw': {'id': id, 'title': 'Same title', 'assetId': ?assetId},
    },
  ],
  'index': 0,
  'positionMs': 8000,
  'shuffle': false,
  'loopMode': 'off',
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('managed drafts restore silently, follow source keys, and survive view switching', () async {
    const localKey = 'player.local.state.v1', onlineKey = 'player.state.v1';
    final legacy = _saved('test', 1);
    SharedPreferences.setMockInitialValues({
      localKey: _saved(
        Track.localProviderId,
        'local-track',
        assetId: 'local-asset',
      ),
      onlineKey: legacy,
      PlayerService.autoPlayOnStartupKey: true,
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-queue-drafts-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final bridge = await RustBridge.ensure({});
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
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
    await player.restoreFromPrefs();
    addTearDown(() async {
      await player.clearQueue();
      await audio.processing.close();
      await audio.dispose();
      await db.database.close();
      policy.dispose();
      await directory.delete(recursive: true);
    });
    expect(resolver.tracks, isEmpty);
    expect(audio.sources, isEmpty);
    expect(audio.audible, false);
    expect(player.position, const Duration(seconds: 8));
    expect(player.queueNotifier.value.current!.id, 'local-track');
    expect(player.workspaceDraft(WorkspaceMode.online).current!.id, 1);
    final before = player.queueNotifier.value.current;
    await expectLater(
      player.playWorkspaceDraft(WorkspaceMode.online),
      throwsA(isA<RustBridgeException>()),
    );
    expect(player.queueNotifier.value.current!.id, before!.id);
    expect(resolver.tracks, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    await handler.pause();
    expect(jsonDecode(prefs.getString(localKey)!)['positionMs'], 8000);
    expect(
      jsonDecode(prefs.getString('player.queue.owner.v1')!)['workspace'],
      'local',
    );
    final migrated = jsonDecode(prefs.getString(onlineKey)!) as Map;
    expect(migrated['version'], 2);
    expect(migrated['checkpointId'], isA<String>());
    expect(migrated['queue'], [
      {'providerId': 'test', 'kind': 'music', 'id': 1, 'title': 'Same title'},
    ]);
    expect(migrated['index'], 0);
    expect(migrated['positionMs'], 8000);
    expect(migrated['loopMode'], 'off');
    expect(migrated['shuffle'], false);
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    expect(player.queueNotifier.value.current!.id, 'local-track');
    expect(resolver.tracks, isEmpty);
    await player.playWorkspaceDraft(WorkspaceMode.online);
    await handler.pause();
    expect(audio.initial, const Duration(seconds: 8));
    expect(
      jsonDecode(prefs.getString('player.queue.owner.v1')!)['workspace'],
      'online',
    );
    expect(jsonDecode(prefs.getString(onlineKey)!)['queue'][0]['id'], 1);
    expect(
      jsonDecode(prefs.getString(localKey)!)['queue'][0]['assetId'],
      'local-asset',
    );
    await policy.switchMode(WorkspaceMode.local);
    expect(player.queueNotifier.value.current!.providerId, 'test');
    expect(audio.audible, false);
    final onlineBeforeLocal = prefs.getString(onlineKey);
    await player.playWorkspaceDraft(WorkspaceMode.local);
    await handler.pause();
    expect(player.playbackError.value, isNull);
    final client = _LocalStreamHttp().createHttpClient(null)
      ..findProxy = (_) => 'DIRECT';
    try {
      // Preparation exposes the original through a leased local stream.
      final response = await (await client.getUrl(
        Uri.parse(audio.sources.last),
      )).close();
      expect(response.statusCode, HttpStatus.ok);
      final bytes = await response.fold<List<int>>([], (bytes, chunk) {
        bytes.addAll(chunk);
        return bytes;
      });
      expect(
        bytes,
        await File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
            .readAsBytes(),
      );
    } finally {
      client.close(force: true);
    }
    expect(player.queueNotifier.value.current!.id, 'local-track');
    expect(prefs.getString(onlineKey), onlineBeforeLocal);
    expect(player.workspaceDraft(WorkspaceMode.online).current!.id, 1);
    // Editing an inactive online draft never installs or replaces actual audio.
    final installs = audio.sources.length;
    await player.insertNext(
      Track(providerId: 'test', id: '1', title: 'Same title'),
    );
    expect(audio.sources.length, installs);
    expect(player.queueNotifier.value.current!.id, 'local-track');
    expect(
      player.workspaceDraft(WorkspaceMode.online).tracks.map((t) => t.id),
      [1, '1'],
    );
    // Actual platform completion stops the single local song, without
    // reinstalling a source or discarding either workspace's listening context.
    await handler.play();
    expect(audio.audible, true);
    final stopsBefore = audio.stops;
    final requestsBefore = resolver.tracks.length;
    final installedBeforeCompletion = audio.sources.length;
    final untouchedOnline = prefs.getString(onlineKey);
    audio.processing.add(ProcessingState.completed);
    await pumpEventQueue();
    expect(audio.stops, stopsBefore + 1);
    expect(audio.audible, false);
    expect(audio.sources.length, installedBeforeCompletion);
    expect(resolver.tracks.length, requestsBefore);
    expect(player.queueNotifier.value.current!.id, 'local-track');
    expect(
      player.workspaceDraft(WorkspaceMode.online).tracks.map((t) => t.id),
      [1, '1'],
    );
    expect(prefs.getString(onlineKey), untouchedOnline);
    expect(player.position, Duration.zero);
    expect(jsonDecode(prefs.getString(localKey)!)['positionMs'], 0);
    await handler.play();
    expect(audio.audible, true);
    expect(audio.initial, Duration.zero);
    expect(player.queueNotifier.value.current!.id, 'local-track');
  });
}
