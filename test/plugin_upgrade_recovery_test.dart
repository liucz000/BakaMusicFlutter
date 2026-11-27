import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('selected replacement migrates associations before removing old body', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('plugin-upgrade-');
    await databaseFactory.setDatabasesPath(directory.path);
    final library = await LibraryService.open();
    final db = (await LibraryDb.open()).database;
    addTearDown(() async {
      await db.close();
      await directory.delete(recursive: true);
    });
    final old = Track(
      providerId: 'Previous catalog',
      id: 7,
      title: 'Keep this song',
    );
    final playlist = await library.createPlaylist('My playlist');
    await library.addToPlaylist(playlist, old);
    await library.toggleFavorite(old);
    await library.recordPlayed(old);
    final savedQueue = jsonEncode({
      'queue': [
        {'platform': old.providerId, 'raw': old.toPluginJson()},
      ],
      'index': 0,
      'positionMs': 1234,
      'loopMode': 'off',
      'shuffle': false,
    });
    SharedPreferences.setMockInitialValues({
      'plugins.sources.v1': jsonEncode([
        {
          'platform': 'old-install',
          'name': 'Old.js',
          'source': 'throw new Error("retired scripts must never execute")',
          'metadata': jsonEncode({'platform': old.providerId}),
        },
        {
          'platform': 'keep-lx',
          'name': 'My LX',
          'kind': 'lx',
          'source': 'old LX body',
        },
      ]),
      'player.state.v1': savedQueue,
    });
    final bridge = await RustBridge.ensure({});
    expect(bridge.startupPluginError, isNull);
    expect(bridge.legacyPlugins, hasLength(2));
    expect(bridge.installedPlugins, isEmpty);
    bridge.playbackQueue({'command': 'queueRestore', 'stored': savedQueue});
    const provider = '''// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.successor',sourceId:'custom.v1',name:'New catalog',author:'Tests',version:'2.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}};''';
    await bridge.importPlugin('New.js', provider);
    expect(bridge.legacyPlugins, hasLength(2));

    // Refuse before any data/body removal when another owner is still writing.
    bridge.migrateDownloadIdentities = (_) async => throw StateError('busy');
    await expectLater(
      bridge.migrateLegacyPlugin('old-install', 'test.successor'),
      throwsStateError,
    );
    expect(
      (await library.playlistTracks(playlist)).single.providerId,
      old.providerId,
    );
    expect(bridge.legacyPlugins, hasLength(2));
    await bridge.importPlugin(
      'Other.js',
      provider.replaceAll('test.successor', 'test.other'),
    );
    await expectLater(
      bridge.migrateLegacyPlugin('old-install', 'test.other'),
      throwsStateError,
    );
    expect(
      (await library.playlistTracks(playlist)).single.providerId,
      old.providerId,
    );
    bridge.migrateDownloadIdentities = null;
    await bridge.migrateLegacyPlugin('old-install', 'test.successor');
    final migrated = (await library.playlistTracks(playlist)).single;
    expect(migrated.providerId, 'test.successor');
    expect(migrated.id, 7);
    expect(await library.isFavorite(migrated), isTrue);
    final active = bridge.playbackQueue({'command': 'snapshot'});
    expect(active['tracks'][0]['providerId'], 'test.successor');
    expect(active['index'], 0);
    expect(active['action'], 'none');
    expect(bridge.legacyPlugins.single['id'], 'keep-lx');
    final prefs = await SharedPreferences.getInstance();
    final previous = jsonDecode(prefs.getString('plugins.sources.v1')!) as List;
    expect(previous.single['source'], 'old LX body');
    // This fixture deliberately predates the player service. Validate the saved
    // draft through its versioned native reader, regardless of its old envelope.
    final restored = bridge.playbackQueue({
      'command': 'queueRestore',
      'stored': prefs.getString('player.state.v1')!,
    });
    expect(restored['tracks'][0]['providerId'], 'test.successor');
    expect(restored['tracks'][0]['kind'], 'music');
    expect(restored['tracks'][0]['id'], 7);
    expect(await db.query('plugin_identity_migration_backup'), isNotEmpty);
    await bridge.restorePlugins();
    expect(bridge.startupPluginError, isNull);
    expect(bridge.legacyPlugins.single['id'], 'keep-lx');
    expect(bridge.pluginFor('test.successor'), isNotNull);

    // Importing a public successor must not let automatic conversion turn a
    // valid subscription install into a listening_stats UNIQUE failure.
    await prefs.setString(
      'plugins.sources.v1',
      jsonEncode([
        {
          'platform': 'old-public',
          'name': 'QQ',
          'source': 'old body',
          'metadata': jsonEncode({'platform': 'qq'}),
        },
      ]),
    );
    for (final owner in ['qq', 'cc.baka.qq']) {
      await db.insert('listening_stats', {
        'provider_id': owner,
        'track_key': '["music",99]',
        'track_json': jsonEncode({
          'providerId': owner,
          'kind': 'music',
          'id': 99,
          'title': 'Keep statistics',
        }),
        'play_count': 2,
        'listened_ms': 1000,
        'last_played_at': 100,
      });
    }
    await bridge.restorePlugins();
    await bridge.importPlugin(
      'QQ.js',
      provider.replaceAll('test.successor', 'cc.baka.qq'),
    );
    expect(
      await db.query(
        'listening_stats',
        where: 'provider_id = ?',
        whereArgs: ['qq'],
      ),
      hasLength(1),
    );
    await bridge.migrateLegacyPlugin('old-public', 'cc.baka.qq');
    final stats = await db.query(
      'listening_stats',
      where: 'provider_id = ?',
      whereArgs: ['cc.baka.qq'],
    );
    expect(stats.single['play_count'], 4);
    expect(stats.single['listened_ms'], 2000);
    expect(bridge.legacyPlugins, isEmpty);
  });
}
