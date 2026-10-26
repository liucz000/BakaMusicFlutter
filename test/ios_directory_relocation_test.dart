import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/ios_music_directory.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('native directory rebinding preserves IDs, collections and original playback across reopen', () async {
    final storage = await Directory.systemTemp.createTemp('baka-relocate-db-');
    final media = await Directory.systemTemp.createTemp('baka-relocate-media-');
    var library = await LocalLibraryService.open(
      bridge: await RustBridge.ensureCore(),
      directory: storage.path,
    );
    addTearDown(() async {
      await library.close();
      await media.delete(recursive: true);
      await storage.delete(recursive: true);
    });
    final originalRoot = await Directory('${media.path}/Original').create();
    final album = await Directory('${originalRoot.path}/Album').create();
    final fixture = await File(
      'rust/crates/baka-ffi/tests/tag_fixtures/tone.flac',
    ).readAsBytes();
    await File('${album.path}/song.flac').writeAsBytes(fixture);
    var source = await library.registerSource(
      label: 'Music',
      kind: LocalSourceKind.directory,
      grantRef:
          '${IosMusicDirectory.prefix}00000000-0000-0000-0000-000000000001',
    );
    source = await library.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.available,
    );
    var root = await library.bindDirectoryImport(
      source: source.id,
      generation: source.generation,
      grantRef: source.grantRef!,
      directory: originalRoot.path,
    );
    Future<void> scan() async {
      final session = await library.startDirectoryImport(
        source: source.id,
        directory: root,
      );
      try {
        var sequence = '0';
        for (var i = 0; i < 20; i++) {
          final step = await library.stepDirectoryImport(
            session,
            sequence: sequence,
            budget: 1,
          );
          sequence = step.nextSequence;
          if (step.complete) return;
        }
        fail('scan did not finish');
      } finally {
        await library.releaseDirectoryImport(session);
      }
    }

    await scan();
    final asset = (await library.page(source.id)).single;
    await library.setFavorite(
      trackId: asset.trackId,
      assetId: asset.id,
      favorite: true,
    );
    final playlist = await library.createPlaylistWithTrack(
      'Keep',
      trackId: asset.trackId,
      assetId: asset.id,
    );
    final stale = await library.startDirectoryImport(
      source: source.id,
      directory: root,
    );
    final moved = await originalRoot.rename('${media.path}/Moved');
    source = await library.source(source.id);
    final favoritesRevision = LocalLibraryService.favoritesRevision.value;
    final playlistsRevision = LocalLibraryService.playlistsRevision.value;
    root = await library.bindDirectoryImport(
      source: source.id,
      generation: source.generation,
      grantRef: source.grantRef!,
      directory: moved.path,
      previousDirectory: originalRoot.path,
    );
    await expectLater(
      library.stepDirectoryImport(stale, sequence: '0'),
      throwsA(isA<RustBridgeException>()),
    );
    expect(LocalLibraryService.favoritesRevision.value, favoritesRevision + 1);
    expect(LocalLibraryService.playlistsRevision.value, playlistsRevision + 1);
    final resolved = await library.resolveAsset(asset.id);
    expect(
      await File(Uri.parse(resolved.originalUri).toFilePath())
          .resolveSymbolicLinks(),
      await File('${moved.path}/Album/song.flac').resolveSymbolicLinks(),
    );
    expect((await library.asset(asset.id)).trackId, asset.trackId);
    expect(await library.favoriteCount(), 1);
    expect((await library.playlist(playlist.id)).trackCount, 1);
    await scan();
    expect((await library.page(source.id)).single.id, asset.id);
    await library.close();
    library = await LocalLibraryService.open(
      bridge: await RustBridge.ensureCore(),
      directory: storage.path,
    );
    source = await library.source(source.id);
    final generation = source.generation;
    root = await library.bindDirectoryImport(
      source: source.id,
      generation: generation,
      grantRef: source.grantRef!,
      directory: moved.path,
      previousDirectory: originalRoot.path,
    );
    expect((await library.source(source.id)).generation, generation);
    expect((await library.page(source.id)).single.id, asset.id);
    expect(await library.favoriteCount(), 1);
    expect(await File('${moved.path}/Album/song.flac').readAsBytes(), fixture);
    expect(await originalRoot.exists(), false);
  });
}
