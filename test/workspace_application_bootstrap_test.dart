import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_application.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('production owner attaches locally without erasing remembered online startup', () async {
    final saved = jsonEncode({
      'version': 1,
      'onlineUnlocked': true,
      'startupMode': 'rememberLast',
      'lastMode': 'online',
    });
    SharedPreferences.setMockInitialValues({
      WorkspaceService.preferenceKey: saved,
    });
    final policies = await Future.wait([
      WorkspaceService.open(localBootstrap: true),
      WorkspaceService.open(localBootstrap: true),
    ]);
    final policy = policies.first;
    expect(identical(policy, policies.last), true);
    expect(policy.snapshot!.activeMode, WorkspaceMode.local);
    expect(policy.snapshot!.startupTarget, WorkspaceMode.online);
    expect(policy.snapshot!.networkAllowed, false);
    await expectLater(WorkspaceService.open(), throwsStateError);
    expect(
      jsonDecode(
        (await SharedPreferences.getInstance()).getString(
          WorkspaceService.preferenceKey,
        )!,
      ),
      jsonDecode(saved),
    );
    final bridge = RustBridge.instance;
    var starts = 0, stops = 0;
    var localRestored = false;
    final application = WorkspaceApplication.attach(
      policy: policy,
      bridge: bridge,
      downloads: WorkspaceStartupStep(
        WorkspaceNetworkCapability.download,
        (_, permit) async {
          expect(localRestored, true);
          expect(
            await policy.isCurrent(permit, WorkspaceNetworkCapability.download),
            true,
          );
          starts++;
        },
        stop: () async {
          stops++;
        },
      ),
    );
    try {
      expect(starts, 0);
      expect(application.runtime.mode, WorkspaceMode.local);
      expect(bridge.pluginPermitProvider, isNotNull);
      expect(bridge.libraryPermitProvider, isNotNull);
      localRestored = true;
      await application.activateStartup();
      expect(starts, 1);
      expect(application.runtime.mode, WorkspaceMode.online);
      expect(
        jsonDecode(
          (await SharedPreferences.getInstance()).getString(
            WorkspaceService.preferenceKey,
          )!,
        )['lastMode'],
        'online',
      );
      await application.close();
      expect(stops, 1);
      expect(policy.nativeFaultConfirmed, true);
      expect(
        jsonDecode(
          (await SharedPreferences.getInstance()).getString(
            WorkspaceService.preferenceKey,
          )!,
        )['lastMode'],
        'online',
      );
    } finally {
      await application.close();
      application.dispose();
      policy.dispose();
    }
  });
}
