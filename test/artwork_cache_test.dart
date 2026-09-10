import 'dart:io';

import 'package:baka_music/player/artwork_network.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
