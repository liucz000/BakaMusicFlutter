import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/rust/download_quality.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _preferredKey = 'download.preferredQuality';

class _ControlledPreferencesStore extends InMemorySharedPreferencesStore {
  _ControlledPreferencesStore(super.data) : super.withData();

  Completer<void>? entered;
  Completer<void>? release;
  bool reject = false;
  bool throwOnWrite = false;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.$_preferredKey') {
      entered?.complete();
      await release?.future;
      if (throwOnWrite) throw StateError('preference write failed');
      if (reject) return false;
    }
    return super.setValue(type, key, value);
  }
}

class _Fixture {
  _Fixture(this.root, this.storage, this.resolver, this.service);

  final Directory root;
  final IosDownloadStorage storage;
  final QualityResolver resolver;
  DownloadService service;

  static Future<_Fixture> open(Map<String, Object> initialValues) async {
    SharedPreferences.setMockInitialValues(initialValues);
    final root = await Directory.systemTemp.createTemp(
      'baka-download-default-',
    );
    final support = await Directory('${root.path}/Library/Application Support')
        .create(recursive: true);
    final documents = await Directory('${root.path}/Documents').create();
    final storage = await IosDownloadStorage.load(
      supportDirectory: () async => support,
      documentsDirectory: () async => documents,
    );
    final bridge = await RustBridge.ensure({});
    final resolver = QualityResolver(bridge, preferredQuality: '96k');
    final service = await DownloadService.openForTesting(
      resolver,
      bridge,
      iosStorage: storage,
    );
    final fixture = _Fixture(root, storage, resolver, service);
    addTearDown(() async {
      await fixture.service.closeForTesting();
      await root.delete(recursive: true);
    });
    return fixture;
  }

  Future<void> reopen() async {
    await service.closeForTesting();
    service = await DownloadService.openForTesting(
      resolver,
      RustBridge.instance,
      iosStorage: storage,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('missing and invalid saved download quality restore Master', () async {
    for (final saved in [null, 'unknown-quality', '', 320]) {
      final fixture = await _Fixture.open(
        saved == null ? {} : {_preferredKey: saved},
      );
      expect(fixture.service.settingsNotifier.value.preferredQuality, 'master');
      expect(fixture.resolver.preferredQuality, '96k');
    }
  });

  test(
    'known download quality choices persist and survive settings copies',
    () async {
      final fixture = await _Fixture.open({});
      final service = fixture.service;
      await service.setQualityPolicy(DownloadQualityPolicy.higher);
      for (final quality in QualityResolver.qualityChoices.keys) {
        await service.setPreferredQuality(quality);
        expect(service.settingsNotifier.value.preferredQuality, quality);
        expect(
          (await SharedPreferences.getInstance()).getString(_preferredKey),
          quality,
        );
        expect(
          service.settingsNotifier.value.qualityPolicy,
          DownloadQualityPolicy.higher,
        );
        expect(
          service.settingsNotifier.value
              .copyWith(fileNameTemplate: '{title}')
              .preferredQuality,
          quality,
        );
      }
      await expectLater(
        service.setPreferredQuality('invalid'),
        throwsArgumentError,
      );
      expect(service.settingsNotifier.value.preferredQuality, '96k');
      expect(
        (await SharedPreferences.getInstance()).getString(_preferredKey),
        '96k',
      );
      expect(fixture.resolver.preferredQuality, '96k');
    },
  );

  test('restored default enqueue and temporary batch choice ignore playback quality', () async {
    final fixture = await _Fixture.open({_preferredKey: 'hires'});
    Track track(String id) =>
        Track(providerId: 'fixture.quality', id: id, title: id);
    final service = fixture.service;
    expect(await service.enqueue(track('saved-default')), isTrue);
    await service.setPreferredQuality('flac');
    expect(await service.enqueue(track('changed-default')), isTrue);
    expect(await service.enqueueBatch([track('temporary')], quality: '128k'), (
      queued: 1,
      skipped: 0,
      failed: 0,
    ));
    expect(service.settingsNotifier.value.preferredQuality, 'flac');
    expect(
      (await SharedPreferences.getInstance()).getString(_preferredKey),
      'flac',
    );
    expect(fixture.resolver.preferredQuality, '96k');
    await fixture.reopen();
    expect(fixture.service.settingsNotifier.value.preferredQuality, 'flac');
    expect(await fixture.service.enqueue(track('reopened-default')), isTrue);
    final tasks = {
      for (final task in fixture.service.tasksNotifier.value)
        task.track.id: task,
    };
    expect(tasks['saved-default']!.requestedQuality, 'hires');
    expect(tasks['changed-default']!.requestedQuality, 'flac');
    expect(tasks['temporary']!.requestedQuality, '128k');
    expect(tasks['reopened-default']!.requestedQuality, 'flac');
  });

  test(
    'download preference publishes only after the backing store commits',
    () async {
      final fixture = await _Fixture.open({_preferredKey: 'flac'});
      final previous = SharedPreferencesStorePlatform.instance;
      final store = _ControlledPreferencesStore(await previous.getAll())
        ..entered = Completer<void>()
        ..release = Completer<void>();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
      var notifications = 0;
      fixture.service.settingsNotifier.addListener(() => notifications++);
      final saving = fixture.service.setPreferredQuality('128k');
      await store.entered!.future;
      expect(fixture.service.settingsNotifier.value.preferredQuality, 'flac');
      expect(notifications, 0);
      store.release!.complete();
      await saving;
      expect(fixture.service.settingsNotifier.value.preferredQuality, '128k');
      expect(notifications, 1);
    },
  );

  for (final throws in [false, true]) {
    test(
      'a ${throws ? 'throwing' : 'rejected'} write retains the saved download preference',
      () async {
        final fixture = await _Fixture.open({_preferredKey: 'flac'});
        final previous = SharedPreferencesStorePlatform.instance;
        final store = _ControlledPreferencesStore(await previous.getAll())
          ..reject = !throws
          ..throwOnWrite = throws;
        SharedPreferencesStorePlatform.instance = store;
        addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
        await expectLater(
          fixture.service.setPreferredQuality('128k'),
          throwsStateError,
        );
        expect(fixture.service.settingsNotifier.value.preferredQuality, 'flac');
        expect(
          (await SharedPreferences.getInstance()).getString(_preferredKey),
          'flac',
        );
        await fixture.reopen();
        expect(fixture.service.settingsNotifier.value.preferredQuality, 'flac');
      },
    );
  }
}
