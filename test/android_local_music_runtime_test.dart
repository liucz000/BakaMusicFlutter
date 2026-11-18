import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/android_local_music_runtime.dart';
import 'package:baka_music/services/local_import_controller.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Deterministic fault injection between the filesystem probe and native bind.
class BindingLibrary extends Fake implements LocalLibraryService {
  @override
  Future<bool> wasSourceRemoved({
    required LocalSourceKind kind,
    required String grantRef,
  }) async => false;
  String? failure = 'local_library_invalid_directory';
  int generation = 1;
  int bindings = 0;
  LocalSourceAvailability availability = LocalSourceAvailability.offline;
  LocalSource get current => LocalSource.fromJson({
    'id': 'managed',
    'label': 'Copies',
    'kind': 'directory',
    'grantRef': 'android-managed-audio-v1',
    'generation': '$generation',
    'availability': availability.name,
  });
  @override
  Future<LocalSource> registerSource({
    required String label,
    required LocalSourceKind kind,
    String? grantRef,
  }) async => current;
  @override
  Future<LocalSource> setSourceAvailability({
    required String source,
    required String generation,
    required LocalSourceAvailability availability,
  }) async {
    expect(source, 'managed');
    expect(generation, '${this.generation}');
    this.generation++;
    this.availability = availability;
    return current;
  }

  @override
  Future<String> bindDirectoryImport({
    required String source,
    required String generation,
    required String grantRef,
    required String directory,
    String? previousDirectory,
  }) async {
    expect(generation, '${this.generation}');
    bindings++;
    if (failure != null) throw RustBridgeException(failure!);
    return directory;
  }
}

class BindingSession extends Fake implements LocalMusicSession {
  @override
  final BindingLibrary library = BindingLibrary();
  @override
  LocalSource? selected;
  @override
  Future<void> selectSource(String id) async {
    expect(id, 'managed');
    selected = library.current;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('removed legacy folder stays removed after reopen without deleting its files', () async {
    SharedPreferences.setMockInitialValues({});
    final support = await Directory.systemTemp.createTemp(
      'baka-removed-managed-',
    );
    final database = await Directory('${support.path}/db').create();
    final copies = await Directory('${support.path}/local_music_imports')
        .create();
    final original = File('${copies.path}/keep.flac');
    await original.writeAsString('original');
    final bridge = await RustBridge.ensureCore();
    var session = await LocalMusicSession.open(
      bridge: bridge,
      directory: database.path,
    );
    addTearDown(() async {
      await session.close();
      session.dispose();
      await support.delete(recursive: true);
    });
    await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
    final source = session.selected!.id;
    await session.manageSource(source, remove: true);
    await session.close();
    session.dispose();
    session = await LocalMusicSession.open(
      bridge: bridge,
      directory: database.path,
    );
    await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
    expect(session.selected, isNull);
    expect(await session.library.sourcePage(), isEmpty);
    expect(await original.readAsString(), 'original');
    final replacement = await session.library.registerSource(
      label: 'Copies',
      kind: LocalSourceKind.directory,
      grantRef: 'android-managed-audio-v1',
    );
    await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
    expect(session.selected!.id, replacement.id);
    expect(replacement.id, isNot(source));
  });
  test('rescan defaults to device music and refuses unrelated sources without copies', () async {
    final support = await Directory.systemTemp.createTemp('baka-rescan-scope-');
    final bridge = await RustBridge.ensureCore();
    final session = await LocalMusicSession.open(
      bridge: bridge,
      directory: support.path,
    );
    addTearDown(() async {
      await session.close();
      session.dispose();
      await support.delete(recursive: true);
    });
    await Directory('${support.path}/local_music_imports').create();
    const channel = MethodChannel('cc.baka.music/mediaStore');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          throw PlatformException(code: 'test_device_scan');
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    await expectLater(
      AndroidLocalMusicRuntime.rescan(session),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'test_device_scan',
        ),
      ),
    );
    expect(calls, isNotEmpty);
    expect(calls.every((method) => method == 'probe'), isTrue);
    expect(await session.library.sourcePage(), isEmpty);
    final other = await session.library.registerSource(
      label: 'Other',
      kind: LocalSourceKind.documentTree,
      grantRef: 'other-tree',
    );
    await session.selectSource(other.id);
    await expectLater(
      AndroidLocalMusicRuntime.rescan(session),
      throwsStateError,
    );
    await expectLater(
      AndroidLocalMusicRuntime.rescanManagedCopies(session, support),
      throwsStateError,
    );
    expect(session.selected!.id, other.id);
    expect(await session.library.sourcePage(), hasLength(1));
    expect(session.importer.hasSession, isFalse);
  });

  test(
    'managed root lost after probe remains selectable offline and retries',
    () async {
      final support = await Directory.systemTemp.createTemp(
        'baka-managed-bind-',
      );
      addTearDown(() => support.delete(recursive: true));
      await Directory('${support.path}/local_music_imports').create();
      final session = BindingSession();
      await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
      expect(session.selected!.availability, LocalSourceAvailability.offline);
      expect(session.library.bindings, 1);
      session.library.failure = null;
      await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
      expect(session.selected!.id, 'managed');
      expect(session.selected!.availability, LocalSourceAvailability.available);
      expect(session.library.bindings, 2);
    },
  );

  test('managed binding unexpected errors still abort restoration', () async {
    final support = await Directory.systemTemp.createTemp(
      'baka-managed-error-',
    );
    addTearDown(() => support.delete(recursive: true));
    await Directory('${support.path}/local_music_imports').create();
    for (final error in [
      'local_library_binding_mismatch',
      'database_failure',
    ]) {
      final session = BindingSession();
      session.library.failure = error;
      await expectLater(
        AndroidLocalMusicRuntime.restoreManagedCopies(session, support),
        throwsA(
          isA<RustBridgeException>().having((e) => e.message, 'message', error),
        ),
      );
      expect(session.selected, isNull);
    }
  });

  test(
    'managed copies rebind after reopen without scanning or queue changes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final support = await Directory.systemTemp.createTemp(
        'baka-managed-restore-',
      );
      final db = await Directory('${support.path}/db').create();
      final bridge = await RustBridge.ensureCore();
      var session = await LocalMusicSession.open(
        bridge: bridge,
        directory: db.path,
      );
      addTearDown(() async {
        await session.close();
        session.dispose();
        await support.delete(recursive: true);
      });
      await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
      expect(session.selected, isNull);
      expect(await session.library.sourcePage(), isEmpty);
      final copies = await Directory('${support.path}/local_music_imports')
          .create();
      await File('${copies.path}/first.wav').writeAsBytes(
        await File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
            .readAsBytes(),
      );
      await session.importDirectory(
        label: 'Copy',
        grantRef: 'android-managed-audio-v1',
        directory: copies.path,
      );
      for (
        var i = 0;
        i < 500 && session.importer.phase != LocalImportPhase.complete;
        i++
      ) {
        if (session.importer.phase == LocalImportPhase.error) {
          throw session.importer.error!;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(session.importer.phase, LocalImportPhase.complete);
      final id = session.selected!.id;
      final asset = (await session.library.page(id)).single;
      final track = LocalMediaResolver.track(asset, title: 'Copy');
      final queue = bridge.playbackQueue({'command': 'snapshot'});
      await session.close();
      session.dispose();
      session = await LocalMusicSession.open(
        bridge: bridge,
        directory: db.path,
      );
      await expectLater(
        session.resolver.resolve(track),
        throwsA(isA<RustBridgeException>()),
      );
      // A newly published copy must not be indexed as a side effect of restoration.
      await File('${copies.path}/later.wav').writeAsBytes(
        await File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
            .readAsBytes(),
      );
      await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
      expect(session.selected!.id, id);
      expect(session.importer.hasSession, isFalse);
      expect((await session.library.page(id)).single.trackId, asset.trackId);
      expect(
        await FileSystemEntity.identical(
          Uri.parse((await session.resolver.resolve(track)).url).toFilePath(),
          '${copies.path}/first.wav',
        ),
        isTrue,
      );
      await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
      expect(await session.library.sourcePage(), hasLength(1));
      expect(bridge.playbackQueue({'command': 'snapshot'}), queue);

      await session.library.setFavorite(
        trackId: asset.trackId,
        assetId: asset.id,
        favorite: true,
      );
      final playlist = await session.library.createPlaylist('Saved copies');
      await session.library.setPlaylistTrack(
        playlist.id,
        trackId: asset.trackId,
        assetId: asset.id,
        present: true,
      );
      // Move only this test fixture inside its temporary support directory.
      final moved = await copies.rename(
        '${support.path}/temporarily-unmounted',
      );
      await expectLater(
        AndroidLocalMusicRuntime.rescanManagedCopies(session, support),
        throwsA(isA<StateError>()),
      );
      expect(session.importer.hasSession, isFalse);
      expect(session.selected!.id, id);
      expect(session.selected!.availability, LocalSourceAvailability.offline);
      final offline = await session.library.source(id);
      expect((await session.library.page(id)).single.id, asset.id);
      expect(await session.library.isFavorite(asset.trackId), isTrue);
      expect((await session.library.playlist(playlist.id)).trackCount, 1);
      expect((await session.library.playlistPlayback(playlist.id)).skipped, 1);
      await expectLater(
        session.resolver.resolve(track),
        throwsA(isA<RustBridgeException>()),
      );
      await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
      expect((await session.library.source(id)).generation, offline.generation);
      await session.close();
      session.dispose();
      session = await LocalMusicSession.open(
        bridge: bridge,
        directory: db.path,
      );
      await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
      expect(session.selected!.availability, LocalSourceAvailability.offline);
      await moved.rename(copies.path);
      await AndroidLocalMusicRuntime.restoreManagedCopies(session, support);
      expect(session.selected!.availability, LocalSourceAvailability.available);
      expect((await session.library.page(id)).single.trackId, asset.trackId);
      expect(
        (await session.library.playlistPlayback(playlist.id))
            .tracks
            .single
            .asset
            .id,
        asset.id,
      );
      expect(await session.library.isFavorite(asset.trackId), isTrue);
      expect((await session.resolver.resolve(track)).url, isNotEmpty);
      expect(session.importer.hasSession, isFalse);
      expect(bridge.playbackQueue({'command': 'snapshot'}), queue);
    },
  );
}
