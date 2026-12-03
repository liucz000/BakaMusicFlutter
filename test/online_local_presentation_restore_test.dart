import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/rust/download_tags.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/playback_state_persistence.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  runOnlineLocalPresentationRestoreTest();
}

void runOnlineLocalPresentationRestoreTest({bool workspaceQueues = false}) {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'online queue restores local presentation without play (workspaces=$workspaceQueues)',
    () async {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      final bridge = await RustBridge.ensureCore();
      final directory = await Directory.systemTemp.createTemp(
        'baka-online-local-',
      );
      addTearDown(() => directory.delete(recursive: true));
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      addTearDown(() async => (await LibraryDb.open()).database.close());
      final originals = await Directory('${directory.path}/originals').create();
      final file = File('${originals.path}/song.flac');
      await file.writeAsBytes(
        await File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
            .readAsBytes(),
      );
      final cover = await File(
        'rust/crates/baka-ffi/tests/tag_fixtures/cover.png',
      ).readAsBytes();
      await writeDownloadTags(
        path: file.path,
        title: 'Original title',
        artist: 'Original artist',
        album: 'Original album',
        lyrics: '[00:01.00]Restored embedded lyric',
        cover: cover,
      );
      final nativeDirectory = '${directory.path}/library';
      await Directory(nativeDirectory).create();
      var library = await LocalLibraryService.open(
        bridge: bridge,
        directory: nativeDirectory,
      );
      var source = await library.registerSource(
        label: 'Originals',
        kind: LocalSourceKind.directory,
        grantRef: 'fixture',
      );
      source = await library.setSourceAvailability(
        source: source.id,
        generation: source.generation,
        availability: LocalSourceAvailability.available,
      );
      final root = await library.bindDirectoryImport(
        source: source.id,
        generation: source.generation,
        grantRef: 'fixture',
        directory: originals.path,
      );
      final scan = await library.startDirectoryImport(
        source: source.id,
        directory: root,
      );
      var sequence = '0';
      while (true) {
        final step = await library.stepDirectoryImport(
          scan,
          sequence: sequence,
        );
        sequence = step.nextSequence;
        if (step.complete) break;
      }
      await library.releaseDirectoryImport(scan);
      final asset = (await library.page(source.id)).single;
      await library.close();

      final saved = jsonEncode({
        'queue': [
          {
            'providerId': Track.localProviderId,
            'kind': 'music',
            'id': asset.trackId,
            'assetId': asset.id,
            'title': 'Stale title',
            'artist': 'Stale artist',
            'album': 'Stale album',
            'duration': 999,
          },
        ],
        'index': 0,
        'loopMode': 'off',
        'shuffle': false,
        'positionMs': 42000,
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('player.state.v1', saved);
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
        policy = WorkspaceService.native(bridge);
        await policy.restore();
        addTearDown(policy.dispose);
        await prefs.setString(
          PlaybackStatePersistence.queueOwnerPrefsKey,
          jsonEncode({'version': 1, 'workspace': 'online'}),
        );
      }
      final audio = ControlledAudioPlayer();
      audio.loaded.complete(const Duration(seconds: 1));
      var openings = 0;
      var fail = true;
      Completer<void>? openingGate;
      var opened = false;
      PlayerService.init(
        BakaAudioHandler(audioPlayer: audio),
        bridge,
        workspace: policy,
        workspaceQueues: workspaceQueues,
        prepareLocalPlayback: () async {
          openings++;
          await openingGate?.future;
          if (fail) throw StateError('fixture_unavailable');
          library = await LocalLibraryService.open(
            bridge: bridge,
            directory: nativeDirectory,
          );
          opened = true;
          final restoredSource = await library.source(source.id);
          await library.bindDirectoryImport(
            source: restoredSource.id,
            generation: restoredSource.generation,
            grantRef: 'fixture',
            directory: originals.path,
          );
          PlayerService.instance.setLocalMediaResolver(
            LocalMediaResolver(library),
          );
        },
      );
      final player = PlayerService.instance;
      Future<void> waitForPresentation() async {
        final ready = Completer<void>();
        void observe() {
          final track = player.currentTrack.value;
          if (track?.id == asset.trackId &&
              track?.title == 'Original title' &&
              track?.artwork != null &&
              !ready.isCompleted) {
            ready.complete();
          }
        }

        player.currentTrack.addListener(observe);
        try {
          observe();
          await ready.future.timeout(const Duration(seconds: 5));
        } finally {
          player.currentTrack.removeListener(observe);
        }
      }

      addTearDown(() async {
        player.setLocalMediaResolver(null);
        if (opened) await library.close();
        await audio.dispose();
      });

      if (!workspaceQueues) {
        // An unavailable library preserves the queue and remains retryable.
        await player.restoreFromPrefs();
        expect(openings, 1);
        expect(player.currentTrack.value!.title, 'Stale title');
        expect(player.playbackError.value, isNull);
        expect(prefs.getString('player.state.v1'), saved);
      }
      final expectedOpenings = workspaceQueues ? 1 : 2;
      fail = false;
      openingGate = Completer<void>();
      final restoring = player.restoreFromPrefs();
      for (var i = 0; i < 200 && openings < expectedOpenings; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(openings, expectedOpenings);
      expect(bridge.localLyricLoader, isNull);
      expect(audio.source, isNull);
      final savedPosition = player.position;
      final presentation = waitForPresentation();
      openingGate.complete();
      await restoring;
      await presentation;

      final track = player.currentTrack.value!;
      expect(track.id, asset.trackId);
      expect(track.raw['assetId'], asset.id);
      expect(track.raw['localQuality'], 'HR');
      expect(track.title, 'Original title');
      expect(track.artists, ['Original artist']);
      expect(track.album, 'Original album');
      expect(track.durationMs, isNot(999000));
      expect(track.artwork, isNotNull);
      expect(
        await File.fromUri(Uri.parse(track.artwork!)).readAsBytes(),
        cover,
      );
      expect(
        (await bridge.getLyric(track)).rawLrc,
        contains('Restored embedded lyric'),
      );
      expect(
        await LibraryService.instance.localLibraryFor(track),
        same(library),
      );
      expect(player.isPlaying, isFalse);
      expect(player.position, savedPosition);
      if (workspaceQueues) {
        expect(policy!.snapshot!.activeMode, WorkspaceMode.online);
        expect(player.queueNotifier.value.workspace, WorkspaceMode.online);
      }
      expect(audio.source, isNull);
      expect(
        [audio.plays, audio.pauses, audio.stops, audio.seeks],
        [0, 0, 0, 0],
      );
      expect(prefs.getString('player.state.v1'), saved);

      if (workspaceQueues) return; // Native workspace restore is one-shot.
      await player.restoreFromPrefs();
      await waitForPresentation();
      expect(openings, 2, reason: 'An already bound library is reused');
      expect(player.currentTrack.value!.title, 'Original title');

      // Online-only restores must keep local initialization lazy.
      player.setLocalMediaResolver(null);
      await prefs.setString(
        'player.state.v1',
        jsonEncode({
          'queue': [
            {
              'providerId': 'fixture.online',
              'kind': 'music',
              'id': 7,
              'title': 'Online song',
            },
          ],
          'index': 0,
          'positionMs': 0,
          'loopMode': 'off',
          'shuffle': false,
        }),
      );
      await player.restoreFromPrefs();
      expect(openings, 2);
      expect(player.currentTrack.value!.title, 'Online song');
    },
  );
}
