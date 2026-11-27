import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'cover pagination preserves ties and uses the existing range index',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp(
        'baka-artwork-pages-',
      );
      await databaseFactory.setDatabasesPath(directory.path);
      final library = await LibraryService.open();
      final database = (await LibraryDb.open()).database;
      addTearDown(() async {
        await database.close();
        await directory.delete(recursive: true);
      });
      final playlist = await library.createPlaylist('Artwork pagination');
      final batch = database.batch();
      for (var index = 0; index < 130; index++) {
        batch.insert('playlist_tracks', {
          'playlist_id': playlist,
          'position': index ~/ 40 - 2,
          'provider_id': 'test',
          'track_key': '$index',
          'track_json': index == 129
              ? jsonEncode({'id': index, 'artwork': '  file:///last.png  '})
              : index % 3 == 0
              ? '{broken'
              : jsonEncode({
                  'id': index,
                  'artwork': index % 3 == 1 ? 123 : '  ',
                }),
        });
      }
      await batch.commit(noResult: true);
      expect((await library.playlists()).single.artwork, 'file:///last.png');
      final plan = await database.rawQuery(
        'EXPLAIN QUERY PLAN SELECT track_json, position, rowid_index FROM playlist_tracks WHERE playlist_id = ? AND position >= ? AND (position > ? OR rowid_index > ?) ORDER BY position, rowid_index LIMIT 32',
        [playlist, -1, -1, 64],
      );
      final details = plan.map((row) => row['detail'].toString()).join('\n');
      expect(details, contains('idx_pl_tracks'));
      expect(details, contains('position>?'));
      expect(details, isNot(contains('TEMP B-TREE')));
      await database.update(
        'playlist_tracks',
        {'track_json': '{}'},
        where: 'playlist_id = ?',
        whereArgs: [playlist],
      );
      expect((await library.playlists()).single.artwork, isNull);
      await database.update(
        'playlist_tracks',
        {'track_json': '{"artwork":"file:///tie.png"}'},
        where: 'playlist_id = ? AND track_key = ?',
        whereArgs: [playlist, '32'],
      );
      expect((await library.playlists()).single.artwork, 'file:///tie.png');
    },
  );
}
