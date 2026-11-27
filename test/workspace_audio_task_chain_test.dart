import 'dart:async';
import 'dart:io';

import 'package:baka_music/download/audio_download.dart';
import 'package:baka_music/download/download_cancellation.dart';
import 'package:baka_music/download/download_integrity.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('native audio owns resume, redirect credentials, terminal release and publication', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final directory = await Directory.systemTemp.createTemp(
      'baka-audio-chain-',
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirected = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final paths = <String>[];
    final ranges = <String?>[];
    final held = <HttpResponse>[];
    final progress = Completer<void>();
    final payload = <int>[...'fLaC'.codeUnits, ...List.filled(996, 8)];
    final bodyRequests = <HttpHeaders>[];
    redirected.listen((request) async {
      bodyRequests.add(request.headers);
      request.response.headers.contentType = ContentType('audio', 'flac');
      request.response.add(payload);
      await request.response.close();
    });
    server.listen((request) async {
      paths.add(request.uri.path);
      ranges.add(request.headers.value('range'));
      try {
        if (request.uri.path == '/redirect') {
          expect(request.headers.value('authorization'), 'Bearer fixture');
          request.response.statusCode = 302;
          request.response.headers.set(
            'location',
            'http://127.0.0.1:${redirected.port}/body',
          );
        } else if (request.uri.path == '/stall') {
          request.response.headers.contentType = ContentType('audio', 'flac');
          request.response.bufferOutput = false;
          request.response.contentLength = payload.length;
          request.response.add(payload.sublist(0, 500));
          await request.response.flush();
          held.add(request.response);
          return;
        } else if (request.uri.path == '/invalid') {
          request.response.headers.contentType = ContentType('text', 'html');
          request.response.add('<html>failure</html>'.codeUnits);
        } else {
          request.response.headers.contentType = ContentType('audio', 'flac');
          request.response.add(payload);
        }
        await request.response.close();
      } catch (_) {
        /* The original native owner closes cancelled bodies. */
      }
    });
    addTearDown(() async {
      await policy.restoreLocalOnly();
      policy.dispose();
      await server.close(force: true);
      await redirected.close(force: true);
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
        'taskId': 'native-audio',
        'generation': '$generation',
        'permit': permit.toNativeToken(),
      }) as Map;
      return owner['lease'] as String;
    }

    final destination = '${directory.path}/song.mp3';
    final part = File(createDownloadPartPath(destination, 'native-audio'));
    Future<String> download(String lease, String path) => downloadAudioFile(
      bridge: bridge,
      taskLease: lease,
      url: 'http://127.0.0.1:${server.port}/$path',
      destination: destination,
      headers: {
        'Authorization': 'Bearer fixture',
        'Cookie': 'fixture=1',
        'Referer': 'https://audio.test/',
      },
      cancellation: DownloadCancellationToken(),
      onProgress: (received, _) {
        if (path == 'stall' && received == 500 && !progress.isCompleted) {
          progress.complete();
        }
      },
      onFinalized: (_) {},
    ).timeout(const Duration(seconds: 10));
    await expectLater(
      download('unknown', 'forbidden'),
      throwsA(isA<RustBridgeException>()),
    );
    expect(paths, isEmpty);
    final first = await start(0);
    final completed = await download(first, 'redirect');
    expect(completed.endsWith('song.flac'), true);
    expect(await File(completed).readAsBytes(), payload);
    expect(bodyRequests.single.value('authorization'), isNull);
    expect(bodyRequests.single.value('cookie'), isNull);
    expect(bodyRequests.single.value('referer'), 'https://audio.test/');
    await expectLater(
      download(first, 'duplicate'),
      throwsA(isA<RustBridgeException>()),
    );
    expect(paths, ['/redirect']);
    await task({'op': 'release', 'lease': first});
    final second = await start(1);
    final failed = expectLater(download(second, 'stall'), throwsStateError);
    await progress.future.timeout(const Duration(seconds: 5));
    expect(policy.snapshot!.activeMode, WorkspaceMode.online);
    await task({'op': 'release', 'lease': second});
    await failed;
    expect(await part.readAsBytes(), payload.sublist(0, 500));
    expect(await File(completed).readAsBytes(), payload);
    final third = await start(2);
    final resumed = await download(third, 'restart');
    // Different endpoint and no strong validator: restart instead of mixing bytes.
    expect(ranges.last, isNull);
    expect(resumed.endsWith('song (1).flac'), true);
    expect(await File(resumed).readAsBytes(), payload);
    expect(await part.exists(), false);
    await task({'op': 'release', 'lease': third});
    final fourth = await start(3);
    await expectLater(download(fourth, 'invalid'), throwsStateError);
    expect(await part.exists(), false);
    expect(
      directory
          .listSync()
          .where((entry) => entry.path.endsWith('.flac'))
          .length,
      2,
    );
    await task({'op': 'release', 'lease': fourth});
  });
}
