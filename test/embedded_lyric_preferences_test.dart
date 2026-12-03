import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/embedded_lyric_options.dart';
import 'package:baka_music/download/embedded_lyric_preferences.dart';
import 'package:baka_music/download/native_download_coordinator.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _key = 'download.embeddedLyrics.v1';

class _ControlledStore extends InMemorySharedPreferencesStore {
  _ControlledStore(super.data) : super.withData();
  Completer<void>? entered;
  Completer<void>? release;
  bool reject = false;
  bool throwOnWrite = false;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.$_key') {
      if (!(entered?.isCompleted ?? true)) entered!.complete();
      await release?.future;
      if (throwOnWrite) throw StateError('write failed');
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

  test(
    'local-only reads use the shared preference and default to ELRC',
    () async {
      for (final saved in [null, 'null', 'broken-json', '{"order":[]}']) {
        SharedPreferences.setMockInitialValues(
          saved == null ? {} : {_key: saved},
        );
        expect(
          (await EmbeddedLyricPreferences.load()).format,
          EmbeddedLyricFormat.elrc,
        );
      }
      for (final format in EmbeddedLyricFormat.values) {
        final options = EmbeddedLyricOptions(format: format);
        SharedPreferences.setMockInitialValues({
          _key: jsonEncode(options.toJson()),
        });
        expect(
          (await EmbeddedLyricPreferences.load()).toJson(),
          options.toJson(),
        );
      }
    },
  );

  test('fresh preferences persist the new default across restart', () async {
    final fixture = await _Fixture.open({});
    final postprocess = fixture.service.settingsNotifier.value.postprocess;
    expect(postprocess.embeddedLyrics!.order, [
      EmbeddedLyricPart.romanization,
      EmbeddedLyricPart.original,
      EmbeddedLyricPart.translation,
    ]);
    expect(postprocess.embeddedLyrics!.wordByWord, isTrue);
    expect(postprocess.embeddedLyrics!.romanizationWordByWord, isTrue);
    expect(postprocess.writeLyricFile, isFalse);
    expect(
      fixture.service.settingsNotifier.value.postprocess.embeddedLyrics
          ?.toJson(),
      const EmbeddedLyricOptions().toJson(),
    );
    expect(
      jsonDecode((await SharedPreferences.getInstance()).getString(_key)!),
      const EmbeddedLyricOptions().toJson(),
    );
    await fixture.reopen();
    expect(
      fixture.service.settingsNotifier.value.postprocess.embeddedLyrics
          ?.toJson(),
      const EmbeddedLyricOptions().toJson(),
    );
  });

  test('new defaults preserve saved content timing and LRC choices', () async {
    const saved = EmbeddedLyricOptions(
      order: [EmbeddedLyricPart.original, EmbeddedLyricPart.translation],
      wordByWord: false,
      romanizationWordByWord: false,
    );
    final fixture = await _Fixture.open({
      _key: jsonEncode(saved.toJson()),
      'download.writeLyricFile': true,
    });
    await fixture.reopen();
    final options = fixture.service.settingsNotifier.value.postprocess;
    expect(options.embeddedLyrics!.toJson(), saved.toJson());
    expect(options.writeLyricFile, isTrue);
  });

  for (final legacy in <Map<String, Object>>[
    {'download.writeLyrics': true},
    {'download.tasks.v1': '[]'},
  ]) {
    test(
      'existing ${legacy.keys.single} retains legacy across restart',
      () async {
        final fixture = await _Fixture.open(legacy);
        expect(
          fixture.service.settingsNotifier.value.postprocess.embeddedLyrics,
          isNull,
        );
        expect((await SharedPreferences.getInstance()).getString(_key), 'null');
        await fixture.reopen();
        expect(
          fixture.service.settingsNotifier.value.postprocess.embeddedLyrics,
          isNull,
        );
      },
    );
  }

  for (final playbackKey in ['player.state.v1', 'player.local.state.v1']) {
    test('first downloads after $playbackKey use new defaults', () async {
      final fixture = await _Fixture.open({playbackKey: '{}'});
      expect(
        fixture.service.settingsNotifier.value.postprocess.embeddedLyrics
            ?.toJson(),
        const EmbeddedLyricOptions().toJson(),
      );
      await fixture.reopen();
      expect(
        fixture.service.settingsNotifier.value.postprocess.embeddedLyrics
            ?.toJson(),
        const EmbeddedLyricOptions().toJson(),
      );
    });
  }

  test(
    'legacy task import retains legacy output after settings were edited',
    () async {
      final fixture = await _Fixture.open({
        _key: jsonEncode(const EmbeddedLyricOptions().toJson()),
        'download.tasks.v1': jsonEncode([
          {
            'id': 'old-import',
            'track': {
              'providerId': 'fixture.lyrics',
              'id': 'old-import',
              'title': 'Old import',
            },
            'quality': 'flac',
            'filePath': '/old-import.flac',
            'state': 'failed',
          },
        ]),
      });
      expect(
        fixture.service.settingsNotifier.value.postprocess.embeddedLyrics,
        isNotNull,
      );
      final request = fixture.service.tasksNotifier.value.single.request;
      expect(request.containsKey('embeddedLyrics'), isTrue);
      expect(request['embeddedLyrics'], isNull);
    },
  );

  test(
    'invalid current preferences retain legacy behavior without fallback',
    () async {
      for (final value in <Object>['invalid-json', 42, '{"order":[]}']) {
        final fixture = await _Fixture.open({_key: value});
        expect(
          fixture.service.settingsNotifier.value.postprocess.embeddedLyrics,
          isNull,
        );
        expect((await SharedPreferences.getInstance()).get(_key), value);
      }
    },
  );

  test('existing ledger preserves default users without preference edits', () async {
    final fixture = await _Fixture.open({});
    // Simulate an upgrade from a build that created the ledger before this key.
    await (await SharedPreferences.getInstance()).remove(_key);
    await fixture.reopen();
    expect(
      fixture.service.settingsNotifier.value.postprocess.embeddedLyrics,
      isNull,
    );
    expect((await SharedPreferences.getInstance()).getString(_key), 'null');
  });

  test(
    'edited options persist and queued tasks keep their admitted snapshot',
    () async {
      final fixture = await _Fixture.open({'download.writeLyricFile': true});
      final service = fixture.service;
      const first = EmbeddedLyricOptions(
        format: EmbeddedLyricFormat.complexTtml,
        order: [EmbeddedLyricPart.romanization, EmbeddedLyricPart.original],
        wordByWord: true,
        romanizationWordByWord: false,
      );
      await service.setPostprocessOptions(
        service.settingsNotifier.value.postprocess.copyWith(
          embeddedLyrics: first,
        ),
      );
      expect(
        await service.enqueue(
          Track(providerId: 'fixture.lyrics', id: 'first', title: 'First'),
        ),
        isTrue,
      );
      const second = EmbeddedLyricOptions(
        format: EmbeddedLyricFormat.ttml,
        order: [EmbeddedLyricPart.translation],
      );
      await service.setPostprocessOptions(
        service.settingsNotifier.value.postprocess.copyWith(
          embeddedLyrics: second,
        ),
      );
      await fixture.reopen();
      expect(
        fixture.service.settingsNotifier.value.postprocess.embeddedLyrics
            ?.toJson(),
        second.toJson(),
      );
      final task = fixture.service.tasksNotifier.value.single;
      expect(task.request['embeddedLyrics'], first.toJson());
      expect(task.request['writeLyricFile'], isTrue);
    },
  );

  test('old native requests never inherit current embedded settings', () async {
    final fixture = await _Fixture.open({});
    await fixture.service.closeForTesting();
    final ledger = NativeDownloadCoordinator(
      '${fixture.storage.coordinatorDirectory}/download-v2.sqlite',
    );
    await ledger.send('open');
    await ledger.send('enqueue', {
      'job': {
        'entity': {
          'providerId': 'fixture.lyrics',
          'kind': 'music',
          'id': 'old',
        },
        'artifactKind': 'audio',
        'track': {
          'providerId': 'fixture.lyrics',
          'kind': 'music',
          'id': 'old',
          'title': 'Old',
        },
        'request': {
          'requestedQuality': 'flac',
          'filePath': '${fixture.storage.directory}/old.flac',
        },
      },
    });
    await ledger.send('close');
    fixture.service = await DownloadService.openForTesting(
      fixture.resolver,
      RustBridge.instance,
      iosStorage: fixture.storage,
    );
    expect(
      fixture.service.settingsNotifier.value.postprocess.embeddedLyrics,
      isNotNull,
    );
    expect(
      fixture.service.tasksNotifier.value.single.request['embeddedLyrics'],
      isNull,
    );
  });

  test(
    'embedded setting publishes only after the backing store commits',
    () async {
      final fixture = await _Fixture.open({});
      final previous = SharedPreferencesStorePlatform.instance;
      final store = _ControlledStore(await previous.getAll())
        ..entered = Completer<void>()
        ..release = Completer<void>();
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
      var notifications = 0;
      fixture.service.settingsNotifier.addListener(() => notifications++);
      final saving = fixture.service.setPostprocessOptions(
        fixture.service.settingsNotifier.value.postprocess.copyWith(
          embeddedLyrics: const EmbeddedLyricOptions(
            format: EmbeddedLyricFormat.ttml,
          ),
        ),
      );
      await store.entered!.future;
      expect(notifications, 0);
      expect(
        (await EmbeddedLyricPreferences.load()).format,
        EmbeddedLyricFormat.elrc,
      );
      expect(
        fixture.service.settingsNotifier.value.postprocess.embeddedLyrics
            ?.toJson(),
        const EmbeddedLyricOptions().toJson(),
      );
      store.release!.complete();
      await saving;
      expect(notifications, 1);
      expect(
        (await EmbeddedLyricPreferences.load()).format,
        EmbeddedLyricFormat.ttml,
      );
      await fixture.reopen();
      expect(
        fixture.service.settingsNotifier.value.postprocess.embeddedLyrics
            ?.toJson(),
        const EmbeddedLyricOptions(format: EmbeddedLyricFormat.ttml).toJson(),
      );
    },
  );

  for (final throws in [false, true]) {
    test(
      '${throws ? 'throwing' : 'rejected'} embedded save retains saved settings',
      () async {
        final fixture = await _Fixture.open({});
        final previous = SharedPreferencesStorePlatform.instance;
        final store = _ControlledStore(await previous.getAll())
          ..entered = Completer<void>()
          ..release = Completer<void>()
          ..reject = !throws
          ..throwOnWrite = throws;
        SharedPreferencesStorePlatform.instance = store;
        addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
        final saving = fixture.service.setPostprocessOptions(
          fixture.service.settingsNotifier.value.postprocess.copyWith(
            embeddedLyrics: const EmbeddedLyricOptions(
              format: EmbeddedLyricFormat.ttml,
            ),
            writeLyricFile: true,
          ),
        );
        final rejected = expectLater(saving, throwsStateError);
        await store.entered!.future;
        expect(
          (await EmbeddedLyricPreferences.load()).format,
          EmbeddedLyricFormat.elrc,
        );
        store.release!.complete();
        await rejected;
        expect(
          (await EmbeddedLyricPreferences.load()).format,
          EmbeddedLyricFormat.elrc,
        );
        expect(
          fixture.service.settingsNotifier.value.postprocess.writeLyricFile,
          isFalse,
        );
        expect(
          (await SharedPreferences.getInstance()).getBool(
            'download.writeLyricFile',
          ),
          isNull,
        );
        await fixture.reopen();
        expect(
          fixture.service.settingsNotifier.value.postprocess.embeddedLyrics
              ?.toJson(),
          const EmbeddedLyricOptions().toJson(),
        );
      },
    );
  }
}
