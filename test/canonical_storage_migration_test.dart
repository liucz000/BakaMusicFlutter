import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('schema6 upgrade is atomic and preserves every durable listening surface', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'canonical-library-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    const provider = 'test.previous';
    final opaque = {
      'providerId': 'do-not-move',
      'platform': 'opaque',
      'id': '1',
    };
    final old = await openDatabase(
      'baka_library.db',
      version: 6,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE playlists(rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,id TEXT UNIQUE,platform TEXT,title TEXT,created_at INTEGER,sort INTEGER,metadata_json TEXT)',
        );
        await db.execute(
          'CREATE TABLE playlist_tracks(rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,playlist_id TEXT,position INTEGER,platform TEXT,track_key TEXT,track_json TEXT,manual INTEGER,source_keys TEXT,UNIQUE(playlist_id,platform,track_key))',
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
        await db.insert('playlists', {
          'rowid_index': 8,
          'id': 'saved',
          'platform': 'baka',
          'title': 'Saved',
          'created_at': 11,
          'sort': -4,
          'metadata_json': jsonEncode({
            'id': 'remote',
            'platform': provider,
            'nested': opaque,
            'importSources': [
              {
                'platform': provider,
                'pluginHash': provider,
                'input': 'link',
                'nested': opaque,
              },
            ],
          }),
        });
        await db.execute(
          "ALTER TABLE favorites ADD COLUMN source_label TEXT DEFAULT 'platform'",
        );
        await db.execute(
          'CREATE INDEX idx_favorite_provider_time ON favorites("platform",added_at)',
        );
        await db.update(
          'sqlite_sequence',
          {'seq': 80},
          where: 'name = ?',
          whereArgs: ['playlists'],
        );
        for (final table in [
          'favorites',
          'history',
          'listening_stats',
          'playlist_tracks',
        ]) {
          for (final id in [42, '42']) {
            await db.insert(table, {
              'platform': provider,
              'track_key': jsonEncode(['music', id]),
              'track_json': jsonEncode({
                'platform': provider,
                'id': id,
                'nested': opaque,
              }),
              if (table == 'favorites') 'added_at': id is int ? 100 : 101,
              if (table == 'history') 'played_at': id is int ? 200 : 201,
              if (table == 'listening_stats') ...{
                'play_count': id is int ? 3 : 4,
                'listened_ms': id is int ? 3000 : 4000,
                'last_played_at': id is int ? 200 : 201,
              },
              if (table == 'playlist_tracks') ...{
                'playlist_id': 'saved',
                'position': id is int ? -20 : 9,
                'manual': id is int ? 0 : 1,
                'source_keys': id is int
                    ? jsonEncode([
                        jsonEncode([provider, 'link']),
                      ])
                    : '[]',
              },
            });
          }
        }
        await db.insert('favorites', {
          'platform': '__local_library__',
          'track_key': '["music","local-track"]',
          'track_json': '{"assetId":"original-asset"}',
          'added_at': 99,
        });
        await db.insert('history', {
          'platform': provider,
          'track_key': '["music","conflict"]',
          'track_json': jsonEncode({
            'providerId': 'other.owner',
            'platform': provider,
            'id': 'conflict',
          }),
          'played_at': 202,
        });
        await db.insert('history', {
          'platform': provider,
          'track_key': 'damaged',
          'track_json': '{broken',
          'played_at': 203,
        });
        await db.insert('history', {
          'platform': provider,
          'track_key': '["music","array"]',
          'track_json': '[1,{"platform":"opaque"}]',
          'played_at': 204,
        });
        await db.insert('history', {
          'platform': provider,
          'track_key': '["music",999]',
          'track_json': jsonEncode({'platform': provider, 'id': '999'}),
          'played_at': 205,
        });
        await db.insert('history', {
          'platform': null,
          'track_key': '["music","missing-owner"]',
          'track_json': '{"id":"missing-owner"}',
          'played_at': 206,
        });
        await db.insert('history', {
          'platform': provider,
          'track_key': '["music","missing-snapshot"]',
          'track_json': null,
          'played_at': 207,
        });
        await db.execute(
          "CREATE TRIGGER interrupt_upgrade BEFORE UPDATE OF track_json ON favorites BEGIN SELECT RAISE(ABORT,'fixture interruption'); END",
        );
        await db.update(
          'sqlite_sequence',
          {'seq': 90},
          where: 'name = ?',
          whereArgs: ['playlist_tracks'],
        );
      },
    );
    await old.close();
    await expectLater(LibraryDb.open(), throwsA(isA<DatabaseException>()));
    final retry = await openDatabase('baka_library.db');
    expect(await retry.getVersion(), 6);
    expect(
      (await retry.rawQuery('PRAGMA table_info(history)'))
          .map((r) => r['name']),
      contains('platform'),
    );
    expect(await retry.query('history'), hasLength(8));
    expect(
      await retry.rawQuery(
        "SELECT name FROM sqlite_master WHERE name='canonical_storage_migration_backup'",
      ),
      isEmpty,
    );
    await retry.execute('DROP TRIGGER interrupt_upgrade');
    await retry.close();

    final db = (await LibraryDb.open()).database;
    addTearDown(() async {
      await db.close();
      await directory.delete(recursive: true);
    });
    expect(await db.getVersion(), 7);
    for (final table in [
      'favorites',
      'history',
      'listening_stats',
      'playlist_tracks',
    ]) {
      final columns = (await db.rawQuery('PRAGMA table_info($table)'))
          .map((r) => r['name']);
      expect(columns, contains('provider_id'));
      expect(columns, isNot(contains('platform')));
      final rows = await db.query(
        table,
        where: 'provider_id = ?',
        whereArgs: [provider],
      );
      expect(rows, hasLength(2));
      expect(
        rows.map((r) => jsonDecode(r['track_json'] as String)['id']).toSet(),
        {42, '42'},
      );
      for (final row in rows) {
        final track = jsonDecode(row['track_json'] as String) as Map;
        expect(track['providerId'], provider);
        expect(track['kind'], 'music');
        expect(track.containsKey('platform'), false);
        expect(track['nested'], opaque);
      }
    }
    final local = (await db.query(
      'favorites',
      where: 'provider_id = ?',
      whereArgs: ['__local_library__'],
    )).single;
    expect(jsonDecode(local['track_json'] as String)['id'], 'local-track');
    expect(
      (await db.query(
        'history',
        orderBy: 'played_at',
      )).map((r) => r['played_at']),
      [200, 201],
    );
    final stats = await db.query('listening_stats', orderBy: 'last_played_at');
    expect(stats.map((r) => r['play_count']), [3, 4]);
    expect(stats.map((r) => r['listened_ms']), [3000, 4000]);
    final members = await db.query('playlist_tracks', orderBy: 'position');
    expect(members.map((r) => r['position']), [-20, 9]);
    expect(members.map((r) => r['manual']), [0, 1]);
    expect(jsonDecode(members.first['source_keys'] as String), [
      jsonEncode([provider, 'link']),
    ]);
    final playlist = (await db.query('playlists')).single;
    expect(playlist['owner_id'], 'baka');
    expect(playlist['rowid_index'], 8);
    expect(playlist['sort'], -4);
    expect(playlist['created_at'], 11);
    final metadata = jsonDecode(playlist['metadata_json'] as String) as Map;
    expect(metadata['ownerId'], provider);
    expect(metadata.containsKey('platform'), false);
    expect(metadata['nested'], opaque);
    expect(metadata['importSources'], [
      {'providerId': provider, 'input': 'link', 'nested': opaque},
    ]);
    expect(
      (await db.query('favorites')).map((row) => row['source_label']).toSet(),
      {'platform'},
    );
    expect(
      (await db.rawQuery('PRAGMA index_info(idx_favorite_provider_time)'))
          .map((row) => row['name']),
      ['provider_id', 'added_at'],
    );
    expect(
      await db.insert('playlists', {
        'id': 'new',
        'owner_id': 'baka',
        'title': 'New',
        'created_at': 12,
      }),
      81,
    );
    expect(
      await db.insert('playlist_tracks', {
        'playlist_id': 'new',
        'position': 0,
        'provider_id': provider,
        'track_key': '["music","new"]',
        'track_json':
            '{"providerId":"test.previous","kind":"music","id":"new"}',
      }),
      91,
    );
    expect(await db.rawQuery('PRAGMA integrity_check'), [
      {'integrity_check': 'ok'},
    ]);
    final recovery = await db.query('canonical_storage_migration_backup');
    expect(recovery, hasLength(16));
    final quarantined = recovery.where((row) => row['error'] != null);
    expect(quarantined, hasLength(6));
    expect(
      quarantined
          .map((r) => jsonDecode(r['original_json'] as String)['played_at'])
          .toSet(),
      {202, 203, 204, 205, 206, 207},
    );
  });
}
