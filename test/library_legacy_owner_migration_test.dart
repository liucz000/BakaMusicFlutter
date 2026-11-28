import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:baka_music/data/db/library_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('schema5 mixed owner columns and null records preserve recovery and retry', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('legacy-owners-');
    await databaseFactory.setDatabasesPath(directory.path);
    const provider = 'test.previous';
    final original = <String, List<Map<String, Object?>>>{};
    String owner(String table) => switch (table) {
      'history' || 'playlist_tracks' => 'provider_id',
      'playlists' => 'owner_id',
      _ => 'platform',
    };
    final old = await openDatabase(
      'baka_library.db',
      version: 5,
      onCreate: (db, _) async {
        await db.execute(
          'CREATE TABLE playlists(rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,id TEXT UNIQUE,owner_id TEXT,title TEXT,created_at INTEGER,sort INTEGER,metadata_json TEXT)',
        );
        await db.execute(
          'CREATE TABLE playlist_tracks(rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,playlist_id TEXT,position INTEGER,provider_id TEXT,track_key TEXT,track_json TEXT,manual INTEGER,source_keys TEXT,UNIQUE(playlist_id,provider_id,track_key))',
        );
        await db.insert('playlists', {
          'id': 'saved',
          'owner_id': 'baka',
          'title': 'Keep collection',
          'created_at': 12,
          'sort': -2,
          'metadata_json': jsonEncode({
            'platform': provider,
            'id': 'remote',
            'nested': {'platform': 'opaque'},
          }),
        });
        for (final table in ['favorites', 'history', 'listening_stats']) {
          final fields = switch (table) {
            'favorites' => 'added_at INTEGER',
            'history' => 'played_at INTEGER',
            _ =>
              'play_count INTEGER,listened_ms INTEGER,last_played_at INTEGER',
          };
          await db.execute(
            'CREATE TABLE $table(${owner(table)} TEXT,track_key TEXT,track_json TEXT,$fields,PRIMARY KEY(${owner(table)},track_key))',
          );
        }
        await db.insert('listening_stats', {
          'platform': provider,
          'track_key': 'binary-json',
          'track_json': Uint8List.fromList(utf8.encode('{"id":99}')),
          'play_count': 1,
          'listened_ms': 100,
          'last_played_at': 301,
        });
        for (final table in [
          'favorites',
          'history',
          'listening_stats',
          'playlist_tracks',
        ]) {
          for (final id in [42, '42']) {
            await db.insert(table, {
              owner(table): provider,
              'track_key': id is int ? 'old-number' : 'old-string',
              'track_json': jsonEncode({
                'platform': provider,
                'id': id,
                'nested': {'platform': 'opaque'},
              }),
              if (table == 'favorites') 'added_at': 100,
              if (table == 'history') 'played_at': 200,
              if (table == 'listening_stats') ...{
                'play_count': 3,
                'listened_ms': 9000,
                'last_played_at': 300,
              },
              if (table == 'playlist_tracks') ...{
                'playlist_id': 'saved',
                'position': id is int ? -4 : 8,
                'manual': 0,
                'source_keys': '["original"]',
              },
            });
          }
        }
        // A valid-looking snapshot must not invent missing SQL ownership.
        await db.insert('favorites', {
          'platform': null,
          'track_key': 'unknown-owner',
          'track_json': '{"platform":"test.previous","id":"unknown-owner"}',
          'added_at': 101,
        });
        await db.insert('history', {
          'provider_id': null,
          'track_key': 'unknown-owner',
          'track_json': '{"id":"unknown-owner"}',
          'played_at': 201,
        });
        await db.insert('playlist_tracks', {
          'provider_id': provider,
          'playlist_id': 'saved',
          'track_key': 'null-json',
          'track_json': null,
          'position': 10,
          'manual': 1,
          'source_keys': '["keep-source"]',
        });
        for (final table in [
          'favorites',
          'history',
          'listening_stats',
          'playlist_tracks',
          'playlists',
        ]) {
          original[table] = await db.rawQuery(
            'SELECT rowid AS migration_rowid, * FROM $table',
          );
        }
        await db.execute(
          "CREATE TRIGGER interrupt_upgrade BEFORE UPDATE OF track_json ON history BEGIN SELECT RAISE(ABORT,'fixture interruption'); END",
        );
      },
    );
    await old.execute('ALTER TABLE favorites ADD COLUMN provider_id TEXT');
    await old.close();
    await expectLater(
      LibraryDb.open(),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'schema diagnosis',
          'library_migration_owner_schema_invalid:favorites',
        ),
      ),
    );
    final ambiguous = await openDatabase('baka_library.db');
    expect(await ambiguous.getVersion(), 5);
    expect(await ambiguous.query('favorites'), hasLength(3));
    expect(
      await ambiguous.rawQuery(
        "SELECT name FROM sqlite_master WHERE name='canonical_storage_migration_backup'",
      ),
      isEmpty,
    );
    await ambiguous.execute('ALTER TABLE favorites DROP COLUMN provider_id');
    await ambiguous.execute(
      'ALTER TABLE history RENAME COLUMN provider_id TO unknown_owner',
    );
    await ambiguous.close();
    await expectLater(
      LibraryDb.open(),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'schema diagnosis',
          'library_migration_owner_schema_invalid:history',
        ),
      ),
    );
    final missing = await openDatabase('baka_library.db');
    expect(await missing.getVersion(), 5);
    expect(await missing.query('favorites'), hasLength(3));
    await missing.execute(
      'ALTER TABLE history RENAME COLUMN unknown_owner TO provider_id',
    );
    await missing.close();
    await expectLater(LibraryDb.open(), throwsA(isA<DatabaseException>()));
    final retry = await openDatabase('baka_library.db');
    expect(await retry.getVersion(), 5);
    for (final table in original.keys) {
      expect(
        await retry.rawQuery('SELECT rowid AS migration_rowid, * FROM $table'),
        original[table],
      );
    }
    expect(
      await retry.rawQuery(
        "SELECT name FROM sqlite_master WHERE name='canonical_storage_migration_backup'",
      ),
      isEmpty,
    );
    await retry.execute('DROP TRIGGER interrupt_upgrade');
    await retry.close();
    final migrated = (await LibraryDb.open()).database;
    addTearDown(() async {
      await migrated.close();
      await directory.delete(recursive: true);
    });
    expect(await migrated.getVersion(), 7);
    for (final table in [
      'favorites',
      'history',
      'listening_stats',
      'playlist_tracks',
    ]) {
      final rows = await migrated.query(table);
      expect(rows, hasLength(2));
      expect(rows.map((row) => row['provider_id']).toSet(), {provider});
      expect(rows.map((row) => row['track_key']).toSet(), {
        '["music",42]',
        '["music","42"]',
      });
      for (final row in rows) {
        final entity = jsonDecode(row['track_json'] as String) as Map;
        expect(entity['providerId'], provider);
        expect(entity['nested'], {'platform': 'opaque'});
      }
    }
    final playlist = (await migrated.query('playlists')).single;
    expect(playlist['owner_id'], 'baka');
    expect(playlist['sort'], -2);
    expect(
      jsonDecode(playlist['metadata_json'] as String)['ownerId'],
      provider,
    );
    final backups = await migrated.query('canonical_storage_migration_backup');
    expect(
      backups,
      hasLength(original.values.fold<int>(0, (sum, rows) => sum + rows.length)),
    );
    for (final table in original.keys) {
      for (final row in original[table]!) {
        expect(
          backups
              .where(
                (backup) =>
                    backup['table_name'] == table &&
                    backup['original_rowid'] == row['migration_rowid'],
              )
              .map((backup) => jsonDecode(backup['original_json'] as String)),
          contains(equals(row)),
        );
      }
    }
    expect(backups.where((row) => row['error'] != null), hasLength(4));
    expect(await migrated.rawQuery('PRAGMA integrity_check'), [
      {'integrity_check': 'ok'},
    ]);
  });
}
