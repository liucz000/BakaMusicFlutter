import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _lx = '''/**
 * @name My existing LX
 * @author Fixture author
 * @version 3.2.1
 */
lx.on(lx.EVENT_NAMES.request, ({source,action,info}) => {
 if(source !== 'tx' || action !== 'musicUrl') throw Error('wrong request');
 return 'https://example.test/original/'+info.musicInfo.songmid+'?quality='+info.type;
});
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['128k']}}});
''';
const _provider = '''// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'cc.baka.qq',sourceId:'qq.v1',name:'QQ',author:'Tests',version:'2.0.0',capabilities:['media.prepare','media.resolve']},handlers:{media:{
prepare:({entity})=>({protocol:'lx',source:'tx',musicInfo:{songmid:entity.id}}),
resolve:()=>({url:'https://example.test/own'})
}}};''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('LX upgrades unchanged logic automatically and preserves selection and updates', () async {
    SharedPreferences.setMockInitialValues({
      'plugins.sources.v1': jsonEncode([
        {
          'platform': 'selected-lx',
          'name': 'Original.js',
          'kind': 'lx',
          'source': _lx,
        },
        {
          'platform': 'disabled-lx',
          'name': 'Stopped.js',
          'kind': 'lx',
          'enabled': false,
          'source': "throw Error('disabled source executed')",
        },
        {
          'platform': 'broken-lx',
          'name': 'Broken.js',
          'kind': 'lx',
          'source': 'const = ;',
        },
        {
          'platform': 'stopped-valid-lx',
          'name': 'Stopped valid.js',
          'kind': 'lx',
          'enabled': false,
          'source': _lx,
        },
      ]),
      'plugins.selectedLx': 'selected-lx',
    });
    final bridge = await RustBridge.ensure({});
    expect(bridge.startupPluginError, isNull);
    expect(bridge.legacyPlugins.single['id'], 'broken-lx');
    expect(bridge.installedPlugins, hasLength(3));
    final selected = bridge.installedPlugins.singleWhere(
      (row) => row['legacyLxId'] == 'selected-lx',
    );
    final stopped = bridge.installedPlugins.singleWhere(
      (row) => row['legacyLxId'] == 'disabled-lx',
    );
    expect(selected['source'], contains(jsonEncode(_lx)));
    expect(stopped['enabled'], 'false');
    expect(bridge.pluginFor(stopped['id']!), isNull);
    await expectLater(
      bridge.setPluginEnabled(stopped['id']!, true),
      throwsA(anything),
    );
    expect(
      bridge.installedPlugins.singleWhere(
        (row) => row['id'] == stopped['id'],
      )['enabled'],
      'false',
    );
    final validStopped = bridge.installedPlugins.singleWhere(
      (row) => row['legacyLxId'] == 'stopped-valid-lx',
    );
    await bridge.setPluginEnabled(validStopped['id']!, true);
    expect(bridge.pluginFor(validStopped['id']!)?.sources, ['qq.v1']);
    await bridge.importPlugin('QQ.js', _provider);
    await bridge.importPlugin(
      'internal.js',
      _provider.replaceAll('cc.baka.qq', 'lyra.mesh.qq'),
    );
    expect(bridge.resolverFor('cc.baka.qq')?.id, selected['id']);
    expect(bridge.resolverFor('lyra.mesh.qq'), isNull);
    Future<Map> resolve() async =>
        await bridge.callProviderCapability('cc.baka.qq', 'media.resolve', {
          'entity': {'providerId': 'cc.baka.qq', 'kind': 'music', 'id': 42},
          'quality': '128k',
        }) as Map;
    expect(
      (await resolve())['url'],
      'https://example.test/original/42?quality=128k',
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.write(_lx.replaceAll('/original/', '/updated/'));
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    // Converted packages accept unchanged-format updates with the same owner.
    final url = 'http://127.0.0.1:${server.port}/script.js';
    await bridge.importPlugin(
      'Original.js',
      selected['source']!,
      srcUrl: url,
      expectedId: selected['id'],
    );
    final result = await bridge.reloadPluginsFromUrls([url]);
    expect(result.failures, isEmpty);
    expect(bridge.pluginFor(selected['id']!), isNotNull);
    expect(
      (await resolve())['url'],
      'https://example.test/updated/42?quality=128k',
    );
    await bridge.bindResolver('cc.baka.qq', null);
    await bridge.restorePlugins();
    expect(bridge.resolverFor('cc.baka.qq'), isNull);
    expect(bridge.legacyPlugins.single['id'], 'broken-lx');
    expect(
      bridge.installedPlugins.where(
        (row) => row['legacyLxId'] == 'selected-lx',
      ),
      hasLength(1),
    );
  });
}
