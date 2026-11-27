import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/services/library_service.dart';

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/bluetooth_lyric_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

class _LocalAudio extends ControlledAudioPlayer {
  @override
  ProcessingState get processingState => ProcessingState.ready;
  @override
  Duration get position => const Duration(seconds: 2);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('shared service starts once with corrupt preference and local lyrics never request a plugin', () async {
    SharedPreferences.setMockInitialValues({
      BluetoothLyricService.preferenceKey: 'corrupt',
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-bluetooth-startup-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final database = await LibraryDb.open();
    addTearDown(() async {
      await database.database.close();
      if (!p.isWithin(
        Directory.systemTemp.absolute.path,
        directory.absolute.path,
      )) {
        throw StateError('unexpected test directory');
      }
      await directory.delete(recursive: true);
    });
    final bridge = await RustBridge.ensureCore();
    var pluginRequests = 0;
    bridge.pluginPermitProvider = () async {
      pluginRequests++;
      throw StateError('online disabled');
    };
    var lyricRequests = 0;
    Completer<LyricText>? pending;
    bridge.localLyricLoader = (_) async {
      lyricRequests++;
      if (pending != null) return pending.future;
      return LyricText(
        rawLrc: '',
        systemLrc: '[00:01.000]System lyric',
        parsedLines: [
          LyricLine(startTime: const Duration(seconds: 1), text: '本地歌词'),
        ],
      );
    };
    final audio = _LocalAudio();
    final handler = BakaAudioHandler(audioPlayer: audio);
    PlayerService.init(handler, bridge, localOnlyRestore: true);
    final player = PlayerService.instance;
    final service = BluetoothLyricService.instance;
    try {
      final first = service.initialize();
      expect(service.initialize(), same(first));
      await first;
      expect(service.enabled.value, isTrue);
      expect(lyricRequests, 0);
      expect(audio.source, isNull);
      final track = Track(
        providerId: Track.localProviderId,
        id: 'original-asset',
        title: '原歌名',
      );
      player.currentTrack.value = track;
      final loading = handler.playTrack(
        track,
        MediaSource(url: 'file:///original-song.flac'),
        autoPlay: false,
      );
      await audio.loadStarted.future;
      audio.loaded.complete(const Duration(minutes: 3));
      await loading;
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(handler.mediaItem.value!.title, '本地歌词');
      expect(lyricRequests, 1);
      expect(
        handler.mediaItem.value!.extras!['_bakaOriginLyric'],
        '[00:01.000]System lyric',
      );
      expect(pluginRequests, 0);
      final originalSource = audio.source;
      await service.setEnabled(false);
      expect(handler.mediaItem.value!.title, '原歌名');
      expect(
        handler.mediaItem.value!.extras!['_bakaOriginLyric'],
        '[00:01.000]System lyric',
      );
      expect(lyricRequests, 1);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          BluetoothLyricService.preferenceKey,
        ),
        false,
      );
      pending = Completer<LyricText>();
      await service.setEnabled(true);
      await Future<void>.delayed(Duration.zero);
      expect(lyricRequests, 1);
      expect(handler.mediaItem.value!.title, '本地歌词');
      // A source refresh can complete while title lyrics are disabled.
      player.lyricSourceRevision.value++;
      await Future<void>.delayed(Duration.zero);
      expect(lyricRequests, 2);
      await service.setEnabled(false);
      pending.complete(
        LyricText(
          rawLrc: '',
          systemLrc: '[00:01.00]Refreshed system lyric',
          parsedLines: [
            LyricLine(startTime: const Duration(seconds: 1), text: '迟到旧歌词'),
          ],
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(handler.mediaItem.value!.title, '原歌名');
      expect(
        handler.mediaItem.value!.extras!['_bakaOriginLyric'],
        '[00:01.00]Refreshed system lyric',
      );
      expect(audio.source, same(originalSource));
      expect(audio.plays, 0);
      expect(audio.seeks, 0);
      expect(audio.stops, 0);
      expect(pluginRequests, 0);
    } finally {
      await service.setEnabled(false);
      bridge.localLyricLoader = null;
      bridge.pluginPermitProvider = null;
      await audio.dispose();
    }
  });
}
