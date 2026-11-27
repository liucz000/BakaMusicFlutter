import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/download/native_download_coordinator.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'download owner replacement retains completed files and typed task IDs',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'baka-owner-download-',
      );
      final support = Directory(
        p.join(directory.path, 'Library', 'Application Support'),
      );
      final documents = Directory(p.join(directory.path, 'Documents'));
      await support.create(recursive: true);
      await documents.create();
      final file = File(p.join(documents.path, 'original.mp3'));
      await file.writeAsBytes([1, 2, 3, 4]);
      final originalLegacy = jsonEncode([
        {
          'id': 'old-download',
          'platform': 'QQ Music',
          'track': {'id': 8, 'title': 'Legacy song'},
          'quality': '128k',
          'state': 'completed',
          'filePath': file.path,
        },
      ]);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('download.tasks.v1', originalLegacy);
      final storage = await IosDownloadStorage.load(
        supportDirectory: () async => support,
        documentsDirectory: () async => documents,
      );
      final ledger = NativeDownloadCoordinator(
        p.join(support.path, 'download-v2.sqlite'),
      );
      await ledger.send('open');
      final imported = await ledger.send('import', {
        'migrationRunId': 'owner-fixture',
        'records': [
          for (final id in <Object>[7, '7'])
            {
              'legacyId': '${id.runtimeType}:$id',
              'phase': 'completed',
              'filePath': file.path,
              'job': {
                'entity': {
                  'providerId': 'org.example.old',
                  'kind': 'music',
                  'id': id,
                },
                'artifactKind': 'audio',
                'request': {'requestedQuality': '128k'},
                'track': {'id': id, 'title': 'org.example.old'},
              },
            },
        ],
      });
      final originalIds = (imported['jobs'] as List)
          .map((job) => job['taskId'])
          .toSet();
      final bridge = await RustBridge.ensure({});
      final service = await DownloadService.openForTesting(
        QualityResolver(bridge),
        bridge,
        iosStorage: storage,
      );
      addTearDown(() async {
        await service.closeForTesting();
        expect(bridge.migrateDownloadIdentities, isNull);
        await directory.delete(recursive: true);
      });
      expect(bridge.migrateDownloadIdentities, isNotNull);
      await bridge.migrateDownloadIdentities!({
        'org.example.old': 'cc.baka.qq',
        'QQ Music': 'cc.baka.qq',
      });
      final tasks = service.tasksNotifier.value;
      expect(tasks.map((task) => task.id).toSet(), containsAll(originalIds));
      expect(tasks, hasLength(3));
      expect(tasks.map((task) => task.track.id).toSet(), {7, '7', 8});
      expect(tasks.map((task) => task.track.providerId).toSet(), {
        'cc.baka.qq',
      });
      expect(
        tasks
            .where((task) => originalIds.contains(task.id))
            .every((task) => task.track.title == 'org.example.old'),
        isTrue,
      );
      expect(
        tasks.every((task) => p.equals(task.filePath, file.path)),
        isTrue,
        reason: tasks.map((task) => task.filePath).join(' | '),
      );
      expect(
        tasks
            .where((task) => originalIds.contains(task.id))
            .every((task) => task.generation == '2'),
        isTrue,
      );
      expect(
        service.isDownloaded(
          Track(providerId: 'cc.baka.qq', id: 7, title: 'Song'),
        ),
        isTrue,
      );
      expect(
        service.isDownloaded(
          Track(providerId: 'cc.baka.qq', id: '7', title: 'Song'),
        ),
        isTrue,
      );
      expect(await file.readAsBytes(), [1, 2, 3, 4]);
      expect(prefs.getString('download.tasks.v1'), originalLegacy);
      expect(
        service.isDownloaded(
          Track(providerId: 'cc.baka.qq', id: 8, title: 'Song'),
        ),
        isTrue,
      );
      await bridge.migrateDownloadIdentities!({
        'org.example.old': 'cc.baka.qq',
        'QQ Music': 'cc.baka.qq',
      });
      expect(
        service.tasksNotifier.value
            .where((task) => originalIds.contains(task.id))
            .every((task) => task.generation == '2'),
        isTrue,
      );
      // A native claim can already be in flight even when no Dart runner has
      // observed it yet. The durable admission check must reject replacement.
      expect(
        await service.enqueue(
          Track(providerId: 'org.example.old', id: 9, title: 'Queued'),
          quality: '128k',
        ),
        isTrue,
      );
      final claimed = (await ledger.send('next'))['job'] as Map;
      await expectLater(
        bridge.migrateDownloadIdentities!({'org.example.old': 'cc.baka.qq'}),
        throwsStateError,
      );
      final active = ((await ledger.send('list'))['jobs'] as List).singleWhere(
        (job) => job['taskId'] == claimed['taskId'],
      );
      expect(active['entity']['providerId'], 'org.example.old');
      // The fixture claimed admission without starting a writer, so restore
      // can safely fence it before closing the service.
      await ledger.send('restore', {'ready': true});
      await service.persistForTesting();
    },
  );
}
