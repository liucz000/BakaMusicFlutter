import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The public plugin's transitive platform interface supplies the test store.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FailingPreferencesStore extends InMemorySharedPreferencesStore {
  _FailingPreferencesStore(super.data) : super.withData();

  bool failPendingSelection = false;
  bool failPendingClear = false;
  int failedWrites = 0;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.plugins.dataMigration.pending.v2') {
      final clearing = (jsonDecode(value as String) as Map).isEmpty;
      if (clearing ? failPendingClear : failPendingSelection) {
        if (clearing) {
          failPendingClear = false;
        } else {
          failPendingSelection = false;
        }
        failedWrites++;
        return false;
      }
    }
    return super.setValue(valueType, key, value);
  }
}

String _package(
  String id, {
  String source = 'fixture.v1',
  bool resolver = false,
}) {
  final manifest = {
    'apiVersion': 2,
    'kind': resolver ? 'resolver' : 'provider',
    'id': id,
    'name': id,
    'author': 'Tests',
    'version': '1.0.0',
    'capabilities': [resolver ? 'media.resolve' : 'search'],
    if (resolver) 'sources': [source] else 'sourceId': source,
  };
  return '// @baka-provider 2\n'
      'module.exports={manifest:${jsonEncode(manifest)},handlers:'
      '${resolver ? "{media:{resolve:()=>({url:'https://example.test/song.mp3'})}}" : '{search:()=>({items:[],nextCursor:null})}'}};';
}

String _queue(List<Track> tracks) => jsonEncode({
  'version': 2,
  'queue': [for (final track in tracks) track.toPluginJson()],
  'index': 0,
  'positionMs': 1234,
  'loopMode': 'off',
  'shuffle': false,
});

Track _track(String platform, Object id, String title) => Track.fromJson({
  'providerId': platform,
  'kind': 'music',
  'id': id,
  'title': title,
}, providerId: platform);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('current provider migration validates ownership and resumes pinned data safely', () async {
    const source = 'test.previous';
    const target = 'test.selected';
    const alternate = 'test.alternate';
    const disabled = 'test.disabled';
    const resolver = 'test.resolver';
    const foreign = 'test.foreign';
    const pendingKey = 'plugins.dataMigration.pending.v2';
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('plugin-data-');
    await databaseFactory.setDatabasesPath(directory.path);
    final library = await LibraryService.open();
    final db = (await LibraryDb.open()).database;
    addTearDown(() async {
      await db.close();
      await directory.delete(recursive: true);
    });
    final numeric = _track(source, 42, 'Number');
    final string = _track(source, '42', 'String');
    final existing = _track(target, 42, 'Existing');
    final unrelated = _track(foreign, 42, 'Other platform');
    final playlist = await library.createPlaylist('Keep this collection');
    for (final track in [numeric, string, existing, unrelated]) {
      await library.addToPlaylist(playlist, track);
      await library.toggleFavorite(track);
      await library.recordPlayed(track);
    }
    Future<void> stat(Track track, int count, int time) async {
      await db.insert('listening_stats', {
        'provider_id': track.providerId,
        'track_key': jsonEncode(['music', track.id]),
        'track_json': jsonEncode(track.toPluginJson()),
        'play_count': count,
        'listened_ms': count * 1000,
        'last_played_at': time,
      });
    }

    await stat(numeric, 2, 100);
    await stat(string, 4, 300);
    await stat(existing, 3, 200);
    await stat(unrelated, 7, 400);
    final saved = _queue([numeric, string, unrelated]);
    final localTracks = jsonDecode(
      _queue([
        Track(
          providerId: Track.localProviderId,
          id: 'local',
          title: 'Local',
          raw: {'assetId': 'local-asset'},
        ),
      ]),
    ) as Map<String, dynamic>;
    final local = jsonEncode({
      ...localTracks,
      'lyricSources': [
        {
          'providerId': Track.localProviderId,
          'kind': 'music',
          'id': 'local',
          'source': numeric.toPluginJson(),
        },
      ],
    });
    SharedPreferences.setMockInitialValues({
      'player.state.v1': saved,
      'player.local.state.v1': local,
      'workspace.queue.fixture': saved,
      'home.provider.v2': source,
    });
    final previousStore = SharedPreferencesStorePlatform.instance;
    final preferenceStore = _FailingPreferencesStore(
      await previousStore.getAll(),
    );
    SharedPreferencesStorePlatform.instance = preferenceStore;
    addTearDown(() {
      SharedPreferencesStorePlatform.instance = previousStore;
    });
    final bridge = await RustBridge.ensure({});
    expect(bridge.startupPluginError, isNull);
    for (final id in [source, target, alternate, disabled]) {
      await bridge.importPlugin('$id.js', _package(id));
    }
    await bridge.importPlugin(
      'resolver.js',
      _package(resolver, resolver: true),
    );
    await bridge.importPlugin(
      'foreign.js',
      _package(foreign, source: 'other.v1'),
    );
    await bridge.setPluginVariables(source, {'token': 'source setting'});
    await bridge.setPluginVariables(target, {'token': 'target setting'});
    await bridge.setPluginEnabled(source, false);
    await bridge.setPluginEnabled(disabled, false);
    final installations = bridge.installedPlugins;
    final prefs = await SharedPreferences.getInstance();
    final registry = prefs.getString('plugins.registry.v2');
    bridge.playbackQueue({
      'command': 'workspaceRestore',
      'version': 1,
      'local': local,
      'online': saved,
      'startupWorkspace': 'online',
      'onlineUnlocked': true,
    });
    // Override ownership moves in the active queue and inactive local draft.
    bridge.playbackQueue({
      'command': 'lyricSource',
      'providerId': source,
      'kind': 'music',
      'id': 42,
      'source': numeric.toPluginJson(),
    });
    expect(
      (await bridge.pluginDataMigrationTargets(source)).map((item) => item.id),
      unorderedEquals([target, alternate]),
    );
    for (final invalid in ['missing.plugin', resolver]) {
      expect(await bridge.pluginDataMigrationTargets(invalid), isEmpty);
    }

    Future<Map<String, Object?>> storage() async => {
      for (final table in [
        'favorites',
        'history',
        'listening_stats',
        'playlist_tracks',
        'playlists',
      ])
        table: await db.query(table, orderBy: 'rowid'),
      'saved': prefs.getString('player.state.v1'),
      'local': prefs.getString('player.local.state.v1'),
      'registry': prefs.getString('plugins.registry.v2'),
      'pending': prefs.getString(pendingKey),
    };
    var downloads = 0;
    bridge.migrateDownloadIdentities = (_) async {
      downloads++;
    };
    final before = await storage();
    for (final pair in [
      ['missing.plugin', target],
      [source, 'missing.plugin'],
      [source, source],
      [resolver, target],
      [source, resolver],
      [source, foreign],
      [source, disabled],
    ]) {
      await expectLater(
        bridge.migratePluginData(pair[0], pair[1]),
        throwsStateError,
      );
      expect(
        await storage(),
        before,
        reason: 'Rejected migration $pair mutated data',
      );
      expect(bridge.installedPlugins, installations);
    }
    expect(downloads, 0);

    // A shared SQLite key cannot prove identity when an old payload has lost
    // its raw ID. Reject before pinning or touching the download store.
    for (final owner in [source, target]) {
      await stat(_track(owner, 777, 'Damaged collision'), 1, 500);
    }
    await db.update(
      'listening_stats',
      {
        'track_json': jsonEncode({'title': 'Unknown raw ID'}),
      },
      where: 'provider_id = ? AND track_key = ?',
      whereArgs: [source, '["music",777]'],
    );
    final damaged = await storage();
    await expectLater(
      bridge.migratePluginData(source, target),
      throwsStateError,
    );
    expect(downloads, 0);
    expect(await storage(), damaged);
    await db.delete(
      'listening_stats',
      where: 'track_key = ?',
      whereArgs: ['["music",777]'],
    );
    expect(await storage(), before);

    // Failed durable selection must reload SharedPreferences' optimistic cache
    // and leave every store untouched so the user can safely try again.
    preferenceStore.failPendingSelection = true;
    await expectLater(
      bridge.migratePluginData(source, target),
      throwsStateError,
    );
    expect(preferenceStore.failedWrites, 1);
    expect(downloads, 0);
    expect(await storage(), before);
    expect(await bridge.pluginDataMigrationTargets(source), hasLength(2));

    // The destination must be durable before any external store is touched.
    final callbackEntered = Completer<void>();
    final callbackRelease = Completer<void>();
    bridge.migrateDownloadIdentities = (aliases) async {
      downloads++;
      expect(aliases, {source: target});
      expect(jsonDecode(prefs.getString(pendingKey)!)[source], {
        'id': target,
        'name': target,
      });
      callbackEntered.complete();
      await callbackRelease.future;
      throw StateError('download_writer_busy');
    };
    final blockedMigration = expectLater(
      bridge.migratePluginData(source, target),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'download_writer_busy',
        ),
      ),
    );
    await callbackEntered.future;
    try {
      await expectLater(
        bridge.migratePluginData(source, alternate),
        throwsStateError,
      );
      await expectLater(
        bridge.setPluginVariables(target, {'token': 'concurrent overwrite'}),
        throwsStateError,
      );
      expect(downloads, 1);
      expect(prefs.getString('player.state.v1'), saved);
      expect(prefs.getString('plugins.registry.v2'), registry);
      expect(bridge.installedPlugins, installations);
      expect(
        bridge.playbackQueue({
          'command': 'snapshot',
        })['tracks'][0]['providerId'],
        source,
      );
    } finally {
      callbackRelease.complete();
      await blockedMigration;
    }
    expect(downloads, 1);
    expect(await storage(), {
      ...before,
      'pending': prefs.getString(pendingKey),
    });
    expect(
      (await library.playlistTracks(playlist)).map((t) => t.providerId),
      contains(source),
    );
    expect(prefs.getString('player.state.v1'), saved);
    expect(bridge.installedPlugins, installations);
    expect(prefs.getString('plugins.registry.v2'), registry);

    await bridge.restorePlugins();
    expect(bridge.startupPluginError, isNull);
    expect(
      (await bridge.pluginDataMigrationTargets(source)).map((item) => item.id),
      [target],
    );
    // Restarting cannot change destinations or allow another chain to consume
    // either endpoint while the first operation has outstanding work.
    final pinned = await storage();
    for (final pair in [
      [source, alternate],
      [target, alternate],
      [alternate, source],
      [alternate, target],
    ]) {
      await expectLater(
        bridge.migratePluginData(pair[0], pair[1]),
        throwsStateError,
      );
      expect(await storage(), pinned);
    }
    expect(downloads, 1);

    bridge.migrateDownloadIdentities = (aliases) async {
      downloads++;
      expect(aliases, {source: target});
      expect(jsonDecode(prefs.getString(pendingKey)!)[source]['id'], target);
    };
    // Interrupt after the durable stores and native queue have finished. Retry
    // must retain the chosen target without summing existing statistics twice.
    bridge.identityMigrationGuard = (perform) async {
      await perform();
      expect(jsonDecode(prefs.getString(pendingKey)!)[source]['id'], target);
      expect(
        bridge.playbackQueue({
          'command': 'snapshot',
        })['tracks'][0]['providerId'],
        target,
      );
      throw StateError('interrupted_after_storage');
    };
    await expectLater(
      bridge.migratePluginData(source, target),
      throwsStateError,
    );
    expect(downloads, 2);
    expect(jsonDecode(prefs.getString(pendingKey)!)[source]['id'], target);
    await bridge.restorePlugins();
    bridge.identityMigrationGuard = null;
    preferenceStore.failPendingClear = true;
    await expectLater(
      bridge.migratePluginData(source, target),
      throwsStateError,
    );
    expect(downloads, 3);
    expect(preferenceStore.failedWrites, 2);
    expect(jsonDecode(prefs.getString(pendingKey)!)[source]['id'], target);
    final afterFailedClear = await storage();
    expect(
      (await bridge.pluginDataMigrationTargets(source)).map((item) => item.id),
      [target],
    );
    await bridge.restorePlugins();
    await bridge.migratePluginData(source, target);
    expect(downloads, 4);
    expect(await storage(), {
      ...afterFailedClear,
      'pending': prefs.getString(pendingKey),
    });
    expect(
      jsonDecode(prefs.getString(pendingKey) ?? '{}'),
      isNot(contains(source)),
    );
    expect(bridge.installedPlugins, installations);
    expect(prefs.getString('plugins.registry.v2'), registry);
    expect(bridge.pluginFor(source), isNull);
    expect(bridge.installedPluginInfo(source)?.id, source);
    expect(bridge.pluginFor(target)?.id, target);

    final migrated = await library.playlistTracks(playlist);
    expect(migrated, hasLength(3));
    expect(
      migrated
          .where((track) => track.providerId == target)
          .map((track) => track.id),
      unorderedEquals([42, '42']),
    );
    expect(migrated.singleWhere((track) => track.providerId == foreign).id, 42);
    for (final table in [
      'favorites',
      'history',
      'listening_stats',
      'playlist_tracks',
    ]) {
      expect(
        await db.query(table, where: 'provider_id = ?', whereArgs: [source]),
        isEmpty,
      );
      final rows = await db.query(
        table,
        where: 'provider_id = ?',
        whereArgs: [target],
      );
      expect(rows, hasLength(2));
      expect(
        rows.map((row) => jsonDecode(row['track_json'] as String)['id']),
        unorderedEquals([42, '42']),
      );
      expect(
        rows
            .map((row) => jsonDecode(row['track_json'] as String)['providerId'])
            .toSet(),
        {target},
      );
    }
    final stats = await db.query(
      'listening_stats',
      where: 'provider_id = ?',
      whereArgs: [target],
    );
    final numberStats = stats.singleWhere(
      (row) => row['track_key'] == '["music",42]',
    );
    expect(numberStats['play_count'], 5);
    expect(numberStats['listened_ms'], 5000);
    expect(numberStats['last_played_at'], 200);
    final stringStats = stats.singleWhere(
      (row) => row['track_key'] == '["music","42"]',
    );
    expect(stringStats['play_count'], 4);
    expect(stringStats['listened_ms'], 4000);
    expect(
      (await db.query(
        'listening_stats',
        where: 'provider_id = ?',
        whereArgs: [foreign],
      )).single['play_count'],
      7,
    );
    expect(await db.query('plugin_identity_migration_backup'), isNotEmpty);
    for (final key in ['player.state.v1', 'workspace.queue.fixture']) {
      final queue = jsonDecode(prefs.getString(key)!);
      expect((queue['queue'] as List).map((track) => track['providerId']), [
        target,
        target,
        foreign,
      ]);
      expect((queue['queue'] as List).map((track) => track['id']), [
        42,
        '42',
        42,
      ]);
      expect(queue['positionMs'], 1234);
    }
    final savedLocal = jsonDecode(prefs.getString('player.local.state.v1')!);
    expect(savedLocal['queue'], localTracks['queue']);
    expect(savedLocal['lyricSources'][0]['source']['providerId'], target);
    expect(prefs.getString('home.provider.v2'), target);
    final active = bridge.playbackQueue({'command': 'snapshot'});
    expect(active['action'], 'none');
    expect(active['index'], 0);
    expect((active['tracks'] as List).map((track) => track['providerId']), [
      target,
      target,
      foreign,
    ]);
    expect((active['tracks'] as List).map((track) => track['id']), [
      42,
      '42',
      42,
    ]);
    final localDraft = bridge.playbackQueue({
      'command': 'workspaceDraft',
      'workspace': 'local',
    });
    expect(localDraft['tracks'][0]['providerId'], Track.localProviderId);
    expect(localDraft['lyricSources'][0]['source']['providerId'], target);
    bridge.migrateDownloadIdentities = null;
    await bridge.migratePluginData(source, target);
    expect(
      await db.query(
        'listening_stats',
        where: 'provider_id = ?',
        whereArgs: [target],
      ),
      stats,
    );
    expect(bridge.installedPlugins, installations);
  });
}
