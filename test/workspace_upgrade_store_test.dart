import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_upgrade_notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('device notice reads legacy data offline and changes only its acknowledgement', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-upgrade-notice-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    final database = await LibraryDb.open();
    final legacy = jsonEncode({
      'queue': [
        {
          'platform': 'legacy',
          'raw': {'id': 1, 'title': 'Private legacy title'},
        },
      ],
      'index': 0,
    });
    final plugins = jsonEncode([
      {'script': "throw new Error('must not run')"},
    ]);
    SharedPreferences.setMockInitialValues({
      'player.state.v1': legacy,
      'plugins.sources.v1': plugins,
      WorkspaceService.preferenceKey: 'broken workspace preferences',
    });
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge, localBootstrap: true);
    await policy.restore();
    addTearDown(() async {
      policy.dispose();
      await database.database.close();
      await directory.delete(recursive: true);
    });
    final before = await File(database.database.path).readAsBytes();
    final store = WorkspaceUpgradeNoticeStore.device();
    expect(await store.shouldShow(), true);
    expect(policy.snapshot!.networkAllowed, false);
    expect(policy.snapshot!.onlineUnlocked, false);
    expect(await File(database.database.path).readAsBytes(), before);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('player.state.v1'), legacy);
    expect(prefs.getString('plugins.sources.v1'), plugins);
    expect(prefs.containsKey(WorkspaceUpgradeNoticeStore.preferenceKey), false);
    await store.acknowledge();
    expect(await WorkspaceUpgradeNoticeStore.device().shouldShow(), false);
    expect(prefs.getString('player.state.v1'), legacy);
    expect(prefs.getString('plugins.sources.v1'), plugins);
    expect(policy.snapshot!.networkAllowed, false);
    // Fresh, malformed preferences do not produce a false preservation message.
    await prefs.remove(WorkspaceUpgradeNoticeStore.preferenceKey);
    await prefs.setString('player.state.v1', 'broken');
    await prefs.setBool('plugins.sources.v1', true);
    expect(await store.shouldShow(), false);
    expect(prefs.getBool(WorkspaceUpgradeNoticeStore.preferenceKey), true);
    // An existing library alone still triggers the same generic notice.
    await prefs.remove(WorkspaceUpgradeNoticeStore.preferenceKey);
    await database.database.insert('favorites', {
      'provider_id': 'legacy',
      'track_key': '1',
      'track_json': '{}',
      'added_at': 0,
    });
    expect(await store.shouldShow(), true);
    expect(
      (await database.database.query('favorites')).single['track_key'],
      '1',
    );
  });
}
