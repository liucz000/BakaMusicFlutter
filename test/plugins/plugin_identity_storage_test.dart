import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/plugins/plugin_contract.dart';
import 'package:baka_music/plugins/plugin_identity_migration.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('typed records migrate transactionally, with backups and retryable collisions', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-v2-identities-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    final library = await LibraryService.open();
    final db = (await LibraryDb.open()).database;
    addTearDown(() async {
      await db.close();
      await directory.delete(recursive: true);
    });
    final provider = PluginManifest.fromJson({
      'apiVersion': 2,
      'kind': 'provider',
      'id': 'cc.baka.qq',
      'sourceId': 'qq.v1',
      'name': 'Renamed',
      'author': 'Original',
      'version': '2.0.0',
      'capabilities': ['search'],
    });
    final playlist = await library.createPlaylist('Preserved');
    final numeric = Track(providerId: 'QQ音乐', id: 42, title: 'Number');
    final string = Track(providerId: 'QQ音乐', id: '42', title: 'String');
    await library.addToPlaylist(playlist, numeric);
    await library.addToPlaylist(playlist, string);
    expect(
      (await library.playlistTracks(playlist)).map((t) => t.id),
      containsAll([42, '42']),
    );
    final originalQueue = jsonEncode({
      'queue': [
        {'providerId': 'QQ音乐', 'kind': 'music', 'id': 42, 'title': 'QQ音乐'},
        {'providerId': 'unknown', 'kind': 'music', 'id': '42'},
      ],
    });
    SharedPreferences.setMockInitialValues({
      'plugins.sources.v1': jsonEncode([
        {
          'platform': 'old-install',
          'metadata': {'platform': 'QQ音乐'},
        },
      ]),
      'player.state.v1': originalQueue,
    });
    await PluginIdentityMigration.run([provider]);
    final restored = await library.playlistTracks(playlist);
    expect(restored.map((t) => t.providerId).toSet(), {provider.id});
    expect(restored.map((t) => t.id).toSet(), {42, '42'});
    expect((await db.query('plugin_identity_migration_backup')), hasLength(2));
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('plugins.identityMigration.original.player.state.v1'),
      originalQueue,
    );
    final queue = jsonDecode(prefs.getString('player.state.v1')!) as Map;
    expect(queue['queue'][0]['providerId'], provider.id);
    expect(queue['queue'][0]['title'], 'QQ音乐');
    expect(queue['queue'][1]['providerId'], 'unknown');
    await PluginIdentityMigration.run([provider]);
    expect((await db.query('plugin_identity_migration_backup')), hasLength(2));

    final integral = Track(providerId: provider.id, id: 7.0, title: 'Integral');
    final integer = Track(providerId: provider.id, id: 7, title: 'Integer');
    await library.toggleFavorite(integral);
    expect(await library.isFavorite(integer), isTrue);
    expect(
      await library.isFavorite(
        Track(providerId: provider.id, id: '7', title: 'String'),
      ),
      isFalse,
    );

    // Two old owners targeting the same exact new owner must not be merged.
    await library.addToPlaylist(
      playlist,
      Track(providerId: 'old-A', id: 'collision', title: 'A'),
    );
    await library.addToPlaylist(
      playlist,
      Track(providerId: 'old-B', id: 'collision', title: 'B'),
    );
    await prefs.setString(
      'plugins.sources.v1',
      jsonEncode([
        for (final owner in ['old-A', 'old-B'])
          {
            'platform': owner,
            'metadata': {
              'manifest': {'id': provider.id},
            },
          },
      ]),
    );
    await PluginIdentityMigration.run([provider]);
    final collided = (await library.playlistTracks(playlist))
        .where((t) => t.id == 'collision')
        .toList();
    expect(collided.map((t) => t.providerId).toSet(), {'old-A', 'old-B'});
    expect(
      jsonDecode(prefs.getString('plugins.identityMigration.v2')!)['old-A'],
      isNull,
    );
    expect((await db.query('plugin_identity_migration_backup')), hasLength(2));
    // A known old owner and its stable target represent the same typed entity.
    // Exercise every uniqueness constraint and keep string IDs separate.
    Future<void> stat(String owner, Object id, int count, int time) async {
      await db.insert('listening_stats', {
        'provider_id': owner,
        'track_key': jsonEncode(['music', id]),
        'track_json': jsonEncode({
          'providerId': owner,
          'kind': 'music',
          'id': id,
        }),
        'play_count': count,
        'listened_ms': count * 1000,
        'last_played_at': time,
      });
    }

    await stat('legacy-qq', 99, 2, 100);
    await stat(provider.id, 99, 3, 200);
    await stat('legacy-qq', '99', 4, 300);
    for (final owner in ['legacy-qq', provider.id]) {
      final old = owner == 'legacy-qq';
      for (final table in ['favorites', 'history']) {
        await db.insert(table, {
          'provider_id': owner,
          'track_key': jsonEncode(['music', 99]),
          'track_json': jsonEncode({
            'providerId': owner,
            'kind': 'music',
            'id': 99,
          }),
          if (table == 'favorites') 'added_at': old ? 100 : 200,
          if (table == 'history') 'played_at': old ? 100 : 200,
        });
      }
      await db.insert('playlist_tracks', {
        'playlist_id': playlist,
        'position': old ? 4 : 9,
        'provider_id': owner,
        'track_key': jsonEncode(['music', 99]),
        'track_json': jsonEncode({
          'providerId': owner,
          'kind': 'music',
          'id': 99,
        }),
        'manual': old ? 1 : 0,
        'source_keys': jsonEncode([
          jsonEncode([owner, old ? 'old' : 'new']),
        ]),
      });
    }
    await prefs.setString(
      'plugins.sources.v1',
      jsonEncode([
        {
          'platform': 'legacy-qq',
          'metadata': {
            'manifest': {'id': provider.id},
          },
        },
      ]),
    );
    var hookCalls = 0;
    await expectLater(
      PluginIdentityMigration.run(
        [provider],
        beforeMigrate: (aliases) async {
          hookCalls++;
          expect(aliases, {'legacy-qq': provider.id});
          throw StateError('download_writer_still_active');
        },
      ),
      throwsStateError,
    );
    expect(hookCalls, 1);
    expect(
      await db.query(
        'listening_stats',
        where: 'provider_id = ?',
        whereArgs: ['legacy-qq'],
      ),
      hasLength(2),
    );
    expect(
      jsonDecode(prefs.getString('plugins.identityMigration.v2')!)['legacy-qq'],
      isNull,
    );
    expect(await PluginIdentityMigration.run([provider]), {
      'legacy-qq': provider.id,
    });
    var stats = await db.query(
      'listening_stats',
      where: 'provider_id = ?',
      whereArgs: [provider.id],
    );
    expect(stats, hasLength(2));
    var numericStats = stats.singleWhere(
      (row) => row['track_key'] == '["music",99]',
    );
    expect(numericStats['play_count'], 5);
    expect(numericStats['listened_ms'], 5000);
    expect(numericStats['last_played_at'], 200);
    final favorite = (await db.query(
      'favorites',
      where: 'track_key = ?',
      whereArgs: ['["music",99]'],
    )).single;
    expect(favorite['added_at'], 100);
    final history = (await db.query(
      'history',
      where: 'track_key = ?',
      whereArgs: ['["music",99]'],
    )).single;
    expect(history['played_at'], 200);
    final member = (await db.query(
      'playlist_tracks',
      where: 'track_key = ?',
      whereArgs: ['["music",99]'],
    )).single;
    expect(member['position'], 4);
    expect(member['manual'], 1);
    expect(
      jsonDecode(member['source_keys'] as String),
      containsAll([
        jsonEncode([provider.id, 'old']),
        jsonEncode([provider.id, 'new']),
      ]),
    );
    await PluginIdentityMigration.run([provider]);
    stats = await db.query(
      'listening_stats',
      where: 'provider_id = ? AND track_key = ?',
      whereArgs: [provider.id, '["music",99]'],
    );
    expect(stats.single['play_count'], 5);

    // Explicit user selection can recover the previously ambiguous old owners.
    await stat('old-A', 99, 1, 400);
    await stat('old-B', 99, 2, 500);
    await prefs.setString('home.provider.v2', 'old-A');
    await prefs.setString(
      'search.selection.v2',
      jsonEncode({'providerId': 'old-A'}),
    );
    final oldSort =
        'collection.sort.v2.${jsonEncode(['remote', 'old-A', 'sheet', '42'])}';
    final newSort =
        'collection.sort.v2.${jsonEncode(['remote', provider.id, 'sheet', '42'])}';
    await prefs.setString(oldSort, 'custom');
    await prefs.setStringList('$newSort.custom', [
      jsonEncode([provider.id, 'music', 'keep']),
    ]);
    await prefs.setStringList('$oldSort.custom', [
      jsonEncode(['old-A', 'music', 99]),
      jsonEncode(['old-A', 'music', '99']),
    ]);
    await db.update(
      'playlists',
      {
        'metadata_json': jsonEncode({
          'importSources': [
            {
              'pluginHash': 'old-A',
              'platform': 'old-A',
              'input': 'unchanged-link',
            },
          ],
        }),
      },
      where: 'id = ?',
      whereArgs: [playlist],
    );
    await PluginIdentityMigration.migrateProviderIdentities({
      'old-A': provider.id,
      'old-B': provider.id,
    });
    stats = await db.query(
      'listening_stats',
      where: 'provider_id = ? AND track_key = ?',
      whereArgs: [provider.id, '["music",99]'],
    );
    expect(stats.single['play_count'], 8);
    expect(stats.single['last_played_at'], 500);
    final explicitMembers = (await library.playlistTracks(playlist))
        .where((track) => track.id == 'collision');
    expect(explicitMembers, hasLength(1));
    expect(explicitMembers.single.providerId, provider.id);
    expect(prefs.getString('home.provider.v2'), provider.id);
    expect(
      jsonDecode(prefs.getString('search.selection.v2')!)['providerId'],
      provider.id,
    );
    expect(prefs.getString(newSort), 'custom');
    expect(prefs.getStringList('$newSort.custom'), [
      jsonEncode([provider.id, 'music', 'keep']),
      jsonEncode([provider.id, 'music', 99]),
      jsonEncode([provider.id, 'music', '99']),
    ]);
    final metadata = jsonDecode(
      (await db.query(
            'playlists',
            where: 'id = ?',
            whereArgs: [playlist],
          )).single['metadata_json']
          as String,
    );
    expect(metadata['importSources'].single, {
      'providerId': provider.id,
      'input': 'unchanged-link',
    });
    final backupCount = (await db.query('plugin_identity_migration_backup'))
        .length;
    // Retry after a preference failure or interruption cannot sum counters twice.
    await PluginIdentityMigration.migrateProviderIdentities({
      'old-A': provider.id,
      'old-B': provider.id,
    });
    expect(
      (await db.query(
        'listening_stats',
        where: 'provider_id = ? AND track_key = ?',
        whereArgs: [provider.id, '["music",99]'],
      )).single['play_count'],
      8,
    );
    expect(
      await db.query('plugin_identity_migration_backup'),
      hasLength(backupCount),
    );

    // An equal SQLite key is insufficient when damaged JSON disagrees on ID type.
    await stat('damaged-owner', 100, 1, 100);
    await stat(provider.id, 100, 2, 200);
    await db.update(
      'listening_stats',
      {
        'track_json': jsonEncode({
          'providerId': 'damaged-owner',
          'kind': 'music',
          'id': '100',
        }),
      },
      where: 'provider_id = ?',
      whereArgs: ['damaged-owner'],
    );
    var rejectedHookCalled = false;
    await expectLater(
      PluginIdentityMigration.migrateProviderIdentities(
        {'damaged-owner': provider.id},
        beforeMigrate: (_) async {
          rejectedHookCalled = true;
        },
      ),
      throwsStateError,
    );
    expect(rejectedHookCalled, isFalse);
    expect(
      await db.query(
        'listening_stats',
        where: 'provider_id = ?',
        whereArgs: ['damaged-owner'],
      ),
      hasLength(1),
    );
    // A later SQLite row may reuse an old coalesced rowid. Both originals
    // remain recoverable even though the compatibility backup keeps the first.
    for (final owner in ['reuse-A', 'reuse-B']) {
      await db.rawInsert(
        'INSERT INTO favorites(rowid,provider_id,track_key,track_json,added_at) VALUES(?,?,?,?,?)',
        [
          99999,
          owner,
          '["music",1000]',
          jsonEncode({
            'providerId': owner,
            'kind': 'music',
            'id': 1000,
            'title': owner,
          }),
          1,
        ],
      );
      await PluginIdentityMigration.migrateProviderIdentities({
        owner: provider.id,
      });
      await db.delete('favorites', where: 'rowid = ?', whereArgs: [99999]);
    }
    final versions = await db.query(
      'plugin_identity_migration_backup_versions',
      where: 'table_name = ? AND original_rowid = ?',
      whereArgs: ['favorites', 99999],
    );
    expect(versions, hasLength(2));
    final finalBackupCount = (await db.query(
      'plugin_identity_migration_backup',
    )).length;
    await prefs.setString('plugins.sources.v1', '{damaged');
    await PluginIdentityMigration.run([provider]);
    expect(prefs.getString('plugins.sources.v1'), '{damaged');
    expect(
      (await db.query('plugin_identity_migration_backup')),
      hasLength(finalBackupCount),
    );
  });
}
