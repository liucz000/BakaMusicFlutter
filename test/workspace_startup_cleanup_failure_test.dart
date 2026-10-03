import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_application.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('remembered-online bootstrap does not hide failed producer cleanup as local success', () async {
    SharedPreferences.setMockInitialValues({
      WorkspaceService.preferenceKey: jsonEncode({
        'version': 1,
        'onlineUnlocked': true,
        'startupMode': 'rememberLast',
        'lastMode': 'online',
      }),
    });
    final policy = await WorkspaceService.open(localBootstrap: true);
    var stopFails = true, stops = 0;
    final application = WorkspaceApplication.attach(
      policy: policy,
      bridge: RustBridge.instance,
      downloads: WorkspaceStartupStep(
        WorkspaceNetworkCapability.download,
        (_, _) async {
          throw StateError('fixture partially started');
        },
        stop: () async {
          stops++;
          if (stopFails) throw StateError('fixture stop failed');
        },
      ),
    );
    try {
      await expectLater(
        application.activateStartup(),
        throwsA(isA<WorkspaceRuntimeFailure>()),
      );
      expect(stops, 1);
      expect(application.runtime.operational, false);
      expect(application.runtime.hasPendingCleanup, true);
      expect(policy.nativeFaultConfirmed, true);
      expect(policy.snapshot!.networkAllowed, false);
      expect(RustBridge.instance.pluginPermitProvider, isNotNull);
    } finally {
      stopFails = false;
      await application.close();
      expect(stops, 2);
      application.dispose();
      policy.dispose();
    }
  });
}
