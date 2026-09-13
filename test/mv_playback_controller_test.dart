import 'dart:async';

import 'package:baka_music/data/model/music_video.dart';
import 'package:baka_music/services/mv_playback_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class FakeVideoPlatform extends VideoPlayerPlatform {
  int nextId = 0;
  final sources = <int, DataSource>{};
  final positions = <int, Duration>{};
  final volumes = <int, double>{};
  final events = <int, StreamController<VideoEvent>>{};
  final disposed = <int>[];
  final playing = <int>{};
  final failUrls = <String>{};
  final mixingOptions = <bool>[];

  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = nextId++;
    sources[id] = options.dataSource;
    positions[id] = Duration.zero;
    final stream = events[id] = StreamController<VideoEvent>();
    if (failUrls.contains(options.dataSource.uri)) {
      stream.addError(
        PlatformException(code: 'unavailable', message: 'fixture unavailable'),
      );
    } else {
      stream.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(minutes: 3),
          size: const Size(1920, 1080),
        ),
      );
    }
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async {
    disposed.add(playerId);
    playing.remove(playerId);
    await events[playerId]?.close();
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {
    mixingOptions.add(mixWithOthers);
  }

  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {
    volumes[playerId] = volume;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> play(int playerId) async {
    playing.add(playerId);
  }

  @override
  Future<void> pause(int playerId) async {
    playing.remove(playerId);
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    positions[playerId] = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async => positions[playerId]!;
}

VideoSource source(String quality, {List<String> backups = const []}) =>
    VideoSource.fromJson({
      'url': 'https://video.test/$quality.mp4',
      'headers': {'referer': 'https://video.test/'},
      'backupUrls': backups,
      'videoQuality': quality,
      'availableVideoQualities': [
        {'key': '1080p', 'label': '1080p'},
        {'key': '720p', 'label': '720p'},
      ],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeVideoPlatform platform;
  setUp(() {
    platform = FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
  });

  test(
    'quality changes preserve seek, pause, speed, volume and headers',
    () async {
      final controller = MvPlaybackController(
        resolve: (q) async => source(q ?? '1080p'),
      );
      await controller.load();
      expect(controller.player!.value.isPlaying, isTrue);
      await controller.seek(const Duration(seconds: 42));
      await controller.toggle();
      await controller.setSpeed(1.5);
      await controller.toggleMute();
      await controller.load(quality: '720p');
      expect(controller.source!.quality, '720p');
      expect(controller.player!.value.position, const Duration(seconds: 42));
      expect(controller.player!.value.isPlaying, isFalse);
      expect(controller.player!.value.playbackSpeed, 1.5);
      expect(controller.player!.value.volume, 0);
      expect(
        platform.sources[1]!.httpHeaders['referer'],
        'https://video.test/',
      );
      expect(platform.disposed, [0]);
      await controller.close();
      controller.dispose();
      expect(platform.disposed, [0, 1]);
    },
  );

  for (final mixing in [false, true]) {
    test('MV mixing=$mixing reaches every quality and backup player', () async {
      platform.failUrls.add('https://video.test/1080p.mp4');
      final controller = MvPlaybackController(
        mixWithOthers: () => mixing,
        resolve: (q) async =>
            source(q ?? '1080p', backups: ['https://backup.test/mv.mp4']),
      );
      await controller.load();
      expect(controller.player!.videoPlayerOptions!.mixWithOthers, mixing);
      await controller.load(quality: '720p');
      expect(controller.player!.videoPlayerOptions!.mixWithOthers, mixing);
      expect(platform.mixingOptions, [mixing, mixing, mixing]);
      await controller.close();
      controller.dispose();
    });
  }

  test('failed quality retains original player and playing state', () async {
    final controller = MvPlaybackController(
      resolve: (q) async {
        if (q == '720p') throw StateError('offline');
        return source('1080p');
      },
    );
    await controller.load();
    final original = controller.player;
    await controller.load(quality: '720p');
    expect(controller.player, same(original));
    expect(controller.player!.value.isPlaying, isTrue);
    expect(controller.source!.quality, '1080p');
    expect(controller.error, isNotNull);
    await controller.close();
    controller.dispose();
  });

  test(
    'volume changes reach the backend and survive mute and quality switching',
    () async {
      final controller = MvPlaybackController(
        resolve: (q) async => source(q ?? '1080p'),
      );
      await controller.load();
      await controller.setVolume(.37);
      expect(platform.volumes[0], .37);
      await controller.toggleMute();
      expect(platform.volumes[0], 0);
      await controller.toggleMute();
      expect(platform.volumes[0], .37);
      await controller.load(quality: '720p');
      expect(platform.volumes[1], .37);
      expect(controller.player!.value.volume, .37);
      await controller.setVolume(2);
      expect(controller.volume, 1);
      await controller.setVolume(double.nan);
      expect(controller.volume, 1);
      await controller.setVolume(-1);
      expect(controller.volume, 0);
      await controller.close();
      controller.dispose();
    },
  );

  test(
    'initialization failure tries backup URL and releases failed decoder',
    () async {
      platform.failUrls.add('https://video.test/1080p.mp4');
      final controller = MvPlaybackController(
        resolve: (_) async =>
            source('1080p', backups: ['https://backup.test/mv.mp4']),
      );
      await controller.load();
      expect(platform.sources[1]!.uri, 'https://backup.test/mv.mp4');
      expect(platform.disposed, [0]);
      expect(controller.error, isNull);
      await controller.close();
      controller.dispose();
    },
  );

  test(
    'closing during source resolution never creates a late player',
    () async {
      final pending = Completer<VideoSource>();
      final controller = MvPlaybackController(resolve: (_) => pending.future);
      final loading = controller.load();
      await controller.close();
      controller.dispose();
      pending.complete(source('1080p'));
      await loading;
      expect(platform.sources, isEmpty);
    },
  );

  Future<void> lifecycle(AppLifecycleState state) async {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(state);
    await Future<void>.delayed(Duration.zero);
  }

  test('MV keeps playing across background and resume', () async {
    final controller = MvPlaybackController(
      resolve: (q) async => source(q ?? '1080p'),
    );
    await controller.load();
    expect(
      controller.player!.videoPlayerOptions!.allowBackgroundPlayback,
      isTrue,
    );
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.resumed,
    ]) {
      await lifecycle(state);
      expect(controller.player!.value.isPlaying, isTrue);
      expect(platform.playing, {0});
    }
    await controller.close();
    controller.dispose();
    expect(platform.playing, isEmpty);
  });

  test('background while resolving preserves autoplay intent', () async {
    final pending = Completer<VideoSource>();
    final controller = MvPlaybackController(resolve: (_) => pending.future);
    final loading = controller.load();
    await lifecycle(AppLifecycleState.paused);
    pending.complete(source('1080p'));
    await loading;
    expect(controller.player!.value.isPlaying, isTrue);
    await lifecycle(AppLifecycleState.resumed);
    expect(platform.playing, {0});
    await controller.close();
    controller.dispose();
  });

  for (final interrupted in [false, true]) {
    test(
      'background preserves ${interrupted ? "interruption" : "manual"} pause',
      () async {
        final controller = MvPlaybackController(
          resolve: (_) async => source('1080p'),
        );
        await controller.load();
        if (interrupted) {
          await controller.pauseForInterruption();
        } else {
          await controller.toggle();
        }
        await lifecycle(AppLifecycleState.paused);
        await lifecycle(AppLifecycleState.resumed);
        expect(controller.player!.value.isPlaying, isFalse);
        expect(platform.playing, isEmpty);
        await controller.close();
        controller.dispose();
      },
    );
  }

  for (final failed in [false, true]) {
    test('quality switch in background, failure=$failed', () async {
      final pending = Completer<VideoSource>();
      final controller = MvPlaybackController(
        resolve: (q) async => q == null ? source('1080p') : pending.future,
      );
      await controller.load();
      await controller.seek(const Duration(seconds: 42));
      final loading = controller.load(quality: '720p');
      await lifecycle(AppLifecycleState.paused);
      if (failed) {
        pending.completeError(StateError('offline'));
      } else {
        pending.complete(source('720p'));
      }
      await loading;
      expect(controller.player!.value.isPlaying, isTrue);
      expect(controller.player!.value.position, const Duration(seconds: 42));
      expect(platform.playing, {failed ? 0 : 1});
      await controller.pauseForInterruption();
      await lifecycle(AppLifecycleState.resumed);
      expect(platform.playing, isEmpty);
      await controller.close();
      controller.dispose();
    });
  }
}
