import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

class StartupResolver extends QualityResolver {
  StartupResolver(super.bridge);
  final gate = Completer<void>();
  var calls = 0;
  final requestedQualities = <String?>[];

  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) async {
    calls++;
    requestedQualities.add(preferred);
    await gate.future;
    return ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(url: 'https://example.test/audio'),
      quality: '320k',
    );
  }
}

const isolatedKey = 'player.local.state.v1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'restored position survives mode changes, stop and another restore',
    () async {
      SharedPreferences.setMockInitialValues({
        'player.state.v1': 'legacy online queue untouched',
        isolatedKey: jsonEncode({
          'queue': [
            {
              'platform': 'test',
              'raw': {'id': 1, 'title': 'Song'},
            },
          ],
          'index': 0,
          'positionMs': 42000,
          'loopMode': 'off',
          'shuffle': false,
          'lastPlaybackQuality': {
            'providerId': 'test',
            'kind': 'music',
            'id': 1,
            'quality': 'flac',
          },
        }),
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp('baka-resume-');
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final db = await LibraryDb.open();
      final bridge = await RustBridge.ensure({});
      final audio = ControlledAudioPlayer();
      audio.loaded.complete(const Duration(minutes: 3));
      final handler = BakaAudioHandler(audioPlayer: audio);
      final resolver = StartupResolver(bridge);
      PlayerService.init(
        handler,
        bridge,
        resolver: resolver,
        persistenceKey: isolatedKey,
      );
      final player = PlayerService.instance;
      await player.restoreFromPrefs();
      expect(player.position.inMilliseconds, 42000);
      expect(audio.plays, 0);
      expect(player.autoPlayOnStartupNotifier.value, false);
      expect(resolver.calls, 0);
      expect(player.lastPlayedQualityNotifier.value, 'flac');
      final restoredSnapshot = player.queueNotifier.value;
      await player.cycleLoopMode();
      expect(player.queueNotifier.value.tracks, same(restoredSnapshot.tracks));
      await player.toggleShuffle();
      expect(player.queueNotifier.value.tracks, same(restoredSnapshot.tracks));
      await player.setLyricOffset(player.currentTrack.value!, 100);
      expect(player.queueNotifier.value.tracks, same(restoredSnapshot.tracks));
      expect(player.lyricOffsetMs.value, 100);
      expect(() => restoredSnapshot.tracks.clear(), throwsUnsupportedError);
      await player.stop();
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString(isolatedKey)!);
      expect(saved['positionMs'], 42000);
      await player.restoreFromPrefs();
      expect(player.position.inMilliseconds, 42000);
      await player.setAutoPlayOnStartup(true);
      expect(prefs.getBool(PlayerService.autoPlayOnStartupKey), true);
      await player.restoreFromPrefs().timeout(const Duration(seconds: 1));
      expect(audio.plays, 0); // Source resolution does not block restore.
      resolver.gate.complete();
      await audio.loadStarted.future.timeout(const Duration(seconds: 2));
      expect(audio.initial, const Duration(seconds: 42));
      for (var i = 0; i < 100 && audio.plays == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(audio.plays, 1);
      expect(resolver.requestedQualities, ['flac']);
      await player.setAutoPlayOnStartup(false);
      expect(prefs.getBool(PlayerService.autoPlayOnStartupKey), false);
      await player.clearQueue();
      expect(restoredSnapshot.tracks.single.id, 1);
      expect(player.queueNotifier.value.tracks, isEmpty);
      expect(jsonDecode(prefs.getString(isolatedKey)!)['positionMs'], 0);
      await player.setAutoPlayOnStartup(true);
      await player.restoreFromPrefs();
      expect(resolver.calls, 1); // Empty queues never start playback.
      await prefs.setString(isolatedKey, '{broken');
      await player.restoreFromPrefs();
      expect(resolver.calls, 1);
      await prefs.remove(isolatedKey);
      await player.restoreFromPrefs();
      expect(player.autoPlayOnStartupNotifier.value, true);
      expect(resolver.calls, 1);
      expect(
        prefs.getString('player.state.v1'),
        'legacy online queue untouched',
      );
      await audio.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    },
  );
}
