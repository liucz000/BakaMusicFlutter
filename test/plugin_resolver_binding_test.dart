import 'dart:convert';
import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _package(
  String id,
  String kind,
  String handlers, {
  String protocol = 'qq.v1',
}) {
  final manifest = <String, Object?>{
    'apiVersion': 2,
    'kind': kind,
    'id': id,
    'name': 'Shared display name',
    'author': 'Fixture author',
    'version': '1.0.0',
    'capabilities': kind == 'provider'
        ? ['media.prepare', 'media.resolve', 'search']
        : ['media.resolve'],
    if (kind == 'provider') 'sourceId': protocol else 'sources': [protocol],
  };
  return '// @baka-provider 2\nmodule.exports={manifest:${jsonEncode(manifest)},handlers:$handlers};';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('bindings preserve exact ownership, selected failures and explicit disable transitions', () async {
    final root = await Directory.systemTemp.createTemp('baka-resolver-');
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    addTearDown(() async {
      await bridge.removePlugins(
        bridge.installedPlugins.map((p) => p['id']!).toList(),
      );
      PathProviderPlatform.instance = previousPaths;
      await root.delete(recursive: true);
    });
    final provider = _package('cc.baka.qq', 'provider', '''{
      search:()=>({items:[{id:42,title:'Owned'}],nextCursor:null}),
      media:{prepare:({entity,providerId,sourceId})=>({raw:entity.id,providerId,sourceId}),
      resolve:()=>{console.log('owner resolved');return {url:'https://example.test/owner.mp3'}}}
    }''');
    final first = _package('test.first', 'resolver', '''{media:{resolve:r=>{
      console.log('selected resolved');if(r.entity.fail)throw Error('selected resolver failed');
      if(r.providerId!=='cc.baka.qq'||r.sourceId!=='qq.v1'||r.context.raw!==r.entity.id)throw Error('owner context lost');
      return {url:'https://example.test/selected.mp3',owner:r.providerId,raw:r.entity.id,context:r.context};
    }}}''');
    final second = _package(
      'test.second',
      'resolver',
      "{media:{resolve:()=>{console.log('alternate resolved');return {url:'https://example.test/alternate.mp3'}}}}",
    );
    await bridge.importPlugin('provider.js', provider);
    await bridge.importPlugin('first.js', first);
    await bridge.importPlugin('second.js', second);
    for (final id in ['lyra.mesh.qq', 'org.bakamusic.qq', 'cc.baka.qq-copy']) {
      await bridge.importPlugin(id, provider.replaceAll('cc.baka.qq', id));
      await expectLater(
        bridge.bindResolver(id, 'test.first'),
        throwsStateError,
      );
      expect(bridge.resolverBindings, isEmpty);
      expect(
        (await bridge.callProviderCapability(id, 'media.resolve', {
          'entity': {'providerId': id, 'id': 42},
        }) as Map)['url'],
        'https://example.test/owner.mp3',
      );
      await bridge.removePlugin(id);
    }
    await bridge.bindResolver('cc.baka.qq', 'test.first');
    expect(bridge.resolverFor('cc.baka.qq')?.id, 'test.first');
    final result = await bridge.callProviderCapability(
      'cc.baka.qq',
      'media.resolve',
      {
        'entity': {'providerId': 'cc.baka.qq', 'kind': 'track', 'id': 42},
        'quality': '128k',
      },
    ) as Map;
    expect(result['url'], 'https://example.test/selected.mp3');
    expect(result['owner'], 'cc.baka.qq');
    expect(result['raw'], 42);
    final stringId = await bridge.callProviderCapability(
      'cc.baka.qq',
      'media.resolve',
      {
        'entity': {'providerId': 'cc.baka.qq', 'kind': 'track', 'id': '42'},
        'quality': '128k',
      },
    ) as Map;
    expect(stringId['raw'], '42');
    await expectLater(
      bridge.callProviderCapability('cc.baka.qq', 'media.resolve', {
        'entity': {
          'providerId': 'cc.baka.qq',
          'kind': 'track',
          'id': 42,
          'fail': true,
        },
      }),
      throwsA(isA<RustBridgeException>()),
    );
    expect(await bridge.callEntry('test.second', '__hostLogs', []), isEmpty);
    expect(await bridge.callEntry('cc.baka.qq', '__hostLogs', []), isEmpty);
    await expectLater(
      bridge.callProviderCapability('cc.baka.qq', 'media.resolve', {
        'entity': {'providerId': 'test.second', 'kind': 'track', 'id': 42},
      }),
      throwsA(isA<RustBridgeException>()),
    );
    final (tracks, cursor) = await bridge.search('cc.baka.qq', 'owned', null);
    expect(tracks.single.providerId, 'cc.baka.qq');
    expect(cursor, isNull);
    await bridge.setPluginEnabled('test.first', false);
    expect(bridge.resolverBindings, isEmpty);
    expect(bridge.resolverFor('cc.baka.qq'), isNull);
    expect(bridge.pluginFor('test.first'), isNull);
    final prefs = await SharedPreferences.getInstance();
    final registry = jsonDecode(prefs.getString('plugins.registry.v2')!) as Map;
    expect(registry['version'], 2);
    expect(registry['bindings'], isEmpty);
    expect(
      (registry['plugins'] as List)
          .where((p) => p['id'] == 'test.first')
          .single['enabled'],
      'false',
    );
    await expectLater(
      bridge.bindResolver('cc.baka.qq', 'test.first'),
      throwsA(anything),
    );
    expect(bridge.resolverBindings, isEmpty);
    expect(bridge.pluginFor('cc.baka.qq')?.id, 'cc.baka.qq');

    // Restore an upgrade-era registry that could bind AM/Bilibili. Its stale
    // selections must not prevent otherwise valid packages/bindings restoring.
    for (final platform in ['am', 'bilibili']) {
      await bridge.importPlugin(
        '$platform.js',
        _package(
          'cc.baka.$platform',
          'provider',
          "{search:()=>({items:[],nextCursor:null}),media:{prepare:()=>({}),resolve:()=>({url:'https://example.test/native.mp3'})}}",
          protocol: '$platform.v1',
        ),
      );
      await bridge.importPlugin(
        '$platform-resolver.js',
        _package(
          'test.$platform',
          'resolver',
          "{media:{resolve:()=>({url:'https://example.test/external.mp3'})}}",
          protocol: '$platform.v1',
        ),
      );
      await expectLater(
        bridge.bindResolver('cc.baka.$platform', 'test.$platform'),
        throwsStateError,
      );
    }
    await bridge.bindResolver('cc.baka.qq', 'test.second');
    final upgradeRegistry =
        jsonDecode(prefs.getString('plugins.registry.v2')!) as Map;
    (upgradeRegistry['bindings'] as List).addAll([
      for (final platform in ['am', 'bilibili'])
        {'providerId': 'cc.baka.$platform', 'resolverId': 'test.$platform'},
    ]);
    await prefs.setString('plugins.registry.v2', jsonEncode(upgradeRegistry));
    await bridge.restorePlugins();
    expect(bridge.startupPluginError, isNull);
    expect(bridge.resolverBindings.map((binding) => binding.providerId), [
      'cc.baka.qq',
    ]);
    for (final platform in ['am', 'bilibili']) {
      expect(bridge.pluginFor('cc.baka.$platform'), isNotNull);
      expect(bridge.pluginFor('test.$platform'), isNotNull);
    }
    final restoredRegistry =
        jsonDecode(prefs.getString('plugins.registry.v2')!) as Map;
    expect(restoredRegistry['bindings'], [
      {'providerId': 'cc.baka.qq', 'resolverId': 'test.second'},
    ]);
  });
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}
