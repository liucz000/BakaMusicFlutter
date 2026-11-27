import 'support/v2_fixture.dart';

import 'dart:async';
import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('original plugin permit survives dispatch delay and cancellation never disables installed plugins', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    final binding = WorkspacePluginBinding(policy: policy, bridge: bridge);
    addTearDown(() async {
      await policy.fault();
      binding.dispose();
      policy.dispose();
    });
    expect(
      () => WorkspacePluginBinding(policy: policy, bridge: bridge),
      throwsStateError,
    );
    await expectLater(
      bridge.importPlugin('denied.js', "module.exports={platform:'Denied'}"),
      throwsA(isA<RustBridgeException>()),
    );
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    await bridge.importPlugin(
      'lease.js',
      v2Fixture(
        id: 'fixture.lease',
        name: 'Lease',
        capabilities: ['search'],
        prelude: 'let count=0;',
        handlers: 'search:async()=>({items:[{id: ++count}],nextCursor:null})',
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    final original = prefs.getString('plugins.registry.v2')!;
    final installed = bridge.installedPlugins;
    final permit = await policy.acquire(WorkspaceNetworkCapability.plugin);
    await binding.restore(permit);
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    await expectLater(binding.restore(permit), throwsStateError);
    await expectLater(
      bridge.restorePlugins(workspacePermit: permit.toNativeToken()),
      throwsStateError,
    );
    expect(prefs.getString('plugins.registry.v2'), original);
    expect(bridge.installedPlugins, installed);
    expect(bridge.startupPluginError, isNull);
    expect(
      (await bridge.callEntry('fixture.lease', 'search', [{}])
          as Map)['items'][0]['id'],
      1,
    );

    final provider = bridge.pluginPermitProvider!;
    final captured = Completer<Map<String, dynamic>>();
    final release = Completer<void>();
    bridge.pluginPermitProvider = () async {
      final token = (await policy.acquire(WorkspaceNetworkCapability.plugin))
          .toNativeToken();
      captured.complete(token);
      await release.future;
      return token;
    };
    final restore = bridge.restorePlugins();
    final failed = expectLater(restore, throwsStateError);
    await captured.future;
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    release.complete();
    await failed;
    bridge.pluginPermitProvider = provider;
    expect(prefs.getString('plugins.registry.v2'), original);
    expect(
      (jsonDecode(prefs.getString('plugins.registry.v2')!) as Map)['plugins']
          as List,
      everyElement(containsPair('enabled', 'true')),
    );
    expect(bridge.startupPluginError, isNull);
    expect(
      (await bridge.callEntry('fixture.lease', 'search', [{}])
          as Map)['items'][0]['id'],
      1,
    );
    final fresh = await policy.acquire(WorkspaceNetworkCapability.plugin);
    await binding.restore(fresh);
    expect(
      (await bridge.callEntry('fixture.lease', 'search', [{}])
          as Map)['items'][0]['id'],
      1,
    );
    expect(binding.dispose, throwsStateError);
    final runtime = WorkspaceRuntime(
      policy: policy,
      onlineSteps: [binding.runtimeStep()],
    );
    try {
      await runtime.switchMode(WorkspaceMode.local);
      for (var cycle = 0; cycle < 2; cycle++) {
        await runtime.switchMode(WorkspaceMode.online);
        final profile =
            await bridge.callEntry('', '__startupProfile', []) as Map;
        final id = bridge.pluginFor('fixture.lease')!.id;
        expect(profile['runtimeStates'][id]['state'], 'pending');
        expect(
          (await bridge.callEntry('fixture.lease', 'search', [{}])
              as Map)['items'][0]['id'],
          1,
        );
        await runtime.switchMode(WorkspaceMode.local);
        expect(runtime.mode, WorkspaceMode.local);
        expect(runtime.hasPendingCleanup, false);
      }
    } finally {
      await runtime.close();
      runtime.dispose();
    }
  });
}
