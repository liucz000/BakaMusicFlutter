import 'dart:io';

import 'package:baka_music/data/backup/backup_v3.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LibraryService library;
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('baka-order-');
    await databaseFactory.setDatabasesPath(directory.path);
    library = await LibraryService.open();
    final db = await LibraryDb.open();
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
  });

  Track song(String id, {String platform = 'test'}) =>
      Track.fromJson({'id': id, 'title': id}, platform: platform);
  Future<List<String>> ids(String playlist) async =>
      (await library.playlistTracks(playlist))
          .map((t) => t.id.toString())
          .toList();

  test('single and batch additions prepend, preserving source order and duplicates', () async {
    final id = await library.createPlaylist('Ordering');
    expect(await library.addToPlaylist(id, song('old')), isTrue);
    expect(await library.addToPlaylist(id, song('new')), isTrue);
    expect(await ids(id), ['new', 'old']);
    expect(await library.addToPlaylist(id, song('old')), isFalse);
    await library.addTracksToPlaylist(id, [
      song('a'),
      song('old'),
      song('b'),
      song('a'),
    ]);
    expect(await ids(id), ['a', 'b', 'new', 'old']);
    await library.addTracksToPlaylist(id, []);
    expect(await ids(id), ['a', 'b', 'new', 'old']);
    expect(
      await library.addToPlaylist(id, song('a', platform: 'other')),
      isTrue,
    );
    final tracks = await library.playlistTracks(id);
    expect(tracks.first.platform, 'other');
    expect(tracks, hasLength(5));
    await library.deletePlaylist(id);
  });

  test('concurrent additions allocate distinct positions', () async {
    final id = await library.createPlaylist('Concurrent');
    await Future.wait([
      for (var i = 0; i < 10; i++) library.addToPlaylist(id, song('$i')),
    ]);
    final db = await LibraryDb.open();
    final rows = await db.database.query(
      'playlist_tracks',
      where: 'playlist_id = ?',
      whereArgs: [id],
    );
    expect(rows.map((r) => r['position']).toSet(), hasLength(10));
    await library.deletePlaylist(id);
  });

  test('imported favorites retain source order, deduplicate and accept newer songs on top', () async {
    final existing = song('existing');
    await library.toggleFavorite(existing);
    final payload = createBackupPayload([
      {
        'id': LibraryService.favoritePlaylistId,
        'title': 'Favorites',
        'platform': 'baka',
        'musicList': [
          for (final id in ['first', 'existing', 'second', 'first'])
            {'id': id, 'platform': 'test'},
        ],
      },
    ]);
    await library.importBackup(payload);
    expect((await library.favorites()).map((t) => t.id), [
      'first',
      'second',
      'existing',
    ]);
    await library.importBackup(payload);
    expect((await library.favorites()).map((t) => t.id), [
      'first',
      'second',
      'existing',
    ]);
    await library.toggleFavorite(song('newest'));
    expect((await library.favorites()).map((t) => t.id), [
      'newest',
      'first',
      'second',
      'existing',
    ]);
    final backup = await library.exportBackup();
    for (final track in await library.favorites()) {
      await library.removeFavorite(track);
    }
    await library.importBackup(backup);
    expect((await library.favorites()).map((t) => t.id), [
      'newest',
      'first',
      'second',
      'existing',
    ]);
  });
}
