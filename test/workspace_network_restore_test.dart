import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('online entry restores saved network policy and rejects old restore permits', () async {
    final saved = jsonEncode({
      'proxyUrl': 'http://127.0.0.1:9',
      'probeMedia': true,
    });
    SharedPreferences.setMockInitialValues({'lx.network.v1': saved});
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    final binding = WorkspacePluginBinding(policy: policy, bridge: bridge);
    final runtime = WorkspaceRuntime(
      policy: policy,
      onlineSteps: [binding.runtimeStep()],
    );
    addTearDown(() async {
      await runtime.close();
      binding.dispose();
      runtime.dispose();
      policy.dispose();
    });
    expect(bridge.lxProxyUrl, '');
    expect(bridge.lxProbeMedia, false);
    await expectLater(
      bridge.configureLxNetwork(proxyUrl: '', probeMedia: false),
      throwsA(isA<RustBridgeException>()),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('lx.network.v1'), saved);
    await policy.unlock(confirmed: true);
    await runtime.switchMode(WorkspaceMode.online);
    expect(bridge.lxProxyUrl, 'http://127.0.0.1:9');
    expect(bridge.lxProbeMedia, true);
    final original = await policy.acquire(WorkspaceNetworkCapability.plugin);
    await runtime.switchMode(WorkspaceMode.local);
    await prefs.setString(
      'lx.network.v1',
      jsonEncode({'proxyUrl': 'file:///invalid', 'probeMedia': true}),
    );
    await runtime.switchMode(WorkspaceMode.online);
    expect(bridge.lxProxyUrl, '');
    expect(bridge.lxProbeMedia, true);
    final damaged = prefs.getString('lx.network.v1');
    await expectLater(
      bridge.restoreLxNetwork(workspacePermit: original.toNativeToken()),
      throwsStateError,
    );
    expect(prefs.getString('lx.network.v1'), damaged);
    expect(bridge.lxProxyUrl, '');
    await bridge.configureLxNetwork(proxyUrl: '', probeMedia: false);
    expect(bridge.lxProbeMedia, false);
    expect(jsonDecode(prefs.getString('lx.network.v1')!), {
      'proxyUrl': '',
      'probeMedia': false,
    });
    await runtime.switchMode(WorkspaceMode.local);
    await prefs.setString('lx.network.v1', '{damaged');
    await runtime.switchMode(WorkspaceMode.online);
    expect(bridge.lxProxyUrl, '');
    expect(bridge.lxProbeMedia, false);
    expect(prefs.getString('lx.network.v1'), '{damaged');
  });
}
