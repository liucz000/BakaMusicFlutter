import 'dart:io';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory storageDirectory;
  late PathProviderPlatform previousPaths;
  setUp(() async {
    storageDirectory = await Directory.systemTemp.createTemp(
      'baka-plugin-test-',
    );
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _PluginPaths(storageDirectory.path);
  });
  tearDown(() async {
    PathProviderPlatform.instance = previousPaths;
    await storageDirectory.delete(recursive: true);
  });

  test('snapshots persist, defer restoration and invalidate on mutations', () async {
    const script =
        "// @baka-provider 2\nlet n=0;module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.lazy',sourceId:'fixture.v1',name:'Lazy',author:'Tests',version:'1.0.0',capabilities:['auth.status']},handlers:{auth:{status:()=>++n}}}";
    SharedPreferences.setMockInitialValues({
      'plugins.registry.v2': jsonEncode({
        'version': 2,
        'bindings': [],
        'plugins': [
          {
            'id': 'test.lazy',
            'name': 'Lazy.js',
            'enabled': true,
            'variables': {},
            'source': script,
          },
        ],
      }),
    });
    final bridge = await RustBridge.ensure({});
    final prefs = await SharedPreferences.getInstance();
    final saved =
        (jsonDecode(prefs.getString('plugins.registry.v2')!) as Map)['plugins']
            as List;
    expect(saved.single['lazySnapshot'], isNotEmpty);
    Future<String> state() async {
      final profile = await bridge.startupProfile();
      return (profile['runtimeStates'] as Map)['test.lazy']['state'] as String;
    }

    await bridge.restorePlugins();
    expect(bridge.pluginCatalog.single.displayName, 'Lazy');
    expect(await state(), 'pending');
    await bridge.reorderPlugins(['test.lazy']);
    expect(await state(), 'pending');
    final values = await Future.wait([
      for (var i = 0; i < 8; i++)
        bridge.callEntry('test.lazy', 'auth.status', [{}]),
    ]);
    expect(values.toSet(), {1, 2, 3, 4, 5, 6, 7, 8});
    expect(await state(), 'ready');

    await bridge.setPluginVariables('test.lazy', {'key': 'changed'});
    expect(await state(), 'ready');
    expect(await bridge.callEntry('test.lazy', 'auth.status', [{}]), 1);
    await bridge.restorePlugins();
    expect(await state(), 'pending');
    await bridge.setPluginEnabled('test.lazy', false);
    expect(bridge.pluginCatalog, isEmpty);
    await bridge.setPluginEnabled('test.lazy', true);
    expect(await state(), 'pending');

    // Duplicate-platform replacement reuses the identity but validates again.
    await bridge.importPlugin('Lazy.js', script);
    expect(await state(), 'ready');
    await bridge.restorePlugins();
    expect(await state(), 'pending');
    await bridge.removePlugin('test.lazy');
    expect(bridge.pluginCatalog, isEmpty);
    expect((await bridge.startupProfile())['runtimeStates'], isEmpty);
    expect(bridge.installedPluginInfo('test.lazy'), isNull);
  });
}

class _PluginPaths extends PathProviderPlatform {
  _PluginPaths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}
