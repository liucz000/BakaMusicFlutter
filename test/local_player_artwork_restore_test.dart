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
import 'package:baka_music/services/workspace_service.dart';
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
  final metadataReads = <String>[];
  Completer<LocalAudioMetadata>? metadataGate;
  String trackId = 'track';
  bool available = true;

  @override
  Future<LocalAudioMetadata> resolveMetadata(String id) {
    metadataReads.add(id);
    return metadataGate?.future ??
        Future.value(
          LocalAudioMetadata.fromJson({
            'status': 'parsed',
            'artists': [],
            'quality': 'SQ',
          }),
        );
  }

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
  // Run each restore branch in a fresh isolate because PlayerService is global.
  const workspaceQueues = bool.fromEnvironment('restore.workspace');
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
    final workspace = workspaceQueues ? WorkspaceService.native(bridge) : null;
    await workspace?.restore();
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
      workspaceQueues: workspaceQueues,
      workspace: workspace,
    );
    player = PlayerService.instance;
    addTearDown(() async {
      player.setLocalMediaResolver(null);
      await audio.dispose();
      workspace?.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    });
  });
  testWidgets('restored local cover appears without loading or playing audio', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cover = File('rust/crates/baka-ffi/tests/tag_fixtures/cover.png')
        .absolute;
    if (workspaceQueues) {
      // Native workspace restore is one-shot: hold its first presentation read.
      final pending = _Library()
        ..metadataGate = Completer<LocalAudioMetadata>();
      player.setLocalMediaResolver(LocalMediaResolver(pending));
      var restored = false;
      final restoring = player.restoreFromPrefs().then((_) => restored = true);
      await tester.pump();
      expect(
        restored,
        isTrue,
        reason: 'workspace restore must not wait for tags',
      );
      await restoring;
      final snapshot = player.queueNotifier.value;
      expect(snapshot.workspace, WorkspaceMode.local);
      expect(player.currentTrack.value!.title, 'Restored song');
      expect(pending.metadataReads, ['asset']);
      expect(pending.reads, isEmpty);
      pending.metadataGate!.complete(
        LocalAudioMetadata.fromJson({
          'status': 'parsed',
          'title': 'Embedded title',
          'quality': 'HR',
          'artists': ['Embedded artist'],
        }),
      );
      await tester.pump();
      expect(pending.reads, ['asset']);
      expect(player.currentTrack.value!.artwork, isNull);
      pending.result.complete(cover.uri.toString());
      await tester.pump();
      expect(player.currentTrack.value!.title, 'Embedded title');
      expect(player.currentTrack.value!.raw['localQuality'], 'HR');
      expect(player.currentTrack.value!.artists, ['Embedded artist']);
      expect(player.currentTrack.value!.artwork, cover.uri.toString());
      expect(player.queueNotifier.value, same(snapshot));
      expect(player.position, const Duration(seconds: 42));
      expect(player.isPlaying, isFalse);
      expect(audio.source, isNull);
      expect(audio.plays, 0);
      expect(resolver.calls, 0);
      expect(player.playbackError.value, isNull);
      expect((await SharedPreferences.getInstance()).getString(key), stored);
      return;
    }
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
    expect(player.currentTrack.value!.raw['localQuality'], 'SQ');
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

    // A bound library must not make silent queue restoration wait for tags or
    // artwork. Keep both reads held so early completion is deterministic.
    for (final staleAt in [null, 'metadata', 'artwork']) {
      player.setLocalMediaResolver(null);
      player.currentTrack.value = null;
      final pending = _Library()
        ..metadataGate = Completer<LocalAudioMetadata>();
      player.setLocalMediaResolver(LocalMediaResolver(pending));
      var restored = false;
      final restoring = player.restoreFromPrefs().then((_) => restored = true);
      await tester.pump();
      expect(restored, isTrue, reason: 'restore must not wait for tags');
      await restoring;
      expect(pending.metadataReads, ['asset']);
      expect(pending.reads, isEmpty);
      expect(player.currentTrack.value!.title, 'Restored song');
      expect(player.position, restoredPosition);
      final restoredQueue = player.queueNotifier.value;
      final replacement = Track(
        providerId: Track.localProviderId,
        id: 'replacement',
        title: 'New selection',
        raw: {'assetId': 'replacement-asset'},
      );
      if (staleAt == 'metadata') player.currentTrack.value = replacement;
      pending.metadataGate!.complete(
        LocalAudioMetadata.fromJson({
          'status': 'parsed',
          'title': 'Embedded title',
          'quality': 'HR',
          'artists': ['Embedded artist'],
          'album': 'Embedded album',
          'durationMs': 123000,
        }),
      );
      await tester.pump();
      if (staleAt == 'metadata') {
        expect(pending.reads, isEmpty);
      } else {
        expect(pending.reads, ['asset']);
        expect(restored, isTrue, reason: 'restore must not wait for artwork');
      }
      if (staleAt == 'artwork') player.currentTrack.value = replacement;
      pending.result.complete(cover.uri.toString());
      await tester.pump();
      if (staleAt == null) {
        expect(player.currentTrack.value!.title, 'Embedded title');
        expect(player.currentTrack.value!.raw['localQuality'], 'HR');
        expect(player.currentTrack.value!.artists, ['Embedded artist']);
        expect(player.currentTrack.value!.album, 'Embedded album');
        expect(player.currentTrack.value!.durationMs, 123000);
        expect(player.currentTrack.value!.artwork, cover.uri.toString());
      } else {
        expect(player.currentTrack.value, same(replacement));
        expect(player.currentTrack.value!.raw['localQuality'], isNull);
      }
      expect(player.queueNotifier.value, same(restoredQueue));
      expect(player.position, restoredPosition);
      expect(player.isPlaying, isFalse);
      expect(audio.source, isNull);
      expect(audio.plays, 0);
      expect(resolver.calls, 0);
      expect(player.playbackError.value, isNull);
      expect(prefs.getString(key), stored);
      expect(tester.takeException(), isNull);
    }
  });
}
