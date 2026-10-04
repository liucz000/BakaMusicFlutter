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
  test('MV ABI uses the original native task once and release cancels its body online', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final directory = await Directory.systemTemp.createTemp(
      'baka-mv-task-chain-',
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final paths = <String>[];
    final held = <HttpResponse>[];
    final stalled = Completer<void>();
    server.listen((request) async {
      paths.add(request.uri.path);
      try {
        request.response.headers.contentType = ContentType('video', 'mp4');
        if (request.uri.path == '/stall') {
          request.response.contentLength = 100000;
          request.response.add([0, 0, 0, 16]);
          await request.response.flush();
          held.add(request.response);
          stalled.complete();
          return;
        }
        request.response.add(movie());
        await request.response.close();
      } catch (_) {
        /* Native cancellation closes the body. */
      }
    });
    addTearDown(() async {
      await policy.restoreLocalOnly();
      policy.dispose();
      await server.close(force: true);
      for (final response in held) {
        try {
          await response.close();
        } catch (_) {}
      }
      await directory.delete(recursive: true);
    });
    Future<dynamic> task(Map<String, Object?> command) =>
        bridge.callEntry('', '__workspaceDownloadTask', [
          {'version': 1, 'command': command},
        ]);
    final permit = await policy.acquire(WorkspaceNetworkCapability.download);
    Future<String> start(int generation) async {
      final owner = await task({
        'op': 'start',
        'taskId': 'video',
        'generation': generation.toString(),
        'permit': permit.toNativeToken(),
      }) as Map;
      return owner['lease'] as String;
    }

    Future<String> download(String lease, String path) => downloadVideoFile(
      bridge: bridge,
      taskLease: lease,
      source: VideoSource.fromJson({
        'url': 'http://127.0.0.1:${server.port}/$path',
        'headers': <String, String>{},
        'backupUrls': ['http://127.0.0.1:${server.port}/backup'],
        'videoQuality': '1080p',
        'availableVideoQualities': <Object>[],
      }),
      destination: '${directory.path}/video.mp4',
      isCancelled: () => false,
      onProgress: (_, _) {},
    ).timeout(const Duration(seconds: 5));
    await expectLater(
      download('unknown', 'forbidden'),
      throwsA(
        isA<RustBridgeException>().having(
          (e) => e.message,
          'unknown owner',
          'workspace_download_task_expired',
        ),
      ),
    );
    expect(paths, isEmpty);
    final first = await start(0);
    final completed = await download(first, 'complete');
    expect(await File(completed).readAsBytes(), movie());
    await expectLater(
      download(first, 'duplicate'),
      throwsA(
        isA<RustBridgeException>().having(
          (e) => e.message,
          'single native job',
          'workspace_download_task_transfer_claimed',
        ),
      ),
    );
    expect(paths, ['/complete']);
    expect(await task({'op': 'release', 'lease': first}), true);
    await expectLater(
      download(first, 'expired'),
      throwsA(isA<RustBridgeException>()),
    );
    final second = await start(1);
    final transfer = download(second, 'stall');
    final failed = expectLater(transfer, throwsA(isA<StateError>()));
    await stalled.future.timeout(const Duration(seconds: 5));
    expect(policy.snapshot!.activeMode, WorkspaceMode.online);
    expect(await task({'op': 'release', 'lease': second}), true);
    await failed;
    expect(paths, ['/complete', '/stall']);
    expect(directory.listSync().map((file) => file.path), [completed]);
    expect(await File(completed).readAsBytes(), movie());
    expect(await task({'op': 'check', 'lease': second}), false);
  });
}
