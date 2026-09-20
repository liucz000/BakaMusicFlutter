import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'remember-online restores policy but leaves producers deferred',
    () async {
      SharedPreferences.setMockInitialValues({
        WorkspaceService.preferenceKey: jsonEncode({
          'version': 1,
          'onlineUnlocked': true,
          'startupMode': 'rememberLast',
          'lastMode': 'online',
        }),
        'plugins.sources.v1': 'damaged registry is not parsed at core startup',
      });
      final owner = await WorkspaceService.open();
      expect(owner.snapshot!.activeMode, WorkspaceMode.online);
      expect(owner.snapshot!.networkAllowed, isTrue);
      expect(RustBridge.instance.pluginCatalog, isEmpty);
      expect(RustBridge.instance.startupPluginError, isNull);
      expect(
        (await RustBridge.instance.startupProfile())['runtimeStates'],
        isEmpty,
      );
      final permit = await owner.acquire(WorkspaceNetworkCapability.plugin);
      expect(
        await owner.isCurrent(permit, WorkspaceNetworkCapability.plugin),
        isTrue,
      );
    },
  );
}
