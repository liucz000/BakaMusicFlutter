import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/playback_state_persistence.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Audio extends AudioPlayer {
  Duration progress = const Duration(seconds: 10);
  @override
  Duration get position => progress;
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real service retries failed writes and preserves a queued replacement',
    () async {
      const queueKey = 'flutter.${PlaybackStatePersistence.localPrefsKey}';
      const progressKey =
          'flutter.${PlaybackStatePersistence.localProgressPrefsKey}';
      final durable = <String, Object>{
        queueKey: jsonEncode({
          'queue': [
            {
              'platform': Track.localProviderId,
              'raw': {'id': 'song', 'assetId': 'asset', 'title': 'Song'},
            },
          ],
          'index': 0,
          'positionMs': 10000,
        }),
      };
      var failProgress = false;
      var checkpointWrites = 0;
      Completer<void>? entered, release;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/shared_preferences');
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = (call.arguments as Map?)?.cast<String, Object?>();
        if (call.method == 'getAll') return Map<String, Object>.of(durable);
        if (call.method.startsWith('set')) {
          final key = args!['key'] as String;
          if (key == queueKey) checkpointWrites++;
          if (key == progressKey && failProgress) {
            failProgress = false;
            return false;
          }
          if (key == progressKey && release != null) {
            entered!.complete();
            final gate = release!;
            release = null;
            await gate.future;
          }
          durable[key] = args['value']!;
          return true;
        }
        if (call.method == 'remove') {
          return durable.remove(args!['key']) != null;
        }
        throw StateError('Unexpected preferences operation: ${call.method}');
      });
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.audio_session'),
        (_) async => null,
      );
      SharedPreferences.resetStatic();
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp('baka-progress-');
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final db = await LibraryDb.open();
      final bridge = await RustBridge.ensure({});
      final policy = WorkspaceService.native(bridge, localBootstrap: true);
      await policy.restore();
      final audio = _Audio();
      final handler = BakaAudioHandler(audioPlayer: audio);
      PlayerService.init(
        handler,
        bridge,
        workspace: policy,
        workspaceQueues: true,
      );
      final player = PlayerService.instance;
      addTearDown(() async {
        await player.clearQueue();
        await audio.dispose();
        await db.database.close();
        policy.dispose();
        await directory.delete(recursive: true);
        messenger.setMockMethodCallHandler(channel, null);
      });
      await player.restoreFromPrefs();
      expect(player.position.inMilliseconds, 10000);

      failProgress = true;
      await handler.pause();
      expect(checkpointWrites, 1);
      expect(durable.containsKey(progressKey), false);
      await handler.pause();
      expect(
        checkpointWrites,
        2,
        reason: 'failed sidecar write cannot acknowledge the checkpoint',
      );
      await player.stop(resumePosition: const Duration(seconds: 11));
      expect(checkpointWrites, 2);
      expect(jsonDecode(durable[progressKey]! as String)['positionMs'], 11000);

      entered = Completer<void>();
      final gate = Completer<void>();
      release = gate;
      final olderSave = player.stop(
        resumePosition: const Duration(seconds: 12),
      );
      await entered.future.timeout(const Duration(seconds: 3));
      final replacementSave = player.clearQueue();
      gate.complete();
      await Future.wait([olderSave, replacementSave]);
      expect(checkpointWrites, greaterThanOrEqualTo(3));
      final replacementWrites = checkpointWrites;
      await handler.pause();
      expect(checkpointWrites, replacementWrites);
      final checkpoint = jsonDecode(durable[queueKey]! as String);
      final progress = jsonDecode(durable[progressKey]! as String);
      expect(checkpoint['queue'], isEmpty);
      expect(progress['checkpointId'], checkpoint['checkpointId']);
      expect(progress['positionMs'], 0);
    },
  );
}
