import 'support/v2_fixture.dart';

import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_postprocess.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/download/workspace_download_session.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('production source resolution uses a task root and resumes with a fresh disposable plugin', () async {
    SharedPreferences.setMockInitialValues({});
    final policy = await WorkspaceService.open();
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final bridge = RustBridge.instance;
    final plugins = WorkspacePluginBinding(policy: policy, bridge: bridge);
    addTearDown(() async {
      await policy.restoreLocalOnly();
      plugins.dispose();
    });
    await bridge.importPlugin(
      'task-source.js',
      v2Fixture(
        id: 'fixture.tasksources',
        name: 'Task Sources',
        capabilities: ['media.resolve'],
        metadata: {
          'supportedQualities': ['128k', '320k', 'flac'],
        },
        handlers: """media: {resolve: async ({entity: track, quality}, sdk) => {
        try { return {url: (await sdk.http.request({url: track.api, responseType: 'text'})).body, quality}; }
        catch(e) { await sdk.http.request({url: track.backup}); throw e; }
      }}""",
      ),
    );
    final directory = await Directory.systemTemp.createTemp(
      'baka-task-source-',
    );
    final support = await Directory(
      p.join(directory.path, 'Library', 'Application Support'),
    ).create(recursive: true);
    final documents = await Directory(p.join(directory.path, 'Documents'))
        .create();
    final storage = await IosDownloadStorage.load(
      supportDirectory: () async => support,
      documentsDirectory: () async => documents,
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final base = 'http://127.0.0.1:${server.port}';
    final paths = <String>[];
    final held = <HttpResponse>[];
    final started = Completer<void>();
    final payload = [0x49, 0x44, 0x33, 3, ...List.filled(2000, 0)];
    server.listen((request) async {
      paths.add(request.uri.path);
      try {
        if (request.uri.path == '/source' && !started.isCompleted) {
          request.response.headers.contentType = ContentType.text;
          request.response.contentLength = 1000;
          request.response.bufferOutput = false;
          request.response.write('partial');
          await request.response.flush();
          held.add(request.response);
          started.complete();
          return;
        }
        if (request.uri.path == '/source') {
          request.response.headers.contentType = ContentType.text;
          request.response.write('$base/audio');
        } else if (request.uri.path == '/audio') {
          request.response.headers.contentType = ContentType('audio', 'mpeg');
          request.response.add(payload);
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      } catch (_) {
        /* Native revocation closes the old request. */
      }
    });
    final session = await WorkspaceDownloadSession.open(
      policy,
      await policy.acquire(WorkspaceNetworkCapability.download),
    );
    final service = await DownloadService.openForTesting(
      QualityResolver(bridge),
      bridge,
      iosStorage: storage,
      startQueue: true,
      useIosBackgroundDownloads: false,
      workspace: session,
    );
    addTearDown(() async {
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
      const DownloadPostprocessOptions(
        writeMetadata: false,
        writeCover: false,
        writeLyrics: false,
        writeLyricFile: false,
      ),
    );
    expect(
      await service.enqueue(
        Track(
          providerId: 'fixture.tasksources',
          id: 1,
          title: 'Song',
          raw: {'api': '$base/source', 'backup': '$base/backup'},
        ),
        quality: '128k',
      ),
      true,
    );
    await started.future.timeout(const Duration(seconds: 5));
    expect(
      service.tasksNotifier.value.single.nativePhase,
      DownloadNativePhase.resolving,
    );
    await policy.switchMode(WorkspaceMode.local);
    await service.suspendWorkspace();
    expect(paths, ['/source']);
    expect(service.tasksNotifier.value.single.state, DownloadTaskState.queued);
    expect(service.tasksNotifier.value.single.generation, '2');
    await policy.switchMode(WorkspaceMode.online);
    final fresh = await WorkspaceDownloadSession.open(
      policy,
      await policy.acquire(WorkspaceNetworkCapability.download),
    );
    await service.activateWorkspace(fresh);
    final done = Completer<DownloadTask>();
    void read() {
      final task = service.tasksNotifier.value.single;
      if (task.state == DownloadTaskState.completed && !done.isCompleted) {
        done.complete(task);
      }
    }

    service.tasksNotifier.addListener(read);
    read();
    final completed = await done.future.timeout(const Duration(seconds: 10));
    service.tasksNotifier.removeListener(read);
    expect(paths, ['/source', '/source', '/audio']);
    expect(await File(completed.filePath).readAsBytes(), payload);
    expect(completed.generation, '3');
    await expectLater(
      bridge.callEntry('', '__downloadSource', [
        {
          'taskLease': 'unknown',
          'platform': 'task-source.js',
          'kind': 'audio',
          'args': [{}, '128k'],
        },
      ]),
      throwsA(isA<RustBridgeException>()),
    );
    expect(paths, ['/source', '/source', '/audio']);
  });
}
