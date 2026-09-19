import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'v4 migration preserves identity/order and marks unknown provenance manual',
    () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp(
        'baka-sync-migration-',
      );
      await databaseFactory.setDatabasesPath(directory.path);
      final old = await openDatabase(
        'baka_library.db',
        version: 4,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE playlists(id TEXT PRIMARY KEY, title TEXT)',
          );
          await db.execute(
            'CREATE TABLE playlist_tracks(rowid_index INTEGER PRIMARY KEY, playlist_id TEXT, platform TEXT, track_key TEXT, track_json TEXT, position INTEGER, UNIQUE(playlist_id,platform,track_key))',
          );
          await db.insert('playlists', {'id': 'old', 'title': 'Legacy'});
          await db.insert('playlist_tracks', {
            'rowid_index': 9,
            'playlist_id': 'old',
            'platform': 'p',
            'track_key': '42',
            'track_json': '{"id":42}',
            'position': -20,
          });
        },
      );
      await old.close();
      final migrated = (await LibraryDb.open()).database;
      final row = (await migrated.query('playlist_tracks')).single;
      expect(row['rowid_index'], 9);
      expect(row['position'], -20);
      expect(row['track_json'], '{"id":42}');
      expect(row['manual'], 1);
      expect(row['source_keys'], '[]');
      expect(await migrated.getVersion(), 5);
      await migrated.close();
      await directory.delete(recursive: true);
    },
  );
}
