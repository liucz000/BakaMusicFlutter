import 'support/v2_fixture.dart';

import 'package:flutter/services.dart';
import 'package:baka_music/services/workspace_startup.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_online_steps.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;

class _Resolver extends QualityResolver {
  _Resolver(super.bridge, this.url);
  final String url;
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
    return MediaSource(url: url);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('production downloads retain their owner when activation is revoked and resume with a fresh session', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final directory = await Directory.systemTemp.createTemp(
      'baka-download-startup-',
    );
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => directory.path);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(paths, null),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final payload = <int>[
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
    var requests = 0;
    server.listen((request) async {
      requests++;
      request.response.headers.contentType = ContentType('audio', 'mpeg');
      request.response.contentLength = payload.length;
      request.response.add(payload);
      await request.response.close();
    });
    final track = Track(
      providerId: 'test.fixture',
      id: 1,
      title: 'Restored',
      raw: {
        'customBusinessField': {'id': 'opaque', 'platform': 'opaque platform'},
        'providerData': {
          'qualityCode': ['custom', 7],
          'token': 'temporary secret',
          'transport': {'url': 'https://temporary.invalid', 'retryHint': 3},
        },
      },
    );
    final task = DownloadTask(
      id: 'restored-task',
      track: track,
      url: '',
      quality: '128k',
      requestedQuality: '128k',
      filePath: p.join(directory.path, 'restored'),
      state: DownloadTaskState.downloading,
      receivedBytes: 0,
      totalBytes: 0,
    );
    SharedPreferences.setMockInitialValues({
      'download.directory': directory.path,
      'download.tasks.v1': jsonEncode([task.toJson()]),
      'download.writeMetadata': false,
      'download.writeCover': false,
      'download.writeLyrics': false,
      'download.writeLyricFile': false,
    });
    final bridge = await RustBridge.ensureCore();
    final resolver = _Resolver(
      bridge,
      'http://127.0.0.1:${server.port}/song.mp3',
    );
    final activating = Completer<void>();
    final release = Completer<void>();
    var downloadChecks = 0;
    var holdActivation = true;
    String? preferences;
    final policy = WorkspaceService(
      invoke: (command) async {
        if (command['op'] == 'check' && command['capability'] == 'download') {
          downloadChecks++;
          // Runtime admission, session creation and pre-restore admission have
          // settled. Hold the original session's activation boundary in Rust.
          if (holdActivation && downloadChecks == 4) {
            activating.complete();
            await release.future;
          }
        }
        return bridge.callEntry('', '__workspace', [
          {'version': 1, 'command': command},
        ]);
      },
      read: () async => preferences,
      write: (value) async => preferences = value,
    );
    await policy.restore();
    final runtime = WorkspaceRuntime(
      policy: policy,
      onlineSteps: [
        WorkspaceStartupStep(WorkspaceNetworkCapability.plugin, (
          _,
          permit,
        ) async {
          await bridge.importPlugin(
            'startup-fixture.js',
            v2Fixture(
              id: 'test.fixture',
              capabilities: ['media.resolve'],
              handlers: 'media: {resolve: async () => ({url: "https://example.test/audio"})}',
            ),
            workspacePermit: permit.toNativeToken(),
          );
        }, stop: () async {}),
        workspaceDownloadsStep(resolver, bridge),
      ],
    );
    DownloadService? owner;
    addTearDown(() async {
      holdActivation = false;
      if (!release.isCompleted) release.complete();
      await runtime.close();
      runtime.dispose();
      if (owner != null) {
        await owner.suspendWorkspace();
        await owner!.closeForTesting();
      }
      policy.dispose();
      await server.close(force: true);
      await directory.delete(recursive: true);
    });
    await runtime.unlock(confirmed: true);
    final starting = runtime.switchMode(WorkspaceMode.online);
    final failed = expectLater(
      starting,
      throwsA(isA<WorkspaceRuntimeFailure>()),
    );
    await activating.future.timeout(const Duration(seconds: 5));
    var concurrentReturned = false;
    final concurrent = DownloadService.open(resolver, bridge).then((value) {
      concurrentReturned = true;
      return value;
    });
    final concurrentFailed = expectLater(concurrent, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    expect(concurrentReturned, false);
    try {
      // A second native policy client can revoke while the original activation
      // check is waiting. It commits the real Rust transition and stored intent.
      final snapshot = await bridge.callEntry('', '__workspace', [
        {
          'version': 1,
          'command': {'op': 'snapshot'},
        },
      ]) as Map;
      final transition = {'type': 'switch', 'mode': 'local'};
      final prepared = await bridge.callEntry('', '__workspace', [
        {
          'version': 1,
          'command': {'op': 'prepare', 'transition': transition},
        },
      ]) as Map;
      preferences = jsonEncode(prepared['preferences']);
      await bridge.callEntry('', '__workspace', [
        {
          'version': 1,
          'command': {
            'op': 'commit',
            'revision': snapshot['revision'],
            'transition': transition,
          },
        },
      ]);
    } finally {
      release.complete();
    }
    await failed;
    await concurrentFailed;
    expect(concurrentReturned, false);
    owner = DownloadService.instance;
    expect(runtime.mode, WorkspaceMode.local);
    expect(runtime.hasPendingCleanup, false);
    expect(policy.snapshot!.networkAllowed, false);
    expect(runtime.operational, true);
    expect(owner.tasksNotifier.value.single.state, DownloadTaskState.queued);
    expect(owner.tasksNotifier.value.single.track.raw['customBusinessField'], {
      'id': 'opaque',
      'platform': 'opaque platform',
    });
    expect(owner.tasksNotifier.value.single.track.raw['providerData'], {
      'qualityCode': ['custom', 7],
      'transport': {'retryHint': 3},
    });
    expect(resolver.calls, 0);
    expect(requests, 0);
    expect(
      await owner.enqueue(
        Track(providerId: 'test.fixture', id: 2, title: 'Blocked'),
      ),
      false,
    );
    final saved = jsonDecode(
      (await SharedPreferences.getInstance()).getString('download.tasks.v1')!,
    ) as List;
    expect(saved.single['state'], 'downloading');
    expect(saved.single['id'], task.id);
    // A legacy/UI open can observe retained records but cannot revive the
    // managed runner after the original native permit has been revoked.
    expect(await DownloadService.open(resolver, bridge), same(owner));
    expect(requests, 0);
    expect(resolver.calls, 0);

    holdActivation = false;
    final complete = Completer<DownloadTask>();
    void changed() {
      final latest = owner!.tasksNotifier.value.single;
      if (!complete.isCompleted &&
          latest.state == DownloadTaskState.completed) {
        complete.complete(latest);
      }
      if (!complete.isCompleted && latest.state == DownloadTaskState.failed) {
        complete.completeError(StateError(latest.error!));
      }
    }

    owner.tasksNotifier.addListener(changed);
    try {
      await runtime.switchMode(WorkspaceMode.online);
      expect(DownloadService.instance, same(owner));
      final finished = await complete.future.timeout(
        const Duration(seconds: 10),
      );
      expect(await File(finished.filePath).readAsBytes(), payload);
      expect(resolver.calls, 1);
      expect(requests, 1);
      expect(finished.id, matches(RegExp(r'^dl2_[0-9a-f]{32}$')));
      expect(finished.track.id, task.track.id);
    } finally {
      owner.tasksNotifier.removeListener(changed);
    }
    await runtime.switchMode(WorkspaceMode.local);
    expect(owner.tasksNotifier.value.single.state, DownloadTaskState.completed);
    expect(await owner.enqueue(track), false);
  });
}
