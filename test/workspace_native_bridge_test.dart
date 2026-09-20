import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'native factory uses worker-isolate bridge and device-only preferences',
    () async {
      SharedPreferences.setMockInitialValues({
        WorkspaceService.preferenceKey: 42, // damaged type, not valid JSON
        'unrelated.library.marker': 'keep',
      });
      final bridge = await RustBridge.ensure({});
      final service = WorkspaceService.native(bridge);
      addTearDown(service.dispose);
      await service.restore();
      expect(service.snapshot!.recoveredInvalidPreferences, isTrue);
      expect(service.snapshot!.activeMode, WorkspaceMode.local);
      await service.unlock(confirmed: true);
      await service.switchMode(WorkspaceMode.online);
      final ticket = await service.acquire(WorkspaceNetworkCapability.plugin);
      expect(
        await service.isCurrent(ticket, WorkspaceNetworkCapability.plugin),
        isTrue,
      );
      await service.restoreLocalOnly();
      expect(
        await service.isCurrent(ticket, WorkspaceNetworkCapability.plugin),
        isFalse,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(
          prefs.getString(WorkspaceService.preferenceKey)!,
        )['onlineUnlocked'],
        false,
      );
      expect(prefs.getString('unrelated.library.marker'), 'keep');
    },
  );
}
