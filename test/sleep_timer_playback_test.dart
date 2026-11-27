import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_service.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/rust/sleep_timer.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/sleep_timer_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

class SleepResolver extends QualityResolver {
  SleepResolver(super.bridge);
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) async {
    started.complete();
    await release.future;
    return ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: track,
      source: MediaSource(url: 'https://example.test/audio'),
      quality: '320k',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native sleep timer ABI starts, replaces, polls and cancels', () {
    expect(NativeSleepTimer.command(30), inInclusiveRange(1799000, 1800000));
    expect(NativeSleepTimer.command(15), inInclusiveRange(899000, 900000));
    expect(NativeSleepTimer.command(0), inInclusiveRange(899000, 900000));
    expect(() => NativeSleepTimer.command(181), throwsStateError);
    expect(NativeSleepTimer.command(-1), -1);
    expect(NativeSleepTimer.command(0), -1);
  });

  test(
    'real playback saves progress before exit and invalidates a pending load',
    () async {
      const key = 'player.local.state.v1';
      SharedPreferences.setMockInitialValues({
        key: jsonEncode({
          'queue': [
            {
              'platform': 'test',
              'raw': {'id': 1, 'title': 'Sleep song'},
            },
          ],
          'index': 0,
          'positionMs': 42000,
          'loopMode': 'off',
          'shuffle': false,
        }),
      });
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.audio_session'),
        (_) async => null,
      );
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp('baka-sleep-');
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final db = await LibraryDb.open();
      final bridge = await RustBridge.ensure({});
      final audio = ControlledAudioPlayer()
        ..loaded.complete(const Duration(minutes: 3));
      final resolver = SleepResolver(bridge);
      PlayerService.init(
        BakaAudioHandler(audioPlayer: audio),
        bridge,
        resolver: resolver,
        persistenceKey: key,
      );
      final player = PlayerService.instance;
      await player.restoreFromPrefs();
      final prefs = await SharedPreferences.getInstance();
      var exits = 0;
      messenger.setMockMethodCallHandler(
        const MethodChannel('cc.baka.music/background'),
        (call) async {
          expect(call.method, 'finishForSleep');
          expect(SleepTimerService.instance.busy, isTrue);
          await player.handler.play();
          expect(audio.plays, 0);
          expect(audio.stops, greaterThan(0));
          if (exits == 0) {
            expect(jsonDecode(prefs.getString(key)!)['positionMs'], 42000);
          }
          exits++;
          return null;
        },
      );
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      Future<void> expire() async {
        SleepTimerService.instance.start(1);
        NativeSleepTimer.command(-1);
        await SleepTimerService.instance.check();
      }

      await expire();
      expect(exits, 1);
      await player.restoreFromPrefs();
      expect(player.position, const Duration(seconds: 42));
      expect(audio.plays, 0);
      final pending = player.playQueue([
        Track(providerId: 'test', id: 2, title: 'Pending'),
      ]);
      await resolver.started.future;
      await expire();
      resolver.release.complete();
      await pending;
      expect(exits, 2);
      expect(audio.plays, 0);
      expect(audio.source, isNull);
      await audio.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    },
  );

  test(
    'sleep hides desktop lyrics without changing saved preferences',
    () async {
      SharedPreferences.setMockInitialValues({
        'desktopLyrics.v1': '{"enabled":true,"opacity":0.3}',
      });
      final commands = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DesktopLyricService.channel, (call) async {
            commands.add(call.method);
            return null;
          });
      final service = DesktopLyricService.forTesting();
      await service.hideForSleep();
      expect(commands, ['hide']);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('desktopLyrics.v1'),
        '{"enabled":true,"opacity":0.3}',
      );
    },
  );
}
