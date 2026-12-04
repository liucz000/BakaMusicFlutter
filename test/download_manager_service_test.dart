import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/download/native_download_coordinator.dart';
import 'package:baka_music/download/workspace_download_session.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/v2_fixture.dart';

const _key = 'download.concurrentLimit';

class _Store extends InMemorySharedPreferencesStore {
  _Store(super.data) : super.withData();
  Completer<void>? entered;
  Completer<void>? release;
  bool reject = false;
  bool throws = false;
  final writes = <int>[];
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.$_key') {
      writes.add(value as int);
      if (entered?.isCompleted == false) entered!.complete();
      await release?.future;
      if (throws) throw StateError('save failed');
      if (reject) return false;
    }
    return super.setValue(type, key, value);
  }
}

class _Fixture {
  _Fixture(this.root, this.storage, this.bridge, this.service);
  final Directory root;
  final IosDownloadStorage storage;
  final RustBridge bridge;
  DownloadService service;
  static Future<_Fixture> open(Map<String, Object> preferences) async {
    final records = preferences['download.tasks.v1'] as String?;
    SharedPreferences.setMockInitialValues(
      {...preferences}..remove('download.tasks.v1'),
    );
    final root = await Directory.systemTemp.createTemp('baka-manager-');
    final support = await Directory('${root.path}/Library/Application Support')
        .create(recursive: true);
    final documents = await Directory('${root.path}/Documents').create();
    final storage = await IosDownloadStorage.load(
      supportDirectory: () async => support,
      documentsDirectory: () async => documents,
    );
    if (records != null) {
      storage.restoredTasks.addAll(
        (jsonDecode(records) as List).map(
          (record) => Map<String, dynamic>.from(record as Map),
        ),
      );
    }
    final bridge = await RustBridge.ensureCore();
    final service = await DownloadService.openForTesting(
      QualityResolver(bridge),
      bridge,
      iosStorage: storage,
    );
    final fixture = _Fixture(root, storage, bridge, service);
    addTearDown(() async {
      await fixture.service.closeForTesting();
      await root.delete(recursive: true);
    });
    return fixture;
  }

  Future<void> reopen() async {
    await service.closeForTesting();
    service = await DownloadService.openForTesting(
      QualityResolver(bridge),
      bridge,
      iosStorage: storage,
    );
  }
}

Future<void> _until(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (!ready()) {
    if (DateTime.now().isAfter(deadline)) fail('condition timed out');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final video in [false, true]) {
    test(
      'delete ${video ? 'video' : 'audio'} uses the latest finalized path',
      () async {
        final files = await Directory.systemTemp.createTemp(
          'baka-delete-files-',
        );
        addTearDown(() => files.delete(recursive: true));
        final requested = await File('${files.path}/requested.mp3')
            .writeAsString('unrelated original');
        final output = await File(
          '${files.path}/final (1).${video ? 'mp4' : 'flac'}',
        ).writeAsString('final download');
        final lyric = await File('${files.path}/final (1).lrc')
            .writeAsString('lyrics');
        final unrelated = await File('${files.path}/final (1).json')
            .writeAsString('user metadata');
        final f = await _Fixture.open({
          'download.tasks.v1': jsonEncode([
            DownloadTask(
              id: 'delete-final',
              track: Track(
                providerId: 'fixture.manager',
                id: 'delete-final',
                title: 'Song',
              ),
              url: '',
              quality: 'master',
              filePath: requested.path,
              isVideo: video,
              state: DownloadTaskState.queued,
              receivedBytes: 0,
              totalBytes: 0,
            ).toJson(),
          ]),
        });
        final stale = f.service.tasksNotifier.value.single;
        final ledger = NativeDownloadCoordinator(
          '${f.storage.coordinatorDirectory}/download-v2.sqlite',
        );
        final claimed = (await ledger.send('next'))['job'] as Map;
        await ledger.send('event', {
          'taskId': claimed['taskId'],
          'generation': claimed['generation'],
          'operationSeq': claimed['operationSeq'],
          'eventId': 'processing-path',
          'phase': 'postprocessing',
          'patch': {'filePath': output.path, 'transferComplete': true},
        });
        await ledger.send('event', {
          'taskId': claimed['taskId'],
          'generation': claimed['generation'],
          'operationSeq': claimed['operationSeq'],
          'eventId': 'finalized-path',
          'phase': 'completed',
          'patch': {'filePath': output.path, 'transferComplete': true},
        });
        // The service still holds the pre-finalization path, as when a native
        // checkpoint wins just before the user's remove command.
        expect(stale.filePath, requested.path);
        await f.service.remove(stale.id, deleteFiles: true);
        expect(await output.exists(), isFalse);
        expect(await requested.readAsString(), 'unrelated original');
        expect(await lyric.exists(), video);
        expect(await unrelated.readAsString(), 'user metadata');
        expect(f.service.tasksNotifier.value, isEmpty);
        await f.reopen();
        expect(f.service.tasksNotifier.value, isEmpty);
      },
    );
  }

  test('record-only removal preserves finalized audio and lyrics', () async {
    final files = await Directory.systemTemp.createTemp('baka-keep-files-');
    addTearDown(() => files.delete(recursive: true));
    final audio = await File('${files.path}/song.flac').writeAsString('audio');
    final lyric = await File('${files.path}/song.lrc').writeAsString('lyrics');
    final f = await _Fixture.open({
      'download.tasks.v1': jsonEncode([
        DownloadTask(
          id: 'keep-files',
          track: Track(
            providerId: 'fixture.manager',
            id: 'keep-files',
            title: 'Song',
          ),
          url: '',
          quality: 'master',
          filePath: audio.path,
          state: DownloadTaskState.completed,
          receivedBytes: 5,
          totalBytes: 5,
        ).toJson(),
      ]),
    });
    await f.service.remove(f.service.tasksNotifier.value.single.id);
    expect(await audio.readAsString(), 'audio');
    expect(await lyric.readAsString(), 'lyrics');
    expect(f.service.tasksNotifier.value, isEmpty);
    await f.reopen();
    expect(f.service.tasksNotifier.value, isEmpty);
  });

  test('deleting an unstarted job preserves an occupied destination', () async {
    final files = await Directory.systemTemp.createTemp(
      'baka-unstarted-delete-',
    );
    addTearDown(() => files.delete(recursive: true));
    final audio = await File('${files.path}/song.mp3')
        .writeAsString('original');
    final lyric = await File('${files.path}/song.lrc')
        .writeAsString('original lyrics');
    final f = await _Fixture.open({
      'download.tasks.v1': jsonEncode([
        DownloadTask(
          id: 'unstarted',
          track: Track(
            providerId: 'fixture.manager',
            id: 'unstarted',
            title: 'Song',
          ),
          url: '',
          quality: 'master',
          filePath: audio.path,
          state: DownloadTaskState.queued,
          receivedBytes: 0,
          totalBytes: 0,
        ).toJson(),
      ]),
    });
    await f.service.remove(
      f.service.tasksNotifier.value.single.id,
      deleteFiles: true,
    );
    expect(await audio.readAsString(), 'original');
    expect(await lyric.readAsString(), 'original lyrics');
    expect(f.service.tasksNotifier.value, isEmpty);
  });

  for (final deleteFiles in [false, true]) {
    test(
      'remove deleteFiles=$deleteFiles preserves files or retains deletion failure',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'baka-delete-failure-',
        );
        addTearDown(() => directory.delete(recursive: true));
        // A directory masquerading as a media file deterministically refuses a
        // file deletion on all hosts; exists() incorrectly treats it as absent.
        final blocked = await Directory('${directory.path}/song.mp3').create();
        final contents = await File('${blocked.path}/keep')
            .writeAsString('original');
        final f = await _Fixture.open({
          'download.tasks.v1': jsonEncode([
            DownloadTask(
              id: 'blocked-delete',
              track: Track(
                providerId: 'fixture.manager',
                id: 'blocked-delete',
                title: 'Song',
              ),
              url: '',
              quality: 'master',
              filePath: blocked.path,
              state: DownloadTaskState.completed,
              receivedBytes: 1,
              totalBytes: 1,
            ).toJson(),
          ]),
        });
        final id = f.service.tasksNotifier.value.single.id;
        if (deleteFiles) {
          await expectLater(
            f.service.remove(id, deleteFiles: true),
            throwsA(isA<FileSystemException>()),
          );
          expect(f.service.tasksNotifier.value.single.id, id);
        } else {
          await f.service.remove(id);
          expect(f.service.tasksNotifier.value, isEmpty);
        }
        expect(await contents.readAsString(), 'original');
        await f.reopen();
        expect(f.service.tasksNotifier.value.length, deleteFiles ? 1 : 0);
        if (deleteFiles) {
          await contents.delete();
          await blocked.delete();
          await File(blocked.path).writeAsString('now removable');
          await f.service.remove(id, deleteFiles: true);
          expect(await File(blocked.path).exists(), isFalse);
          expect(f.service.tasksNotifier.value, isEmpty);
        }
      },
    );
  }

  test(
    'concurrency restores safe defaults and persists every supported limit',
    () async {
      for (final saved in [null, 0, 6, '3', 2.5]) {
        final f = await _Fixture.open(saved == null ? {} : {_key: saved});
        expect(f.service.concurrentLimit, 2);
      }
      final f = await _Fixture.open({});
      for (var n = 1; n <= 5; n++) {
        await f.service.setConcurrentLimit(n);
        await f.reopen();
        expect(f.service.concurrentLimit, n);
        expect(f.service.concurrencyNotifier.value, n);
      }
      for (final n in [-1, 0, 6]) {
        await expectLater(f.service.setConcurrentLimit(n), throwsArgumentError);
      }
      expect(f.service.concurrentLimit, 5);
      expect((await SharedPreferences.getInstance()).getInt(_key), 5);
    },
  );

  test('writes serialize and notify only after durable success', () async {
    final f = await _Fixture.open({_key: 1});
    final previous = SharedPreferencesStorePlatform.instance;
    final store = _Store(await previous.getAll())
      ..entered = Completer<void>()
      ..release = Completer<void>();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
    final published = <int>[];
    f.service.concurrencyNotifier.addListener(
      () => published.add(f.service.concurrentLimit),
    );
    final first = f.service.setConcurrentLimit(3);
    await store.entered!.future;
    final second = f.service.setConcurrentLimit(5);
    await Future<void>.delayed(Duration.zero);
    expect(store.writes, [3]);
    expect(published, isEmpty);
    expect(f.service.concurrentLimit, 1);
    store.release!.complete();
    await Future.wait([first, second]);
    expect(store.writes, [3, 5]);
    expect(published, [3, 5]);
    await f.reopen();
    expect(f.service.concurrentLimit, 5);
  });

  for (final throws in [false, true]) {
    test(
      '${throws ? 'throwing' : 'rejected'} save rolls back optimistic cache and permits retry',
      () async {
        final f = await _Fixture.open({_key: 3});
        final previous = SharedPreferencesStorePlatform.instance;
        final store = _Store(await previous.getAll())
          ..reject = !throws
          ..throws = throws;
        SharedPreferencesStorePlatform.instance = store;
        addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
        await expectLater(f.service.setConcurrentLimit(5), throwsStateError);
        expect(f.service.concurrentLimit, 3);
        expect((await SharedPreferences.getInstance()).getInt(_key), 3);
        await f.reopen();
        expect(f.service.concurrentLimit, 3);
        store.reject = false;
        store.throws = false;
        await f.service.setConcurrentLimit(4);
        expect(f.service.concurrentLimit, 4);
      },
    );
  }

  test(
    'failed record cleanup and retry preserve other states and files',
    () async {
      Track track(String id) =>
          Track(providerId: 'fixture.manager', id: id, title: id);
      final files = await Directory.systemTemp.createTemp('baka-failed-files-');
      addTearDown(() => files.delete(recursive: true));
      final kept = await File('${files.path}/failed.mp3')
          .writeAsBytes([1, 2, 3]);
      Map<String, dynamic> record(
        String id,
        DownloadTaskState state, {
        String? path,
      }) => DownloadTask(
        id: id,
        track: track(id),
        url: '',
        quality: 'master',
        filePath: path ?? '${files.path}/$id.mp3',
        state: state,
        receivedBytes: 0,
        totalBytes: 0,
      ).toJson();
      final f = await _Fixture.open({
        'download.tasks.v1': jsonEncode([
          record('failed', DownloadTaskState.failed, path: kept.path),
          record('complete', DownloadTaskState.completed),
          record('cancelled', DownloadTaskState.cancelled),
          record('queued', DownloadTaskState.queued),
        ]),
      });
      expect(await f.service.clearFailed(), 1);
      expect(await kept.readAsBytes(), [1, 2, 3]);
      expect(
        f.service.tasksNotifier.value.map((t) => t.track.id),
        unorderedEquals(['complete', 'cancelled', 'queued']),
      );
      await f.reopen();
      expect(await f.service.clearFailed(), 0);
      expect(await f.service.retryFailed(), 0);
      // A second ledger exercises retry independently from cleanup.
      final retry = await _Fixture.open({
        'download.tasks.v1': jsonEncode([
          record('retry', DownloadTaskState.failed),
          record('unretryable', DownloadTaskState.failed, path: ''),
          record('cancelled', DownloadTaskState.cancelled),
          record('queued', DownloadTaskState.queued),
        ]),
      });
      expect(await retry.service.retryFailed(), 1);
      expect(
        retry.service.tasksNotifier.value
            .singleWhere((t) => t.track.id == 'retry')
            .state,
        DownloadTaskState.queued,
      );
      expect(
        retry.service.tasksNotifier.value
            .singleWhere((t) => t.track.id == 'cancelled')
            .state,
        DownloadTaskState.cancelled,
      );
      expect(await retry.service.retryFailed(), 0);
    },
  );

  test(
    'closing waits for an accepted held preference save before disposing',
    () async {
      final f = await _Fixture.open({_key: 1});
      final previous = SharedPreferencesStorePlatform.instance;
      final store = _Store(await previous.getAll())
        ..entered = Completer<void>()
        ..release = Completer<void>();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
      final saving = f.service.setConcurrentLimit(4);
      await store.entered!.future;
      var reopened = false;
      final reopening = f.reopen().then((_) => reopened = true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(reopened, isFalse);
      store.release!.complete();
      await saving;
      await reopening;
      expect(f.service.concurrentLimit, 4);
    },
  );

  for (final state in [DownloadTaskState.cancelled, DownloadTaskState.failed]) {
    test(
      'batch cleanup preserves a ${state.name} task retried during its awaited loop',
      () async {
        Map<String, dynamic> record(String id, DownloadTaskState state) =>
            DownloadTask(
              id: id,
              track: Track(providerId: 'fixture.manager', id: id, title: id),
              url: '',
              quality: 'master',
              filePath: 'C:/fixture/$id.mp3',
              state: state,
              receivedBytes: 0,
              totalBytes: 0,
            ).toJson();
        final f = await _Fixture.open({
          'download.tasks.v1': jsonEncode([
            record('retry-target', state),
            record(
              'remove-first',
              state == DownloadTaskState.failed
                  ? state
                  : DownloadTaskState.completed,
            ),
          ]),
        });
        final target = f.service.tasksNotifier.value.singleWhere(
          (t) => t.track.id == 'retry-target',
        );
        Future<void>? retrying;
        void retryAfterFirstRemoval() {
          if (retrying == null &&
              !f.service.tasksNotifier.value.any(
                (t) => t.track.id == 'remove-first',
              )) {
            retrying = f.service.retry(target.id);
          }
        }

        f.service.tasksNotifier.addListener(retryAfterFirstRemoval);
        if (state == DownloadTaskState.failed) {
          expect(await f.service.clearFailed(), 1);
        } else {
          await f.service.clearFinished();
        }
        await retrying;
        f.service.tasksNotifier.removeListener(retryAfterFirstRemoval);
        expect(retrying, isNotNull);
        expect(f.service.tasksNotifier.value.single.track.id, 'retry-target');
        expect(
          f.service.tasksNotifier.value.single.state,
          DownloadTaskState.queued,
        );
        await f.reopen();
        expect(
          f.service.tasksNotifier.value.single.state,
          DownloadTaskState.queued,
        );
      },
    );
  }

  test('held native HTTP downloads follow increased and lowered live limits', () async {
    SharedPreferences.setMockInitialValues({
      _key: 1,
      'download.writeMetadata': false,
      'download.writeCover': false,
      'download.writeLyrics': false,
    });
    final policy = await WorkspaceService.open();
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final bridge = RustBridge.instance;
    final binding = WorkspacePluginBinding(policy: policy, bridge: bridge);
    final root = await Directory.systemTemp.createTemp('baka-live-limit-');
    final support = await Directory('${root.path}/Library/Application Support')
        .create(recursive: true);
    final documents = await Directory('${root.path}/Documents').create();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final held = <String, Completer<void>>{};
    final finished = <String>{};
    final payload = [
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
      ...List.filled(1024, 0),
    ];
    server.listen((request) async {
      final id = request.uri.pathSegments.last;
      final release = held[id] = Completer<void>();
      await release.future;
      request.response.headers.contentType = ContentType('audio', 'mpeg');
      request.response.contentLength = payload.length;
      request.response.add(payload);
      try {
        await request.response.close();
      } catch (_) {}
      finished.add(id);
    });
    await bridge.importPlugin(
      'manager-fixture.js',
      v2Fixture(
        id: 'fixture.manager',
        capabilities: ['media.resolve'],
        handlers:
            "media: {resolve: async ({entity}) => ({url:'http://127.0.0.1:${server.port}/'+entity.id})}",
      ),
    );
    final storage = await IosDownloadStorage.load(
      supportDirectory: () async => support,
      documentsDirectory: () async => documents,
    );
    final service = await DownloadService.openForTesting(
      QualityResolver(bridge),
      bridge,
      iosStorage: storage,
      startQueue: true,
      useIosBackgroundDownloads: false,
      workspace: await WorkspaceDownloadSession.open(
        policy,
        await policy.acquire(WorkspaceNetworkCapability.download),
      ),
    );
    addTearDown(() async {
      for (final release in held.values) {
        if (!release.isCompleted) release.complete();
      }
      await service.suspendWorkspace();
      await service.closeForTesting();
      await bridge.removePlugin('fixture.manager');
      await policy.restoreLocalOnly();
      binding.dispose();
      await server.close(force: true);
      await root.delete(recursive: true);
    });
    for (var n = 0; n < 6; n++) {
      await service.enqueue(
        Track(providerId: 'fixture.manager', id: '$n', title: 'Song $n'),
      );
    }
    await _until(() => held.length == 1);
    await service.setConcurrentLimit(5);
    await _until(() => held.length == 5);
    expect(held.keys, unorderedEquals(['0', '1', '2', '3', '4']));
    await service.setConcurrentLimit(1);
    for (final id in ['0', '1', '2']) {
      held[id]!.complete();
    }
    await _until(
      () =>
          service.tasksNotifier.value
              .where((t) => t.state == DownloadTaskState.completed)
              .length ==
          3,
    );
    expect(held.length, 5);
    expect(
      service.tasksNotifier.value
          .where((t) => t.state == DownloadTaskState.downloading)
          .length,
      2,
    );
    held['3']!.complete();
    await _until(
      () =>
          service.tasksNotifier.value
              .where((t) => t.state == DownloadTaskState.completed)
              .length ==
          4,
    );
    expect(held.length, 5);
    held['4']!.complete();
    await _until(() => held.length == 6);
    held['5']!.complete();
    await _until(
      () => service.tasksNotifier.value.every(
        (t) => t.state == DownloadTaskState.completed,
      ),
    );
    expect(finished.length, 6);
    await service.enqueue(
      Track(
        providerId: 'fixture.manager',
        id: 'active-delete',
        title: 'Delete active',
      ),
    );
    await _until(() => held.containsKey('active-delete'));
    final deleting = service.tasksNotifier.value.singleWhere(
      (task) => task.track.id == 'active-delete',
    );
    // The server still holds its response: deletion must abort and drain the
    // real writer rather than wait for a successful download to finish.
    await service
        .remove(deleting.id, deleteFiles: true)
        .timeout(const Duration(seconds: 10));
    expect(
      service.tasksNotifier.value.any((task) => task.id == deleting.id),
      isFalse,
    );
    expect(await File(deleting.filePath).exists(), isFalse);
    held['active-delete']!.complete();
  }, timeout: const Timeout(Duration(seconds: 60)));
}
