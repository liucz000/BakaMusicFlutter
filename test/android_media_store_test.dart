import 'dart:async';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/android_media_store.dart';
import 'package:baka_music/services/android_original_music.dart';
import 'package:baka_music/services/local_import_controller.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const channel = MethodChannel('test/media-store');

class HeldMetadataAccess implements LocalAssetAccess {
  final entered = Completer<void>();
  final release = Completer<void>();
  final reads = <String>[];
  @override
  Future<T> read<T>(String id, Future<T> Function() operation) async {
    reads.add(id);
    if (!entered.isCompleted) {
      entered.complete();
      await release.future;
    }
    // A missing original is an item failure, not a lost system cursor.
    throw RustBridgeException('local_library_document_unavailable');
  }
}

Map<String, dynamic> row(int id) => {
  'uri': 'content://media/external_primary/audio/media/$id',
  'name': 'Song$id.flac',
  'title': 'Song $id',
  'artist': 'Artist',
  'album': 'Album',
  'size': 123,
  'modifiedMs': 1000,
  'durationMs': 500,
  'volume': 'external_primary',
  'relativeDirectory': 'Music',
};

Future<void> until(
  LocalImportController importer,
  LocalImportPhase phase,
) async {
  if (importer.phase == phase) return;
  final done = Completer<void>();
  void changed() {
    if (importer.phase == phase && !done.isCompleted) done.complete();
  }

  importer.addListener(changed);
  try {
    await done.future.timeout(const Duration(seconds: 10));
  } finally {
    importer.removeListener(changed);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late LocalMusicSession session;
  late List<String> calls;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('baka_media_store_test');
    session = await LocalMusicSession.open(
      bridge: await RustBridge.ensureCore(),
      directory: root.path,
    );
    calls = [];
  });
  tearDown(() async {
    await session.close();
    session.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  test(
    'unchanged refresh skips enumeration; changes with the same count sync',
    () async {
      var generation = 1;
      var entries = [row(1)];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'probe':
            return {'sdk': 37, 'available': true};
          case 'snapshot':
            return [
              ['external_primary', 'version', '$generation'],
            ];
          case 'start':
            return 'token';
          case 'step':
            return {'entries': entries, 'complete': true};
          case 'release':
            return null;
        }
        fail('unexpected ${call.method}');
      });
      final adapter = AndroidMediaStore(channel: channel);
      await adapter.scan(session);
      await session.importer.waitForSettled();
      final first = (await session.library.allMetadataPage()).single;
      calls.clear();
      await adapter.synchronize(session);
      expect(calls, ['probe', 'snapshot']);
      expect(
        (await session.library.allMetadataPage()).single.asset.id,
        first.asset.id,
      );
      generation++;
      entries = [
        {
          ...row(1),
          'title': 'Renamed without changing count',
          'modifiedMs': 2000,
        },
      ];
      await adapter.synchronize(session);
      expect(calls.where((c) => c == 'start'), hasLength(1));
      expect(session.showImportProgress, isFalse);
      expect(
        (await session.library.allMetadataPage()).single.metadata?.title,
        'Renamed without changing count',
      );
      calls.clear();
      await AndroidMediaStore(channel: channel).synchronize(session);
      expect(calls, ['probe', 'snapshot']);
    },
  );

  test('concurrent refresh waits for indexing and shares the scan', () async {
    final entered = Completer<void>(), release = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'probe':
          return {'sdk': 37, 'available': true};
        case 'snapshot':
          return [
            ['external_primary', 'v1', '1'],
          ];
        case 'start':
          return 'token';
        case 'step':
          entered.complete();
          await release.future;
          return {
            'entries': [row(1)],
            'complete': true,
          };
        case 'release':
          return null;
      }
      fail('unexpected ${call.method}');
    });
    final adapter = AndroidMediaStore(channel: channel);
    var finished = false;
    final first = adapter.synchronize(session)..then((_) => finished = true);
    final second = adapter.synchronize(session);
    expect(identical(first, second), isTrue);
    await entered.future;
    expect(finished, isFalse);
    release.complete();
    await first;
    expect(session.importer.phase, LocalImportPhase.complete);
    expect(calls.where((c) => c == 'start'), hasLength(1));
  });

  test(
    'changing counters during scan and older providers never cache a baseline',
    () async {
      var snapshotCalls = 0;
      var older = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'probe':
            return {'sdk': older ? 29 : 37, 'available': true};
          case 'snapshot':
            return older
                ? null
                : [
                    ['external_primary', 'v1', '${snapshotCalls++}'],
                  ];
          case 'start':
            return 'token';
          case 'step':
            return {
              'entries': [row(1)],
              'complete': true,
            };
          case 'release':
            return null;
        }
        fail('unexpected ${call.method}');
      });
      final adapter = AndroidMediaStore(channel: channel);
      await adapter.synchronize(session);
      await adapter.synchronize(session);
      expect(calls.where((c) => c == 'start'), hasLength(2));
      older = true;
      calls.clear();
      await adapter.synchronize(session);
      await adapter.synchronize(session);
      expect(calls.where((c) => c == 'start'), hasLength(2));
    },
  );

  test('foreground synchronization does not prompt or create an unrequested source', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      fail('fresh foreground must not request platform access');
    });
    await AndroidMediaStore(channel: channel)
        .synchronize(session, prompt: false);
    expect(calls, isEmpty);
    expect(session.selected, isNull);
  });

  test('system-confirmed originals repair existing duplicates and retain folder identities', () async {
    final library = session.library;
    final old = await library.registerSource(
      label: 'Old folder',
      kind: LocalSourceKind.documentTree,
      grantRef: 'old-grant',
    );
    await library.setSourceAvailability(
      source: old.id,
      generation: old.generation,
      availability: LocalSourceAvailability.available,
    );
    final generation = await library.startScan(old.id);
    const locator = 'content://documents/old-song';
    await library.commitBatch(
      source: old.id,
      generation: generation,
      sequence: '0',
      observations: [
        LocalObservation(locator: locator, size: 123, modifiedMs: 1234),
      ],
      complete: true,
    );
    final original = (await library.page(old.id)).single;
    await library.setFavorite(
      trackId: original.trackId,
      assetId: original.id,
      favorite: true,
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'snapshot') return null;
      if (call.method == 'probe') return {'sdk': 37, 'available': true};
      if (call.method == 'start') return 'token';
      if (call.method == 'originals') {
        expect((call.arguments as Map)['entries'], [
          {'assetId': original.id, 'locator': locator},
        ]);
        return [
          {
            'assetId': original.id,
            'locator': locator,
            'mediaUri': row(1)['uri'],
            'size': 123,
            'modifiedMs': 1000,
          },
        ];
      }
      if (call.method == 'step') {
        return {
          'entries': [row(1)],
          'complete': true,
        };
      }
      return null;
    });
    final adapter = AndroidMediaStore(channel: channel);
    for (var scan = 0; scan < 2; scan++) {
      await adapter.scan(session);
      await until(session.importer, LocalImportPhase.complete);
      expect((await library.allMetadataPage()).single.asset.id, original.id);
      expect((await library.allFavoritesPage()).single.asset.id, original.id);
      expect(await library.page(session.selected!.id), hasLength(1));
    }
    expect((await library.asset(original.id)).trackId, original.trackId);
    expect(calls.where((c) => c == 'originals'), hasLength(2));
  });

  test('index publishes before bounded quality reads and enrichment pauses and resumes', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'snapshot') return null;
      if (call.method == 'probe') return {'sdk': 37, 'available': true};
      if (call.method == 'start') return 'token';
      if (call.method == 'step') {
        return {
          'entries': List.generate(17, (i) => row(i + 1)),
          'complete': true,
        };
      }
      return null;
    });
    final access = HeldMetadataAccess();
    session.library.assetAccess = access;
    await AndroidMediaStore(channel: channel).scan(session);
    await access.entered.future.timeout(const Duration(seconds: 10));
    expect(session.importer.enriching, isTrue);
    expect(
      await session.library.metadataPage(session.selected!.id),
      hasLength(17),
    );
    final paused = session.importer.pause();
    access.release.complete();
    await paused;
    expect(session.importer.phase, LocalImportPhase.paused);
    expect(access.reads, hasLength(8));
    await session.importer.resume();
    await until(session.importer, LocalImportPhase.complete);
    expect(access.reads.toSet(), hasLength(17));
    expect(calls.where((c) => c == 'step'), hasLength(1));
    expect(calls.last, 'release');
    expect(session.importer.imported, 17);
  });

  test(
    'one deleted media item does not mark the whole library offline',
    () async {
      const originals = MethodChannel('test/media-originals');
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'probe') return {'sdk': 37, 'available': true};
        if (call.method == 'start') return 'token';
        if (call.method == 'step') {
          return {
            'entries': [row(1), row(2)],
            'complete': true,
          };
        }
        return null;
      });
      await AndroidMediaStore(channel: channel).scan(session);
      await until(session.importer, LocalImportPhase.complete);
      final source = session.selected!;
      final assets = await session.library.page(source.id);
      messenger.setMockMethodCallHandler(originals, (_) async {
        throw PlatformException(code: 'original_music_unavailable');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(originals, null));
      final access = AndroidOriginalMusicAccess(
        session.library,
        channel: originals,
        mediaChannel: channel,
      );
      await expectLater(
        access.read(assets.first.id, () async => fail('missing original')),
        throwsA(isA<PlatformException>()),
      );
      expect(
        (await session.library.source(source.id)).availability,
        LocalSourceAvailability.available,
      );
      expect(
        (await session.library.page(source.id)).every((a) => a.available),
        isTrue,
      );
    },
  );

  for (final sdk in [32, 33, 37]) {
    test(
      'default scan requests audio/storage access for SDK $sdk, never SAF or all-files',
      () async {
        var allowed = false;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'snapshot') return null;
          switch (call.method) {
            case 'probe':
              return {'sdk': sdk, 'available': allowed};
            case 'start':
              return 'token';
            case 'step':
              return {
                'entries': [row(1)],
                'complete': true,
              };
            case 'release':
              return null;
          }
          fail('unexpected platform operation ${call.method}');
        });
        final adapter = AndroidMediaStore(
          channel: channel,
          requestAccess: (version) async {
            expect(version, sdk);
            allowed = true;
          },
        );
        expect(await adapter.scan(session), isTrue);
        await until(session.importer, LocalImportPhase.complete);
        expect(session.selected!.kind, LocalSourceKind.mediaStore);
        expect(session.showImportProgress, isTrue);
        expect(calls, [
          'probe',
          'probe',
          'snapshot',
          'start',
          'step',
          'release',
        ]);
        final tracks = await session.library.metadataPage(session.selected!.id);
        expect(tracks.single.metadata!.title, 'Song 1');
        expect(tracks.single.metadata!.durationMs, 500);
      },
    );
  }

  test(
    'denied access preserves saved source and tracks without starting a scan',
    () async {
      var allowed = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'snapshot') return null;
        if (call.method == 'probe') return {'sdk': 37, 'available': allowed};
        if (call.method == 'start') return 'token';
        if (call.method == 'step') {
          return {
            'entries': [row(1)],
            'complete': true,
          };
        }
        return null;
      });
      final adapter = AndroidMediaStore(
        channel: channel,
        requestAccess: (_) async {
          throw PlatformException(code: 'original_music_permission_required');
        },
      );
      await adapter.scan(session);
      await until(session.importer, LocalImportPhase.complete);
      final id = session.selected!.id;
      calls.clear();
      allowed = false;
      await expectLater(
        adapter.scan(session),
        throwsA(isA<PlatformException>()),
      );
      expect(calls, ['probe', 'probe']);
      expect(
        (await session.library.source(id)).availability,
        LocalSourceAvailability.permissionRequired,
      );
      expect(await session.library.page(id), hasLength(1));
      calls.clear();
      expect(await adapter.restore(session), id);
      expect(calls, ['probe']);
    },
  );

  test(
    'multi-batch scan, rescan, and cursor loss preserve native identities',
    () async {
      var failCursor = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'snapshot') return null;
        if (call.method == 'probe') return {'sdk': 37, 'available': true};
        if (call.method == 'start') return 'token';
        if (call.method == 'step') {
          final sequence = (call.arguments as Map)['sequence'];
          if (failCursor && sequence == '1') {
            throw PlatformException(code: 'original_music_unavailable');
          }
          return {
            'entries': sequence == '0'
                ? List.generate(128, (i) => row(i + 1))
                : [row(129)],
            'complete': sequence == '1',
          };
        }
        return null;
      });
      final adapter = AndroidMediaStore(
        channel: channel,
        requestAccess: (_) async => fail('already authorized'),
      );
      await adapter.scan(session);
      await until(session.importer, LocalImportPhase.complete);
      final source = session.selected!.id;
      final before = await session.library.page(source, limit: 256);
      expect(before, hasLength(129));
      await adapter.scan(session);
      await until(session.importer, LocalImportPhase.complete);
      expect(
        (await session.library.page(source, limit: 256)).map((a) => a.id),
        before.map((a) => a.id),
      );
      failCursor = true;
      await adapter.scan(session);
      await until(session.importer, LocalImportPhase.error);
      expect(await session.library.page(source, limit: 256), hasLength(129));
      expect(
        (await session.library.source(source)).availability,
        LocalSourceAvailability.offline,
      );
      await session.importer.cancel();
      expect(calls.last, 'release');
    },
  );
}
