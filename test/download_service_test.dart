// downloadToFile 端到端测试：本地 HTTP 服务 → .part → 校验 → 原子改名。
// MP3 魔数（ID3 头）由测试服务端下发。

import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';

import 'dart:async';

import 'package:baka_music/download/download_integrity.dart';
import 'package:baka_music/download/download_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('downloadToFile completes and renames atomically', () async {
    // 最小 ID3 头 mp3（>4 字节，签名校验通过）
    final mp3 = <int>[
      0x49,
      0x44,
      0x33,
      3,
      0,
      0,
      0,
      0,
      0,
      0,
      ...List.filled(2048, 0x55),
    ];

    final server = await HttpServer.bind('127.0.0.1', 0);
    final url = 'http://127.0.0.1:${server.port}/song.mp3';
    server.listen((request) async {
      final range = request.headers.value('range');
      if (range != null) {
        // 断点续传：解析 bytes=N-
        final start = int.parse(range.split('=')[1].split('-').first);
        request.response.statusCode = 206;
        request.response.headers.set(
          'content-range',
          'bytes $start-${mp3.length - 1}/${mp3.length}',
        );
        request.response.headers.set('content-type', 'audio/mpeg');
        await request.response.addStream(
          Stream.fromIterable([mp3.sublist(start)]),
        );
        await request.response.close();
        return;
      }
      request.response.statusCode = 200;
      request.response.headers.set('content-type', 'audio/mpeg');
      request.response.headers.set('content-length', '${mp3.length}');
      await request.response.addStream(Stream.fromIterable([mp3]));
      await request.response.close();
    });

    final dir = await Directory.systemTemp.createTemp('baka_dl_test');
    final basePath =
        '${dir.path}/1% Low Battery Girl (feat. ChiliChill) - Sān-Z & HOYO-MiX';

    // 模拟已有 .part（断点续传场景）：先写前 500 字节
    final partPath = createDownloadPartPath(basePath, url);
    await File(partPath).writeAsBytes(mp3.sublist(0, 500));

    final finalPath = await Isolate.run(
      () => downloadToFile(
        url: url,
        basePath: basePath,
        headers: {'user-agent': 'test'},
      ),
    );

    expect(finalPath, '$basePath.mp3');
    final file = File(finalPath);
    expect(await file.exists(), isTrue);
    expect(await file.length(), mp3.length);
    expect(
      await File(partPath).exists(),
      isFalse,
      reason: '.part should be renamed away',
    );
    // 内容校验：头部 ID3 完整
    final head = await file
        .openRead(0, 4)
        .fold<List<int>>(<int>[], (b, c) => b..addAll(c));
    expect(head, [0x49, 0x44, 0x33, 3]);

    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('non-media payload is rejected', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    final url = 'http://127.0.0.1:${server.port}/song.mp3';
    server.listen((request) async {
      request.response.statusCode = 200;
      request.response.headers.set('content-type', 'text/html');
      await request.response.addStream(
        Stream.fromIterable(['<html>not a song</html>'.codeUnits]),
      );
      await request.response.close();
    });

    final dir = await Directory.systemTemp.createTemp('baka_dl_bad');
    final basePath = '${dir.path}/Artist - Song';

    await expectLater(
      Isolate.run(() => downloadToFile(url: url, basePath: basePath)),
      throwsA(isA<DownloadIntegrityError>()),
    );

    await server.close(force: true);
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(seconds: 30)));
}
