import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/model/music_video.dart';
import 'package:baka_music/download/video_download.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mv_download_test.dart' show movie;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'C ABI gates MV jobs and cancels stalled HLS segments across reentry',
    () async {
      SharedPreferences.setMockInitialValues({});
      final policy = await WorkspaceService.open();
      final bridge = RustBridge.instance;
      final directory = await Directory.systemTemp.createTemp(
        'baka-workspace-mv-',
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final held = <HttpResponse>[];
      final paths = <String>[];
      var segmentStarted = Completer<void>();
      server.listen((request) async {
        paths.add(request.uri.path);
        try {
          if (request.uri.path == '/ok.mp4') {
            request.response.headers.contentType = ContentType('video', 'mp4');
            request.response.add(movie());
            await request.response.close();
          } else if (request.uri.path == '/index.m3u8') {
            request.response.headers.contentType = ContentType(
              'application',
              'vnd.apple.mpegurl',
            );
            request.response.write(
              '#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:1,\n/one.ts\n#EXTINF:1,\n/two.ts\n#EXT-X-ENDLIST\n',
            );
            await request.response.close();
          } else {
            request.response.headers.contentType = ContentType(
              'video',
              request.uri.path == '/one.ts' ? 'mp2t' : 'mp4',
            );
            request.response.bufferOutput = false;
            request.response.contentLength = 100000;
            request.response.add([0x47, 0, 0, 0]);
            await request.response.flush();
            held.add(request.response);
            // HLS progress counts completed segments, so observe its request.
            if (request.uri.path == '/one.ts' && !segmentStarted.isCompleted) {
              segmentStarted.complete();
            }
          }
        } catch (_) {
          // Expected peer shutdown when the native policy drops the response.
        }
      });
      addTearDown(() async {
        await policy.restoreLocalOnly();
        await server.close(force: true);
        for (final response in held) {
          try {
            await response.close();
          } catch (_) {}
        }
        await directory.delete(recursive: true);
      });
      final base = 'http://127.0.0.1:${server.port}';
      VideoSource source(String path) => VideoSource.fromJson({
        'url': '$base/$path',
        'headers': <String, String>{},
        'backupUrls': ['$base/backup.mp4'],
        'videoQuality': '1080p',
        'availableVideoQualities': <Object>[],
      });
      Future<String> download(String path) => downloadVideoFile(
        bridge: bridge,
        source: source(path),
        destination: '${directory.path}/video.mp4',
        isCancelled: () => false,
        // Wait for native receipt, not merely a server-side flush.
        onProgress: (received, _) {
          if (received == 4 && !segmentStarted.isCompleted) {
            segmentStarted.complete();
          }
        },
      ).timeout(const Duration(seconds: 5));
      await expectLater(
        download('video.mp4'),
        throwsA(
          isA<RustBridgeException>().having(
            (error) => error.message,
            'message',
            contains('workspace_network_disabled'),
          ),
        ),
      );
      expect(paths, isEmpty);
      expect(directory.listSync(), isEmpty);
      await policy.unlock(confirmed: true);
      await policy.switchMode(WorkspaceMode.online);
      final completed = await download('ok.mp4');
      expect(await File(completed).readAsBytes(), movie());
      for (final path in ['video.mp4', 'index.m3u8']) {
        await policy.switchMode(WorkspaceMode.online);
        segmentStarted = Completer<void>();
        final transfer = download(path);
        final failed = expectLater(transfer, throwsA(isA<StateError>()));
        await segmentStarted.future.timeout(const Duration(seconds: 5));
        await policy.switchMode(WorkspaceMode.local);
        await policy.switchMode(WorkspaceMode.online);
        await failed;
        expect(directory.listSync().map((file) => file.path), [completed]);
        expect(await File(completed).readAsBytes(), movie());
      }
      expect(paths, ['/ok.mp4', '/video.mp4', '/index.m3u8', '/one.ts']);
      expect(paths, isNot(contains('/two.ts')));
      expect(paths, isNot(contains('/backup.mp4')));
    },
  );
}
