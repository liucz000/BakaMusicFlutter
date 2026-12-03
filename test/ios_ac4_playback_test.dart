import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

class _RealHttp extends HttpOverrides {}

class _Player extends AudioPlayer {
  final sources = <UriAudioSource>[];
  final positions = <Duration?>[];
  Completer<void>? gate;
  bool audible = false;
  bool failFallback = false;
  @override
  bool get playing => audible;
  @override
  Duration get position => const Duration(seconds: 17);
  @override
  Future<void> pause() async => audible = false;
  @override
  Future<void> play() async => audible = true;
  @override
  Future<void> stop() async => audible = false;
  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    sources.add(source as UriAudioSource);
    positions.add(initialPosition);
    if (source.uri.path.endsWith('.wav')) {
      await gate?.future;
      if (failFallback) throw PlayerException(-11821, 'decode failed', 0);
    }
    return const Duration(minutes: 3);
  }
}

MediaSource source([String decoder = 'baka-ac4-rust']) => MediaSource.fromJson({
  'url': 'https://example.test/music.mp4',
  'compatibilitySource': {
    'url': 'http://127.0.0.1/ac4.wav',
    'audioInfo': {'decoder': decoder, 'pcmBits': 32, 'nativePcmFallback': true},
  },
});
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('local original is served encoded and replaced by the next installed source', () async {
    await RustBridge.ensureCore();
    final audio = _Player();
    final handler = BakaAudioHandler(
      audioPlayer: audio,
      mediaArtworkDirectory: () async => Directory.systemTemp,
    );
    addTearDown(audio.dispose);
    final original = File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
        .absolute;
    final loaded = <MediaSource>[];
    await handler.playTrack(
      Track(providerId: 'local', id: 'original', title: 'Song'),
      MediaSource(
        url: original.uri.toString(),
        audioInfo: const {'codec': 'flac'},
      ),
      autoPlay: false,
      onSourceLoaded: loaded.add,
    );
    final uri = audio.sources.single.uri;
    expect(uri.scheme, 'http');
    expect(uri.host, '127.0.0.1');
    expect(loaded.single.audioInfo['codec'], 'flac');
    final client = _RealHttp().createHttpClient(null)
      ..findProxy = (_) => 'DIRECT';
    addTearDown(client.close);
    final request = await client.getUrl(uri);
    request.headers.set('Range', 'bytes=0-3');
    final response = await request.close();
    expect(response.statusCode, 206);
    expect(
      await response.fold<List<int>>([], (all, bytes) => all..addAll(bytes)),
      [0x66, 0x4c, 0x61, 0x43],
    );
    await handler.playTrack(
      Track(providerId: 'fixture', id: 'next', title: 'Next'),
      MediaSource(url: 'https://example.test/next.mp3'),
      autoPlay: false,
    );
    expect(audio.sources.last.uri.host, 'example.test');
  });

  test('native player disposal releases the original URL without waiting for proxy expiry', () async {
    await RustBridge.ensureCore();
    final audio = _Player();
    final handler = BakaAudioHandler(
      audioPlayer: audio,
      mediaArtworkDirectory: () async => Directory.systemTemp,
    );
    addTearDown(audio.dispose);
    await handler.playTrack(
      Track(providerId: 'local', id: 'closed', title: 'Song'),
      MediaSource(
        url: File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
            .absolute
            .uri
            .toString(),
      ),
      autoPlay: false,
    );
    final url = audio.sources.single.uri;
    await audio.dispose();
    final client = _RealHttp().createHttpClient(null)
      ..findProxy = (_) => 'DIRECT';
    addTearDown(client.close);
    await (() async {
      while (true) {
        final response = await (await client.headUrl(url)).close();
        await response.drain<void>();
        if (response.statusCode == 404) return;
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    })().timeout(const Duration(seconds: 5));
    await expectLater(
      handler.playTrack(
        Track(providerId: 'fixture', id: 'late', title: 'Late'),
        source(),
      ),
      throwsStateError,
    );
  });

  for (final decoder in ['baka-ac4-rust', 'rust-eac3-pcm']) {
    test(
      'late $decoder decoder error preserves position, intent and source acknowledgement',
      () async {
        final audio = _Player();
        final handler = BakaAudioHandler(
          audioPlayer: audio,
          mediaArtworkDirectory: () async => Directory.systemTemp,
        );
        addTearDown(audio.dispose);
        var wanted = true;
        final installed = <String>[];
        await handler.playTrack(
          Track(providerId: 'fixture', id: 'ac4', title: 'Song'),
          source(decoder),
          shouldPlay: () => wanted,
          onSourceLoaded: (s) => installed.add(s.url),
        );
        expect(
          audio.sources.length,
          1,
        ); // A working system decoder never falls back.
        expect(
          await handler.recoverAudioCompatibility(
            PlayerException(-1004, 'network', 0),
          ),
          false,
        );
        expect(audio.sources.length, 1);
        audio.gate = Completer<void>();
        final recovery = handler.recoverAudioCompatibility(
          PlayerException(-11833, 'decoder', 0),
        );
        await Future<void>.delayed(Duration.zero);
        wanted = false; // Interruption/manual pause while PCM load is pending.
        audio.gate!.complete();
        expect(await recovery, true);
        expect(audio.sources.last.uri.path, '/ac4.wav');
        expect(audio.positions.last, const Duration(seconds: 17));
        expect(audio.audible, false);
        expect(installed, [
          'https://example.test/music.mp4',
          'http://127.0.0.1/ac4.wav',
        ]);
        expect(
          await handler.recoverAudioCompatibility(
            PlayerException(-11833, 'again', 0),
          ),
          false,
        );
        expect(audio.sources.length, 2);
      },
    );
    test(
      'stale $decoder fallback never acknowledges or autoplays over a new song',
      () async {
        final audio = _Player();
        final handler = BakaAudioHandler(
          audioPlayer: audio,
          mediaArtworkDirectory: () async => Directory.systemTemp,
        );
        addTearDown(audio.dispose);
        var current = true;
        final installed = <String>[];
        await handler.playTrack(
          Track(providerId: 'fixture', id: 'one', title: 'One'),
          source(decoder),
          isCurrent: () => current,
          onSourceLoaded: (s) => installed.add(s.url),
        );
        audio.gate = Completer<void>();
        final recovery = handler.recoverAudioCompatibility(
          PlayerException(-11821, 'decoder', 0),
        );
        await Future<void>.delayed(Duration.zero);
        current = false;
        await handler.playTrack(
          Track(providerId: 'fixture', id: 'two', title: 'Two'),
          MediaSource(url: 'https://example.test/new.mp3'),
          autoPlay: false,
        );
        audio.gate!.complete();
        expect(await recovery, true);
        expect(installed, ['https://example.test/music.mp4']);
        expect(handler.metadataTrack.value!.id, 'two');
        expect(audio.audible, false);
      },
    );
    test('failed $decoder fallback terminates after one retry', () async {
      final audio = _Player()..failFallback = true;
      final handler = BakaAudioHandler(
        audioPlayer: audio,
        mediaArtworkDirectory: () async => Directory.systemTemp,
      );
      addTearDown(audio.dispose);
      await handler.playTrack(
        Track(providerId: 'fixture', id: 'one', title: 'One'),
        source(decoder),
      );
      expect(
        await handler.recoverAudioCompatibility(
          PlayerException(-11833, 'decoder', 0),
        ),
        false,
      );
      expect(
        await handler.recoverAudioCompatibility(
          PlayerException(-11833, 'decoder', 0),
        ),
        false,
      );
      expect(audio.sources.length, 2);
      expect(handler.audioInfo.value['stage'], 'failed');
    });
  }
}
