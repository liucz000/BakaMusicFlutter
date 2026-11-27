import 'support/v2_fixture.dart';

import 'package:baka_music/services/workspace_plugin_binding.dart';

import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_integrity.dart';
import 'package:baka_music/download/download_postprocess.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/download/workspace_download_session.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

class _Resolver extends QualityResolver {
  _Resolver(super.bridge, this.url);
  final String url;
  Completer<void>? delay;
  final started = Completer<void>();
  int calls = 0;
  @override
  Future<MediaSource> resolveDownloadOnce(
    Track track,
    String quality, {
    required String taskLease,
  }) => resolveOnce(track, quality);

  @override
  Future<MediaSource> resolveOnce(Track track, String quality) async {
    calls++;
    if (!started.isCompleted) started.complete();
    await delay?.future;
    return MediaSource(url: url);
  }
}

const _noPostprocess = DownloadPostprocessOptions(
  writeMetadata: false,
  writeCover: false,
  writeLyrics: false,
  writeLyricFile: false,
);

Future<DownloadTask> _waitTask(
  DownloadService service,
  bool Function(DownloadTask) matches,
) async {
  final done = Completer<DownloadTask>();
  void read() {
    for (final task in service.tasksNotifier.value) {
      if (!done.isCompleted && task.state == DownloadTaskState.failed) {
        done.completeError(StateError('task failed: ${task.error}'));
      } else if (matches(task) && !done.isCompleted) {
        done.complete(task);
      }
    }
  }

  service.tasksNotifier.addListener(read);
  read();
  try {
    return await done.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        final task = service.tasksNotifier.value.single;
        throw StateError(
          'wait failed: ${task.state} ${task.nativePhase} ${task.receivedBytes}/${task.totalBytes} ${task.error}',
        );
      },
    );
  } finally {
    service.tasksNotifier.removeListener(read);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final phase in ['body', 'resolve', 'cover']) {
    test(
      'managed audio preserves $phase checkpoint and requires a fresh session',
      () async {
        final previousOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previousOverrides);
        SharedPreferences.setMockInitialValues({});
        final policy = await WorkspaceService.open();
        await policy.unlock(confirmed: true);
        await policy.switchMode(WorkspaceMode.online);
        final fixtureBridge = await RustBridge.ensureCore();
        final fixtureBinding = WorkspacePluginBinding(
          policy: policy,
          bridge: fixtureBridge,
        );
        addTearDown(fixtureBinding.dispose);
        await fixtureBridge.importPlugin(
          'download-fixture.js',
          v2Fixture(
            id: 'test.fixture',
            capabilities: ['media.resolve'],
            handlers: 'media: {resolve: async () => ({url: "https://example.test/audio"})}',
          ),
        );
        final permit = await policy.acquire(
          WorkspaceNetworkCapability.download,
        );
        final session = await WorkspaceDownloadSession.open(policy, permit);
        final directory = await Directory.systemTemp.createTemp(
          'baka-workspace-audio-',
        );
        final support = Directory(
          p.join(directory.path, 'Library', 'Application Support'),
        );
        final documents = Directory(p.join(directory.path, 'Documents'));
        await support.create(recursive: true);
        await documents.create();
        final storage = await IosDownloadStorage.load(
          supportDirectory: () async => support,
          documentsDirectory: () async => documents,
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final payload = [0x49, 0x44, 0x33, 3, ...List.filled(2000, 0)];
        var audioRequests = 0, coverRequests = 0;
        String? resumeRange;
        final held = <HttpResponse>[];
        final coverStarted = Completer<void>();
        server.listen((request) async {
          try {
            if (request.uri.path == '/cover') {
              coverRequests++;
              if (coverRequests == 1) {
                request.response.contentLength = 100000;
                request.response.add([0x89, 0x50, 0x4e, 0x47]);
                await request.response.flush();
                held.add(request.response);
                coverStarted.complete();
                return;
              }
              request.response.statusCode = 404;
            } else {
              audioRequests++;
              request.response.headers.contentType = ContentType(
                'audio',
                'mpeg',
              );
              request.response.headers.set(
                HttpHeaders.etagHeader,
                '"fixture-audio"',
              );
              if (phase == 'body' && audioRequests == 1) {
                request.response.bufferOutput = false;
                request.response.contentLength = payload.length;
                request.response.add(payload.sublist(0, 500));
                await request.response.flush();
                held.add(request.response);
                return;
              }
              resumeRange = request.headers.value(HttpHeaders.rangeHeader);
              final offset = resumeRange == null
                  ? 0
                  : int.parse(resumeRange!.substring(6).split('-').first);
              if (offset > 0) {
                request.response.statusCode = 206;
                request.response.headers.set(
                  HttpHeaders.contentRangeHeader,
                  'bytes $offset-${payload.length - 1}/${payload.length}',
                );
              }
              request.response.contentLength = payload.length - offset;
              request.response.add(payload.sublist(offset));
            }
            await request.response.close();
          } catch (_) {
            /* Native/client cancellation closes these responses. */
          }
        });
        final base = 'http://127.0.0.1:${server.port}';
        final resolver = _Resolver(RustBridge.instance, '$base/audio');
        if (phase == 'resolve') resolver.delay = Completer<void>();
        final service = await DownloadService.openForTesting(
          resolver,
          RustBridge.instance,
          iosStorage: storage,
          startQueue: true,
          useIosBackgroundDownloads: false,
          workspace: session,
        );
        addTearDown(() async {
          resolver.delay?.complete();
          await service.suspendWorkspace();
          await service.closeForTesting();
          await policy.restoreLocalOnly();
          await server.close(force: true);
          for (final response in held) {
            try {
              await response.close();
            } catch (_) {}
          }
          await directory.delete(recursive: true);
        });
        await service.setPostprocessOptions(
          phase == 'cover'
              ? const DownloadPostprocessOptions(writeLyrics: false)
              : _noPostprocess,
        );
        final track = Track(
          providerId: 'test.fixture',
          id: phase == 'body' ? '歌词:${'长' * 400}' : phase,
          title: 'Song',
          artwork: phase == 'cover' ? '$base/cover' : null,
        );
        expect(await service.enqueue(track, quality: '128k'), isTrue);
        if (phase == 'body') {
          await _waitTask(service, (task) => task.receivedBytes == 500);
        } else if (phase == 'resolve') {
          await resolver.started.future;
        } else {
          await coverStarted.future.timeout(const Duration(seconds: 10));
        }
        // The production runner must own its actual ID/generation throughout
        // resolution, body transfer and postprocessing, not just a service permit.
        final running = service.tasksNotifier.value.single;
        await expectLater(
          RustBridge.instance.callEntry('', '__workspaceDownloadTask', [
            {
              'version': 1,
              'command': {
                'op': 'start',
                'taskId': running.id,
                'generation': running.generation.toString(),
                'permit': permit.toNativeToken(),
              },
            },
          ]),
          throwsA(
            isA<RustBridgeException>().having(
              (error) => error.message,
              'native production task owner',
              'workspace_download_task_active',
            ),
          ),
        );
        await policy.switchMode(WorkspaceMode.local);
        final stopped = service.suspendWorkspace();
        if (phase == 'resolve') {
          resolver.delay!.complete();
          resolver.delay = null;
        }
        await stopped;
        final paused = service.tasksNotifier.value.single;
        expect(paused.state, DownloadTaskState.queued);
        expect(paused.generation, '2');
        expect(session.active, isFalse);
        expect(
          await service.enqueue(
            Track(providerId: 'test.fixture', id: 2, title: 'blocked'),
          ),
          isFalse,
        );
        if (phase == 'body') {
          expect(
            await File(createDownloadPartPath(paused.filePath, paused.id))
                .length(),
            500,
          );
        }
        if (phase == 'resolve') expect(audioRequests, 0);
        if (phase == 'cover') {
          expect(paused.transferComplete, isTrue);
          expect(await File(paused.filePath).readAsBytes(), payload);
          await service.persistForTesting();
          expect(service.tasksNotifier.value.single.transferComplete, isTrue);
        }
        await policy.switchMode(WorkspaceMode.online);
        await expectLater(service.activateWorkspace(session), throwsStateError);
        final fresh = await WorkspaceDownloadSession.open(
          policy,
          await policy.acquire(WorkspaceNetworkCapability.download),
        );
        final finished = _waitTask(
          service,
          (task) => task.state == DownloadTaskState.completed,
        );
        await service.activateWorkspace(fresh);
        final complete = await finished;
        expect(await File(complete.filePath).readAsBytes(), payload);
        expect(complete.generation, '3');
        if (phase == 'body') {
          expect(resumeRange, 'bytes=500-');
          expect(audioRequests, 2);
        } else {
          expect(audioRequests, 1);
        }
        if (phase == 'cover') {
          expect(coverRequests, 2);
          expect(resolver.calls, 1);
        }
        final part = File(createDownloadPartPath(paused.filePath, paused.id));
        final publication = File('${part.path}.publication.json');
        expect(await publication.exists(), false);
        expect(await File('${part.path}.resume.json').exists(), false);
        if (phase == 'body') {
          // An explicit discard must respect Rust's ambiguous-proof decision;
          // the Dart adapter must not delete the same audio part afterwards.
          await part.writeAsString('preserve ambiguous partial');
          await publication.writeAsString('{invalid');
          await service.cancel(complete.id, deletePartial: true);
          expect(await part.readAsString(), 'preserve ambiguous partial');
          expect(await publication.readAsString(), '{invalid');
          expect(await File(complete.filePath).readAsBytes(), payload);
        }
      },
    );
  }
}
