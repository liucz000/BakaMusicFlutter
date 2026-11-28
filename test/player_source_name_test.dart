import 'package:audio_service/audio_service.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The public plugin's transitive platform interface supplies the test store.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;
import 'support/v2_fixture.dart';

class _RegistryPreferencesStore extends InMemorySharedPreferencesStore {
  _RegistryPreferencesStore(super.data) : super.withData();

  bool rejectRegistryWrite = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (rejectRegistryWrite && key == 'flutter.plugins.registry.v2') {
      rejectRegistryWrite = false;
      return false;
    }
    return super.setValue(valueType, key, value);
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

  BakaAudioHandler createHandler() {
    final audio = ControlledAudioPlayer()..loaded.complete(null);
    final handler = BakaAudioHandler(audioPlayer: audio);
    addTearDown(() async {
      await handler.closeMediaArtwork();
      await audio.dispose();
    });
    return handler;
  }

  test('notification metadata safely labels missing and local sources', () {
    final handler = createHandler();
    handler.publishMusicMediaItem(const MediaItem(id: 'song', title: 'Song'));
    for (final entry in {
      'missing-provider': '音乐插件',
      Track.localProviderId: '本地音乐',
    }.entries) {
      handler.updateTrackMetadata(
        Track(providerId: entry.key, id: 7, title: 'Song'),
      );
      expect(handler.mediaItem.value!.album, entry.value);
    }
    handler.updateTrackMetadata(
      Track(
        providerId: 'missing-provider',
        id: 7,
        title: 'Song',
        album: 'Original album',
      ),
    );
    expect(handler.mediaItem.value!.album, 'Original album');
  });

  test(
    'audio publish and refresh use current disabled source metadata',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      const providerId = 'test.notification-source-name';
      await bridge.importPlugin(
        'notification-source-name.js',
        v2Fixture(
          id: providerId,
          name: 'Music Library',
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
        final handler = createHandler();
        final track = Track(providerId: providerId, id: 17, title: 'Song');
        await handler.playTrack(
          track,
          MediaSource(url: 'https://music.example.test/song.mp3'),
          autoPlay: false,
        );
        expect(handler.mediaItem.value!.album, 'Music Library');
        expect(
          handler.mediaItem.value!.id,
          BakaAudioHandler.systemMediaId(track),
        );
        handler.updateTrackMetadata(
          Track(providerId: providerId, id: 17, title: 'Updated song'),
        );
        expect(handler.mediaItem.value!.title, 'Updated song');
        expect(handler.mediaItem.value!.album, 'Music Library');
        expect(handler.metadataTrack.value!.providerId, providerId);
        expect(handler.metadataTrack.value!.id, 17);
      }
    },
  );

  for (final rejectCheckpoint in [false, true]) {
    test(
      'restored catalog refreshes active source (rejected checkpoint=$rejectCheckpoint)',
      () async {
        SharedPreferences.setMockInitialValues({});
        final previousStore = SharedPreferencesStorePlatform.instance;
        final store = _RegistryPreferencesStore(await previousStore.getAll());
        SharedPreferencesStorePlatform.instance = store;
        addTearDown(
          () => SharedPreferencesStorePlatform.instance = previousStore,
        );
        final bridge = await RustBridge.ensure({});
        const providerId = 'test.restored-notification-source';
        await bridge.importPlugin(
          'restored-notification-source.js',
          v2Fixture(
            id: providerId,
            name: 'Restored Library',
            capabilities: ['search'],
            handlers: 'search:()=>({items:[],nextCursor:null})',
          ),
        );
        addTearDown(() => bridge.removePlugin(providerId));
        await bridge.setPluginEnabled(providerId, false);
        final prefs = await SharedPreferences.getInstance();
        final savedRegistry = prefs.getString('plugins.registry.v2')!;
        await bridge.removePlugin(providerId);
        final emptyRegistry = prefs.getString('plugins.registry.v2')!;

        final handler = createHandler();
        final track = Track(providerId: providerId, id: 17, title: 'Song');
        await handler.playTrack(
          track,
          MediaSource(url: 'https://music.example.test/song.mp3'),
          autoPlay: false,
        );
        final mediaId = handler.mediaItem.value!.id;
        expect(handler.mediaItem.value!.album, '音乐插件');

        await prefs.setString('plugins.registry.v2', savedRegistry);
        store.rejectRegistryWrite = rejectCheckpoint;
        final revision = bridge.catalogRevision.value;
        await bridge.restorePlugins();
        expect(store.rejectRegistryWrite, isFalse);
        expect(bridge.catalogRevision.value, revision + 1);
        expect(
          bridge.startupPluginError,
          rejectCheckpoint ? isNotNull : isNull,
        );
        expect(bridge.pluginFor(providerId), isNull);
        expect(handler.mediaItem.value!.album, 'Restored Library');
        expect(handler.mediaItem.value!.id, mediaId);

        await prefs.setString('plugins.registry.v2', emptyRegistry);
        await bridge.restorePlugins();
        expect(handler.mediaItem.value!.album, '音乐插件');
        expect(handler.mediaItem.value!.id, mediaId);

        await prefs.setString('plugins.registry.v2', 'invalid registry');
        final removedRevision = bridge.catalogRevision.value;
        await bridge.restorePlugins();
        expect(bridge.startupPluginError, isNotNull);
        expect(bridge.catalogRevision.value, removedRevision);
        expect(handler.mediaItem.value!.album, '音乐插件');
        await prefs.setString('plugins.registry.v2', emptyRegistry);
      },
    );
  }

  test(
    'active audio source labels follow rename and removal until shutdown',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      const providerId = 'test.active-notification-source';
      Future<void> install(String name) => bridge
          .importPlugin(
            'active-notification-source.js',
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
      final handler = createHandler();
      final track = Track(providerId: providerId, id: 17, title: 'Song');
      await handler.playTrack(
        track,
        MediaSource(url: 'https://music.example.test/song.mp3'),
        autoPlay: false,
      );
      handler.setBluetoothLyric('Current lyric');
      handler.setOriginLyric('[00:01.000]Current lyric');
      final mediaId = handler.mediaItem.value!.id;
      final playback = handler.playbackState.value;

      await install('Renamed Library');
      expect(handler.mediaItem.value!.album, 'Renamed Library');
      expect(handler.mediaItem.value!.title, 'Current lyric');
      expect(
        handler.mediaItem.value!.extras!['_bakaOriginLyric'],
        '[00:01.000]Current lyric',
      );
      expect(handler.mediaItem.value!.id, mediaId);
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

      handler.updateTrackMetadata(
        Track(
          providerId: providerId,
          id: 17,
          title: 'Song',
          album: 'Real Album',
        ),
      );
      await install('Third Library');
      expect(handler.mediaItem.value!.album, 'Real Album');
      handler.updateTrackMetadata(track);
      expect(handler.mediaItem.value!.album, 'Third Library');

      await bridge.removePlugin(providerId);
      expect(handler.mediaItem.value!.album, '音乐插件');
      expect(handler.mediaItem.value!.title, 'Current lyric');
      expect(handler.mediaItem.value!.id, mediaId);
      await handler.closeMediaArtwork();
      final closed = handler.mediaItem.value;
      await install('After Shutdown');
      expect(handler.mediaItem.value, same(closed));
    },
  );
}
