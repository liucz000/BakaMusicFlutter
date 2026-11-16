import 'dart:io';

import 'package:baka_music/download/download_postprocess.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('defaults to embedded metadata without a sidecar lyric file', () {
    const options = DownloadPostprocessOptions();
    expect(options.writeMetadata, isTrue);
    expect(options.writeCover, isTrue);
    expect(options.writeLyrics, isTrue);
    expect(options.writeLyricFile, isFalse);
    expect(options.conversion, DownloadConversion.original);
    expect(options.mp3Bitrate, DownloadMp3Bitrate.v0);
  });

  test('restores desktop MP3 rates and legacy fixed bitrate preferences', () {
    expect(DownloadMp3Bitrate.restore('v0'), DownloadMp3Bitrate.v0);
    expect(DownloadMp3Bitrate.restore('256k'), DownloadMp3Bitrate.cbr256);
    expect(DownloadMp3Bitrate.restore(192), DownloadMp3Bitrate.cbr192);
    expect(DownloadMp3Bitrate.restore(128), DownloadMp3Bitrate.v0);
    expect(DownloadMp3Bitrate.restore(null), DownloadMp3Bitrate.v0);
  });

  test('uses native export, never original ciphertext or rich payload', () {
    const text = LyricText(
      rawLrc: 'encrypted-provider-payload',
      translation: 'encrypted-translation',
      downloadLrc: '[00:01.000]<00:01.000>Hello<00:02.000>\n[00:01.000]你好',
    );
    expect(combineDownloadedLyrics(text), text.downloadLrc);
  });

  test(
    'missing native export fails closed rather than writing raw content',
    () {
      for (final raw in [
        '0123456789abcdef0123456789abcdef',
        '[1000,1000]Hello(1000,1000)',
        '[00:01.00]Hello',
      ]) {
        expect(
          () => combineDownloadedLyrics(LyricText(rawLrc: raw)),
          throwsStateError,
        );
      }
      expect(combineDownloadedLyrics(const LyricText(rawLrc: '')), '');
      expect(
        combineDownloadedLyrics(
          const LyricText(rawLrc: 'unused', downloadLrc: ''),
        ),
        '',
      );
    },
  );

  test('cover fetch accepts image magic and rejects fake content', () async {
    final png = <int>[
      0x89,
      0x50,
      0x4e,
      0x47,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
      ...List.filled(32, 0),
    ];
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(png);
      await request.response.close();
    });
    final cover = await fetchDownloadCover(
      'http://127.0.0.1:${server.port}/cover',
    );
    expect(cover?.mimeType, 'image/png');
    expect(cover?.fileExtension, 'png');
    expect(cover?.bytes, png);
    await server.close(force: true);
  });

  test('cover fetch sends browser user-agent unless overridden', () async {
    String? userAgent;
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((request) async {
      userAgent = request.headers.value(HttpHeaders.userAgentHeader);
      request.response.headers.contentType = ContentType('image', 'jpeg');
      request.response.add([0xff, 0xd8, 0xff, 0xd9]);
      await request.response.close();
    });

    await fetchDownloadCover('http://127.0.0.1:${server.port}/cover');
    expect(userAgent, contains('Mozilla/5.0'));
    await server.close(force: true);
  });

  test('missing artwork returns no cover', () async {
    expect(await fetchDownloadCover(null), isNull);
    expect(await fetchDownloadCover('  '), isNull);
  });

  test('cover extension follows image bytes instead of URL or MIME', () async {
    final images = <String, List<int>>{
      'jpg': [0xff, 0xd8, 0xff, 0xd9],
      'gif': [0x47, 0x49, 0x46, 0x38, 0x39, 0x61],
      'webp': [...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits],
    };
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(images[request.uri.query]!);
      await request.response.close();
    });
    for (final entry in images.entries) {
      final cover = await fetchDownloadCover(
        'http://127.0.0.1:${server.port}/cover.png?${entry.key}',
      );
      expect(cover!.fileExtension, entry.key);
      expect(cover.bytes, entry.value);
    }
  });

  test(
    'cover fetch rejects fake images, HTTP errors and oversized data',
    () async {
      final server = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.headers.contentType = ContentType('image', 'jpeg');
        if (request.uri.path == '/missing') {
          request.response.statusCode = HttpStatus.notFound;
        } else if (request.uri.path == '/fake') {
          request.response.add('not an image'.codeUnits);
        } else {
          request.response.add([0xff, 0xd8, 0xff, 0xd9]);
        }
        await request.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      await expectLater(fetchDownloadCover('$base/fake'), throwsStateError);
      await expectLater(
        fetchDownloadCover('$base/missing'),
        throwsA(isA<HttpException>()),
      );
      await expectLater(
        fetchDownloadCover('$base/large', maxBytes: 3),
        throwsStateError,
      );
    },
  );
}
