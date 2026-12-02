import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('playlist order and batch removal are durable, scoped and atomic', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'playlist-management-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    final library = await LibraryService.open();
    final db = (await LibraryDb.open()).database;
    addTearDown(() async {
      await db.close();
      await directory.delete(recursive: true);
    });
    final a = await library.createPlaylist('A');
    final b = await library.createPlaylist('B');
    final c = await library.createPlaylist('C');
    final track = Track(providerId: 'fixture', id: 1, title: 'Shared song');
    await library.addToPlaylist(a, track);
    await library.addToPlaylist(b, track);
    Future<List<String>> ids() async =>
        (await library.playlists()).map((p) => p.id).toList();
    expect(await ids(), [c, b, a]);
    await library.savePlaylistOrder([a, c, b]);
    await library.renamePlaylist(c, 'Renamed');
    expect(await ids(), [a, c, b]);
    await expectLater(
      library.savePlaylistOrder([a, a, b]),
      throwsArgumentError,
    );
    await expectLater(library.savePlaylistOrder([a, c]), throwsStateError);
    await expectLater(
      library.savePlaylistOrder([a, c, 'missing']),
      throwsStateError,
    );
    expect(await ids(), [a, c, b]);
    final d = await library.createPlaylist('New');
    expect(await ids(), [d, a, c, b]);
    await expectLater(library.savePlaylistOrder([b, c, a]), throwsStateError);
    await expectLater(
      library.deletePlaylists([a, 'missing']),
      throwsStateError,
    );
    expect((await library.playlistTracks(a)).single.id, 1);
    expect(await ids(), [d, a, c, b]);
    // Inject a real second-write failure and verify the first delete rolls back.
    await db.execute(
      "CREATE TRIGGER reject_playlist_delete BEFORE DELETE ON playlists WHEN OLD.id = '$c' BEGIN SELECT RAISE(ABORT, 'fixture failure'); END",
    );
    await expectLater(library.deletePlaylists([a, c]), throwsA(anything));
    expect((await library.playlistTracks(a)).single.id, 1);
    expect(await ids(), [d, a, c, b]);
    await db.execute('DROP TRIGGER reject_playlist_delete');
    await library.deletePlaylists([a, c]);
    expect(await ids(), [d, b]);
    expect(await library.playlistTracks(a), isEmpty);
    expect((await library.playlistTracks(b)).single.id, 1);
    // Durable database rows, not a presentation-only sort cache.
    expect((await db.query('playlists', orderBy: 'sort')).map((r) => r['id']), [
      d,
      b,
    ]);
  });
}
