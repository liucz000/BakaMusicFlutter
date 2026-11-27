import 'support/v2_fixture.dart';

import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/backup/backup_v3.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/workspace_library_binding.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('cloud restore uses original epoch and atomic writes; offline import remains available', () async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-cloud-backup-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    final library = await LibraryService.open();
    final db = (await LibraryDb.open()).database;
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    final cloudBinding = WorkspaceLibraryBinding(
      policy: policy,
      bridge: bridge,
    );
    final pluginBinding = WorkspacePluginBinding(
      policy: policy,
      bridge: bridge,
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    server.listen((request) async {
      requests++;
      request.response.write(
        v2Fixture(
          id: 'fixture.restored',
          capabilities: ['auth.status'],
          handlers: 'auth:{status:()=>({})}',
        ),
      );
      await request.response.close();
    });
    final url = 'http://127.0.0.1:${server.port}/plugin.js';
    addTearDown(() async {
      await policy.fault();
      cloudBinding.dispose();
      pluginBinding.dispose();
      policy.dispose();
      await server.close(force: true);
      await db.close();
      await directory.delete(recursive: true);
    });
    final source = {'providerId': 'fixture', 'input': 'https://fixture/list'};
    final sourceKey = jsonEncode(['fixture', 'https://fixture/list']);
    final payload = createBackupPayload(
      [
        {
          'id': 'favorite',
          'ownerId': 'baka',
          'title': '收藏',
          'musicList': [
            {'providerId': 'fixture', 'kind': 'music', 'id': 1, 'name': '原始收藏'},
            {
              'providerId': 'fixture',
              'kind': 'music',
              'id': '2',
              'title': '第二首',
            },
          ],
        },
        {
          'id': 'list',
          'ownerId': 'baka',
          'title': ' Restored ',
          'importSources': [source],
          'importOwnership': [
            {
              'providerId': 'fixture',
              'kind': 'music',
              'id': 1,
              'manual': false,
              'sourceKeys': [sourceKey],
            },
            {
              'providerId': 'fixture',
              'kind': 'music',
              'id': '2',
              'manual': true,
              'sourceKeys': [],
            },
          ],
          'musicList': [
            {
              'providerId': 'fixture',
              'kind': 'music',
              'id': 1,
              'name': '歌曲',
              'artists': [
                {'name': '歌手'},
              ],
            },
            {
              'providerId': 'fixture',
              'kind': 'music',
              'id': '2',
              'title': '第二首',
              'extra': true,
            },
            {'providerId': 'fixture', 'kind': 'music', 'id': 1, 'title': '重复'},
          ],
        },
      ],
      plugins: [BackupPlugin(srcUrl: url, version: '1')],
    );
    final rejected = throwsA(
      anyOf(isA<StateError>(), isA<RustBridgeException>()),
    );
    await expectLater(
      library.importCloudBackup(payload, workspacePermit: null),
      rejected,
    );
    expect(await db.query('playlists'), isEmpty);
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final oldCloud = await bridge.captureCloudLibraryPermit();
    final oldPlugin = await bridge.capturePluginPermit();
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    await expectLater(
      library.importCloudBackup(payload, workspacePermit: oldCloud),
      rejected,
    );
    final staleReload = await bridge.reloadPluginsFromUrls(
      [url],
      workspacePermit: oldPlugin,
      acquirePermit: false,
    );
    expect(staleReload.failures, hasLength(1));
    expect(requests, 0);
    final permit = await bridge.captureCloudLibraryPermit();
    final result = await library.importCloudBackup(
      payload,
      workspacePermit: permit,
    );
    expect(result.playlistCount, 2);
    expect((await db.query('playlists')).single['title'], 'Restored');
    final rows = await db.query(
      'playlist_tracks',
      orderBy: 'position,rowid_index',
    );
    expect(rows, hasLength(2));
    expect(
      jsonDecode(rows.first['track_json'] as String),
      containsPair('id', 1),
    );
    expect(
      jsonDecode(rows.first['track_json'] as String),
      containsPair('artist', '歌手'),
    );
    expect(rows.first['manual'], 0);
    expect(jsonDecode(rows.first['source_keys'] as String), [sourceKey]);
    expect(
      jsonDecode(rows.last['track_json'] as String),
      containsPair('id', '2'),
    );
    expect((await library.favorites()).map((t) => t.id), [1, '2']);
    final favoriteJson = jsonDecode(
      (await db.query(
            'favorites',
            where: 'track_key = ?',
            whereArgs: ['["music",1]'],
          )).single['track_json']
          as String,
    );
    expect(favoriteJson.containsKey('artist'), false);
    expect(await db.query('plugin_registry'), hasLength(1));
    final before = await db.query('playlists');
    final revision = library.playlistsRevision.value;
    await db.execute(
      "CREATE TRIGGER reject_restore BEFORE INSERT ON plugin_registry BEGIN SELECT RAISE(ABORT,'fixture rollback'); END",
    );
    await expectLater(
      library.importCloudBackup(payload, workspacePermit: permit),
      throwsA(isA<RustBridgeException>()),
    );
    expect(await db.query('playlists'), before);
    expect(library.playlistsRevision.value, revision);
    await db.execute('DROP TRIGGER reject_restore');
    final freshPlugin = await bridge.capturePluginPermit();
    final freshReload = await bridge.reloadPluginsFromUrls(
      [url],
      workspacePermit: freshPlugin,
      acquirePermit: false,
    );
    expect(freshReload.failures, isEmpty);
    expect(freshReload.restoredUrls, contains(url));
    expect(requests, 1);
    await policy.switchMode(WorkspaceMode.local);
    await expectLater(
      library.updateCloudBackupPlugins([
        BackupPlugin(srcUrl: url, version: 'late'),
      ], workspacePermit: permit),
      rejected,
    );
    expect((await db.query('plugin_registry')).single['version'], '1');
    await library.importBackup(
      createBackupPayload([
        {
          'id': 'offline',
          'ownerId': 'baka',
          'title': 'Offline',
          'musicList': [],
        },
      ]),
    );
    expect(await db.query('playlists'), hasLength(2));
    expect(requests, 1);
  });
}
