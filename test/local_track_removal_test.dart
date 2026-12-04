import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/widgets/track_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/local_tagged_flac.dart';

class _Fixture {
  _Fixture(
    this.root,
    this.originals,
    this.file,
    this.library,
    this.source,
    this.asset,
    this.boundDirectory,
  );

  final Directory root, originals;
  final File file;
  final LocalLibraryService library;
  final String source;
  final LocalAsset asset;
  final String boundDirectory;

  static Future<_Fixture> open({bool external = false}) async {
    final root = await Directory.systemTemp.createTemp('baka-track-removal-');
    final originals = await Directory('${root.path}/originals').create();
    final file = await File('${originals.path}/song.flac')
        .writeAsBytes(await localTaggedFlac());
    final native = await Directory('${root.path}/native').create();
    final library = await LocalLibraryService.open(
      bridge: await RustBridge.ensureCore(),
      directory: native.path,
    );
    addTearDown(() async {
      LibraryService.bindLocalLibrary(null);
      await library.close();
      await root.delete(recursive: true);
    });
    var registered = await library.registerSource(
      label: 'Music',
      kind: external ? LocalSourceKind.documentTree : LocalSourceKind.directory,
      grantRef: external
          ? '${LocalLibraryService.documentTreePrefix}fixture'
          : 'fixture-directory',
    );
    registered = await library.setSourceAvailability(
      source: registered.id,
      generation: registered.generation,
      availability: LocalSourceAvailability.available,
    );
    var boundDirectory = originals.path;
    if (external) {
      final generation = await library.startScan(registered.id);
      await library.commitBatch(
        source: registered.id,
        generation: generation,
        sequence: '0',
        observations: [
          LocalObservation(
            locator: 'content://fixture/tree/music/song.flac',
            size: await file.length(),
          ),
        ],
        complete: true,
      );
    } else {
      boundDirectory = await library.bindDirectoryImport(
        source: registered.id,
        generation: registered.generation,
        grantRef: 'fixture-directory',
        directory: originals.path,
      );
      await _scan(library, registered.id, boundDirectory);
    }
    final fixture = _Fixture(
      root,
      originals,
      file,
      library,
      registered.id,
      (await library.page(registered.id)).single,
      boundDirectory,
    );
    return fixture;
  }

  Future<void> rescan() => _scan(library, source, boundDirectory);

  static Future<void> _scan(
    LocalLibraryService library,
    String source,
    String path,
  ) async {
    final session = await library.startDirectoryImport(
      source: source,
      directory: path,
    );
    try {
      var sequence = '0';
      while (true) {
        final step = await library.stepDirectoryImport(
          session,
          sequence: sequence,
        );
        sequence = step.nextSequence;
        if (step.complete) break;
      }
    } finally {
      await library.releaseDirectoryImport(session);
    }
  }
}

class _ExternalAccess implements LocalDeletableAssetAccess {
  _ExternalAccess(this.file, {this.accepted = false, this.refused = false});
  final File file;
  bool accepted, refused;
  Completer<void>? entered, release;
  final deleted = <String>[];

  @override
  Future<T> read<T>(String assetId, Future<T> Function() operation) =>
      operation();

  @override
  Future<bool> deleteOriginal(String assetId) async {
    deleted.add(assetId);
    entered?.complete();
    await release?.future;
    if (refused) throw const FileSystemException('deletion denied');
    if (!accepted) return false;
    await file.delete();
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory databaseDirectory;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    databaseDirectory = await Directory.systemTemp.createTemp(
      'baka-removal-online-db-',
    );
    await databaseFactory.setDatabasesPath(databaseDirectory.path);
    await LibraryService.open();
  });
  tearDownAll(() async {
    await (await LibraryDb.open()).database.close();
    await databaseDirectory.delete(recursive: true);
  });

  test('index removal preserves original and excludes it from later directory scans', () async {
    final f = await _Fixture.open();
    final bytes = await f.file.readAsBytes();
    await f.library.removeAsset(assetId: f.asset.id, trackId: f.asset.trackId);
    expect(await f.file.readAsBytes(), bytes);
    expect(await f.library.page(f.source), isEmpty);
    await f.rescan();
    expect(await f.library.page(f.source), isEmpty);
    expect(await f.file.readAsBytes(), bytes);
  });

  test(
    'directory original deletion removes actual file and index entry',
    () async {
      final f = await _Fixture.open();
      final unrelated = await File('${f.originals.path}/notes.txt')
          .writeAsString('keep');
      expect(
        await f.library.deleteAsset(
          assetId: f.asset.id,
          trackId: f.asset.trackId,
        ),
        isTrue,
      );
      expect(await f.file.exists(), isFalse);
      expect(await unrelated.readAsString(), 'keep');
      expect(await f.library.page(f.source), isEmpty);
      await f.rescan();
      expect(await f.library.page(f.source), isEmpty);
    },
  );

  test(
    'mismatched removal and deletion preserve original and native record',
    () async {
      final f = await _Fixture.open();
      for (final operation in [f.library.removeAsset, f.library.deleteAsset]) {
        await expectLater(
          operation(assetId: f.asset.id, trackId: 'another-track'),
          throwsA(anything),
        );
        expect((await f.library.page(f.source)).single.id, f.asset.id);
        expect(await f.file.exists(), isTrue);
      }
    },
  );

  test(
    'directory deletion failure retains native entry and preserves other files',
    () async {
      final f = await _Fixture.open();
      await f.file.delete();
      final blocked = await Directory(f.file.path).create();
      await File('${blocked.path}/keep').writeAsString('original');
      await expectLater(
        f.library.deleteAsset(assetId: f.asset.id, trackId: f.asset.trackId),
        throwsA(anything),
      );
      expect((await f.library.page(f.source)).single.id, f.asset.id);
      expect(await File('${blocked.path}/keep').readAsString(), 'original');
    },
  );

  for (final refused in [false, true]) {
    test(
      'external ${refused ? 'refusal' : 'consent cancellation'} retains file and record',
      () async {
        final f = await _Fixture.open(external: true);
        final access = _ExternalAccess(f.file, refused: refused);
        f.library.assetAccess = access;
        final revision = LocalLibraryService.assetsRevision.value;
        final deleting = f.library.deleteAsset(
          assetId: f.asset.id,
          trackId: f.asset.trackId,
        );
        if (refused) {
          await expectLater(deleting, throwsA(isA<FileSystemException>()));
        } else {
          expect(await deleting, isFalse);
        }
        expect(access.deleted, [f.asset.id]);
        expect(await f.file.exists(), isTrue);
        expect((await f.library.page(f.source)).single.id, f.asset.id);
        expect(LocalLibraryService.assetsRevision.value, revision);
        // A later explicit OS confirmation completes the native index deletion.
        access
          ..accepted = true
          ..refused = false;
        expect(
          await f.library.deleteAsset(
            assetId: f.asset.id,
            trackId: f.asset.trackId,
          ),
          isTrue,
        );
        expect(await f.file.exists(), isFalse);
        expect(await f.library.page(f.source), isEmpty);
        expect(LocalLibraryService.assetsRevision.value, greaterThan(revision));
      },
    );
  }

  test(
    'close drains accepted held OS deletion before closing native owner',
    () async {
      final f = await _Fixture.open(external: true);
      final access = _ExternalAccess(f.file, accepted: true)
        ..entered = Completer<void>()
        ..release = Completer<void>();
      f.library.assetAccess = access;
      final deleting = f.library.deleteAsset(
        assetId: f.asset.id,
        trackId: f.asset.trackId,
      );
      await access.entered!.future;
      var closed = false;
      final closing = f.library.close().then((_) => closed = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(closed, isFalse);
      expect(await f.file.exists(), isTrue);
      await expectLater(f.library.page(f.source), throwsStateError);
      access.release!.complete();
      expect(await deleting, isTrue);
      await closing;
      expect(closed, isTrue);
      expect(await f.file.exists(), isFalse);
      final reopened = await LocalLibraryService.open(
        bridge: await RustBridge.ensureCore(),
        directory: '${f.root.path}/native',
      );
      try {
        expect(await reopened.page(f.source), isEmpty);
      } finally {
        await reopened.close();
      }
    },
  );

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (!ready() && DateTime.now().isBefore(deadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(ready(), isTrue);
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<Future<void> Function()> openMenu(
    WidgetTester tester,
    _Fixture f, {
    Future<void> Function()? onRemove,
  }) async {
    LibraryService.bindLocalLibrary(f.library);
    Future<void>? action;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => action = showTrackActions(
                  context,
                  LocalMediaResolver.track(f.asset, title: 'Local song'),
                  localLibrary: f.library,
                  onRemove: onRemove,
                ),
                child: const Text('Actions'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => tester.tap(find.text('Actions')));
    await waitFor(tester, () => find.text('加入歌单').evaluate().isNotEmpty);
    return () async {
      var done = false;
      action!.then((_) => done = true);
      await waitFor(tester, () => done);
    };
  }

  Future<void> tapMenu(WidgetTester tester, String label) async {
    await tester.scrollUntilVisible(
      find.text(label),
      180,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text(label));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(() => tester.tap(find.text(label)));
    await tester.pump(const Duration(milliseconds: 600));
  }

  for (final confirm in [false, true]) {
    testWidgets(
      'shared local delete menu ${confirm ? 'confirms original deletion' : 'cancels without mutation'}',
      (tester) async {
        final f = (await tester.runAsync(() => _Fixture.open()))!;
        try {
          final finish = await openMenu(tester, f);
          await tapMenu(tester, '删除本地文件');
          await waitFor(
            tester,
            () => find.byType(AlertDialog).evaluate().isNotEmpty,
          );
          expect(await tester.runAsync(() => f.file.exists()), isTrue);
          expect(
            (await tester.runAsync(() => f.library.page(f.source)))!.single.id,
            f.asset.id,
          );
          await tester.tap(
            find.widgetWithText(TextButton, confirm ? '删除文件' : '取消'),
          );
          await tester.pump(const Duration(milliseconds: 600));
          await finish();
          expect(await tester.runAsync(() => f.file.exists()), !confirm);
          expect(
            (await tester.runAsync(() => f.library.page(f.source)))!.length,
            confirm ? 0 : 1,
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => f.library.page(f.source));
        }
      },
    );
  }

  testWidgets(
    'shared local remove action excludes original without delete confirmation',
    (tester) async {
      final f = (await tester.runAsync(() => _Fixture.open()))!;
      try {
        final finish = await openMenu(tester, f);
        await tapMenu(tester, '从列表移除');
        await finish();
        expect(find.byType(AlertDialog), findsNothing);
        expect(await tester.runAsync(() => f.file.exists()), isTrue);
        expect(await tester.runAsync(() => f.library.page(f.source)), isEmpty);
        await tester.runAsync(() => f.rescan());
        expect(await tester.runAsync(() => f.library.page(f.source)), isEmpty);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => f.library.page(f.source));
      }
    },
  );

  testWidgets(
    'contextual remove only changes the selected list and preserves library and original',
    (tester) async {
      final f = (await tester.runAsync(() => _Fixture.open()))!;
      final playlists = (await tester.runAsync(() async {
        final a = await f.library.createPlaylist('A');
        final b = await f.library.createPlaylist('B');
        final tracks = [(trackId: f.asset.trackId, assetId: f.asset.id)];
        await f.library.addPlaylistTracks(a.id, tracks);
        await f.library.addPlaylistTracks(b.id, tracks);
        return [a.id, b.id];
      }))!;
      try {
        final finish = await openMenu(
          tester,
          f,
          onRemove: () async {
            await f.library.removePlaylistTracks(playlists.first, [
              (trackId: f.asset.trackId, assetId: f.asset.id),
            ]);
          },
        );
        await tapMenu(tester, '从列表移除');
        await finish();
        expect(
          await tester.runAsync(() => f.library.playlistPage(playlists.first)),
          isEmpty,
        );
        expect(
          (await tester.runAsync(() => f.library.playlistPage(playlists.last)))!
              .single
              .track
              .asset
              .id,
          f.asset.id,
        );
        expect(
          (await tester.runAsync(() => f.library.page(f.source)))!.single.id,
          f.asset.id,
        );
        expect(await tester.runAsync(() => f.file.exists()), isTrue);
        expect(find.byType(AlertDialog), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => f.library.page(f.source));
      }
    },
  );
}
