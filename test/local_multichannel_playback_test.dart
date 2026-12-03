import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

class _RealHttp extends HttpOverrides {}

// Only the platform sink is fake; indexing, preparation and lease cleanup are native.
class _Audio extends AudioPlayer {
  final loaded = <Uri>[];
  Completer<void>? pauseGate;
  bool failPause = false;
  int? firstLoadError;

  @override
  Future<void> pause() async {
    await pauseGate?.future;
    if (failPause) throw StateError('pause failed');
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    loaded.add((source as UriAudioSource).uri);
    if (loaded.length == 1 && firstLoadError != null) {
      throw PlayerException(firstLoadError!, 'sink rejected source', 0);
    }
    return const Duration(seconds: 1);
  }
}

class _FailingAccessCleanup implements LocalAssetAccess {
  String? lease;

  @override
  Future<T> read<T>(String assetId, Future<T> Function() operation) async {
    final result = await operation();
    lease =
        (result as LocalMediaSource).playbackSource?['_playbackLease']
            as String?;
    throw StateError('asset access cleanup failed');
  }
}

class _HeldResolver extends LocalMediaResolver {
  _HeldResolver(super.library, this.result);
  final LocalPlaybackMedia result;
  final requested = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<LocalPlaybackMedia> resolveDetailed(
    Track track, {
    bool softwareFlac = false,
  }) async {
    requested.complete();
    await resume.future;
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late LocalLibraryService library;
  late QualityResolver resolver;
  late Map<String, Track> tracks;
  late HttpClient client;

  Future<List<int>> bytes(String url, {int count = 4}) async {
    final request = await client.getUrl(Uri.parse(url));
    request.headers.set('Range', 'bytes=0-${count - 1}');
    final response = await request.close();
    expect(response.statusCode, 206);
    return response.fold<List<int>>([], (all, chunk) => all..addAll(chunk));
  }

  Future<void> expectReleased(String lease) async {
    final response = await (await client.headUrl(Uri.parse(lease))).close();
    await response.drain<void>();
    expect(response.statusCode, 404);
  }

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    directory = await Directory.systemTemp.createTemp('baka-local-decoder-');
    final media = await Directory('${directory.path}/music').create();
    final flac = await File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
        .copy('${media.path}/tone.flac');
    // A valid unknown maximum-frame size exercises the same software admission
    // as large FLAC frames, without shipping another audio fixture.
    final encoded = await flac.readAsBytes();
    encoded.fillRange(15, 18, 0);
    await flac.writeAsBytes(encoded);
    await File('rust/crates/baka-proxy/src/eac3/surround.m4a')
        .copy('${media.path}/tone-eac3.m4a');
    await File('rust/crates/baka-proxy/tests/fixtures/alac/tone16.m4a')
        .copy('${media.path}/tone-alac.m4a');
    final bridge = await RustBridge.ensureCore();
    library = await LocalLibraryService.open(
      bridge: bridge,
      directory: directory.path,
    );
    var source = await library.registerSource(
      label: 'Music',
      kind: LocalSourceKind.directory,
      grantRef: 'fixture',
    );
    source = await library.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.available,
    );
    final root = await library.bindDirectoryImport(
      source: source.id,
      generation: source.generation,
      grantRef: 'fixture',
      directory: media.path,
    );
    final session = await library.startDirectoryImport(
      source: source.id,
      directory: root,
    );
    var sequence = '0';
    while (true) {
      final step = await library.stepDirectoryImport(
        session,
        sequence: sequence,
      );
      sequence = step.nextSequence;
      if (step.complete) break;
    }
    await library.releaseDirectoryImport(session);
    tracks = {
      for (final asset in await library.page(source.id))
        asset.observation.locator.split(RegExp(r'[/\\]')).last:
            LocalMediaResolver.track(asset, title: 'Song'),
    };
    resolver = QualityResolver(
      bridge,
      localResolver: LocalMediaResolver(library),
    );
    client = _RealHttp().createHttpClient(null)..findProxy = (_) => 'DIRECT';
  });

  tearDown(() async {
    client.close(force: true);
    await library.close();
    await directory.delete(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'Android local FLAC honors the shared software-decoder preference',
    () async {
      for (final software in [false, true]) {
        final resolved = await resolver.resolveDetailed(
          tracks['tone.flac']!,
          softwareFlac: software,
        );
        final source = resolved.source;
        final lease = source.playbackLease!;
        expect(source.audioInfo.containsKey('_playbackLease'), false);
        try {
          expect(
            source.audioInfo['decoder'],
            software ? 'rust-flac-pcm' : 'platform',
          );
          expect(
            await bytes(source.url),
            software ? [82, 73, 70, 70] : [102, 76, 97, 67],
          );
          expect(resolved.resolvedTrack.id, tracks['tone.flac']!.id);
          if (!software) {
            final fallback = source.compatibilitySource!;
            expect(fallback.audioInfo['nativePcmFallback'], true);
            expect(fallback.audioInfo['decoder'], 'rust-flac-pcm');
            expect(await bytes(fallback.url), [82, 73, 70, 70]);
          }
        } finally {
          await LocalMediaResolver.releasePlaybackLease(lease);
        }
        await expectReleased(lease);
      }
    },
  );

  test('all local targets use shared preparation while original consumers retain encoded bytes', () async {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final media = await resolver.resolveDetailed(tracks['tone-alac.m4a']!);
      final lease = media.source.playbackLease!;
      try {
        expect(Uri.parse(media.source.url).scheme, 'http');
        final pcm = media.source.audioInfo['decoder'] == 'rust-alac-pcm'
            ? media.source
            : media.source.compatibilitySource!;
        if (!identical(pcm, media.source)) {
          expect(pcm.audioInfo['nativePcmFallback'], true);
        }
        expect(pcm.audioInfo['decoder'], 'rust-alac-pcm');
        expect(await bytes(pcm.url), [82, 73, 70, 70]);
        final original = await resolver.resolveOnce(
          tracks['tone-alac.m4a']!,
          'local',
        );
        expect(Uri.parse(original.url).scheme, 'file');
        expect(original.compatibilitySource, null);
        expect(original.playbackLease, isNull);
        expect(original.audioInfo.containsKey('_playbackLease'), false);
      } finally {
        await LocalMediaResolver.releasePlaybackLease(lease);
      }
      await expectReleased(lease);
    }
  });

  test('local EAC3 retries explicit renderer errors and retains both sources until replacement', () async {
    final resolved = await resolver.resolveDetailed(tracks['tone-eac3.m4a']!);
    final source = resolved.source;
    final fallback = source.compatibilitySource!;
    final lease = source.playbackLease!;
    expect(fallback.audioInfo['decoder'], 'rust-eac3-pcm');
    expect(fallback.playbackLease, isNull);
    expect(fallback.audioInfo.containsKey('_playbackLease'), false);
    final audio = _Audio()..firstLoadError = 4005;
    final handler = BakaAudioHandler(audioPlayer: audio);
    addTearDown(audio.dispose);
    await handler.playTrack(resolved.resolvedTrack, source, autoPlay: false);
    expect(audio.loaded.map((uri) => uri.toString()), [
      source.url,
      fallback.url,
    ]);
    final wave = await bytes(fallback.url, count: 80);
    expect(wave.take(4), [82, 73, 70, 70]);
    expect(wave[22] | (wave[23] << 8), 6);
    await handler.playTrack(
      Track(providerId: 'fixture', id: 'next', title: 'Next'),
      MediaSource(url: 'https://example.test/next.mp3'),
      autoPlay: false,
    );
    await expectReleased(lease);
    await expectReleased(fallback.url);
  });

  test(
    'local network errors release preparation without retrying a decoder',
    () async {
      final resolved = await resolver.resolveDetailed(tracks['tone-eac3.m4a']!);
      final audio = _Audio()..firstLoadError = 1004;
      final handler = BakaAudioHandler(audioPlayer: audio);
      addTearDown(audio.dispose);
      await expectLater(
        handler.playTrack(
          resolved.resolvedTrack,
          resolved.source,
          autoPlay: false,
        ),
        throwsA(isA<PlayerException>()),
      );
      expect(audio.loaded.length, 1);
      await expectReleased(resolved.source.playbackLease!);
    },
  );

  test(
    'late Android format failure reuses the same one-shot native fallback',
    () async {
      final media = await resolver.resolveDetailed(tracks['tone-eac3.m4a']!);
      final audio = _Audio();
      final handler = BakaAudioHandler(audioPlayer: audio);
      addTearDown(audio.dispose);
      await handler.playTrack(
        media.resolvedTrack,
        media.source,
        autoPlay: false,
      );
      expect(
        await handler.recoverAudioCompatibility(
          PlayerException(1004, 'network', 0),
        ),
        false,
      );
      expect(audio.loaded.length, 1);
      expect(
        await handler.recoverAudioCompatibility(
          PlayerException(4005, 'format', 0),
        ),
        true,
      );
      expect(audio.loaded.map((uri) => uri.toString()), [
        media.source.url,
        media.source.compatibilitySource!.url,
      ]);
      expect(
        await handler.recoverAudioCompatibility(
          PlayerException(4005, 'again', 0),
        ),
        false,
      );
      expect(audio.loaded.length, 2);
    },
  );

  test(
    'disposing the player releases an installed local preparation',
    () async {
      final resolved = await resolver.resolveDetailed(tracks['tone.flac']!);
      final lease = resolved.source.playbackLease!;
      final audio = _Audio();
      final handler = BakaAudioHandler(audioPlayer: audio);
      addTearDown(audio.dispose);
      await handler.playTrack(
        resolved.resolvedTrack,
        resolved.source,
        autoPlay: false,
      );
      await audio.dispose();
      await (() async {
        while (true) {
          final response = await (await client.headUrl(Uri.parse(lease)))
              .close();
          await response.drain<void>();
          if (response.statusCode == 404) return;
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      })().timeout(const Duration(seconds: 5));
    },
  );

  test('changing the library owner retires a prepared local source', () async {
    final media = await LocalMediaResolver(library)
        .resolveDetailed(tracks['tone.flac']!);
    final held = _HeldResolver(library, media);
    resolver.localResolver = held;
    final resolving = resolver.resolveDetailed(media.track);
    final rejected = expectLater(resolving, throwsStateError);
    await held.requested.future;
    resolver.localResolver = null;
    held.resume.complete();
    await rejected;
    await expectReleased(media.source.playbackLease!);
  });

  test(
    'asset access cleanup failure releases the newly prepared lease',
    () async {
      final access = _FailingAccessCleanup();
      library.assetAccess = access;
      await expectLater(
        library.resolvePlayback(tracks['tone.flac']!.raw['assetId'] as String),
        throwsStateError,
      );
      expect(access.lease, isNotNull);
      await expectReleased(access.lease!);
    },
  );

  for (final stale in [false, true]) {
    test(
      'prepared lease is released when ${stale ? 'selection retires during pause' : 'pause fails before loading'}',
      () async {
        final resolved = await resolver.resolveDetailed(tracks['tone.flac']!);
        final audio = _Audio()..failPause = !stale;
        final handler = BakaAudioHandler(audioPlayer: audio);
        addTearDown(audio.dispose);
        var current = true;
        if (stale) audio.pauseGate = Completer<void>();
        final playing = handler.playTrack(
          resolved.resolvedTrack,
          resolved.source,
          autoPlay: false,
          isCurrent: () => current,
        );
        if (stale) {
          current = false;
          audio.pauseGate!.complete();
          await playing;
        } else {
          await expectLater(playing, throwsStateError);
        }
        expect(audio.loaded, isEmpty);
        await expectReleased(resolved.source.playbackLease!);
      },
    );
  }
}
