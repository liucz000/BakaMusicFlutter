import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _lxScript(String name, {String version = '1'}) =>
    '''
/**
 * @name $name
 * @version $version
 * @description $name details
 */
// Deliberately hide the LX global from the source-text detection hints.
const api = globalThis['l' + 'x'];
api.on('request', async () => 'https://example.test/$name/$version');
api.send('inited', {sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'LX activation migrates, imports off, switches exclusively and persists',
    () async {
      SharedPreferences.setMockInitialValues({
        'plugins.selectedLx': 'legacy-b',
        'plugins.sources.v1': jsonEncode([
          {
            'platform': 'native',
            'name': 'native.js',
            'kind': 'native',
            'enabled': 'true',
            'source': "module.exports={platform:'QQ音乐',supportedQualities:['128k'],search:async()=>({data:[]}),getMediaSource:async()=>({url:'https://example.test/native'})};",
          },
          for (final name in ['legacy-a', 'legacy-b'])
            {
              'platform': name,
              'name': '$name.js',
              'kind': 'lx',
              'enabled': 'true',
              'source': _lxScript(name),
            },
        ]),
      });
      final bridge = await RustBridge.ensure({});
      final prefs = await SharedPreferences.getInstance();
      final track = Track(platform: 'QQ音乐', id: 42, title: 'Song');

      Map<String, String> record(String id) => bridge.installedPlugins
          .singleWhere((plugin) => plugin['platform'] == id);
      String idFor(String name) => bridge.installedPlugins.singleWhere(
        (plugin) =>
            bridge.installedPluginInfo(plugin['platform']!)?.platform == name,
      )['platform']!;
      Future<void> expectRoute(String? lxId, String suffix) async {
        final enabledLx = bridge.installedPlugins.where(
          (plugin) => plugin['kind'] == 'lx' && plugin['enabled'] != 'false',
        );
        expect(
          enabledLx.map((plugin) => plugin['platform']),
          lxId == null ? isEmpty : [lxId],
        );
        expect(bridge.selectedLxId, lxId);
        expect(
          bridge.pluginCatalog
              .where((plugin) => plugin.kind == 'lx')
              .map((p) => p.id),
          lxId == null ? isEmpty : [lxId],
        );
        expect(bridge.platforms, ['QQ音乐']);
        expect((await bridge.getMediaSource(track)).url, endsWith(suffix));
        final resolved = await bridge.resolvePlayback(
          track,
          preferred: '128k',
          fallback: false,
        );
        expect((resolved['source'] as Map)['url'], endsWith(suffix));
        expect(
          jsonDecode(prefs.getString('plugins.sources.v1')!),
          bridge.installedPlugins,
        );
      }

      // Both startup paths migrate the old separate selection to enabled flags.
      await expectRoute('legacy-b', '/legacy-b/1');
      expect(record('legacy-a')['enabled'], 'false');
      expect(prefs.containsKey('plugins.selectedLx'), isFalse);
      await bridge.setPluginEnabled('legacy-b', false);
      await expectRoute(null, '/native');
      await bridge.restorePlugins();
      await expectRoute(null, '/native');
      for (final name in ['legacy-a', 'legacy-b']) {
        await bridge.removePlugin(name);
      }

      await bridge.importPlugin('first.js', _lxScript('First'));
      final first = idFor('First');
      expect(record(first)['enabled'], 'false');
      expect(bridge.installedPluginInfo(first)?.description, 'First details');
      expect(record(first)['lazySnapshot'], isNotEmpty);
      await expectRoute(null, '/native');
      await bridge.importPlugin('second.js', _lxScript('Second'), kind: 'lx');
      final second = idFor('Second');
      expect(record(second)['enabled'], 'false');
      await expectRoute(null, '/native');

      await bridge.setPluginEnabled(first, true);
      await expectRoute(first, '/First/1');
      await bridge.setPluginEnabled(second, true);
      await expectRoute(second, '/Second/1');
      expect(record(first)['enabled'], 'false');
      await bridge.restorePlugins();
      await expectRoute(second, '/Second/1');

      // Reordering, updates and new imports never activate a different LX.
      await bridge.reorderPlugins([second, 'native', first]);
      await bridge.importPlugin('third.js', _lxScript('Third'));
      final third = idFor('Third');
      expect(record(third)['enabled'], 'false');
      await expectRoute(second, '/Second/1');
      await bridge.importPlugin('first.js', _lxScript('First', version: '2'));
      expect(record(first)['enabled'], 'false');
      expect(bridge.installedPluginInfo(first)?.version, '2');
      await bridge.importPlugin(
        'second.js',
        _lxScript('Second', version: '2'),
        kind: 'lx',
      );
      await expectRoute(second, '/Second/2');

      // An invalid import is rejected even though LX imports start disabled.
      final beforeInvalidImport = prefs.getString('plugins.sources.v1');
      await expectLater(
        bridge.importPlugin(
          'broken.js',
          "throw Error('broken LX')",
          kind: 'lx',
        ),
        throwsA(isA<RustBridgeException>()),
      );
      expect(prefs.getString('plugins.sources.v1'), beforeInvalidImport);
      await expectRoute(second, '/Second/2');

      // A failed switch retains both the old runtime and its persisted flags.
      await prefs.setString(
        'plugins.sources.v1',
        jsonEncode([
          for (final plugin in bridge.installedPlugins)
            if (plugin['platform'] == first)
              {...plugin, 'source': "throw Error('broken replacement')"}
            else
              plugin,
        ]),
      );
      await bridge.restorePlugins();
      final beforeFailedSwitch = prefs.getString('plugins.sources.v1');
      await expectLater(
        bridge.setPluginEnabled(first, true),
        throwsA(isA<RustBridgeException>()),
      );
      expect(prefs.getString('plugins.sources.v1'), beforeFailedSwitch);
      await expectRoute(second, '/Second/2');

      await bridge.setPluginEnabled(second, false);
      await expectRoute(null, '/native');
      await bridge.restorePlugins();
      await expectRoute(null, '/native');
      await bridge.setPluginEnabled(third, true);
      await bridge.removePlugin(third);
      await expectRoute(null, '/native');

      // A stale legacy selection must not resurrect a disabled plugin.
      await bridge.setPluginEnabled(second, true);
      await prefs.setString('plugins.selectedLx', first);
      await bridge.restorePlugins();
      await expectRoute(null, '/native');
      expect(prefs.containsKey('plugins.selectedLx'), isFalse);
    },
  );
}
