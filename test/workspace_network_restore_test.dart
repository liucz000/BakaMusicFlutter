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
    expect(bridge.pluginProxyUrl, '');
    expect(bridge.pluginProbeMedia, false);
    await expectLater(
      bridge.configurePluginNetwork(proxyUrl: '', probeMedia: false),
      throwsA(isA<RustBridgeException>()),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('lx.network.v1'), saved);
    expect(prefs.containsKey('plugins.network.v2'), isFalse);
    await policy.unlock(confirmed: true);
    await runtime.switchMode(WorkspaceMode.online);
    expect(bridge.pluginProxyUrl, 'http://127.0.0.1:9');
    expect(bridge.pluginProbeMedia, true);
    expect(prefs.getString('plugins.network.v2'), saved);
    expect(prefs.getString('lx.network.v1'), saved);
    final original = await policy.acquire(WorkspaceNetworkCapability.plugin);
    await runtime.switchMode(WorkspaceMode.local);
    await prefs.setString(
      'plugins.network.v2',
      jsonEncode({'proxyUrl': 'file:///invalid', 'probeMedia': true}),
    );
    await runtime.switchMode(WorkspaceMode.online);
    expect(bridge.pluginProxyUrl, '');
    expect(bridge.pluginProbeMedia, true);
    final damaged = prefs.getString('plugins.network.v2');
    await expectLater(
      bridge.restorePluginNetwork(workspacePermit: original.toNativeToken()),
      throwsStateError,
    );
    expect(prefs.getString('plugins.network.v2'), damaged);
    expect(bridge.pluginProxyUrl, '');
    await bridge.configurePluginNetwork(proxyUrl: '', probeMedia: false);
    expect(bridge.pluginProbeMedia, false);
    expect(jsonDecode(prefs.getString('plugins.network.v2')!), {
      'proxyUrl': '',
      'probeMedia': false,
    });
    await runtime.switchMode(WorkspaceMode.local);
    await prefs.setString('plugins.network.v2', '{damaged');
    await runtime.switchMode(WorkspaceMode.online);
    expect(bridge.pluginProxyUrl, '');
    expect(bridge.pluginProbeMedia, false);
    expect(prefs.getString('plugins.network.v2'), '{damaged');
  });
}
