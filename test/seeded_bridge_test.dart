import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('bootstrap rejects implicit sources and explicit V2 import retains identity', () async {
    SharedPreferences.setMockInitialValues({});
    await expectLater(
      RustBridge.ensure({'seed': "throw Error('must not execute')"}),
      throwsArgumentError,
    );
    expect(RustBridge.isReady, isFalse);
    final bridge = await RustBridge.ensure({});
    const source = '''// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.seed.provider',sourceId:'seed.v1',name:'Seed',author:'Fixture author',version:'2.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}};
''';
    await bridge.importPlugin('seed.js', source);
    expect(bridge.pluginCatalog.single.id, 'test.seed.provider');
    expect(bridge.pluginCatalog.single.displayName, 'Seed');
    expect(bridge.platforms, ['test.seed.provider']);
    expect(
      (await bridge.search('test.seed.provider', 'hello', null)).$2,
      isNull,
    );
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('plugins.registry.v2')!) as Map;
    expect(saved['version'], 2);
    expect((saved['plugins'] as List).single['id'], 'test.seed.provider');
  });
}
