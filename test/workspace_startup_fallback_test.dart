import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_application.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('remembered-online failure falls back only after actual owners have stopped', () async {
    SharedPreferences.setMockInitialValues({
      WorkspaceService.preferenceKey: jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'rememberLast',
        'lastMode': 'online',
      }),
    });
    final policy = await WorkspaceService.open(localBootstrap: true);
    final bridge = RustBridge.instance;
    var fail = true, starts = 0, stops = 0;
    final application = WorkspaceApplication.attach(
      policy: policy,
      bridge: bridge,
      downloads: WorkspaceStartupStep(
        WorkspaceNetworkCapability.download,
        (_, _) async {
          starts++;
          if (fail) throw StateError('fixture unavailable');
        },
        stop: () async {
          stops++;
        },
      ),
    );
    try {
      await application.activateStartup();
      expect(starts, 1);
      expect(stops, 1);
      expect(application.runtime.operational, true);
      expect(application.runtime.hasPendingCleanup, false);
      expect(application.runtime.mode, WorkspaceMode.local);
      expect(application.runtime.error, isNotNull);
      expect(policy.snapshot!.networkAllowed, false);
      expect(policy.snapshot!.onlineUnlocked, true);
      final saved = jsonDecode(
        (await SharedPreferences.getInstance()).getString(
          WorkspaceService.preferenceKey,
        )!,
      ) as Map;
      expect(saved['startupMode'], 'rememberLast');
      expect(saved['lastMode'], 'local');
      expect(bridge.pluginPermitProvider, isNotNull);
      expect(bridge.libraryPermitProvider, isNotNull);
      await expectLater(
        bridge.capturePluginPermit(),
        throwsA(
          isA<RustBridgeException>().having(
            (e) => e.message,
            'native revocation',
            contains('workspace_network_disabled'),
          ),
        ),
      );
      fail = false;
      await application.runtime.switchMode(WorkspaceMode.online);
      expect(starts, 2);
      expect(application.runtime.mode, WorkspaceMode.online);
      expect(application.runtime.error, isNull);
    } finally {
      await application.close();
      application.dispose();
      policy.dispose();
    }
  });
}
