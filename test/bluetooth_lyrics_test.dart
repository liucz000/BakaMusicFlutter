import 'dart:async';

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/bluetooth_lyric_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final lines = [
    LyricLine(
      startTime: const Duration(seconds: 1),
      text: '完整第一行',
      lineDuration: const Duration(seconds: 2),
      words: [
        LyricWord(
          startTime: const Duration(seconds: 1),
          duration: const Duration(seconds: 1),
          text: '完整',
        ),
        LyricWord(
          startTime: const Duration(seconds: 2),
          duration: const Duration(seconds: 1),
          text: '第一行',
        ),
      ],
    ),
    LyricLine(
      startTime: const Duration(seconds: 4),
      text: '第二行',
      lineDuration: const Duration(seconds: 2),
    ),
  ];
  late List<String?> sent;
  late BluetoothLyricPublisher publisher;
  setUp(() {
    sent = [];
    publisher = BluetoothLyricPublisher(sent.add);
  });
  tearDown(() => publisher.dispose());

  test('word lyrics publish one complete line, only at line changes', () async {
    await publisher.load(() async => lines);
    for (var ms = 0; ms <= 2900; ms += 100) {
      publisher.update(Duration(milliseconds: ms), 0, ready: true);
    }
    expect(sent, ['完整第一行']);
    publisher.update(const Duration(seconds: 3), 0, ready: true);
    publisher.update(const Duration(seconds: 4), 0, ready: true);
    publisher.update(const Duration(seconds: 6), 0, ready: true);
    expect(sent, ['完整第一行', null, '第二行', null]);
  });

  test(
    'seeks, negative/positive offsets and paused snapshots select full rows',
    () async {
      await publisher.load(() async => lines);
      publisher.update(const Duration(seconds: 4), 0, ready: true);
      publisher.update(const Duration(seconds: 1), 0, ready: true);
      publisher.update(Duration.zero, 1000, ready: true);
      publisher.update(Duration.zero, -1000, ready: true);
      expect(sent, ['第二行', '完整第一行', null]);
    },
  );

  test(
    'buffering/stop and disable clear lyrics; pending loads stay invalidated',
    () async {
      await publisher.load(() async => lines);
      publisher.update(const Duration(seconds: 1), 0, ready: true);
      publisher.update(const Duration(seconds: 1), 0, ready: false);
      expect(sent, ['完整第一行', null]);
      final pending = Completer<List<LyricLine>>();
      final load = publisher.load(() => pending.future);
      publisher.reset();
      pending.complete(lines);
      await load;
      publisher.update(const Duration(seconds: 1), 0, ready: true);
      expect(sent, ['完整第一行', null]);
    },
  );

  test(
    'late old-track load and failures never replace the new track',
    () async {
      final old = Completer<List<LyricLine>>();
      final load = publisher.load(() => old.future);
      await publisher.load(() async => [lines.last]);
      old.complete(lines);
      await load;
      publisher.update(const Duration(seconds: 1), 0, ready: true);
      expect(sent, isEmpty);
      publisher.update(const Duration(seconds: 4), 0, ready: true);
      await publisher.load(() async => throw StateError('offline'));
      publisher.update(const Duration(seconds: 4), 0, ready: true);
      expect(sent, ['第二行', null]);
    },
  );

  test(
    'native vocal timeline prefers the main line to overlapping backing',
    () async {
      await publisher.load(
        () async => [
          LyricLine(
            startTime: const Duration(seconds: 1),
            text: '背景',
            isBG: true,
            lineDuration: const Duration(seconds: 2),
          ),
          lines.first,
        ],
      );
      publisher.update(const Duration(seconds: 1), 0, ready: true);
      expect(sent, ['完整第一行']);
    },
  );

  test(
    'metadata keeps identity/artwork/duration, restores title, no audio reload',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      final audio = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: audio);
      final track = Track(
        platform: 'test',
        id: 1,
        title: '歌曲',
        artists: ['歌手'],
        album: '专辑',
        artwork: 'https://example.test/cover',
        durationMs: 120000,
      );
      final loading = handler.playTrack(
        track,
        MediaSource(url: 'https://example.test/audio'),
        autoPlay: false,
      );
      await audio.loadStarted.future;
      expect(handler.metadataTrack.value, isNull);
      audio.loaded.complete(const Duration(minutes: 2));
      await loading;
      final original = handler.mediaItem.value!;
      handler.setBluetoothLyric('整行歌词');
      handler.setBluetoothLyric('整行歌词');
      final item = handler.mediaItem.value!;
      expect(item.title, '整行歌词');
      expect(item.id, original.id);
      expect(item.artist, original.artist);
      expect(item.album, original.album);
      expect(item.artUri, original.artUri);
      expect(item.artHeaders, original.artHeaders);
      expect(item.duration, original.duration);
      handler.updateTrackMetadata(Track(platform: 'test', id: 1, title: '新歌名'));
      expect(handler.mediaItem.value!.title, '整行歌词');
      handler.setBluetoothLyric(null);
      expect(handler.mediaItem.value!.title, '新歌名');
      expect(audio.plays, 0);
      expect(audio.stops, 0);
      expect(audio.seeks, 0);
      await audio.dispose();
    },
  );
}
