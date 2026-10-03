import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_online_steps.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String source(String version, String url) =>
    '''
/**
 * @name Fixture
 * @version $version
 */
lx.on('request', () => 'https://example.test/audio');
lx.send('updateAlert', {updateUrl:${jsonEncode(url)}});
lx.send('inited', {sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'managed LX update stops before response and old poll cannot adopt reentry',
    () async {
      SharedPreferences.setMockInitialValues({});
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final url = 'http://127.0.0.1:${origin.port}/update.js';
      var requests = 0;
      final accepted = Completer<void>();
      final release = Completer<void>();
      final responses = origin.listen((request) async {
        requests++;
        if (!accepted.isCompleted) accepted.complete();
        if (requests == 1) await release.future;
        try {
          request.response.headers.contentType = ContentType(
            'text',
            'javascript',
            charset: 'utf-8',
          );
          request.response.write(source('2', url));
          await request.response.close();
        } on HttpException {
          // The first native request is explicitly cancelled before headers.
        }
      });
      final bridge = await RustBridge.ensureCore();
      final policy = WorkspaceService.native(bridge);
      await policy.restore();
      final plugins = WorkspacePluginBinding(policy: policy, bridge: bridge);
      final runtime = WorkspaceRuntime(
        policy: policy,
        onlineSteps: [plugins.runtimeStep(), workspaceLxUpdatesStep(bridge)],
      );
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        await runtime.close();
        runtime.dispose();
        plugins.dispose();
        policy.dispose();
        await responses.cancel();
        await origin.close(force: true);
      });
      await runtime.unlock(confirmed: true);
      await runtime.switchMode(WorkspaceMode.online);
      await bridge.importPlugin(
        'fixture.js',
        source('1', url),
        srcUrl: url,
        kind: 'lx',
      );
      final id = bridge.installedPlugins.single['platform']!;
      await bridge.setPluginEnabled(id, true);
      await bridge.callEntry(id, '__hostLogs', []);
      expect(bridge.selectedLxId, id);
      final prefs = await SharedPreferences.getInstance();
      final original = prefs.getString('plugins.sources.v1');
      final old = await policy.acquire(WorkspaceNetworkCapability.update);
      final errorBefore = bridge.lxUpdateError.value;
      final pending = bridge.processLxUpdates();
      await accepted.future.timeout(const Duration(seconds: 3));
      await runtime.switchMode(WorkspaceMode.local);
      await runtime.switchMode(WorkspaceMode.online);
      await pending.timeout(const Duration(seconds: 3));
      expect(release.isCompleted, false);
      expect(requests, 1);
      expect(prefs.getString('plugins.sources.v1'), original);
      expect(bridge.installedPluginInfo(id)!.version, '1');
      expect(bridge.lxUpdateError.value, errorBefore);
      bridge.startLxUpdates(workspacePermit: old.toNativeToken());
      await bridge.processLxUpdates();
      expect(requests, 1);
      expect(prefs.getString('plugins.sources.v1'), original);
      release.complete();
      final current = await policy.acquire(WorkspaceNetworkCapability.update);
      bridge.startLxUpdates(workspacePermit: current.toNativeToken());
      await bridge.callEntry(
        id,
        '__hostLogs',
        [],
      ); // Lazy init emits the new alert.
      await bridge.processLxUpdates();
      expect(requests, 2);
      expect(bridge.installedPluginInfo(id)!.version, '2');
      expect(bridge.selectedLxId, id);
      final persisted = prefs.getString('plugins.sources.v1')!;
      expect(persisted, isNot(contains('workspacePermit')));
      expect(persisted, isNot(contains('_pluginPermit')));
      expect(persisted, isNot(contains('_updatePermit')));
    },
  );
}
