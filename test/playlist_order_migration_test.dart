import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('v3 upgrade assigns stable ranks preserving existing newest-first order', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-rank-upgrade-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    final old = await openDatabase(
      'baka_library.db',
      version: 3,
      onCreate: (db, _) async {
        await db.execute('''CREATE TABLE playlists (
        rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,
        id TEXT NOT NULL UNIQUE, platform TEXT NOT NULL DEFAULT 'baka', created_at INTEGER NOT NULL,
        sort INTEGER NOT NULL DEFAULT 0, metadata_json TEXT)''');
        await db.execute('''CREATE TABLE playlist_tracks (
        rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,
        playlist_id TEXT NOT NULL, position INTEGER NOT NULL,
        platform TEXT NOT NULL, track_key TEXT NOT NULL, track_json TEXT NOT NULL,
        UNIQUE(playlist_id, platform, track_key))''');
        for (final table in ['favorites', 'history', 'listening_stats']) {
          await db.execute(
            'CREATE TABLE $table(platform TEXT,track_key TEXT,track_json TEXT,PRIMARY KEY(platform,track_key))',
          );
        }
        for (final entry in [('old', 1), ('new', 2), ('tie', 2)]) {
          await db.insert('playlists', {
            'id': entry.$1,
            'created_at': entry.$2,
          });
        }
      },
    );
    await old.close();
    final upgraded = await LibraryDb.open();
    try {
      expect(await upgraded.database.getVersion(), 7);
      final rows = await upgraded.database.query('playlists', orderBy: 'sort');
      expect(rows.map((r) => r['id']), ['tie', 'new', 'old']);
      expect(rows.map((r) => r['sort']), [0, 1, 2]);
    } finally {
      await upgraded.database.close();
      await directory.delete(recursive: true);
    }
  });
}
