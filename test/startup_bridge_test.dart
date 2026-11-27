import 'dart:io';
import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('concurrent bootstrap shares engine and preserves invalid registry without partial activation', () async {
    final support = await Directory.systemTemp.createTemp('baka-startup-');
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _StartupPaths(support.path);
    addTearDown(() async {
      PathProviderPlatform.instance = previousPaths;
      await support.delete(recursive: true);
    });
    const good = '''// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.startup.good',sourceId:'startup.v1',name:'Good',author:'Fixture author',version:'2.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}};
''';
    const disabled = '''// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.startup.disabled',sourceId:'startup.v1',name:'Disabled',author:'Fixture author',version:'2.0.0',capabilities:['search']},handlers:{search:()=>{throw Error('disabled handler must not execute')}}};
''';
    final registry = {
      'version': 2,
      'bindings': [],
      'plugins': [
        {'id': 'test.startup.good', 'source': good, 'enabled': 'true'},
        {
          'id': 'test.startup.broken',
          'source': "// @baka-provider 2\nthrow Error('broken startup plugin')",
          'enabled': 'true',
        },
        {'id': 'test.startup.disabled', 'source': disabled, 'enabled': 'false'},
      ],
    };
    final original = jsonEncode(registry);
    SharedPreferences.setMockInitialValues({'plugins.registry.v2': original});
    final bridges = await Future.wait([
      RustBridge.ensure({}),
      RustBridge.ensure({}),
    ]);
    final bridge = bridges.first;
    expect(bridges.last, same(bridge));
    expect(
      bridge.pluginCatalog,
      isEmpty,
      reason: 'A failed candidate registry cannot partially activate its good package',
    );
    expect(bridge.startupPluginError, contains('broken startup plugin'));
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('plugins.registry.v2'),
      original,
      reason: 'Failure must retain the recoverable persisted registry',
    );
    await bridge.importPlugin('good.js', good);
    expect(bridge.pluginCatalog.single.id, 'test.startup.good');
    expect(bridge.pluginCatalog.single.displayName, 'Good');
    expect(
      (await bridge.search('test.startup.good', 'hello', null)).$2,
      isNull,
    );
  });
}

class _StartupPaths extends PathProviderPlatform {
  _StartupPaths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}
