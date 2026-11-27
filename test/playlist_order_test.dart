import 'dart:io';
import 'dart:convert';

import 'package:baka_music/data/backup/backup_v3.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/collection_sort_preferences.dart';
import 'package:baka_music/services/plugin_discovery.dart' show SearchKind;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LibraryService library;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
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

  Track song(String id, {String providerId = 'test'}) =>
      Track.fromJson({'id': id, 'title': id}, providerId: providerId);
  Future<List<String>> ids(String playlist) async =>
      (await library.playlistTracks(playlist))
          .map((t) => t.id.toString())
          .toList();

  test(
    'favorite custom export shares UI keys and ignores inactive saved order',
    () async {
      await library.toggleFavorite(song('first'));
      await library.toggleFavorite(song('second'));
      final prefs = await SharedPreferences.getInstance();
      final key = collectionSortKey(
        local: true,
        ownerId: 'baka',
        kind: SearchKind.sheet,
        id: LibraryService.favoritePlaylistId,
      );
      expect(key, 'collection.sort.v2.["local","baka","sheet","favorite"]');
      await prefs.setStringList('$key.custom', [
        jsonEncode(['test', 'music', 'first']),
      ]);
      await prefs.setString(key, 'default');
      Future<List<Object?>> exportedIds() async =>
          (parseBackupPayload(await library.exportBackup())
                      .musicSheets
                      .single['musicList']
                  as List)
              .map((t) => t['id'])
              .toList();
      expect(await exportedIds(), ['second', 'first']);
      await prefs.setString(key, 'custom');
      expect(await exportedIds(), ['first', 'second']);
      final backup = await library.exportBackup();
      for (final track in await library.favorites()) {
        await library.removeFavorite(track);
      }
      await prefs.clear();
      await library.importBackup(backup);
      expect((await library.favorites()).map((t) => t.id), ['first', 'second']);
      for (final track in await library.favorites()) {
        await library.removeFavorite(track);
      }
    },
  );

  test(
    'restore appends sheets in source order and round trips custom tracks',
    () async {
      final old = await library.createPlaylist('old');
      final recent = await library.createPlaylist('recent');
      final payload = createBackupPayload([
        for (final title in ['source-first', 'source-second'])
          {
            'id': title,
            'ownerId': 'baka',
            'title': title,
            'sortType': 'None',
            'musicList': [
              for (final id in ['new', 'old', 'middle', 'new'])
                {'id': id, 'providerId': 'test', 'kind': 'music'},
              {'id': 'new', 'providerId': 'other', 'kind': 'music'},
            ],
          },
      ]);
      await library.importBackup(payload);
      final playlists = await library.playlists();
      expect(playlists.map((p) => p.title), [
        'recent',
        'old',
        'source-first',
        'source-second',
      ]);
      expect(playlists.take(2).map((p) => p.id), [recent, old]);
      final target = playlists[2];
      expect(await ids(target.id), ['new', 'old', 'middle', 'new']);
      final preferences = await SharedPreferences.getInstance();
      final key = collectionSortKey(
        local: true,
        ownerId: target.ownerId,
        kind: SearchKind.sheet,
        id: target.id,
      );
      await preferences.setString(key, 'custom');
      await preferences.setStringList('$key.custom', [
        for (final id in ['middle', 'missing', 'old', 'new'])
          jsonEncode(['test', 'music', id]),
      ]);
      // A desktop sort flag retained on import must not re-sort the exported array.
      final db = await LibraryDb.open();
      await db.database.update(
        'playlists',
        {
          'metadata_json': jsonEncode({'sortType': 'time-rev'}),
        },
        where: 'id = ?',
        whereArgs: [target.id],
      );
      final backup = await library.exportBackup();
      final sheet = parseBackupPayload(backup).musicSheets[2];
      expect(sheet['sortType'], 'None');
      expect((sheet['musicList'] as List).map((t) => t['id']), [
        'middle',
        'old',
        'new',
        'new',
      ]);
      expect((sheet['musicList'] as List).last['providerId'], 'other');
      for (final p in playlists) {
        await library.deletePlaylist(p.id);
      }
      await library.importBackup(backup);
      final restored = await library.playlists();
      expect(restored.map((p) => p.title), [
        'recent',
        'old',
        'source-first',
        'source-second',
      ]);
      expect(await ids(restored[2].id), ['middle', 'old', 'new', 'new']);
      expect(
        parseBackupPayload(await library.exportBackup())
            .musicSheets[2]['musicList'],
        sheet['musicList'],
      );
      for (final p in restored) {
        await library.deletePlaylist(p.id);
      }
    },
  );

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
      await library.addToPlaylist(id, song('a', providerId: 'other')),
      isTrue,
    );
    final tracks = await library.playlistTracks(id);
    expect(tracks.first.providerId, 'other');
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
        'ownerId': 'baka',
        'musicList': [
          for (final id in ['first', 'existing', 'second', 'first'])
            {'id': id, 'providerId': 'test', 'kind': 'music'},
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
