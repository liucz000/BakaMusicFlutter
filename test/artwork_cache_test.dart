import 'dart:async';
import 'dart:io';

import 'package:baka_music/player/artwork_network.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('default artwork limit accepts 20 MiB and preserves explicit smaller bounds', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      requests++;
      final size = int.parse(request.uri.path.substring(1));
      request.response.contentLength = size;
      request.response.add(Uint8List(size));
      try {
        await request.response.close();
      } catch (_) {}
    });
    String url(int size) => 'http://127.0.0.1:${server.port}/$size';
    const twelve = 12 * 1024 * 1024;
    expect(
      (await fetchArtworkBytes(url(artworkResponseByteLimit))).length,
      artworkResponseByteLimit,
    );
    expect(
      (await fetchArtworkBytes(url(twelve), maxBytes: twelve)).length,
      twelve,
    );
    await expectLater(
      fetchArtworkBytes(url(twelve), maxBytes: 10 * 1024 * 1024),
      throwsStateError,
    );
    await expectLater(
      fetchArtworkBytes(url(artworkResponseByteLimit + 1)),
      throwsStateError,
    );
    final before = requests;
    for (final limit in [0, artworkResponseByteLimit + 1]) {
      await expectLater(
        fetchArtworkBytes(url(1), maxBytes: limit),
        throwsArgumentError,
      );
    }
    expect(
      requests,
      before,
      reason: 'invalid limits must fail before dispatch',
    );
  });

  test(
    'byte pressure retains reused covers without fetching them again',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final cover = Uint8List(9 * 1024 * 1024);
      var requests = 0;
      server.listen((request) async {
        requests++;
        request.response.add(cover);
        await request.response.close();
      });
      String url(int index) => 'http://127.0.0.1:${server.port}/$index';
      final first = await fetchArtworkBytesCached(url(0));
      await fetchArtworkBytesCached(url(1));
      expect(identical(await fetchArtworkBytesCached(url(0)), first), isTrue);
      await fetchArtworkBytesCached(url(2));
      final reused = await fetchArtworkBytesCached(url(0));
      debugPrint('artwork byte pressure: HTTP requests=$requests');
      expect(requests, 3, reason: 'Recently reused artwork must stay cached');
      expect(identical(reused, first), isTrue);
      expect(peekArtworkBytes(url(1)), isNull);
      expect(peekArtworkBytes(url(2)), isNotNull);
    },
  );

  test(
    'byte eviction follows access order despite out-of-order completion',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final arrived = Completer<void>();
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final cover = Uint8List(9 * 1024 * 1024);
      server.listen((request) async {
        if (request.uri.path == '/slow') {
          arrived.complete();
          await release.future;
        }
        request.response.add(cover);
        await request.response.close();
      });
      String url(String name) => 'http://127.0.0.1:${server.port}/$name';
      final slow = fetchArtworkBytesCached(url('slow'));
      await arrived.future;
      final recent = await fetchArtworkBytesCached(url('recent'));
      release.complete();
      await slow;
      await fetchArtworkBytesCached(url('new'));
      expect(identical(peekArtworkBytes(url('recent')), recent), isTrue);
      expect(peekArtworkBytes(url('slow')), isNull);
      expect(peekArtworkBytes(url('new')), isNotNull);
    },
  );

  test('entry pressure also keeps the most recently reused cover', () async {
    final directory = await Directory.systemTemp.createTemp(
      'baka-artwork-lru-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final urls = <String>[];
    for (var index = 0; index < artworkCacheEntryLimit; index++) {
      final file = File('${directory.path}/$index');
      await file.writeAsBytes([index]);
      urls.add(file.uri.toString());
      await fetchArtworkBytesCached(urls.last);
    }
    final first = peekArtworkBytes(urls.first);
    final next = File('${directory.path}/next');
    await next.writeAsBytes([255]);
    await fetchArtworkBytesCached(next.uri.toString());
    expect(identical(peekArtworkBytes(urls.first), first), isTrue);
    expect(peekArtworkBytes(urls[1]), isNull);
  });

  test('local artwork is bounded and shared without HTTP', () async {
    final directory = await Directory.systemTemp.createTemp('baka-artwork-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/cover.png');
    await file.writeAsBytes([1, 2, 3]);
    final url = file.uri.toString();
    expect(await fetchArtworkBytesCached(url), [1, 2, 3]);
    expect(peekArtworkBytes(url), [1, 2, 3]);
    await expectLater(fetchArtworkBytes(url, maxBytes: 2), throwsStateError);
    await file.writeAsBytes([]);
    await expectLater(fetchArtworkBytes(url), throwsFormatException);
    await expectLater(
      fetchArtworkBytes('file://server/share/cover.png'),
      throwsFormatException,
    );
    await expectLater(
      fetchArtworkBytes('data:image/png;base64,AA=='),
      throwsFormatException,
    );
  });

  test(
    'completed cover is synchronously available and requests are shared',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var requests = 0;
      server.listen((request) async {
        requests++;
        request.response.add([1, 2, 3]);
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));
      final url = 'http://127.0.0.1:${server.port}/cover';
      expect(peekArtworkBytes(url), isNull);
      final first = fetchArtworkBytesCached(url);
      final second = fetchArtworkBytesCached(url);
      expect(identical(first, second), isTrue);
      final bytes = await first;
      expect(identical(peekArtworkBytes(url), bytes), isTrue);
      expect(identical(await fetchArtworkBytesCached(url), bytes), isTrue);
      expect(requests, 1);
    },
  );

  test(
    'failed artwork can retry without leaving a first-frame entry',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var requests = 0;
      server.listen((request) async {
        if (++requests == 1) {
          request.response.statusCode = 500;
        } else {
          request.response.add([4, 5, 6]);
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));
      final url = 'http://127.0.0.1:${server.port}/retry';
      await expectLater(
        fetchArtworkBytesCached(url),
        throwsA(isA<HttpException>()),
      );
      expect(peekArtworkBytes(url), isNull);
      expect(await fetchArtworkBytesCached(url), [4, 5, 6]);
      expect(peekArtworkBytes(url), [4, 5, 6]);
      expect(requests, 2);
    },
  );
}
