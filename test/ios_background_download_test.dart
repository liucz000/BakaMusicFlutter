import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'package:baka_music/download/ios_background_download.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/download_integrity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'stop barrier includes legacy tasks and acknowledgement uses event ID',
    () async {
      const channel = MethodChannel('cc.baka.music/background_download');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await IosBackgroundDownload.stopActive();
      await IosBackgroundDownload.acknowledge('bge2_fixture');
      expect(calls.map((call) => call.method), ['stopAll', 'acknowledge']);
      expect(calls.last.arguments, {'eventId': 'bge2_fixture'});
    },
  );

  test(
    'generation wire rejects numbers, noncanonical strings and u64 overflow',
    () {
      for (final raw in [
        7,
        7.0,
        '',
        '01',
        '-1',
        '1.0',
        '18446744073709551616',
      ]) {
        expect(
          IosBackgroundDownloadEvent.fromMap({'generation': raw}).generation,
          isNull,
        );
      }
      expect(
        IosBackgroundDownloadEvent.fromMap({
          'generation': '18446744073709551615',
        }).generation,
        '18446744073709551615',
      );
    },
  );

  test(
    'missing generation and terminal callbacks never invoke transitions',
    () async {
      var calls = 0;
      final coordinator = IosBackgroundDownloadCoordinator(
        transition:
            ({
              required phase,
              required generation,
              required event,
              eventGeneration,
              error,
            }) async {
              calls++;
              return {};
            },
      );
      final missing = await coordinator.accept(
        phase: 'transferring',
        generation: '1',
        event: const IosBackgroundDownloadEvent(
          kind: 'completed',
          taskId: 'job',
        ),
      );
      expect(missing['accepted'], false);
      expect(missing['reason'], 'invalid_generation');
      for (final phase in ['completed', 'failed', 'cancelled']) {
        final result = await coordinator.accept(
          phase: phase,
          generation: '1',
          event: const IosBackgroundDownloadEvent(
            kind: 'progress',
            taskId: 'job',
            generation: '1',
          ),
        );
        expect(result['accepted'], false);
        expect(result['reason'], 'terminal_state');
      }
      expect(calls, 0);
    },
  );

  test('background download event preserves task generation and progress', () {
    final event = IosBackgroundDownloadEvent.fromMap({
      'kind': 'progress',
      'taskId': 'qq:123',
      'generation': '7',
      'receivedBytes': 128,
      'totalBytes': 512,
      'errorCode': -1005,
      'errorDomain': 'NSURLErrorDomain',
      'statusCode': 206,
      'contentType': 'audio/mpeg',
    });
    expect(event.kind, 'progress');
    expect(event.taskId, 'qq:123');
    expect(event.generation, '7');
    expect(event.receivedBytes, 128);
    expect(event.totalBytes, 512);
    expect(event.errorCode, -1005);
    expect(event.errorDomain, 'NSURLErrorDomain');
    expect(event.statusCode, 206);
    expect(event.contentType, 'audio/mpeg');
  });

  test('background download event tolerates missing optional fields', () {
    final event = IosBackgroundDownloadEvent.fromMap({'kind': 'cancelled'});
    expect(event.kind, 'cancelled');
    expect(event.taskId, isEmpty);
    expect(event.generation, isNull);
    expect(event.error, isNull);
    expect(event.errorCode, isNull);
    expect(event.statusCode, isNull);
  });

  test('staging path is hidden and isolated by generation', () {
    final first = iosBackgroundDownloadStagingPath(
      basePath: p.join('music', 'Artist - Song'),
      taskId: 'qq:123',
      generation: '1',
    );
    final second = iosBackgroundDownloadStagingPath(
      basePath: p.join('music', 'Artist - Song'),
      taskId: 'qq:123',
      generation: '2',
    );
    expect(p.basename(first), startsWith('.'));
    expect(first, endsWith('.part'));
    expect(second, isNot(first));
  });

  test('completed staging file gains detected extension atomically', () async {
    final dir = await Directory.systemTemp.createTemp('baka_ios_complete');
    addTearDown(() => dir.delete(recursive: true));
    final requested = p.join(dir.path, 'Artist - Song');
    final staging = iosBackgroundDownloadStagingPath(
      basePath: requested,
      taskId: 'qq:123',
      generation: '3',
    );
    final payload = <int>[
      0x49,
      0x44,
      0x33,
      3,
      0,
      0,
      0,
      0,
      ...List.filled(64, 0x55),
    ];
    await File(staging).writeAsBytes(payload);

    final finalPath = await finalizeIosBackgroundDownload(
      taskId: 'qq:123',
      generation: '3',
      requestedPath: requested,
      event: IosBackgroundDownloadEvent(
        kind: 'completed',
        taskId: 'qq:123',
        generation: '3',
        path: staging,
        receivedBytes: payload.length,
        totalBytes: payload.length,
        statusCode: 200,
        contentType: 'audio/mpeg; charset=binary',
      ),
    );

    expect(finalPath, '$requested.mp3');
    expect(await File(finalPath).readAsBytes(), payload);
    expect(await File(staging).exists(), isFalse);
  });

  test(
    'completed staging file does not replace an existing download',
    () async {
      final dir = await Directory.systemTemp.createTemp('baka_ios_unique');
      addTearDown(() => dir.delete(recursive: true));
      final requested = p.join(dir.path, 'Artist - Song');
      await File('$requested.mp3').writeAsBytes([1, 2, 3, 4]);
      final staging = iosBackgroundDownloadStagingPath(
        basePath: requested,
        taskId: 'qq:123',
        generation: '4',
      );
      await File(staging)
          .writeAsBytes([0x49, 0x44, 0x33, 3, ...List.filled(32, 0)]);

      final finalPath = await finalizeIosBackgroundDownload(
        taskId: 'qq:123',
        generation: '4',
        requestedPath: requested,
        event: IosBackgroundDownloadEvent(
          kind: 'completed',
          taskId: 'qq:123',
          generation: '4',
          path: staging,
          statusCode: 200,
          contentType: 'application/octet-stream',
        ),
      );

      expect(finalPath, '$requested (1).mp3');
      expect(await File('$requested.mp3').readAsBytes(), [1, 2, 3, 4]);
    },
  );

  test('invalid completed response removes the staging payload', () async {
    final dir = await Directory.systemTemp.createTemp('baka_ios_invalid');
    addTearDown(() => dir.delete(recursive: true));
    final requested = p.join(dir.path, 'Artist - Song');
    final staging = iosBackgroundDownloadStagingPath(
      basePath: requested,
      taskId: 'qq:123',
      generation: '5',
    );
    await File(staging).writeAsString('<html>not media</html>');

    await expectLater(
      finalizeIosBackgroundDownload(
        taskId: 'qq:123',
        generation: '5',
        requestedPath: requested,
        event: IosBackgroundDownloadEvent(
          kind: 'completed',
          taskId: 'qq:123',
          generation: '5',
          path: staging,
          receivedBytes: 22,
          totalBytes: 22,
          statusCode: 403,
          contentType: 'text/html',
        ),
      ),
      throwsA(isA<DownloadIntegrityError>()),
    );
    expect(await File(staging).exists(), isFalse);
  });

  test('completion rejects a staging path from another task', () async {
    final dir = await Directory.systemTemp.createTemp('baka_ios_mismatch');
    addTearDown(() => dir.delete(recursive: true));
    final requested = p.join(dir.path, 'Artist - Song');
    final other = iosBackgroundDownloadStagingPath(
      basePath: requested,
      taskId: 'qq:other',
      generation: '6',
    );
    await File(other)
        .writeAsBytes([0x49, 0x44, 0x33, 3, ...List.filled(32, 0)]);

    await expectLater(
      finalizeIosBackgroundDownload(
        taskId: 'qq:123',
        generation: '6',
        requestedPath: requested,
        event: IosBackgroundDownloadEvent(
          kind: 'completed',
          taskId: 'qq:123',
          generation: '6',
          path: other,
          statusCode: 200,
          contentType: 'audio/mpeg',
        ),
      ),
      throwsA(isA<DownloadIntegrityError>()),
    );
    expect(await File(other).exists(), isTrue);
  });

  test('stale staging cleanup stays inside the download root', () async {
    final root = await Directory.systemTemp.createTemp('baka_ios_root');
    final outside = await Directory.systemTemp.createTemp('baka_ios_outside');
    addTearDown(() => root.delete(recursive: true));
    addTearDown(() => outside.delete(recursive: true));
    final owned = File(p.join(root.path, '.song.123.part'));
    final finalFile = File(p.join(root.path, 'song.mp3'));
    final foreign = File(p.join(outside.path, '.song.123.part'));
    await owned.writeAsBytes([1]);
    await finalFile.writeAsBytes([2]);
    await foreign.writeAsBytes([3]);

    await discardIosBackgroundDownloadStagingFile(
      path: owned.path,
      rootPath: root.path,
    );
    await discardIosBackgroundDownloadStagingFile(
      path: finalFile.path,
      rootPath: root.path,
    );
    await discardIosBackgroundDownloadStagingFile(
      path: foreign.path,
      rootPath: root.path,
    );

    expect(await owned.exists(), isFalse);
    expect(await finalFile.exists(), isTrue);
    expect(await foreign.exists(), isTrue);
  });

  test(
    'transient iOS URLSession errors are limited to known network codes',
    () {
      expect(isTransientIosDownloadError(-1005), isTrue);
      expect(isTransientIosDownloadError(-1009), isTrue);
      expect(isTransientIosDownloadError(-1200), isFalse);
      expect(isTransientIosDownloadError(null), isFalse);
    },
  );

  test(
    'coordinator maps progress and completion without native loading',
    () async {
      final calls = <Map<String, Object?>>[];
      final coordinator = IosBackgroundDownloadCoordinator(
        transition:
            ({
              required phase,
              required generation,
              required event,
              eventGeneration,
              error,
            }) async {
              calls.add({
                'phase': phase,
                'generation': generation,
                'event': event,
                'eventGeneration': eventGeneration,
                'error': error,
              });
              return {
                'phase': event == 'transfer_started'
                    ? 'transferring'
                    : 'postprocessing',
                'generation': generation,
                'accepted': true,
              };
            },
      );
      final progress = await coordinator.accept(
        phase: 'resolving',
        generation: '4',
        event: const IosBackgroundDownloadEvent(
          kind: 'progress',
          taskId: 'task',
          generation: '4',
        ),
      );
      final completed = await coordinator.accept(
        phase: 'transferring',
        generation: '4',
        event: const IosBackgroundDownloadEvent(
          kind: 'completed',
          taskId: 'task',
          generation: '4',
        ),
      );
      expect(progress['phase'], 'transferring');
      expect(completed['phase'], 'postprocessing');
      expect(calls.map((call) => call['event']), [
        'transfer_started',
        'transfer_finished',
      ]);
    },
  );

  test(
    'coordinator drops stale callbacks before invoking native transition',
    () async {
      var invoked = false;
      final coordinator = IosBackgroundDownloadCoordinator(
        transition:
            ({
              required phase,
              required generation,
              required event,
              eventGeneration,
              error,
            }) async {
              invoked = true;
              return const {};
            },
      );
      final result = await coordinator.accept(
        phase: 'transferring',
        generation: '8',
        event: const IosBackgroundDownloadEvent(
          kind: 'failed',
          taskId: 'task',
          generation: '7',
          error: 'old callback',
        ),
      );
      expect(result['accepted'], false);
      expect(result['reason'], 'stale_generation');
      expect(invoked, false);
    },
  );
}
