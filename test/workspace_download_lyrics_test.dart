import 'support/v2_fixture.dart';

import 'dart:convert';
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
  test('cancelling lyric postprocess while online revokes HTTP and retry keeps downloaded audio', () async {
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
      'task-lyrics.js',
      v2Fixture(
        id: 'fixture.tasklyrics',
        name: 'Task Lyrics',
        capabilities: ['media.resolve', 'lyrics.get'],
        metadata: {
          'supportedQualities': ['128k', '320k', 'flac'],
        },
        handlers: """media: {resolve: async ({entity, quality}) => ({url: entity.api, quality})},
      lyrics: {get: async ({entity}, sdk) => {
        try {return (await sdk.http.request({url: entity.lyric, responseType: 'json'})).body;}
        catch(e) {await sdk.http.request({url: entity.backup}); throw e;}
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
        if (request.uri.path == '/lyric' && !started.isCompleted) {
          request.response.headers.contentType = ContentType.text;
          request.response.contentLength = 1000;
          request.response.bufferOutput = false;
          request.response.write('partial');
          await request.response.flush();
          held.add(request.response);
          started.complete();
          return;
        }
        if (request.uri.path == '/lyric') {
          request.response.headers.contentType = ContentType.text;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({'rawLrc': '[00:01.00]Resumed lyric'}),
          );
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
        writeLyricFile: true,
      ),
    );
    expect(
      await service.enqueue(
        Track(
          providerId: 'fixture.tasklyrics',
          id: 1,
          title: 'Song',
          raw: {
            'api': '$base/audio',
            'lyric': '$base/lyric',
            'backup': '$base/backup',
          },
        ),
        quality: '128k',
      ),
      true,
    );
    await started.future.timeout(const Duration(seconds: 5));
    expect(
      service.tasksNotifier.value.single.nativePhase,
      DownloadNativePhase.postprocessing,
    );
    final taskId = service.tasksNotifier.value.single.id;
    await service.cancel(taskId);
    // Remain online: a new generic Plugin permit would still be valid here.
    expect(policy.snapshot!.activeMode, WorkspaceMode.online);
    expect(
      service.tasksNotifier.value.single.state,
      DownloadTaskState.cancelled,
    );
    expect(paths, ['/audio', '/lyric']);
    final retained = service.tasksNotifier.value.single;
    expect(retained.transferComplete, isTrue);
    expect(await File(retained.filePath).readAsBytes(), payload);
    expect(
      File('${p.withoutExtension(retained.filePath)}.lrc').existsSync(),
      isFalse,
    );
    service.retry(taskId);
    final done = Completer<DownloadTask>();
    void read() {
      final task = service.tasksNotifier.value.single;
      if (task.state == DownloadTaskState.completed && !done.isCompleted) {
        done.complete(task);
      }
    }

    service.tasksNotifier.addListener(read);
    read();
    final completed = await done.future.timeout(const Duration(seconds: 4));
    service.tasksNotifier.removeListener(read);
    expect(completed.warnings, isEmpty);
    expect(paths, ['/audio', '/lyric', '/lyric']);
    expect(await File(completed.filePath).readAsBytes(), payload);
    expect(
      await File('${p.withoutExtension(completed.filePath)}.lrc')
          .readAsString(),
      contains('Resumed lyric'),
    );
    expect(completed.generation, '3');
  });
}
