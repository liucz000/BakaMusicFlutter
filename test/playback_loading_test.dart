import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/player/artwork_network.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

class ControlledAudioPlayer extends AudioPlayer {
  final loaded = Completer<Duration?>();
  final loadStarted = Completer<void>();
  Duration? initial;
  AudioSource? source;
  var pauses = 0;
  var plays = 0;
  var seeks = 0;
  var stops = 0;
  @override
  Future<void> stop() async {
    stops++;
    if (!loaded.isCompleted) {
      loaded.completeError(StateError('load interrupted'));
    }
  }

  @override
  Future<void> pause() async {
    pauses++;
  }

  @override
  Future<void> play() {
    plays++;
    return Completer<void>().future;
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    seeks++;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) {
    source = audioSource;
    initial = initialPosition;
    loadStarted.complete();
    return loaded.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
  });
  final track = Track(platform: 'test', id: 1, title: 'Song');
  final source = MediaSource(
    url: 'https://example.test/audio',
    headers: {'Referer': 'https://example.test'},
  );

  test(
    'load carries initial position and returns after issuing play',
    () async {
      final player = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: player);
      final loading = handler.playTrack(
        track,
        source,
        initialPosition: const Duration(seconds: 42),
      );
      await player.loadStarted.future;
      expect(player.pauses, 1);
      expect(player.initial, const Duration(seconds: 42));
      expect((player.source as UriAudioSource).headers, source.headers);
      player.loaded.complete(const Duration(minutes: 3));
      await loading.timeout(const Duration(seconds: 1));
      expect(player.plays, 1);
      expect(player.seeks, 0);
      await player.dispose();
    },
  );

  test('superseded or video-suspended load never starts playback', () async {
    for (final video in [false, true]) {
      final player = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: player);
      var current = true;
      final loading = handler.playTrack(
        track,
        source,
        isCurrent: () => current,
      );
      await player.loadStarted.future;
      if (video) {
        handler.setVideoSuspended(true);
      } else {
        current = false;
      }
      player.loaded.complete(const Duration(minutes: 3));
      await loading;
      expect(player.plays, 0);
      await player.dispose();
    }
  });

  test('late metadata updates keep the loaded URL and playback intact', () async {
    final player = ControlledAudioPlayer();
    final handler = BakaAudioHandler(audioPlayer: player);
    final loading = handler.playTrack(track, source);
    await player.loadStarted.future;
    player.loaded.complete(const Duration(minutes: 3));
    await loading;
    handler.updateTrackMetadata(
      Track(platform: 'test', id: 1, title: 'Updated'),
    );
    expect(handler.mediaItem.value?.title, 'Updated');
    expect(handler.mediaItem.value?.id, source.url);
    expect((player.source as UriAudioSource).uri.toString(), source.url);
    expect(player.plays, 1);
    expect(player.stops, 0);
    await player.dispose();
  });

  test(
    'local media artwork rejects remote metadata and preserves device covers',
    () async {
      Track local(String url) => Track(
        platform: Track.localPlatform,
        id: 'local-art',
        title: 'Local',
        artwork: url,
      );
      for (final url in [
        'https://example.test/cover.jpg',
        'http://example.test/cover.jpg',
        '//example.test/cover.jpg',
        'file://server/share/cover.jpg',
        'file:////server/share/cover.jpg',
        'file:///folder%5c%5cserver/cover.jpg',
        'relative-cover.jpg',
      ]) {
        expect(artworkUrlForTrack(local(url)), isNull, reason: url);
      }
      const cover = 'file:///music/cover.jpg';
      expect(artworkUrlForTrack(local(cover)), cover);
      const remote = 'https://example.test/online.jpg';
      expect(
        artworkUrlForTrack(
          Track(platform: 'test', id: 1, title: 'Online', artwork: remote),
        ),
        remote,
      );

      final player = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: player);
      final loading = handler.playTrack(
        local(remote),
        MediaSource(url: 'file:///music/song.wav'),
      );
      await player.loadStarted.future;
      player.loaded.complete(const Duration(minutes: 3));
      await loading;
      expect(handler.mediaItem.value?.artUri, isNull);
      handler.updateTrackMetadata(local(cover));
      expect(handler.mediaItem.value?.artUri, Uri.parse(cover));
      handler.updateTrackMetadata(local(remote));
      expect(handler.mediaItem.value?.artUri, isNull);
      expect(player.plays, 1);
      await player.dispose();
    },
  );

  test(
    'pending platform load can be interrupted without waiting for buffering',
    () async {
      final player = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: player);
      final loading = handler.playTrack(track, source);
      final interrupted = expectLater(loading, throwsStateError);
      await player.loadStarted.future;
      await handler.cancelPendingLoad();
      await interrupted;
      expect(player.stops, 1);
      expect(player.plays, 0);
      await handler.cancelPendingLoad();
      expect(player.stops, 1);
      await player.dispose();
    },
  );
}
