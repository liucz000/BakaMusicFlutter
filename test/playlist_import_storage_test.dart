import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('library queries do not require SQLite JSON1', () {
    final source = File('lib/services/library_service.dart').readAsStringSync();
    expect(source, isNot(matches(r'\bjson_(extract|type)\s*\(')));
  });
  test(
    'imports atomically, merges duplicates, and preserves metadata in backups',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp('baka-import-');
      await databaseFactory.setDatabasesPath(directory.path);
      final library = await LibraryService.open();
      final db = await LibraryDb.open();
      addTearDown(() async {
        await db.database.close();
        await directory.delete(recursive: true);
      });
      Map<String, dynamic> sheet(List<int> ids) => {
        'id': 7,
        'ownerId': 'provider',
        'title': 'Imported',
        'artwork': 'https://example.test/cover',
        'description': 'Description',
        'musicList': [
          for (final id in ids)
            {
              'id': id,
              'title': 'Song $id',
              'token': 'private',
              'providerId': 'provider',
              'kind': 'music',
            },
        ],
      };
      final id = await library.saveImportedPlaylist(sheet([42, 43]));
      expect(await library.saveImportedPlaylist(sheet([42, 44])), id);
      final playlists = await library.playlists();
      expect(playlists, hasLength(1));
      expect(playlists.single.trackCount, 3);
      expect(playlists.single.metadata['description'], 'Description');
      final tracks = await library.playlistTracks(id);
      expect(tracks.map((t) => t.id), [44, 42, 43]);
      expect(tracks.first.raw['token'], 'private');
      final backup = await library.exportBackup();
      await library.deletePlaylist(id);
      await library.importBackup(backup);
      final restored = (await library.playlists()).single;
      expect(restored.metadata['artwork'], 'https://example.test/cover');
      expect((await library.playlistTracks(restored.id)).map((t) => t.id), [
        44,
        42,
        43,
      ]);
      await expectLater(
        library.saveImportedPlaylist(sheet([])),
        throwsFormatException,
      );
      expect(await library.playlists(), hasLength(1));
      final localId = await library.createPlaylist('Local covers');
      Future<PlaylistSummary> local() async =>
          (await library.playlists()).firstWhere((p) => p.id == localId);
      expect((await local()).artwork, isNull);
      final blank = Track.fromJson({
        'id': 'blank',
        'artwork': '  ',
      }, providerId: 'test');
      final cover = Track.fromJson({
        'id': 'cover',
        'artwork': 'https://example.test/song',
      }, providerId: 'test');
      await library.addToPlaylist(localId, blank);
      await library.addToPlaylist(localId, cover);
      expect((await local()).artwork, 'https://example.test/song');
      expect(restored.artwork, 'https://example.test/cover');
      await library.removeFromPlaylist(localId, cover);
      expect((await local()).artwork, isNull);
      for (var index = 0; index < 33; index++) {
        await db.database.insert('playlist_tracks', {
          'playlist_id': localId,
          'position': index + 1,
          'provider_id': 'test',
          'track_key': 'invalid-$index',
          'track_json': index == 0 ? '{broken' : '{"artwork":123}',
        });
      }
      await library.addToPlaylist(
        localId,
        Track.fromJson({
          'id': 'late-cover',
          'artwork': '  https://example.test/late  ',
        }, providerId: 'test'),
      );
      await db.database.update(
        'playlist_tracks',
        {'position': 100},
        where: 'playlist_id = ? AND track_key = ?',
        whereArgs: [localId, '["music","late-cover"]'],
      );
      expect((await local()).artwork, 'https://example.test/late');
      expect((await local()).trackCount, 35);
      await library.deletePlaylist(localId);
      await db.database.execute('''
      CREATE TRIGGER fail_import BEFORE INSERT ON playlist_tracks
      WHEN NEW.track_key = '["music",99]'
      BEGIN SELECT RAISE(ABORT, 'disk write failure'); END
    ''');
      await expectLater(
        library.saveImportedPlaylist({
          ...sheet([98, 99]),
          'id': 999,
        }),
        throwsA(isA<DatabaseException>()),
      );
      expect(await library.playlists(), hasLength(1));
      expect(
        await db.database.query(
          'playlist_tracks',
          where: 'track_key = ?',
          whereArgs: ['98'],
        ),
        isEmpty,
      );
    },
  );
}
