import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('v4 migration preserves identity/order and marks unknown provenance manual', () async {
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
        for (final table in ['favorites', 'history', 'listening_stats']) {
          await db.execute(
            'CREATE TABLE $table(platform TEXT,track_key TEXT,track_json TEXT,PRIMARY KEY(platform,track_key))',
          );
        }
        await db.insert('playlists', {'id': 'old', 'title': 'Legacy'});
        await db.insert('playlist_tracks', {
          'rowid_index': 9,
          'playlist_id': 'old',
          'platform': 'p',
          'track_key': '42',
          'track_json': '{"id":42}',
          'position': -20,
        });
        await db.insert('favorites', {
          'platform': 'unknown',
          'track_key': 'damaged',
          'track_json': '{',
        });
        await db.insert('history', {
          'platform': 'p',
          'track_key': 'number',
          'track_json': '{"id":7}',
        });
        await db.insert('history', {
          'platform': 'p',
          'track_key': 'string',
          'track_json': '{"id":"7"}',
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
    expect(await migrated.getVersion(), 6);
    expect(row['track_key'], '["music",42]');
    final damaged = (await migrated.query('favorites')).single;
    expect(damaged['track_json'], '{');
    expect(damaged['track_key'], startsWith('["unavailable",'));
    expect(
      (await migrated.query('history')).map((row) => row['track_key']).toSet(),
      {'["music",7]', '["music","7"]'},
    );
    await migrated.close();
    await directory.delete(recursive: true);
  });
}
