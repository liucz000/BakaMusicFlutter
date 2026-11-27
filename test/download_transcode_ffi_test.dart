import 'support/v2_fixture.dart';

import 'package:baka_music/services/workspace_plugin_binding.dart';

import 'dart:io';

import 'package:baka_music/data/model/models.dart';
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

class _Source extends QualityResolver {
  _Source(super.bridge, this.url);
  final String url;
  @override
  Future<MediaSource> resolveDownloadOnce(
    Track track,
    String quality, {
    required String taskLease,
  }) async => MediaSource(url: url);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final sample in [
    (fixture: 'tone16.m4a', extension: '.flac', fails: false),
    (fixture: 'tone-aac.m4a', extension: '.mp3', fails: false),
    (fixture: 'tone-flac.m4a', extension: '.flac', fails: false),
    (fixture: 'unsupported', extension: '.m4a', fails: true),
  ]) {
    test(
      'real ${sample.fixture} download selects ${sample.extension} and restores settings',
      () async {
        final overrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = overrides);
        SharedPreferences.setMockInitialValues({
          'download.conversion': 'auto',
          'download.mp3Bitrate': 192,
        });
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
          'baka-converted-download-',
        );
        final support = await Directory(
          p.join(directory.path, 'Library', 'Application Support'),
        ).create(recursive: true);
        final documents = await Directory(p.join(directory.path, 'Documents'))
            .create();
        Future<IosDownloadStorage> storage() => IosDownloadStorage.load(
          supportDirectory: () async => support,
          documentsDirectory: () async => documents,
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final payload = await File(
          'rust/crates/baka-proxy/tests/fixtures/alac/${sample.fails ? 'tone16.m4a' : sample.fixture}',
        ).readAsBytes();
        if (sample.fails) {
          // Keep the valid MP4 container but make its ALAC cookie unsupported.
          // Integrity accepts the downloaded source; optional conversion fails.
          // Locate the second alac box (the decoder configuration).
          var seen = 0;
          for (var i = 0; i + 14 < payload.length; i++) {
            if (payload[i] == 0x61 &&
                payload[i + 1] == 0x6c &&
                payload[i + 2] == 0x61 &&
                payload[i + 3] == 0x63) {
              if (++seen == 2) {
                payload[i + 13] = 32;
                break;
              }
            }
          }
          expect(seen, 2);
        }
        var requests = 0;
        server.listen((req) async {
          requests++;
          req.response.headers.contentType = ContentType('audio', 'mp4');
          req.response.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
        });
        final bridge = RustBridge.instance;
        final resolver = _Source(
          bridge,
          'http://127.0.0.1:${server.port}/tone',
        );
        final service = await DownloadService.openForTesting(
          resolver,
          bridge,
          iosStorage: await storage(),
          workspace: session,
          startQueue: true,
        );
        expect(
          service.settingsNotifier.value.postprocess.conversion,
          DownloadConversion.auto,
        );
        expect(
          service.settingsNotifier.value.postprocess.mp3Bitrate,
          DownloadMp3Bitrate.cbr192,
        );
        await service.setPostprocessOptions(
          service.settingsNotifier.value.postprocess.copyWith(
            writeCover: false,
            writeLyrics: false,
            mp3Bitrate: DownloadMp3Bitrate.v0,
          ),
        );
        await service.enqueue(
          Track(
            providerId: 'test.fixture',
            id: 'converted',
            title: 'Converted tone',
            artists: const ['Test artist'],
          ),
        );
        final deadline = DateTime.now().add(const Duration(seconds: 30));
        while (service.tasksNotifier.value.single.state !=
            DownloadTaskState.completed) {
          final task = service.tasksNotifier.value.single;
          expect(
            task.state,
            isNot(DownloadTaskState.failed),
            reason: task.error,
          );
          if (DateTime.now().isAfter(deadline)) {
            fail('download timed out: ${task.nativePhase}');
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        await service.persistForTesting();
        final task = service.tasksNotifier.value.single;
        expect(p.extension(task.filePath), sample.extension);
        expect(
          task.warnings,
          sample.fails ? contains('格式转换未完成，已保留原文件') : isEmpty,
        );
        if (sample.fails) {
          final embedded = await File(task.filePath).readAsBytes();
          expect(String.fromCharCodes(embedded), contains('Converted tone'));
        }
        expect(await File(task.filePath).length(), greaterThan(100));
        expect(requests, 1);
        final files = await service.musicDir
            .list(recursive: true)
            .where((e) => e is File)
            .toList();
        // The queue checkpoint is durable before cleanup removes the transferred M4A.
        for (
          var i = 0;
          !sample.fails &&
              i < 100 &&
              (await service.musicDir
                      .list(recursive: true)
                      .where((e) => e.path.endsWith('.m4a'))
                      .toList())
                  .isNotEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(files.any((e) => p.equals(e.path, task.filePath)), isTrue);
        if (!sample.fails) {
          expect(
            await service.musicDir
                .list(recursive: true)
                .where((e) => e.path.endsWith('.m4a'))
                .toList(),
            isEmpty,
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await service.closeForTesting();
        final restored = await DownloadService.openForTesting(
          resolver,
          bridge,
          iosStorage: await storage(),
          startQueue: false,
        );
        expect(
          restored.settingsNotifier.value.postprocess.conversion,
          DownloadConversion.auto,
        );
        expect(
          restored.settingsNotifier.value.postprocess.mp3Bitrate,
          DownloadMp3Bitrate.v0,
        );
        expect(
          p.equals(restored.tasksNotifier.value.single.filePath, task.filePath),
          isTrue,
        );
        expect(
          restored.tasksNotifier.value.single.state,
          DownloadTaskState.completed,
        );
        await restored.closeForTesting();
        await server.close(force: true);
        await policy.restoreLocalOnly();
        await directory.delete(recursive: true);
      },
    );
  }
}
