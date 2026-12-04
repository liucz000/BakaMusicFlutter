import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/download/native_download_coordinator.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LedgerFixture {
  _LedgerFixture(this.root, this.storage, this.bridge, this.service);

  final Directory root;
  final IosDownloadStorage storage;
  final RustBridge bridge;
  DownloadService service;

  static Future<_LedgerFixture> open(int count) async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('baka-ledger-order-');
    final support = await Directory('${root.path}/Library/Application Support')
        .create(recursive: true);
    final documents = await Directory('${root.path}/Documents').create();
    final storage = await IosDownloadStorage.load(
      supportDirectory: () async => support,
      documentsDirectory: () async => documents,
    );
    storage.restoredTasks.addAll([
      for (var i = 0; i < count; i++)
        DownloadTask(
          id: 'legacy-$i',
          track: Track(
            providerId: 'fixture.ledger',
            id: '$i',
            title: 'Song $i',
          ),
          url: '',
          quality: 'master',
          filePath: '${documents.path}/$i.mp3',
          state: DownloadTaskState.failed,
          receivedBytes: 0,
          totalBytes: 0,
        ).toJson(),
    ]);
    final bridge = await RustBridge.ensureCore();
    final service = await DownloadService.openForTesting(
      QualityResolver(bridge),
      bridge,
      iosStorage: storage,
    );
    final fixture = _LedgerFixture(root, storage, bridge, service);
    addTearDown(() async {
      await fixture.service.closeForTesting();
      await root.delete(recursive: true);
    });
    return fixture;
  }

  NativeDownloadCoordinator get ledger => NativeDownloadCoordinator(
    '${storage.coordinatorDirectory}/download-v2.sqlite',
  );

  Future<void> reopen() async {
    await service.closeForTesting();
    service = await DownloadService.openForTesting(
      QualityResolver(bridge),
      bridge,
      iosStorage: storage,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'ledger reload reuses only snapshots with the same native revision',
    () async {
      final fixture = await _LedgerFixture.open(1);
      final before = fixture.service.tasksNotifier.value.single;

      final unchanged = await fixture.service.reloadTaskForTesting(before.id);
      expect(identical(unchanged, before), isTrue);

      final cancelled = await fixture.ledger.send('cancel', {
        'taskId': before.id,
        'expectedRevision': before.revision,
      });
      final nativeTask = cancelled['job'] as Map;
      final changed = await fixture.service.reloadTaskForTesting(before.id);
      expect(changed, isNotNull);
      expect(changed!.revision, nativeTask['revision']);
      expect(changed.generation, nativeTask['generation']);
      expect(changed.state, DownloadTaskState.cancelled);
      expect(identical(changed, before), isFalse);
    },
  );

  test(
    'reload preserves existing order and prepends newly observed jobs',
    () async {
      final fixture = await _LedgerFixture.open(32);
      final initial = fixture.service.tasksNotifier.value
          .map((t) => t.id)
          .toList();
      final nativeInitial = (await fixture.ledger.send('list'))['jobs'] as List;
      expect(initial, nativeInitial.reversed.map((j) => (j as Map)['taskId']));

      // Another native caller introduces jobs that Dart has not accepted yet.
      final added = <String>[];
      for (var i = 0; i < 3; i++) {
        final result = await fixture.ledger.send('enqueue', {
          'job': {
            'entity': {
              'providerId': 'fixture.ledger',
              'kind': 'music',
              'id': 'new-$i',
            },
            'artifactKind': 'audio',
            'track': Track(
              providerId: 'fixture.ledger',
              id: 'new-$i',
              title: 'New $i',
            ).toPluginJson(),
            'request': {
              'requestedQuality': 'master',
              'filePath': '${fixture.root.path}/new-$i.mp3',
            },
          },
        });
        added.add((result['job'] as Map)['taskId'] as String);
      }
      final jobs = (await fixture.ledger.send('list'))['jobs'] as List;
      final expectedNew = jobs
          .map((j) => (j as Map)['taskId'] as String)
          .where(added.contains)
          .toList()
          .reversed;
      final expected = [...expectedNew, ...initial];
      await fixture.service.persistForTesting();
      // persist refreshes the adapter but publication remains action-owned.
      final removed = initial[10];
      await fixture.service.remove(removed);
      expect(
        fixture.service.tasksNotifier.value.map((t) => t.id),
        expected.where((id) => id != removed),
      );
      final retry = initial[11];
      await fixture.service.retry(retry);
      expect(
        fixture.service.tasksNotifier.value.map((t) => t.id),
        expected.where((id) => id != removed),
      );
      expect(
        fixture.service.tasksNotifier.value
            .singleWhere((t) => t.id == retry)
            .state,
        DownloadTaskState.queued,
      );
      await fixture.service.persistForTesting();
      await fixture.service.retry(initial[12]);
      expect(
        fixture.service.tasksNotifier.value.map((t) => t.id),
        expected.where((id) => id != removed),
      );
      await fixture.reopen();
      final reopenedJobs = (await fixture.ledger.send('list'))['jobs'] as List;
      expect(
        fixture.service.tasksNotifier.value.map((t) => t.id),
        reopenedJobs.reversed.map((j) => (j as Map)['taskId']),
      );
      expect(
        fixture.service.tasksNotifier.value.map((t) => t.id).toSet().length,
        expected.length - 1,
      );
    },
  );

  if (Platform.environment['DOWNLOAD_LEDGER_BENCHMARK'] == '1') {
    for (final count in [1000, 4000]) {
      test('native ledger reload benchmark n=$count', () async {
        final fixture = await _LedgerFixture.open(count);
        await fixture.service.persistForTesting();
        final samples = <int>[];
        for (var i = 0; i < 7; i++) {
          final watch = Stopwatch()..start();
          await fixture.service.persistForTesting();
          samples.add(watch.elapsedMicroseconds);
        }
        samples.sort();
        // Includes serialized native list, worker/JSON and Dart hydration.
        // This is a host timing, not app/device frame or I/O throughput proof.
        // ignore: avoid_print
        print(
          'DOWNLOAD_LEDGER n=$count median_us=${samples[3]} samples_us=$samples',
        );
      }, timeout: const Timeout(Duration(minutes: 3)));
    }
  }
}
