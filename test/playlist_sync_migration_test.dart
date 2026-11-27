import 'dart:io';
import 'dart:convert';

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
          "CREATE TABLE playlists(id TEXT PRIMARY KEY, title TEXT, platform TEXT DEFAULT 'baka', metadata_json TEXT)",
        );
        await db.execute(
          'CREATE TABLE playlist_tracks(rowid_index INTEGER PRIMARY KEY, playlist_id TEXT, platform TEXT, track_key TEXT, track_json TEXT, position INTEGER, UNIQUE(playlist_id,platform,track_key))',
        );
        for (final table in ['favorites', 'history', 'listening_stats']) {
          final fields = switch (table) {
            'favorites' => 'added_at INTEGER',
            'history' => 'played_at INTEGER',
            _ =>
              'play_count INTEGER,listened_ms INTEGER,last_played_at INTEGER',
          };
          await db.execute(
            'CREATE TABLE $table(platform TEXT,track_key TEXT,track_json TEXT,$fields,PRIMARY KEY(platform,track_key))',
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
        await db.insert('playlist_tracks', {
          'rowid_index': 10,
          'playlist_id': 'old',
          'platform': 'p',
          'track_key': '42.0',
          'track_json': '{"id":42.0}',
          'position': -10,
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
          'played_at': 10,
        });
        await db.insert('history', {
          'platform': 'p',
          'track_key': 'string',
          'track_json': '{"id":"7"}',
          'played_at': 20,
        });
        await db.insert('history', {
          'platform': 'p',
          'track_key': 'exponent',
          'track_json': '{"id":7e0,"extra":"latest"}',
          'played_at': 30,
        });
        for (final count in [2, 3]) {
          await db.insert('listening_stats', {
            'platform': 'p',
            'track_key': 'number-$count',
            'track_json': '{"id":7}',
            'play_count': count,
            'listened_ms': count * 1000,
            'last_played_at': count * 10,
          });
        }
      },
    );
    await old.close();
    final migrated = (await LibraryDb.open()).database;
    final row = (await migrated.query('playlist_tracks')).single;
    expect(row['rowid_index'], 9);
    expect(row['position'], -20);
    expect(jsonDecode(row['track_json'] as String), {
      'id': 42,
      'kind': 'music',
      'providerId': 'p',
    });
    expect(row['manual'], 1);
    expect(row['source_keys'], '[]');
    expect(await migrated.getVersion(), 7);
    expect(row['track_key'], '["music",42]');
    expect(await migrated.query('favorites'), isEmpty);
    final damaged = (await migrated.query(
      'canonical_storage_migration_backup',
      where: 'table_name = ?',
      whereArgs: ['favorites'],
    )).single;
    expect(damaged['error'], isNotNull);
    expect(damaged['original_json'], contains('damaged'));
    expect(
      (await migrated.query('history')).map((row) => row['track_key']).toSet(),
      {'["music",7]', '["music","7"]'},
    );
    final history = (await migrated.query(
      'history',
      where: 'track_key = ?',
      whereArgs: ['["music",7]'],
    )).single;
    expect(history['played_at'], 30);
    expect(jsonDecode(history['track_json'] as String)['extra'], 'latest');
    final stats = (await migrated.query('listening_stats')).single;
    expect(stats['play_count'], 5);
    expect(stats['listened_ms'], 5000);
    expect(stats['last_played_at'], 30);
    expect(
      await migrated.query(
        'canonical_storage_migration_backup',
        where: 'error = ?',
        whereArgs: ['entity_snapshot_coalesced_duplicate'],
      ),
      hasLength(3),
    );
    await migrated.close();
    await directory.delete(recursive: true);
  });
}
