import 'support/v2_fixture.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
  test('managed playlist sync captures before waits, separates epochs and cancels queued sources', () async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-workspace-sync-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    final library = await LibraryService.open();
    final db = await LibraryDb.open();
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    final pluginBinding = WorkspacePluginBinding(
      policy: policy,
      bridge: bridge,
    );
    final cloudBinding = WorkspaceLibraryBinding(
      policy: policy,
      bridge: bridge,
    );
    final provider = bridge.libraryPermitProvider!;
    addTearDown(() async {
      bridge.libraryPermitProvider = provider;
      await policy.fault();
      cloudBinding.dispose();
      pluginBinding.dispose();
      policy.dispose();
      await db.database.close();
      await directory.delete(recursive: true);
    });
    expect(
      () => WorkspaceLibraryBinding(policy: policy, bridge: bridge),
      throwsStateError,
    );
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    await bridge.importPlugin(
      'workspace-sync.js',
      v2Fixture(
        id: 'fixture.workspacesync',
        capabilities: ['auth.status', 'links.resolve', 'collections.members'],
        prelude: 'let calls=0,hold=false,lag=0;',
        handlers: """auth:{status:async r=>{if(r.operation==='hold'){hold=r.value;return null;}if(r.operation==='delay'){lag=r.value;return null;}return calls;}},
      links:{resolve:async({url})=>({id:'shared',type:'sheet',input:url,title:'Shared remote'})},
      collections:{members:async({entity})=>{calls++;console.log('entered '+entity.input);
        if(hold)await new Promise(r=>setTimeout(r,3600000));
        if(lag)await new Promise(r=>setTimeout(r,lag));
        return {items:[{id:entity.input==='second'?2:1,title:entity.input}],nextCursor:null,entity:{id:'shared',title:'Shared remote'}};
      }}""",
      ),
    );
    final plugin = bridge.pluginCatalog.single.id;
    Future<Map<String, dynamic>> sheet(String input) async =>
        Map<String, dynamic>.from(
          await bridge.callEntry(plugin, '__importMusicSheet', [input]) as Map,
        );
    final firstSheet = await sheet('first');
    final id = await library.saveImportedPlaylist(firstSheet);
    Future<List<Map<String, Object?>>> rows() => db.database.query(
      'playlist_tracks',
      where: 'playlist_id=?',
      whereArgs: [id],
      orderBy: 'position,rowid_index',
    );
    final original = await rows();
    await policy.switchMode(WorkspaceMode.local);
    await expectLater(
      library.syncImportedPlaylist(id),
      throwsA(anyOf(isA<StateError>(), isA<RustBridgeException>())),
    );
    expect(await rows(), original);
    await policy.switchMode(WorkspaceMode.online);

    // Old admission is pending before any playlist read or queued plugin call.
    final oldCaptured = Completer<void>(), oldRelease = Completer<void>();
    bridge.libraryPermitProvider = () async {
      final token = (await policy.acquire(
        WorkspaceNetworkCapability.cloudLibrary,
      )).toNativeToken();
      oldCaptured.complete();
      await oldRelease.future;
      return token;
    };
    final old = library.syncImportedPlaylist(id);
    final oldRejected = expectLater(old, throwsStateError);
    await oldCaptured.future;
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    final freshCaptured = Completer<void>(), freshRelease = Completer<void>();
    bridge.libraryPermitProvider = () async {
      final token = (await policy.acquire(
        WorkspaceNetworkCapability.cloudLibrary,
      )).toNativeToken();
      freshCaptured.complete();
      await freshRelease.future;
      return token;
    };
    final fresh = library.syncImportedPlaylist(id);
    await freshCaptured.future;
    expect(identical(fresh, library.syncImportedPlaylist(id)), true);
    oldRelease.complete();
    await oldRejected;
    expect(
      library.isSyncingPlaylist(id),
      true,
      reason: 'old cleanup must not remove the fresh task',
    );
    freshRelease.complete();
    await fresh;
    bridge.libraryPermitProvider = provider;
    expect(library.isSyncingPlaylist(id), false);
    expect(await bridge.callEntry(plugin, 'auth.status', [{}]), 1);
    expect(await rows(), original);

    final anotherSheet = Map<String, dynamic>.from(firstSheet)
      ..['id'] = 'another';
    final anotherId = await library.saveImportedPlaylist(anotherSheet);
    await bridge.callEntry(plugin, 'auth.status', [
      {'operation': 'delay', 'value': 300},
    ]);
    final beforeShared =
        await bridge.callEntry(plugin, 'auth.status', [{}]) as int;
    await Future.wait([
      library.syncImportedPlaylist(id),
      library.syncImportedPlaylist(anotherId),
    ]);
    expect(
      await bridge.callEntry(plugin, 'auth.status', [{}]),
      beforeShared + 1,
      reason:
          'two playlists sharing a source/context consult the provider once',
    );
    await bridge.callEntry(plugin, 'auth.status', [
      {'operation': 'delay', 'value': 0},
    ]);
    await library.deletePlaylist(anotherId);

    // A second source is queued behind an actual busy native plugin request.
    final secondSheet = await sheet('second');
    await library.saveImportedPlaylist(secondSheet);
    final beforeQueue = await rows();
    await bridge.callEntry(plugin, 'auth.status', [
      {'operation': 'hold', 'value': true},
    ]);
    final logCount =
        (await bridge.callEntry(plugin, '__hostLogs', []) as List).length;
    final queued = library.syncImportedPlaylist(id);
    final queuedRejected = expectLater(
      queued,
      throwsA(anyOf(isA<StateError>(), isA<RustBridgeException>())),
    );
    var entered = false;
    for (var i = 0; i < 100 && !entered; i++) {
      final logs = await bridge.callEntry(plugin, '__hostLogs', []) as List;
      entered = logs
          .skip(logCount)
          .any((log) => log.toString().contains('entered first'));
      if (!entered) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
    expect(entered, true);
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    await queuedRejected;
    final profile = await bridge.startupProfile();
    expect(
      (profile['runtimeStates'] as Map).values.single['state'],
      'pending',
      reason: 'old queued source cannot wake a new context',
    );
    expect(await rows(), beforeQueue);
    await library.syncImportedPlaylist(id);
    expect(
      await bridge.callEntry(plugin, 'auth.status', [{}]),
      2,
      reason: 'only two fresh sources execute',
    );
    expect(await rows(), beforeQueue);
    final metadata = jsonDecode(
      (await db.database.query(
            'playlists',
            where: 'id=?',
            whereArgs: [id],
          )).single['metadata_json']
          as String,
    ) as Map;
    expect(metadata.containsKey('permit'), false);
    expect(metadata.containsKey('session'), false);
    final backup = await library.exportBackup();
    expect(backup, isNot(contains('cloudLibrary')));
    expect(backup, isNot(contains('workspacePermit')));
  });
}
