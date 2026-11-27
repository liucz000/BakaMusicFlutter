import 'dart:convert';
import 'dart:io';

import 'package:baka_music/plugins/plugin_import_content.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _lx = """/**
 * @name Importable LX
 * @author Fixture
 * @version 2026 beta
 */
lx.on(lx.EVENT_NAMES.request, ({source,info}) => {
 if(source !== 'tx') throw Error('wrong source');
 return 'https://fixture.invalid/original/'+info.musicInfo.songmid;
});
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['128k','flac']}}});
""";
const _provider = """// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'cc.baka.qq',sourceId:'qq.v1',name:'Provider',author:'Fixture',version:'2.0.0',capabilities:['media.prepare','media.resolve']},handlers:{media:{prepare:({entity})=>({protocol:'lx',source:'tx',musicInfo:{songmid:entity.id}}),resolve:()=>({url:'https://fixture.invalid/own'})}}};
""";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await RustBridge.ensure({});
  });
  tearDown(() async {
    final bridge = RustBridge.instance;
    await bridge.removePlugins(
      bridge.installedPlugins.map((row) => row['id']!),
    );
  });

  final samplePath = Platform.environment['BAKA_LX_IMPORT_SAMPLE'];
  test(
    'real LX sample imports through ordinary content admission',
    () async {
      final bridge = RustBridge.instance;
      await bridge.importPluginContent(
        'sample.js',
        await File(samplePath!).readAsString(),
      );
      expect(bridge.pluginCatalog.single.kind, 'resolver');
      expect(bridge.pluginCatalog.single.sources, isNotEmpty);
    },
    skip: samplePath == null
        ? 'Set BAKA_LX_IMPORT_SAMPLE for a private source probe'
        : false,
  );

  test(
    'headerless replacements preserve disabled state and saved variables',
    () async {
      final bridge = RustBridge.instance;
      final source = _lx.substring(_lx.indexOf('*/') + 2);
      await bridge.importPluginContent('headerless.js', source);
      final id = bridge.pluginCatalog.single.id;
      await bridge.setPluginEnabled(id, false);
      await bridge.importPluginContent(
        'headerless.js',
        "throw Error('must remain stopped'); $source",
      );
      expect(bridge.installedPlugins.single['id'], id);
      expect(bridge.installedPlugins.single['enabled'], 'false');
      await bridge.importPluginContent('headerless.js', source);
      await bridge.setPluginEnabled(id, true);
      await bridge.setPluginVariables(id, {'secret': 'keep'});
      await bridge.importPluginContent(
        'headerless.js',
        "if(env.secret !== 'keep') throw Error('saved setting lost'); $source",
      );
      expect(bridge.installedPlugins.single['id'], id);
      expect(jsonDecode(bridge.installedPlugins.single['variables']!), {
        'secret': 'keep',
      });
    },
  );

  test(
    'recognizes shared LX content without consuming unrelated documents',
    () {
      expect(isPluginImportContent('\uFEFF  $_lx'), isTrue);
      expect(isPluginImportContent('const {EVENT_NAMES}=window.lx;'), isTrue);
      expect(
        isPluginImportContent('  // @baka-provider 2\nmodule.exports={}'),
        isTrue,
      );
      expect(isPluginImportContent('{"backup":true}'), isFalse);
      expect(isPluginImportContent('ordinary unrelated text'), isFalse);
    },
  );

  test('new LX imports resolve, replace by name, retain bindings and restore', () async {
    final bridge = RustBridge.instance;
    await bridge.importPluginContent('no-extension', '\uFEFF  $_lx');
    final resolver = bridge.pluginCatalog.single;
    expect(resolver.kind, 'resolver');
    expect(resolver.displayName, 'Importable LX');
    expect(resolver.displayVersion, '2026 beta');
    expect(resolver.sources, ['qq.v1']);
    expect(resolver.supportedQualities, containsAll(['128k', 'flac']));
    await bridge.importPluginContent('provider.js', _provider);
    await bridge.bindResolver('cc.baka.qq', resolver.id);
    Future<String> resolve() async {
      final result = await bridge.callProviderCapability(
        'cc.baka.qq',
        'media.resolve',
        {
          'entity': {'providerId': 'cc.baka.qq', 'kind': 'music', 'id': 42},
          'quality': '128k',
        },
      ) as Map;
      return result['url'] as String;
    }

    expect(await resolve(), 'https://fixture.invalid/original/42');
    await bridge.importPluginContent(
      'renamed.txt',
      _lx.replaceAll('/original/', '/updated/'),
    );
    expect(
      bridge.pluginCatalog.where((p) => p.kind == 'resolver').single.id,
      resolver.id,
    );
    expect(bridge.resolverFor('cc.baka.qq')?.id, resolver.id);
    expect(await resolve(), 'https://fixture.invalid/updated/42');
    await bridge.restorePlugins();
    expect(await resolve(), 'https://fixture.invalid/updated/42');
    final registry = (await SharedPreferences.getInstance()).getString(
      'plugins.registry.v2',
    );
    await expectLater(
      bridge.importPluginContent(
        'broken',
        _lx.replaceAll("lx.on(", 'invalid syntax('),
      ),
      throwsA(anything),
    );
    expect(
      (await SharedPreferences.getInstance()).getString('plugins.registry.v2'),
      registry,
    );
    expect(await resolve(), 'https://fixture.invalid/updated/42');
    await bridge.setPluginEnabled(resolver.id, false);
    // Same-name replacement keeps a stopped source stopped and does not run it.
    await bridge.importPluginContent(
      'disabled.js',
      _lx.replaceAll(
        'lx.on(',
        "throw Error('disabled must not execute'); lx.on(",
      ),
    );
    expect(
      bridge.installedPlugins.singleWhere(
        (r) => r['id'] == resolver.id,
      )['enabled'],
      'false',
    );
  });

  test(
    'URL and local subscription import LX and preserve update identity',
    () async {
      final bridge = RustBridge.instance;
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final base = 'http://127.0.0.1:${server.port}';
      var script = _lx;
      server.listen((request) async {
        request.response.write(
          request.uri.path == '/sub'
              ? jsonEncode({
                  'plugins': ['./script.json?key=1'],
                })
              : script,
        );
        await request.response.close();
      });
      addTearDown(() async {
        await server.close(force: true);
        HttpOverrides.global = previous;
      });
      var result = await bridge.reloadPluginsFromUrls(['$base/sub']);
      expect(result.failures, isEmpty);
      final id = bridge.pluginCatalog.single.id;
      script = _lx.replaceAll('Importable LX', 'Renamed remote LX');
      result = await bridge.reloadPluginsFromUrls(['$base/script.json?key=1']);
      expect(result.failures, isEmpty);
      expect(bridge.pluginCatalog.single.id, id);
      expect(bridge.pluginCatalog.single.displayName, 'Renamed remote LX');
      await bridge.importPluginContent(
        'subscription.txt',
        jsonEncode({
          'plugins': ['$base/script.json?key=1'],
        }),
      );
      expect(bridge.pluginCatalog.single.id, id);
    },
  );

  test(
    'explicit format fallback imports obfuscated LX while V2 remains strict',
    () async {
      final bridge = RustBridge.instance;
      final opaque = _lx
          .substring(_lx.indexOf('*/') + 2)
          .replaceAll('lx.', "globalThis['l'+'x'].")
          .replaceAll('EVENT_NAMES', "['EVENT_'+'NAMES']")
          .replaceAll(".['EVENT_'+'NAMES']", "['EVENT_'+'NAMES']");
      await expectLater(
        bridge.importPluginContent('opaque', opaque),
        throwsA(anything),
      );
      await bridge.importPluginContent('opaque', opaque, kind: 'lx');
      expect(bridge.pluginCatalog.single.kind, 'resolver');
      await expectLater(
        bridge.importPluginContent('lx', _lx, kind: 'v2'),
        throwsA(anything),
      );
      await expectLater(
        bridge.importPluginContent(
          'invalid-v2',
          '// @baka-provider 2\n$_lx',
          kind: 'lx',
        ),
        throwsA(anything),
      );
      await bridge.importPluginContent('valid-v2', _provider, kind: 'v2');
      expect(bridge.pluginFor('cc.baka.qq'), isNotNull);
    },
  );
}
