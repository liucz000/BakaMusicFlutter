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
import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;
import 'playback_restore_test.dart' show StartupResolver;

class _Library extends Fake implements LocalLibraryService {
  final reads = <String>[];
  final result = Completer<String?>();
  String trackId = 'track';
  bool available = true;

  @override
  Future<LocalAsset> asset(String id) async => LocalAsset.fromJson({
    'id': id,
    'trackId': trackId,
    'sourceId': 'source',
    'available': available,
    'metadataRevision': 0,
    'observed': {'locator': '/original/song.flac', 'size': 1},
  });

  @override
  Future<String?> resolveArtwork(String id) {
    reads.add(id);
    return result.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PlayerService player;
  late ControlledAudioPlayer audio;
  late StartupResolver resolver;
  const key = 'player.local.state.v1';
  final stored = jsonEncode({
    'queue': [
      {
        'providerId': Track.localProviderId,
        'kind': 'music',
        'id': 'track',
        'assetId': 'asset',
        'title': 'Restored song',
        'artist': 'Artist',
      },
    ],
    'index': 0,
    'positionMs': 42000,
    'loopMode': 'off',
    'shuffle': false,
  });
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({key: stored});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-cover-restore-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    final bridge = await RustBridge.ensureCore();
    audio = ControlledAudioPlayer();
    audio.loaded.complete(const Duration(minutes: 3));
    resolver = StartupResolver(bridge);
    final handler = BakaAudioHandler(audioPlayer: audio);
    PlayerService.init(
      handler,
      bridge,
      resolver: resolver,
      persistenceKey: key,
      localOnlyRestore: true,
    );
    player = PlayerService.instance;
    addTearDown(() async {
      player.setLocalMediaResolver(null);
      await audio.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    });
  });
  testWidgets('restored local cover appears without loading or playing audio', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await player.restoreFromPrefs();
    final restoredPosition = player.position;
    expect(player.currentTrack.value!.artwork, isNull);
    final snapshot = player.queueNotifier.value;
    final library = _Library();
    final lyricRevision = player.lyricSourceRevision.value;
    player.setLocalMediaResolver(LocalMediaResolver(library));
    expect(player.lyricSourceRevision.value, lyricRevision + 1);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: const MaterialApp(home: Scaffold(body: MiniPlayerBar())),
      ),
    );
    final cover = File('rust/crates/baka-ffi/tests/tag_fixtures/cover.png')
        .absolute;
    await tester.runAsync(
      () => precacheImage(
        ResizeImage.resizeIfNeeded(
          48,
          null,
          LocalArtworkFileImage(File.fromUri(cover.uri)),
        ),
        tester.element(find.byType(MiniPlayerBar)),
      ),
    );
    library.result.complete(cover.uri.toString());
    await tester.pumpAndSettle();
    expect(library.reads, ['asset']);
    expect(player.currentTrack.value!.artwork, cover.uri.toString());
    expect(
      tester.widget<TrackArtwork>(find.byType(TrackArtwork)).url,
      cover.uri.toString(),
    );
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    expect(player.queueNotifier.value, same(snapshot));
    expect(player.position, restoredPosition);
    expect(player.isPlaying, isFalse);
    expect(resolver.calls, 0);
    expect(audio.source, isNull);
    expect(audio.plays, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(key), stored);

    // The other initialization order must also work, without rebinding.
    await player.restoreFromPrefs();
    await tester.pumpAndSettle();
    expect(player.currentTrack.value!.artwork, cover.uri.toString());
    expect(library.reads, ['asset', 'asset']);

    for (final outcome in [
      'selection',
      'unbind',
      'failure',
      'none',
      'mismatch',
      'offline',
    ]) {
      player.setLocalMediaResolver(null);
      await player.restoreFromPrefs();
      final pending = _Library();
      if (outcome == 'mismatch') pending.trackId = 'different-track';
      if (outcome == 'offline') pending.available = false;
      player.setLocalMediaResolver(LocalMediaResolver(pending));
      await tester.pump();
      if (outcome == 'selection') {
        player.currentTrack.value = Track(
          providerId: Track.localProviderId,
          id: 'new-track',
          title: 'New selection',
          raw: {'assetId': 'new-asset'},
        );
      } else if (outcome == 'unbind') {
        player.setLocalMediaResolver(null);
      }
      if (outcome == 'failure') {
        pending.result.completeError(StateError('source_unavailable'));
      } else {
        pending.result.complete(
          outcome == 'none' ? null : cover.uri.toString(),
        );
      }
      await tester.pumpAndSettle();
      expect(player.currentTrack.value!.artwork, isNull, reason: outcome);
      expect(
        pending.reads,
        outcome == 'mismatch' || outcome == 'offline' ? isEmpty : ['asset'],
      );
      expect(player.position, restoredPosition);
      expect(player.playbackError.value, isNull);
      expect(tester.takeException(), isNull);
    }
    expect(audio.source, isNull);
    expect(audio.plays, 0);
    expect(resolver.calls, 0);
    expect(prefs.getString(key), stored);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
