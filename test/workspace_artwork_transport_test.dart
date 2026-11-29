import 'dart:async';
import 'dart:io';

import 'package:baka_music/player/artwork_network.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audio_service/audio_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/mv_playback_controller.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:flutter/services.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final transportFailure = throwsA(
    anyOf(isA<StateError>(), isA<RustBridgeException>()),
  );
  late RustBridge bridge;
  late WorkspaceService policy;
  late ArtworkWorkspaceBinding binding;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensureCore();
    policy = await WorkspaceService.open();
  });
  setUp(() {
    binding = ArtworkWorkspaceBinding(policy: policy, bridge: bridge);
  });
  tearDown(() async {
    await policy.restoreLocalOnly();
    binding.dispose();
  });
  Future<void> online() async {
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
  }

  Future<HttpServer> server(void Function(HttpRequest) handle) async {
    final value = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    value.listen(handle);
    addTearDown(() => value.close(force: true));
    return value;
  }

  String url(HttpServer server, String path) =>
      'http://127.0.0.1:${server.port}/$path';

  test('managed artwork accepts and caches a 20 MiB response', () async {
    await online();
    final endpoint = await server((request) async {
      request.response.add(Uint8List(artworkResponseByteLimit));
      await request.response.close();
    });
    final address = url(endpoint, 'twenty-mib');
    final bytes = await fetchArtworkBytesCached(address);
    expect(bytes.length, artworkResponseByteLimit);
    expect(identical(peekArtworkBytes(address), bytes), isTrue);
  });

  test('local mode rejects remote artwork with zero requests and preserves file cache', () async {
    var received = 0;
    final endpoint = await server((request) {
      received++;
      request.response.close();
    });
    await expectLater(
      fetchArtworkBytesCached(url(endpoint, 'blocked')),
      transportFailure,
    );
    expect(received, 0);
    final directory = await Directory.systemTemp.createTemp(
      'baka-workspace-cover-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/cover.png');
    await file.writeAsBytes([1, 2, 3]);
    final fileUrl = file.uri.toString();
    final bytes = await fetchArtworkBytesCached(fileUrl);
    final key = artworkCacheKey(fileUrl);
    await online();
    await policy.switchMode(WorkspaceMode.local);
    expect(identical(peekArtworkBytes(fileUrl), bytes), isTrue);
    expect(artworkCacheKey(fileUrl), key);
    for (final remoteFile in [
      'file://server/share/cover',
      'file:////server/share/cover',
      'file:///tmp/a%5Cb.png',
      'file:///tmp/a%2Fb.png',
    ]) {
      await expectLater(fetchArtworkBytes(remoteFile), throwsFormatException);
    }
  });

  test('native artwork is shared, evicted on epoch change and fetched by a fresh owner', () async {
    await online();
    var received = 0;
    final endpoint = await server((request) async {
      received++;
      expect(
        request.headers.value(HttpHeaders.acceptHeader),
        contains('image/'),
      );
      expect(
        request.headers.value(HttpHeaders.userAgentHeader),
        contains('Mozilla'),
      );
      request.response.add([1, 2, 3]);
      await request.response.close();
    });
    final address = url(endpoint, 'cache');
    final oldKey = artworkCacheKey(address);
    final first = fetchArtworkBytesCached(address);
    expect(identical(first, fetchArtworkBytesCached(address)), isTrue);
    final bytes = await first;
    expect(bytes, [1, 2, 3]);
    expect(identical(peekArtworkBytes(address), bytes), isTrue);
    expect(received, 1);
    await policy.switchMode(WorkspaceMode.local);
    expect(peekArtworkBytes(address), isNull);
    expect(artworkCacheKey(address), isNot(oldKey));
    await expectLater(fetchArtworkBytesCached(address), transportFailure);
    expect(received, 1);
    await policy.switchMode(WorkspaceMode.online);
    final fresh = fetchArtworkBytesCached(address);
    expect(identical(fresh, first), isFalse);
    expect(await fresh, bytes);
    expect(received, 2);
  });

  test(
    'epoch invalidation releases byte quota while retaining local covers',
    () async {
      await online();
      final cover = Uint8List(9 * 1024 * 1024);
      final directory = await Directory.systemTemp.createTemp(
        'baka-cover-quota-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final first = File('${directory.path}/first');
      final second = File('${directory.path}/second');
      await first.writeAsBytes(cover);
      await second.writeAsBytes(cover);
      final firstBytes = await fetchArtworkBytesCached(first.uri.toString());
      final endpoint = await server((request) async {
        request.response.add(cover);
        await request.response.close();
      });
      final address = url(endpoint, 'quota');
      await fetchArtworkBytesCached(address);
      await policy.switchMode(WorkspaceMode.local);
      expect(peekArtworkBytes(address), isNull);
      final secondBytes = await fetchArtworkBytesCached(second.uri.toString());
      expect(
        identical(peekArtworkBytes(first.uri.toString()), firstBytes),
        isTrue,
      );
      expect(
        identical(peekArtworkBytes(second.uri.toString()), secondBytes),
        isTrue,
      );
    },
  );

  test(
    'FFI rejects an old or different-capability token before network dispatch',
    () async {
      await online();
      var received = 0;
      final endpoint = await server((request) {
        received++;
        request.response.close();
      });
      final original = await policy.acquire(WorkspaceNetworkCapability.artwork);
      await policy.switchMode(WorkspaceMode.local);
      await policy.switchMode(WorkspaceMode.online);
      final wrong = await policy.acquire(WorkspaceNetworkCapability.stream);
      for (final permit in [original, wrong]) {
        await expectLater(
          bridge.callEntry('', '__artworkFetch', [
            {
              'version': 1,
              'url': url(endpoint, 'token'),
              'maxBytes': 20,
              'permit': permit.toNativeToken(),
            },
          ]),
          throwsA(
            predicate(
              (e) => e.toString().contains('workspace_request_expired'),
            ),
          ),
        );
      }
      expect(received, 0);
    },
  );

  test(
    'stalled native body is cancelled and cannot publish after online reentry',
    () async {
      await online();
      final started = Completer<void>();
      var received = 0;
      final held = <HttpResponse>[];
      final endpoint = await server((request) async {
        received++;
        if (received == 1) {
          request.response.bufferOutput = false;
          request.response.contentLength = 100000;
          request.response.add([1, 2, 3]);
          await request.response.flush();
          held.add(request.response);
          started.complete();
        } else {
          request.response.add([4, 5, 6]);
          await request.response.close();
        }
      });
      addTearDown(() async {
        for (final response in held) {
          try {
            await response.close();
          } catch (_) {}
        }
      });
      final address = url(endpoint, 'stalled');
      final old = fetchArtworkBytesCached(address);
      final rejected = expectLater(
        old.timeout(const Duration(seconds: 3)),
        transportFailure,
      );
      await started.future.timeout(const Duration(seconds: 5));
      await policy.switchMode(WorkspaceMode.local);
      await policy.switchMode(WorkspaceMode.online);
      final fresh = fetchArtworkBytesCached(address);
      expect(await fresh, [4, 5, 6]);
      await rejected;
      expect(peekArtworkBytes(address), [4, 5, 6]);
      expect(identical(fetchArtworkBytesCached(address), fresh), isTrue);
      expect(received, 2);
    },
  );

  test('cancelled pending redirect never dispatches its target', () async {
    await online();
    final started = Completer<void>();
    final release = Completer<void>();
    var targets = 0;
    final endpoint = await server((request) async {
      if (request.uri.path == '/target') {
        targets++;
        request.response.add([1]);
      } else {
        request.response.statusCode = 302;
        request.response.headers.set(HttpHeaders.locationHeader, '/target');
        started.complete();
        await release.future;
      }
      try {
        await request.response.close();
      } catch (_) {}
    });
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    final old = fetchArtworkBytesCached(url(endpoint, 'redirect'));
    final rejected = expectLater(
      old.timeout(const Duration(seconds: 3)),
      transportFailure,
    );
    await started.future.timeout(const Duration(seconds: 5));
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    release.complete();
    await rejected;
    expect(targets, 0);
  });

  test(
    'native body limits, empty/status errors and cache retry stay bounded',
    () async {
      await online();
      var failures = 0;
      final endpoint = await server((request) async {
        switch (request.uri.path) {
          case '/declared':
            request.response.contentLength = 21;
            request.response.add(List.filled(21, 0));
          case '/chunked':
            request.response.add(List.filled(21, 0));
          case '/retry':
            if (++failures == 1) {
              request.response.statusCode = 500;
            } else {
              request.response.add([7, 8]);
            }
        }
        try {
          await request.response.close();
        } catch (_) {}
      });
      for (final path in ['declared', 'chunked']) {
        await expectLater(
          fetchArtworkBytes(url(endpoint, path), maxBytes: 20),
          throwsA(
            predicate(
              (e) => e.toString().contains('artwork_exceeds_byte_limit'),
            ),
          ),
        );
      }
      await expectLater(
        fetchArtworkBytes(url(endpoint, 'empty')),
        transportFailure,
      );
      final address = url(endpoint, 'retry');
      await expectLater(fetchArtworkBytesCached(address), transportFailure);
      expect(peekArtworkBytes(address), isNull);
      expect(await fetchArtworkBytesCached(address), [7, 8]);
      expect(failures, 2);
    },
  );

  test(
    'real handler publishes managed remote music as an owned local file',
    () async {
      await online();
      final directory = await Directory.systemTemp.createTemp(
        'baka-media-handler-',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      final audio = ControlledAudioPlayer();
      audio.loaded.complete(null);
      final handler = BakaAudioHandler(
        audioPlayer: audio,
        mediaArtworkDirectory: () async => directory,
      );
      addTearDown(() async {
        await handler.closeMediaArtwork();
        await audio.dispose();
        await directory.delete(recursive: true);
      });
      var received = 0;
      final endpoint = await server((request) async {
        received++;
        request.response.add([1, 2, 3]);
        await request.response.close();
      });
      final ready = handler.mediaItem.firstWhere(
        (item) => item?.artUri?.scheme == 'file',
      );
      handler.publishMusicMediaItem(
        MediaItem(
          id: 'song',
          title: 'Song',
          artUri: Uri.parse(url(endpoint, 'system')),
          artHeaders: {'Cookie': 'never forwarded'},
        ),
      );
      expect(handler.mediaItem.value!.artUri, isNull);
      expect(handler.mediaItem.value!.artHeaders, isNull);
      final item = (await ready.timeout(const Duration(seconds: 5)))!;
      expect(await File.fromUri(item.artUri!).readAsBytes(), [1, 2, 3]);
      expect(item.artHeaders, isNull);
      expect(received, 1);
      final video = MvPlaybackController(
        resolve: (_) async => throw StateError('video_not_loaded'),
        mixWithOthers: () => false,
      );
      final videoReady = handler.mediaItem.firstWhere(
        (value) =>
            value?.id.startsWith('video:') == true &&
            value?.artUri?.scheme == 'file',
      );
      handler.setVideoSuspended(true);
      handler.attachVideo(
        video,
        Track(
          providerId: 'fixture',
          id: 'v',
          title: 'Video',
          raw: {'mv': 'v', 'coverImg': url(endpoint, 'video-system')},
        ),
      );
      expect(handler.mediaItem.value!.artUri, isNull);
      final videoItem = (await videoReady.timeout(const Duration(seconds: 5)))!;
      expect(await File.fromUri(videoItem.artUri!).readAsBytes(), [1, 2, 3]);
      expect(received, 2);
      handler.publishMusicMediaItem(
        MediaItem(id: 'song', title: 'Updated music', artUri: item.artUri),
      );
      expect(handler.mediaItem.value!.id, videoItem.id);
      handler.setVideoSuspended(false);
      expect(handler.mediaItem.value!.title, 'Updated music');
      expect(handler.mediaItem.value!.artUri, item.artUri);
      await video.close();
      video.dispose();
      await policy.switchMode(WorkspaceMode.local);
      handler.publishMusicMediaItem(
        MediaItem(
          id: 'blocked',
          title: 'Blocked',
          artUri: Uri.parse(url(endpoint, 'blocked-system')),
        ),
      );
      expect(handler.mediaItem.value!.artUri, isNull);
      await handler.closeMediaArtwork();
      expect(handler.mediaItem.value!.id, 'blocked');
      expect(handler.mediaItem.value!.artUri, isNull);
      expect(received, 2);
    },
  );

  test(
    'installing managed policy cancels an already dispatched legacy client',
    () async {
      binding.dispose();
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final started = Completer<void>();
      final release = Completer<void>();
      final endpoint = await server((request) async {
        started.complete();
        await release.future;
        try {
          await request.response.close();
        } catch (_) {}
      });
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final old = fetchArtworkBytesCached(url(endpoint, 'legacy'));
      final rejected = expectLater(
        old.timeout(const Duration(seconds: 3)),
        throwsA(
          anyOf(
            isA<HttpException>(),
            isA<SocketException>(),
            isA<StateError>(),
          ),
        ),
      );
      await started.future.timeout(const Duration(seconds: 5));
      binding = ArtworkWorkspaceBinding(policy: policy, bridge: bridge);
      await rejected;
      expect(peekArtworkBytes(url(endpoint, 'legacy')), isNull);
      release.complete();
    },
  );

  test('online binding cannot be removed to bypass the policy', () async {
    await online();
    expect(binding.dispose, throwsStateError);
    await policy.switchMode(WorkspaceMode.local);
    binding.dispose();
  });
}
