import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('concurrent bootstrap shares fully restored engine and isolates bad plugins', () async {
    final registry = [
      {
        'platform': 'good',
        'source': "module.exports={platform:'Good',search:()=>({data:[],isEnd:true})}",
      },
      {'platform': 'broken', 'source': "throw Error('broken startup plugin')"},
      {
        'platform': 'disabled',
        'enabled': 'false',
        'source': "throw Error('must not run')",
      },
    ];
    SharedPreferences.setMockInitialValues({
      'plugins.sources.v1': jsonEncode(registry),
    });
    final bridges = await Future.wait([
      RustBridge.ensure({}),
      RustBridge.ensure({}),
    ]);
    final bridge = bridges.first;
    expect(bridges.last, same(bridge));
    expect(bridge.pluginCatalog.map((p) => p.id), ['good']);
    expect(bridge.startupPluginError, contains('broken startup plugin'));
    expect(
      bridge.installedPlugins.singleWhere(
        (p) => p['platform'] == 'broken',
      )['enabled'],
      'false',
    );
    expect(
      bridge.installedPlugins.singleWhere(
        (p) => p['platform'] == 'disabled',
      )['enabled'],
      'false',
    );
    expect((await bridge.search('Good', 'hello', 1)).$2, isTrue);
  });
}
