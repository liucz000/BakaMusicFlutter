import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/plugin_discovery.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'global order persists, retains disabled slots and survives updates',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      for (final name in ['Zulu', 'Alpha', 'Middle']) {
        await bridge.importPlugin('$name.js', '''
// @baka-provider 2
let count=0;module.exports={manifest:{apiVersion:2,kind:'provider',author:'Tests',sourceId:'fixture.v1',id:'test.${name.toLowerCase()}',name:'$name',version:'1.0.0',capabilities:['search','auth.status'],supportedSearchType:['music','album']},handlers:{search:async()=>({items:[{id:++count}],nextCursor:null}),auth:{status:()=>count}}};
''');
      }
      final ids = {for (final p in bridge.pluginCatalog) p.displayName: p.id};
      expect(bridge.platforms, ['test.zulu', 'test.alpha', 'test.middle']);
      await bridge.callEntry('test.zulu', 'search', [
        {'query': 'x'},
      ]);
      final revision = bridge.catalogRevision.value;
      final saving = bridge.reorderPlugins([
        ids['Middle']!,
        ids['Zulu']!,
        ids['Alpha']!,
      ]);
      expect(bridge.platforms, ['test.middle', 'test.zulu', 'test.alpha']);
      await saving;
      expect(bridge.catalogRevision.value, revision + 1);
      expect(
        PluginDiscovery(bridge).searchablePlatforms(SearchKind.album),
        bridge.platforms,
      );
      expect(
        await bridge.callEntry('test.zulu', 'auth.status', [{}]),
        1,
        reason: 'Sorting must retain plugin runtime state',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        ((jsonDecode(prefs.getString('plugins.registry.v2')!) as Map)['plugins']
                as List)
            .map((p) => p['id']),
        [ids['Middle'], ids['Zulu'], ids['Alpha']],
      );
      await bridge.setPluginEnabled(ids['Zulu']!, false);
      await bridge.reorderPlugins([
        ids['Alpha']!,
        ids['Zulu']!,
        ids['Middle']!,
      ]);
      expect(bridge.platforms, ['test.alpha', 'test.middle']);
      await bridge.restorePlugins();
      await bridge.setPluginEnabled(ids['Zulu']!, true);
      expect(bridge.platforms, ['test.alpha', 'test.zulu', 'test.middle']);
      await bridge.importPlugin(
        'Zulu.js',
        "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',author:'Tests',sourceId:'fixture.v1',id:'test.zulu',name:'Zulu',version:'1.1.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}",
      );
      expect(bridge.platforms, ['test.alpha', 'test.zulu', 'test.middle']);
      await expectLater(
        bridge.reorderPlugins([ids['Alpha']!, ids['Alpha']!, ids['Middle']!]),
        throwsArgumentError,
      );
      expect(bridge.platforms, ['test.alpha', 'test.zulu', 'test.middle']);
    },
  );
}
