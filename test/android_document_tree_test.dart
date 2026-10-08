import 'dart:async';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/android_document_tree.dart';
import 'package:baka_music/services/android_original_music.dart';
import 'package:baka_music/services/local_import_controller.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const tree = 'content://provider/tree/opaque%2Froot';
const one = '$tree/document/one%2Fraw';
const two = '$tree/document/two%2Fraw';
const treeChannel = MethodChannel('test/document-tree');
const originalChannel = MethodChannel('test/original-tree-files');

class Scan extends Fake implements LocalDirectorySession {
  @override
  final String source = 'source';
  @override
  final String generation = '7';
}

class Library extends Fake implements LocalLibraryService {
  final calls = <String>[];
  final entries = <LocalDocumentTreeEntry>[];
  bool failCommit = false;
  final held = <String>[];
  LocalSource current = LocalSource.fromJson({
    'id': 'source',
    'label': 'Music',
    'kind': 'documentTree',
    'grantRef': '${AndroidDocumentTree.prefix}$tree',
    'availability': 'available',
    'generation': '7',
  });
  @override
  Future<LocalSource> source(String id) async => current;
  @override
  Future<LocalDirectorySession> startDocumentTreeImport({
    required String uri,
    required String label,
  }) async => Scan();
  @override
  Future<LocalDirectoryStep> commitDocumentTreeBatch({
    required String source,
    required String generation,
    required String sequence,
    required List<LocalDocumentTreeEntry> entries,
    required bool complete,
  }) async {
    calls.add('commit:$sequence');
    expect(held, entries.map((entry) => entry.uri).toList());
    this.entries.addAll(entries);
    if (failCommit) throw StateError('database_write');
    return LocalDirectoryStep.fromJson({
      'examined': entries.length,
      'skipped': 0,
      'imported': entries.length,
      'complete': complete,
      'nextSequence': '${int.parse(sequence) + 1}',
    });
  }

  @override
  Future<LocalAsset> asset(String id) async => LocalAsset.fromJson({
    'id': 'asset',
    'trackId': 'track',
    'sourceId': 'source',
    'available': true,
    'metadataRevision': 0,
    'observed': {'locator': one, 'size': 1, 'modifiedMs': 1},
  });
  @override
  Future<void> bindTreeDocument(String id, int fd, String name) async {
    calls.add('bind:$name');
  }

  @override
  Future<void> releaseDocument(String id) async {
    calls.add('release');
  }

  @override
  Future<LocalSource> setSourceAvailability({
    required String source,
    required String generation,
    required LocalSourceAvailability availability,
  }) async {
    calls.add('availability:${availability.name}');
    current = LocalSource.fromJson({
      'id': 'source',
      'label': 'Music',
      'kind': 'documentTree',
      'grantRef': '${AndroidDocumentTree.prefix}$tree',
      'availability': availability.name,
      'generation': '8',
    });
    return current;
  }
}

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
    await done.future.timeout(const Duration(seconds: 5));
  } finally {
    importer.removeListener(changed);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(treeChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(originalChannel, null);
  });

  test(
    'bounded nomedia preflight can yield empty batches without opening files',
    () async {
      final library = Library();
      var released = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(originalChannel, (call) async {
            fail('Excluded directory must not open an original file');
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(treeChannel, (call) async {
            switch (call.method) {
              case 'start':
                return 'token';
              case 'step':
                final sequence = (call.arguments as Map)['sequence'];
                return {'entries': <dynamic>[], 'complete': sequence == '1'};
              case 'release':
                released = true;
                return null;
            }
            throw StateError(call.method);
          });
      final driver = AndroidDocumentTreeDriver(
        library,
        channel: treeChannel,
        originals: AndroidOriginalMusicAccess(
          library,
          channel: originalChannel,
        ),
      );
      final scan = await driver.start(source: 'source', directory: tree);
      final checking = await driver.step(scan, sequence: '0', budget: 128);
      expect(checking.complete, isFalse);
      expect(checking.examined, 0);
      final ignored = await driver.step(
        scan,
        sequence: checking.nextSequence,
        budget: 128,
      );
      expect(ignored.complete, isTrue);
      expect(ignored.imported, 0);
      expect(library.entries, isEmpty);
      expect(library.calls, ['commit:0', 'commit:1']);
      await driver.release(scan);
      expect(released, isTrue);
    },
  );

  for (final failed in [false, true]) {
    test(
      'tree batch holds original handles through native commit; failure=$failed',
      () async {
        final library = Library()..failCommit = failed;
        final closed = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(originalChannel, (call) async {
              final args = Map<String, dynamic>.from(call.arguments as Map);
              if (call.method == 'open') {
                final uri = args['uri'] as String;
                library.held.add(uri);
                return {
                  'uri': uri,
                  'token': uri,
                  'name': uri == one ? 'One.wav' : 'Two.wav',
                  'fd': uri == one ? 20 : 21,
                };
              }
              final token = args['token'] as String;
              closed.add(token);
              library.held.remove(token);
              return null;
            });
        final records = [
          for (final uri in [one, two])
            {
              'uri': uri,
              'name': 'old-name.wav',
              'parentUri': '$tree/document/root',
              'relativeDirectory': 'Album',
            },
        ];
        final released = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(treeChannel, (call) async {
              switch (call.method) {
                case 'start':
                  return 'token';
                case 'step':
                  expect((call.arguments as Map)['sequence'], '0');
                  return {'entries': records, 'complete': true};
                case 'release':
                  released.add((call.arguments as Map)['token'] as String);
                  return null;
              }
              throw StateError(call.method);
            });
        final driver = AndroidDocumentTreeDriver(
          library,
          channel: treeChannel,
          originals: AndroidOriginalMusicAccess(
            library,
            channel: originalChannel,
          ),
        );
        final scan = await driver.start(source: 'source', directory: tree);
        if (failed) {
          await expectLater(
            driver.step(scan, sequence: '0', budget: 128),
            throwsStateError,
          );
        } else {
          expect(
            (await driver.step(scan, sequence: '0', budget: 128)).complete,
            isTrue,
          );
        }
        expect(library.entries.map((e) => e.uri), [one, two]);
        expect(library.entries.map((e) => e.name), ['One.wav', 'Two.wav']);
        expect(library.entries.map((e) => e.relativeDirectory), [
          'Album',
          'Album',
        ]);
        expect(closed, [two, one]);
        expect(library.held, isEmpty);
        await driver.release(scan);
        await driver.release(scan);
        expect(released, ['token']);
      },
    );
  }

  test('tree asset reads bind the provider name and do not mark the tree offline for one missing child', () async {
    final library = Library();
    var missing = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(originalChannel, (call) async {
          if (call.method == 'open') {
            if (missing) {
              throw PlatformException(code: 'original_music_unavailable');
            }
            return {
              'uri': one,
              'token': 'file',
              'fd': 20,
              'name': 'Original.wav',
            };
          }
          library.calls.add('close');
          return null;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          treeChannel,
          (_) async => {'uri': tree, 'label': 'Music'},
        );
    final access = AndroidOriginalMusicAccess(
      library,
      channel: originalChannel,
      treeChannel: treeChannel,
    );
    await access.read('asset', () async {
      library.calls.add('read');
    });
    expect(library.calls, ['bind:Original.wav', 'read', 'release', 'close']);
    library.calls.clear();
    missing = true;
    await expectLater(
      access.read(
        'asset',
        () async => fail('must not read a missing original'),
      ),
      throwsA(isA<PlatformException>()),
    );
    expect(library.calls, isEmpty);
    expect(library.current.availability, LocalSourceAvailability.available);
  });

  test('real source/controller tree lifecycle pauses in-flight work and cancels before release', () async {
    final directory = await Directory.systemTemp.createTemp(
      'baka-tree-controller-',
    );
    final session = await LocalMusicSession.open(
      bridge: await RustBridge.ensureCore(),
      directory: directory.path,
    );
    addTearDown(() async {
      await session.close();
      session.dispose();
      await directory.delete(recursive: true);
    });
    final entered = Completer<void>(), gate = Completer<Map<String, dynamic>>();
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(treeChannel, (call) async {
          calls.add(call.method);
          if (call.method == 'start') return 'token';
          if (call.method == 'step') {
            entered.complete();
            return gate.future;
          }
          return null;
        });
    final driver = AndroidDocumentTreeDriver(
      session.library,
      channel: treeChannel,
    );
    await session.importDocumentTree(uri: tree, label: 'Music', driver: driver);
    final source = session.selected!;
    expect(source.kind, LocalSourceKind.documentTree);
    expect(session.showImportProgress, isTrue);
    await entered.future;
    final pause = session.importer.pause();
    gate.complete({'entries': <Map<String, dynamic>>[], 'complete': false});
    await pause;
    expect(session.importer.phase, LocalImportPhase.paused);
    expect(
      (await session.library.progress(source.id)).state,
      LocalScanState.paused,
    );
    expect(calls, ['start', 'step']);
    await session.importer.cancel();
    expect(
      (await session.library.progress(source.id)).state,
      LocalScanState.cancelled,
    );
    expect(calls, ['start', 'step', 'release']);
    expect(await session.library.sourcePage(), hasLength(1));
  });

  test('real empty tree completes via the shared controller without creating audio copies', () async {
    final directory = await Directory.systemTemp.createTemp(
      'baka-tree-complete-',
    );
    final session = await LocalMusicSession.open(
      bridge: await RustBridge.ensureCore(),
      directory: directory.path,
    );
    addTearDown(() async {
      await session.close();
      session.dispose();
      await directory.delete(recursive: true);
    });
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(treeChannel, (call) async {
          calls.add(call.method);
          if (call.method == 'start') return 'token';
          if (call.method == 'step') {
            return {'entries': <Map<String, dynamic>>[], 'complete': true};
          }
          return null;
        });
    await session.importDocumentTree(
      uri: tree,
      label: 'Music',
      driver: AndroidDocumentTreeDriver(session.library, channel: treeChannel),
    );
    await until(session.importer, LocalImportPhase.complete);
    expect(calls, ['start', 'step', 'release']);
    expect(
      (await session.library.progress(session.selected!.id)).state,
      LocalScanState.complete,
    );
    expect(await session.library.page(session.selected!.id), isEmpty);
    expect(
      await directory.list().where((f) => f.path.endsWith('.wav')).toList(),
      isEmpty,
    );
  });

  for (final wrong in [false, true]) {
    test(
      'saved-tree recovery keeps identity on picker ${wrong ? "mismatch" : "cancellation"}',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'baka-tree-recover-',
        );
        final session = await LocalMusicSession.open(
          bridge: await RustBridge.ensureCore(),
          directory: directory.path,
        );
        addTearDown(() async {
          await session.close();
          session.dispose();
          await directory.delete(recursive: true);
        });
        final original = await session.library.startDocumentTree(
          uri: tree,
          label: 'Music',
        );
        await session.library.commitBatch(
          source: original.id,
          generation: original.generation,
          sequence: '0',
          observations: const [
            LocalObservation(locator: one, size: 1, modifiedMs: 1),
          ],
          complete: true,
        );
        final asset = (await session.library.page(original.id)).single;
        await session.library.setFavorite(
          trackId: asset.trackId,
          assetId: asset.id,
          favorite: true,
        );
        final playlist = await session.library.createPlaylist('Keep');
        await session.library.setPlaylistTrack(
          playlist.id,
          trackId: asset.trackId,
          assetId: asset.id,
          present: true,
        );
        await session.selectSource(original.id);
        final calls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(treeChannel, (call) async {
              calls.add(call.method);
              if (call.method == 'probe') {
                throw PlatformException(
                  code: 'original_music_permission_required',
                );
              }
              if (call.method == 'pick') {
                return wrong
                    ? {'uri': 'content://provider/tree/other', 'label': 'Other'}
                    : null;
              }
              fail('must not enumerate or import a different tree');
            });
        final trees = AndroidDocumentTree(channel: treeChannel);
        if (wrong) {
          await expectLater(trees.rescan(session), throwsStateError);
        } else {
          expect(await trees.rescan(session), isTrue);
        }
        expect(calls, ['probe', 'pick']);
        expect(session.selected!.id, original.id);
        expect(
          session.selected!.availability,
          LocalSourceAvailability.permissionRequired,
        );
        expect(await session.library.sourcePage(), hasLength(1));
        expect((await session.library.page(original.id)).single.id, asset.id);
        expect(await session.library.isFavorite(asset.trackId), isTrue);
        expect(
          (await session.library.playlistPage(playlist.id))
              .single
              .track
              .asset
              .id,
          asset.id,
        );
        calls.clear();
        expect(await trees.restore(session), original.id);
        expect(calls, ['probe']);
        expect(
          (await session.library.source(original.id)).availability,
          LocalSourceAvailability.permissionRequired,
        );
      },
    );
  }
}
