import 'support/v2_fixture.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/playlist_sync_fetcher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LibraryService library;
  late LibraryDb db;
  late RustBridge bridge;
  late String plugin;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('baka-sync-');
    await databaseFactory.setDatabasesPath(directory.path);
    library = await LibraryService.open();
    db = await LibraryDb.open();
    bridge = await RustBridge.ensure({});
    await bridge.importPlugin(
      'sync.js',
      v2Fixture(
        id: 'fixture.sync',
        capabilities: ['auth.status', 'links.resolve', 'collections.members'],
        prelude: "let snapshot=[{id:1},{id:2},{id:'2'}],calls=0,failing=false;",
        handlers: """auth:{status:async r=>{
        if(r.operation==='set'){snapshot=r.items;failing=false;return null;}
        if(r.operation==='fail'){failing=true;return null;}return calls;
      }},links:{resolve:async()=>({id:'fixture',type:'sheet',title:'Imported'})},
      collections:{members:async({cursor,limit})=>{if(failing)throw Error('offline');calls++;
        const offset=cursor===null?0:Number(cursor),items=snapshot.slice(offset,offset+limit);
        return {items,nextCursor:offset+items.length<snapshot.length?String(offset+items.length):null,total:snapshot.length,entity:{title:'Imported',worksNum:snapshot.length+2}};
      }}""",
      ),
    );
    plugin = bridge.pluginCatalog.single.id;
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
  });

  Future<Map<String, dynamic>> sheet() async => Map<String, dynamic>.from(
    await bridge.callEntry(plugin, '__importMusicSheet', [
      ' https://fixture/list ',
    ]) as Map,
  );
  Future<List<Map<String, Object?>>> rows(String id) => db.database.query(
    'playlist_tracks',
    where: 'playlist_id = ?',
    whereArgs: [id],
    orderBy: 'position, rowid_index',
  );
  Future<void> snapshot(List<Object> ids) =>
      bridge.callEntry(plugin, 'auth.status', [
        {
          'operation': 'set',
          'items': [
            for (final id in ids) {'id': id},
          ],
        },
      ]);

  test('native import/sync, manual pins, no-op deltas, failure, backup and deletion', () async {
    final initial = await sheet();
    expect(
      (initial['importSources'] as List).single['input'],
      'https://fixture/list',
    );
    expect(
      initial['worksNum'],
      greaterThan((initial['musicList'] as List).length),
    );
    final id = await library.saveImportedPlaylist(initial);
    expect((await rows(id)), hasLength(3));
    expect((await rows(id)).map((r) => r['manual']), [0, 0, 0]);
    await library.saveImportedPlaylist(initial);
    expect((await rows(id)).map((r) => r['manual']), [0, 0, 0]);
    final before = await rows(id);
    final noChange = await library.syncImportedPlaylist(id);
    expect(noChange['inserted'], isEmpty);
    expect(noChange['updated'], isEmpty);
    expect(noChange['deleted'], isEmpty);
    expect(await rows(id), before);
    // Adding an already-imported song pins it without another row.
    expect(
      await library.addToPlaylist(
        id,
        Track.fromJson({'id': 1}, providerId: plugin),
      ),
      isFalse,
    );
    await library.addTracksToPlaylist(id, [
      Track.fromJson({'id': 'manual'}, providerId: plugin),
    ]);
    await snapshot([3, '3']);
    final first = library.syncImportedPlaylist(id);
    final second = library.syncImportedPlaylist(id);
    expect(identical(first, second), isTrue);
    final result = await first;
    expect(result['added'], 2);
    expect(result['removed'], 2);
    expect((await library.playlistTracks(id)).map((t) => t.id), [
      3,
      '3',
      'manual',
      1,
    ]);
    final stable = await rows(id);
    await bridge.callEntry(plugin, 'auth.status', [
      {'operation': 'fail'},
    ]);
    await expectLater(
      library.syncImportedPlaylist(id),
      throwsA(isA<RustBridgeException>()),
    );
    expect(await rows(id), stable);
    expect(library.isSyncingPlaylist(id), isFalse);
    // Ownership survives backup and restoring to a different local playlist ID.
    final backup = await library.exportBackup();
    await library.deletePlaylist(id);
    await library.importBackup(backup);
    final restored = (await library.playlists()).single;
    expect(restored.canSync, isTrue);
    await snapshot([]);
    final empty = await library.syncImportedPlaylist(restored.id);
    expect(empty['removed'], 2);
    expect((await library.playlistTracks(restored.id)).map((t) => t.id), [
      'manual',
      1,
    ]);
    await library.deletePlaylist(restored.id);
    await expectLater(
      library.syncImportedPlaylist(restored.id),
      throwsStateError,
    );
  });

  test(
    'legacy tracks stay manual when their source is explicitly reimported',
    () async {
      await snapshot([1, 2]);
      final legacy = (await sheet())..remove('importSources');
      final id = await library.saveImportedPlaylist(legacy);
      await library.saveImportedPlaylist(await sheet());
      await snapshot([]);
      expect((await library.syncImportedPlaylist(id))['removed'], 0);
      expect(await rows(id), hasLength(2));
      await library.deletePlaylist(id);
    },
  );

  test('deleted during fetch is not recreated', () async {
    await snapshot([1]);
    final id = await library.saveImportedPlaylist(await sheet());
    // Both write operations serialize after the initial read, before the native
    // worker completes; commit must re-read membership instead of replacing it.
    final pending = library.syncImportedPlaylist(id);
    await library.deletePlaylist(id);
    await expectLater(pending, throwsStateError);
    expect(await rows(id), isEmpty);
  });

  test('scheduler coalesces, serializes each plugin, limits global concurrency and retries', () async {
    final fetcher = PlaylistSyncFetcher();
    final gates = <Completer<Map<String, dynamic>>>[];
    var running = 0;
    var maxRunning = 0;
    Future<Map<String, dynamic>> load() async {
      running++;
      if (running > maxRunning) maxRunning = running;
      final gate = Completer<Map<String, dynamic>>();
      gates.add(gate);
      try {
        return await gate.future;
      } finally {
        running--;
      }
    }

    final a = fetcher.fetch('a', 'p1', load);
    expect(identical(a, fetcher.fetch('a', 'p1', load)), isTrue);
    final b = fetcher.fetch('b', 'p1', load);
    final c = fetcher.fetch('c', 'p2', load);
    final d = fetcher.fetch('d', 'p3', load);
    final e = fetcher.fetch('e', 'p4', load);
    expect(gates, hasLength(3));
    gates[0].complete({});
    await a;
    await Future<void>.delayed(Duration.zero);
    expect(gates, hasLength(4));
    gates[1].complete({});
    gates[2].complete({});
    gates[3].complete({});
    await Future<void>.delayed(Duration.zero);
    gates[4].complete({});
    await Future.wait([b, c, d, e]);
    expect(maxRunning, 3);
    await expectLater(
      fetcher.fetch('fail', 'p1', () async => throw StateError('offline')),
      throwsStateError,
    );
    expect(await fetcher.fetch('fail', 'p1', () async => {'ok': true}), {
      'ok': true,
    });
  });
  test('large unchanged playlist performs zero SQL writes; delta changes one row', () async {
    await snapshot(List<Object>.generate(5000, (i) => i));
    final id = await library.saveImportedPlaylist(await sheet());
    await db.database.execute('CREATE TABLE sync_writes(kind TEXT)');
    // Observe writes from both the Dart connection and native transaction.
    for (final kind in ['INSERT', 'UPDATE', 'DELETE']) {
      await db.database.execute(
        "CREATE TRIGGER sync_${kind.toLowerCase()} AFTER $kind ON playlist_tracks BEGIN INSERT INTO sync_writes VALUES ('$kind'); END",
      );
    }
    final unchanged = await library.syncImportedPlaylist(id);
    expect(unchanged['total'], 5000);
    expect(await db.database.query('sync_writes'), isEmpty);
    await snapshot(List<Object>.generate(5001, (i) => i));
    final delta = await library.syncImportedPlaylist(id);
    expect(delta['added'], 1);
    expect(await db.database.query('sync_writes'), [
      {'kind': 'INSERT'},
    ]);
    for (final kind in ['insert', 'update', 'delete']) {
      await db.database.execute('DROP TRIGGER sync_$kind');
    }
    await db.database.execute('DROP TABLE sync_writes');
    await library.deletePlaylist(id);
  });

  test('invalid backup ownership rolls back the whole playlist', () async {
    await snapshot([1]);
    final id = await library.saveImportedPlaylist(await sheet());
    final backup =
        jsonDecode(await library.exportBackup()) as Map<String, dynamic>;
    backup['data']['musicSheets'][0]['importOwnership'][0]['sourceKeys'] = [
      'unknown',
    ];
    final count = (await library.playlists()).length;
    await expectLater(
      library.importBackup(jsonEncode(backup)),
      throwsA(isA<RustBridgeException>()),
    );
    expect(await library.playlists(), hasLength(count));
    await library.deletePlaylist(id);
  });
}
