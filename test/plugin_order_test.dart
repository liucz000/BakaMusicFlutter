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
let count=0; module.exports={platform:'$name',supportedSearchType:['music','album'],
search:async()=>({isEnd:true,data:[{id:++count}]}), counter:()=>count};
''');
      }
      final ids = {for (final p in bridge.pluginCatalog) p.platform: p.id};
      expect(bridge.platforms, ['Zulu', 'Alpha', 'Middle']);
      await bridge.callEntry('Zulu', 'search', []);
      final revision = bridge.catalogRevision.value;
      final saving = bridge.reorderPlugins([
        ids['Middle']!,
        ids['Zulu']!,
        ids['Alpha']!,
      ]);
      expect(bridge.platforms, ['Middle', 'Zulu', 'Alpha']);
      await saving;
      expect(bridge.catalogRevision.value, revision + 1);
      expect(
        PluginDiscovery(bridge).searchablePlatforms(SearchKind.album),
        bridge.platforms,
      );
      expect(
        await bridge.callEntry('Zulu', 'counter', []),
        1,
        reason: 'Sorting must retain plugin runtime state',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        (jsonDecode(prefs.getString('plugins.sources.v1')!) as List).map(
          (p) => p['platform'],
        ),
        [ids['Middle'], ids['Zulu'], ids['Alpha']],
      );
      await bridge.setPluginEnabled(ids['Zulu']!, false);
      await bridge.reorderPlugins([
        ids['Alpha']!,
        ids['Zulu']!,
        ids['Middle']!,
      ]);
      expect(bridge.platforms, ['Alpha', 'Middle']);
      await bridge.restorePlugins();
      await bridge.setPluginEnabled(ids['Zulu']!, true);
      expect(bridge.platforms, ['Alpha', 'Zulu', 'Middle']);
      await bridge.importPlugin(
        'Zulu.js',
        "module.exports={platform:'Zulu',search:async()=>({data:[]})}",
      );
      expect(bridge.platforms, ['Alpha', 'Zulu', 'Middle']);
      await expectLater(
        bridge.reorderPlugins([ids['Alpha']!, ids['Alpha']!, ids['Middle']!]),
        throwsArgumentError,
      );
      expect(bridge.platforms, ['Alpha', 'Zulu', 'Middle']);
    },
  );
}
