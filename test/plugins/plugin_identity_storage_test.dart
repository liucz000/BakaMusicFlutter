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
      'id': 'org.bakamusic.qq',
      'sourceId': 'qq.v1',
      'name': 'Renamed',
      'author': 'Original',
      'version': '2.0.0',
      'capabilities': ['search'],
    });
    final playlist = await library.createPlaylist('Preserved');
    final numeric = Track(platform: 'QQ音乐', id: 42, title: 'Number');
    final string = Track(platform: 'QQ音乐', id: '42', title: 'String');
    await library.addToPlaylist(playlist, numeric);
    await library.addToPlaylist(playlist, string);
    expect(
      (await library.playlistTracks(playlist)).map((t) => t.id),
      containsAll([42, '42']),
    );
    final originalQueue = jsonEncode({
      'queue': [
        {'platform': 'QQ音乐', 'id': 42, 'title': 'QQ音乐'},
        {'platform': 'unknown', 'id': '42'},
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
    expect(restored.map((t) => t.platform).toSet(), {provider.id});
    expect(restored.map((t) => t.id).toSet(), {42, '42'});
    expect((await db.query('plugin_identity_migration_backup')), hasLength(2));
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('plugins.identityMigration.original.player.state.v1'),
      originalQueue,
    );
    final queue = jsonDecode(prefs.getString('player.state.v1')!) as Map;
    expect(queue['queue'][0]['platform'], provider.id);
    expect(queue['queue'][0]['title'], 'QQ音乐');
    expect(queue['queue'][1]['platform'], 'unknown');
    await PluginIdentityMigration.run([provider]);
    expect((await db.query('plugin_identity_migration_backup')), hasLength(2));

    final integral = Track(platform: provider.id, id: 7.0, title: 'Integral');
    final integer = Track(platform: provider.id, id: 7, title: 'Integer');
    await library.toggleFavorite(integral);
    expect(await library.isFavorite(integer), isTrue);
    expect(
      await library.isFavorite(
        Track(platform: provider.id, id: '7', title: 'String'),
      ),
      isFalse,
    );

    // Two old owners targeting the same exact new owner must not be merged.
    await library.addToPlaylist(
      playlist,
      Track(platform: 'old-A', id: 'collision', title: 'A'),
    );
    await library.addToPlaylist(
      playlist,
      Track(platform: 'old-B', id: 'collision', title: 'B'),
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
    await expectLater(
      PluginIdentityMigration.run([provider]),
      throwsA(isA<DatabaseException>()),
    );
    final collided = (await library.playlistTracks(playlist))
        .where((t) => t.id == 'collision')
        .toList();
    expect(collided.map((t) => t.platform).toSet(), {'old-A', 'old-B'});
    expect(
      jsonDecode(prefs.getString('plugins.identityMigration.v2')!)['old-A'],
      isNull,
    );
    expect((await db.query('plugin_identity_migration_backup')), hasLength(2));
    await prefs.setString('plugins.sources.v1', '{damaged');
    await PluginIdentityMigration.run([provider]);
    expect(prefs.getString('plugins.sources.v1'), '{damaged');
    expect((await db.query('plugin_identity_migration_backup')), hasLength(2));
  });
}
