import 'dart:async';

import 'support/v2_fixture.dart';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_playback_binding.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  Duration? soughtPosition;
  Completer<void>? seekGate;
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
    soughtPosition = position;
    await seekGate?.future;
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

class StalledLoadAudioPlayer extends ControlledAudioPlayer {
  var loads = 0;

  @override
  Future<void> stop() async {
    stops++;
    // Simulate a native load whose reply arrives even after stop.
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    loads++;
    if (loads == 1) return loaded.future;
    return const Duration(minutes: 3);
  }
}

class DurationAudioPlayer extends ControlledAudioPlayer {
  final durations = StreamController<Duration?>.broadcast(sync: true);

  @override
  Stream<Duration?> get durationStream => durations.stream;

  @override
  Future<void> dispose() async {
    await durations.close();
    await super.dispose();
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
  final track = Track(providerId: 'test', id: 1, title: 'Song');
  final source = MediaSource(
    url: 'https://example.test/audio',
    headers: {'Referer': 'https://example.test'},
  );

  test(
    'timed out source releases loading and cannot start after retry',
    () async {
      final player = StalledLoadAudioPlayer();
      final handler = BakaAudioHandler(
        audioPlayer: player,
        sourceLoadTimeout: const Duration(milliseconds: 10),
      );
      try {
        await expectLater(
          handler.playTrack(track, source),
          throwsA(isA<TimeoutException>()),
        );
        expect(player.stops, 1);
        expect(player.plays, 0);
        expect(handler.audioInfo.value['stage'], 'failed');
        await handler.playTrack(track, source);
        expect(player.plays, 1);
        expect(handler.metadataTrack.value, track);
        player.loaded.complete(const Duration(minutes: 3));
        await Future<void>.delayed(Duration.zero);
        expect(player.plays, 1);
        expect(handler.audioInfo.value['stage'], 'ready');
      } finally {
        await handler.closeMediaArtwork();
        await player.dispose();
      }
    },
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

  test(
    'native DTS prepares its seek map before restoring an interior position',
    () async {
      final player = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: player);
      final loading = handler.playTrack(
        track,
        MediaSource(
          url: 'https://example.test/native.wav',
          audioInfo: {'decoder': 'baka-dtsx-rust'},
        ),
        initialPosition: const Duration(seconds: 197),
        autoPlay: false,
      );
      await player.loadStarted.future;
      expect(player.initial, Duration.zero);
      expect(player.seeks, 0);
      player.loaded.complete(const Duration(minutes: 4));
      await loading;
      expect(player.soughtPosition, const Duration(seconds: 197));
      expect(player.plays, 0);
      await player.dispose();
    },
  );

  test(
    'superseded native DTS load cannot seek the replacement source',
    () async {
      final player = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: player);
      var current = true;
      final loading = handler.playTrack(
        track,
        MediaSource(
          url: 'https://example.test/native.wav',
          audioInfo: {'decoder': 'baka-dtsx-rust'},
        ),
        initialPosition: const Duration(seconds: 197),
        isCurrent: () => current,
      );
      await player.loadStarted.future;
      current = false;
      player.loaded.complete(const Duration(minutes: 4));
      await loading;
      expect(player.seeks, 0);
      expect(player.plays, 0);
      await player.dispose();
    },
  );

  test(
    'native DTS deferred seek shares the cancellable source deadline',
    () async {
      final player = ControlledAudioPlayer()..seekGate = Completer<void>();
      final handler = BakaAudioHandler(
        audioPlayer: player,
        sourceLoadTimeout: const Duration(milliseconds: 30),
      );
      final loading = handler.playTrack(
        track,
        MediaSource(
          url: 'https://example.test/native.wav',
          audioInfo: {'decoder': 'baka-dtsx-rust'},
        ),
        initialPosition: const Duration(seconds: 197),
      );
      final failed = expectLater(loading, throwsA(isA<TimeoutException>()));
      await player.loadStarted.future;
      player.loaded.complete(const Duration(minutes: 4));
      await failed;
      expect(player.stops, 1);
      expect(player.plays, 0);
      player.seekGate!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(player.plays, 0);
      await player.dispose();
    },
  );

  test(
    'search duration is correct before loading and accepts measured duration',
    () async {
      for (final metadata in [
        {'duration': '04:29'},
        {'interval': 269},
        {'duration': '269'},
      ]) {
        final player = DurationAudioPlayer();
        final handler = BakaAudioHandler(audioPlayer: player);
        final searchTrack = Track.fromJson({
          'id': 1,
          'title': 'Song',
          ...metadata,
        }, providerId: 'qq');
        final loading = handler.playTrack(searchTrack, source);
        await player.loadStarted.future;
        expect(handler.mediaItem.value?.duration, const Duration(seconds: 269));
        player.durations.add(const Duration(seconds: 269));
        expect(handler.mediaItem.value?.duration, const Duration(seconds: 269));
        player.loaded.complete(const Duration(seconds: 269));
        await loading;
        player.durations.add(const Duration(seconds: 270));
        expect(handler.mediaItem.value?.duration, const Duration(seconds: 270));
        await player.dispose();
      }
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

  test(
    'late metadata updates keep the loaded URL and playback intact',
    () async {
      final player = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: player);
      final loading = handler.playTrack(track, source);
      await player.loadStarted.future;
      player.loaded.complete(const Duration(minutes: 3));
      await loading;
      handler.updateTrackMetadata(
        Track(providerId: 'test', id: 1, title: 'Updated'),
      );
      expect(handler.mediaItem.value?.title, 'Updated');
      expect(
        handler.mediaItem.value?.id,
        BakaAudioHandler.systemMediaId(track),
      );
      expect((player.source as UriAudioSource).uri.toString(), source.url);
      expect(player.plays, 1);
      expect(player.stops, 0);
      await player.dispose();
    },
  );

  test(
    'local media artwork rejects remote metadata and preserves device covers',
    () async {
      Track local(String url) => Track(
        providerId: Track.localProviderId,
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
          Track(providerId: 'test', id: 1, title: 'Online', artwork: remote),
        ),
        remote,
      );

      final player = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: player);
      final loading = handler.playTrack(
        local(remote),
        MediaSource(url: 'http://127.0.0.1/prepared-song.wav'),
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

  test(
    'source confirmation runs after load and before platform play',
    () async {
      final player = ControlledAudioPlayer();
      final handler = BakaAudioHandler(audioPlayer: player);
      var confirmed = false;
      final loading = handler.playTrack(
        track,
        source,
        onSourceLoaded: (selected) {
          expect(selected.url, source.url);
          expect(player.plays, 0);
          confirmed = true;
        },
      );
      await player.loadStarted.future;
      expect(confirmed, false);
      player.loaded.complete(const Duration(minutes: 3));
      await loading;
      expect(confirmed, true);
      expect(player.plays, 1);
      await player.dispose();
    },
  );

  test('a rejected source confirmation never issues platform play', () async {
    final player = ControlledAudioPlayer();
    final handler = BakaAudioHandler(audioPlayer: player);
    final loading = handler.playTrack(
      track,
      source,
      onSourceLoaded: (_) {
        throw StateError('native_installation_expired');
      },
    );
    final failed = expectLater(loading, throwsStateError);
    await player.loadStarted.future;
    player.loaded.complete(const Duration(minutes: 3));
    await failed;
    expect(player.plays, 0);
    expect(handler.audioInfo.value['stage'], 'failed');
    await player.dispose();
  });

  test(
    'actual loaded source acknowledgement enables native current selection',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensureCore();
      final policy = WorkspaceService.native(bridge);
      await policy.restore();
      await policy.unlock(confirmed: true);
      await policy.switchMode(WorkspaceMode.online);
      final binding = WorkspacePlaybackBinding(policy: policy, bridge: bridge);
      final plugins = WorkspacePluginBinding(policy: policy, bridge: bridge);
      final player = ControlledAudioPlayer();
      addTearDown(() async {
        await policy.fault();
        binding.dispose();
        plugins.dispose();
        policy.dispose();
        await player.dispose();
      });
      await bridge.importPlugin(
        'source-install.js',
        v2Fixture(
          id: 'test.source-install',
          capabilities: ['media.resolve'],
          metadata: {
            'supportedQualities': ['128k'],
          },
          handlers: r"""
        media:{resolve:async({entity:t})=>({url:'https://example.test/'+t.id+'.wav'})}
      """,
        ),
      );
      final original = Track(
        providerId: 'test.source-install',
        id: 7,
        title: 'Song',
      );
      final token = bridge.beginPlaybackRequest();
      final resolved = await QualityResolver(bridge).resolveDetailed(
        original,
        token: token,
        preferred: '128k',
        fallback: false,
      );
      final handler = BakaAudioHandler(audioPlayer: player);
      final loading = handler.playTrack(
        original,
        resolved.source,
        onSourceLoaded: (selected) {
          expect(player.plays, 0);
          bridge.acknowledgePlaybackSource(original, selected, token: token);
        },
      );
      await player.loadStarted.future;
      player.loaded.complete(const Duration(minutes: 3));
      await loading;
      expect(player.plays, 1);
      final prepared = await bridge.callEntry('', '__workspace', [
        {
          'version': 1,
          'command': {
            'op': 'prepare',
            'transition': {
              'type': 'continueCurrent',
              'playbackSession': token.toString(),
            },
          },
        },
      ]) as Map;
      expect(prepared['networkAllowed'], false);
      expect((prepared['currentStream'] as Map)['track'], {
        'providerId': original.providerId,
        'kind': 'music',
        'id': original.id,
      });
    },
  );
}
