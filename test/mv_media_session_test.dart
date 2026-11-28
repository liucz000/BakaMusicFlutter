import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/model/music_video.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/mv_playback_controller.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'mv_playback_controller_test.dart' show FakeVideoPlatform, source;
import 'playback_loading_test.dart' show ControlledAudioPlayer;
import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ControlledAudioPlayer audio;
  late BakaAudioHandler handler;
  late MvPlaybackController video;
  late FakeVideoPlatform platform;
  final song = Track(providerId: 'fixture', id: 1, title: 'Song');
  final mv = Track(
    providerId: 'fixture',
    id: 2,
    title: 'MV title',
    artists: ['MV artist'],
    raw: {'mv': 'vid2', 'coverImg': 'https://video.test/cover.jpg'},
  );
  const songItem = MediaItem(
    id: 'song:1',
    title: 'Song',
    duration: Duration(minutes: 5),
  );

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    platform = FakeVideoPlatform();
    VideoPlayerPlatform.instance = platform;
    audio = ControlledAudioPlayer();
    audio.loaded.complete(null);
    handler = BakaAudioHandler(audioPlayer: audio);
    handler.publishMusicMediaItem(songItem);
    handler.metadataTrack.value = song;
    video = MvPlaybackController(
      resolve: (q) async => source(q ?? '1080p'),
      mixWithOthers: () => false,
    );
  });
  tearDown(() async {
    handler.setVideoSuspended(false);
    await video.close();
    video.dispose();
    await handler.closeMediaArtwork();
    await audio.dispose();
  });

  test('MV owns metadata, duration, transport and restores the song', () async {
    handler.setVideoSuspended(true);
    handler.attachVideo(video, mv);
    expect(handler.mediaItem.value!.id, 'video:fixture:vid2');
    expect(handler.mediaItem.value!.title, 'MV title');
    expect(handler.mediaItem.value!.artist, 'MV artist');
    expect(handler.mediaItem.value!.album, '音乐插件');
    expect(
      handler.mediaItem.value!.artUri.toString(),
      'https://video.test/cover.jpg',
    );
    expect(handler.mediaItem.value!.duration, isNull);
    await video.load();
    expect(handler.mediaItem.value!.duration, const Duration(minutes: 3));
    expect(handler.playbackState.value.playing, isTrue);
    expect(handler.playbackState.value.controls.first, MediaControl.pause);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.ready,
    );
    await handler.pause();
    expect(video.player!.value.isPlaying, isFalse);
    await handler.seek(const Duration(seconds: 42));
    expect(
      handler.playbackState.value.updatePosition,
      const Duration(seconds: 42),
    );
    await handler.play();
    await handler.play(); // Play is not a toggle.
    expect(video.player!.value.isPlaying, isTrue);
    await video.setSpeed(1.5);
    await video.load(quality: '720p');
    expect(handler.mediaItem.value!.title, 'MV title');
    expect(handler.playbackState.value.speed, 1.5);
    await handler.stop();
    expect(video.player!.value.isPlaying, isFalse);
    expect(video.player!.value.position, Duration.zero);
    expect(audio.plays, 0);
    expect(audio.pauses, 0);
    expect(audio.seeks, 0);
    expect(audio.stops, 0);
    handler.setVideoSuspended(false);
    expect(handler.mediaItem.value, songItem);
    handler.setVideoSuspended(false);
    expect(handler.mediaItem.value, songItem);
    await video.play(); // Detached video events cannot replace restored music.
    expect(handler.mediaItem.value, songItem);
  });

  test('MV source label uses enabled and disabled manifest names', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    const providerId = 'test.mv-source-name';
    await bridge.importPlugin(
      'mv-source-name.js',
      v2Fixture(
        id: providerId,
        name: 'Video Library',
        capabilities: ['search'],
        handlers: 'search:()=>({items:[],nextCursor:null})',
      ),
    );
    addTearDown(() => bridge.removePlugin(providerId));
    for (final enabled in [true, false]) {
      if (!enabled) {
        await bridge.setPluginEnabled(providerId, false);
        await bridge.restorePlugins();
        expect(bridge.pluginFor(providerId), isNull);
      }
      handler.setVideoSuspended(true);
      handler.attachVideo(
        video,
        Track(providerId: providerId, id: 17, title: 'Video'),
      );
      expect(handler.mediaItem.value!.album, 'Video Library');
      expect(handler.mediaItem.value!.id, 'video:$providerId:17');
      handler.setVideoSuspended(false);
    }
  });

  test(
    'catalog changes refresh active MV and its retained music metadata',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      const providerId = 'test.active-mv-source';
      Future<void> install(String name) => bridge
          .importPlugin(
            'active-mv-source.js',
            v2Fixture(
              id: providerId,
              name: name,
              capabilities: ['search'],
              handlers: 'search:()=>({items:[],nextCursor:null})',
            ),
          )
          .then((_) {});
      await install('Original Library');
      addTearDown(() => bridge.removePlugin(providerId));
      final music = Track(providerId: providerId, id: 1, title: 'Song');
      await handler.playTrack(
        music,
        MediaSource(url: 'https://music.example.test/song.mp3'),
        autoPlay: false,
      );
      handler.setBluetoothLyric('Current music lyric');
      handler.setOriginLyric('[00:01.000]Current music lyric');
      final musicId = handler.mediaItem.value!.id;
      final videoTrack = Track(providerId: providerId, id: 2, title: 'Video');
      handler.setVideoSuspended(true);
      handler.attachVideo(video, videoTrack);
      await video.load();
      await handler.seek(const Duration(seconds: 42));
      final playback = handler.playbackState.value;
      final videoId = handler.mediaItem.value!.id;

      await install('Renamed Library');
      expect(handler.mediaItem.value!.album, 'Renamed Library');
      expect(handler.mediaItem.value!.title, 'Video');
      expect(handler.mediaItem.value!.id, videoId);
      expect(handler.playbackState.value.playing, playback.playing);
      expect(
        handler.playbackState.value.processingState,
        playback.processingState,
      );
      expect(
        handler.playbackState.value.updatePosition,
        playback.updatePosition,
      );
      expect(handler.playbackState.value.speed, playback.speed);
      expect(video.player!.value.position, const Duration(seconds: 42));
      expect(video.player!.value.isPlaying, isTrue);
      handler.setVideoSuspended(false);
      expect(handler.mediaItem.value!.album, 'Renamed Library');
      expect(handler.mediaItem.value!.title, 'Current music lyric');
      expect(handler.mediaItem.value!.id, musicId);

      handler.setVideoSuspended(true);
      handler.attachVideo(video, videoTrack);
      await bridge.removePlugin(providerId);
      expect(handler.mediaItem.value!.album, '音乐插件');
      handler.setVideoSuspended(false);
      expect(handler.mediaItem.value!.album, '音乐插件');
      expect(handler.mediaItem.value!.title, 'Current music lyric');
      expect(handler.mediaItem.value!.id, musicId);
      expect(
        handler.mediaItem.value!.extras!['_bakaOriginLyric'],
        '[00:01.000]Current music lyric',
      );

      await install('Another Library');
      handler.setVideoSuspended(true);
      handler.attachVideo(
        video,
        Track(
          providerId: providerId,
          id: 3,
          title: 'Video',
          album: 'Video Album',
        ),
      );
      await install('Last Library');
      expect(handler.mediaItem.value!.album, 'Video Album');
    },
  );

  test('late music metadata, lyrics and state do not overwrite MV', () async {
    handler.setVideoSuspended(true);
    handler.attachVideo(video, mv);
    await video.load();
    handler.setBluetoothLyric('Old song lyric');
    handler.updateTrackMetadata(
      Track(providerId: 'fixture', id: 1, title: 'Updated song'),
    );
    handler.setSelectionState(pending: true, playing: false);
    handler.refreshLocalizedControls();
    expect(handler.mediaItem.value!.title, 'MV title');
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.ready,
    );
    expect(handler.playbackState.value.playing, isTrue);
    handler.setVideoSuspended(false);
    expect(handler.mediaItem.value!.title, 'Updated song');
    expect(handler.mediaItem.value!.id, 'song:1');
  });

  test(
    'pause during resolution survives load; close without music clears item',
    () async {
      await video.close();
      video.dispose();
      final pending = Completer<VideoSource>();
      video = MvPlaybackController(
        resolve: (_) => pending.future,
        mixWithOthers: () => false,
      );
      handler.mediaItem.add(null);
      handler.setVideoSuspended(true);
      handler.attachVideo(video, mv);
      final load = video.load();
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.loading,
      );
      await handler.pause();
      pending.complete(source('1080p'));
      await load;
      expect(video.player!.value.isPlaying, isFalse);
      await handler.play();
      expect(video.player!.value.isPlaying, isTrue);
      handler.setVideoSuspended(false);
      expect(handler.mediaItem.value, isNull);
    },
  );

  test(
    'failed initial load retains MV identity and restores music on exit',
    () async {
      platform.failUrls.add('https://video.test/1080p.mp4');
      handler.setVideoSuspended(true);
      handler.attachVideo(video, mv);
      await video.load();
      expect(handler.mediaItem.value!.title, 'MV title');
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
      );
      handler.setVideoSuspended(false);
      expect(handler.mediaItem.value, songItem);
    },
  );
}
