import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('policy-first startup leaves saved plugin code and metadata untouched', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) {
      requests++;
      request.response.close();
    });
    final registry = jsonEncode([
      {
        'platform': 'startup-probe',
        'source':
            '''
const axios = require('axios');
axios.get('http://127.0.0.1:${server.port}/startup');
throw Error('saved plugin executed before policy');
''',
      },
    ]);
    SharedPreferences.setMockInitialValues({
      'plugins.sources.v1': registry,
      'plugins.selectedLx': 'keep-legacy-selection',
      // Neither malformed plugin-network preferences nor corrupt device policy
      // should activate a producer or mutate the old online namespace.
      'lx.network.v1': 42,
      WorkspaceService.preferenceKey: 'broken',
    });
    final owners = await Future.wait([
      WorkspaceService.open(),
      WorkspaceService.open(),
    ]);
    final owner = owners.first;
    expect(owners.last, same(owner));
    expect(await WorkspaceService.open(), same(owner));
    expect(owner.operational, isTrue);
    expect(owner.snapshot!.activeMode, WorkspaceMode.local);
    expect(owner.snapshot!.recoveredInvalidPreferences, isTrue);
    await expectLater(
      owner.acquire(WorkspaceNetworkCapability.plugin),
      throwsA(isA<RustBridgeException>()),
    );
    final bridge = RustBridge.instance;
    expect(await RustBridge.ensureCore(), same(bridge));
    expect(bridge.pluginCatalog, isEmpty);
    expect(bridge.installedPlugins, isEmpty);
    expect(bridge.startupPluginError, isNull);
    expect((await bridge.startupProfile())['runtimeStates'], isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('plugins.sources.v1'), registry);
    expect(prefs.getString('plugins.selectedLx'), 'keep-legacy-selection');
    expect(prefs.get('lx.network.v1'), 42);
    await expectLater(RustBridge.ensure({}), throwsStateError);
    expect(requests, 0);
  });
}
