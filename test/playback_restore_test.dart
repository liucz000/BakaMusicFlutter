import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/playback_state_persistence.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'restored position survives mode changes, stop and another restore',
    () async {
      SharedPreferences.setMockInitialValues({
        PlaybackStatePersistence.prefsKey: jsonEncode({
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
      PlayerService.init(handler, bridge);
      final player = PlayerService.instance;
      await player.restoreFromPrefs();
      expect(player.position.inMilliseconds, 42000);
      expect(audio.plays, 0);
      await player.cycleLoopMode();
      await player.toggleShuffle();
      await player.stop();
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(
        prefs.getString(PlaybackStatePersistence.prefsKey)!,
      );
      expect(saved['positionMs'], 42000);
      await player.restoreFromPrefs();
      expect(player.position.inMilliseconds, 42000);
      await player.clearQueue();
      expect(
        jsonDecode(
          prefs.getString(PlaybackStatePersistence.prefsKey)!,
        )['positionMs'],
        0,
      );
      await audio.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    },
  );
}
