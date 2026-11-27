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
  String protocol = 'fixture.v1',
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
    final provider = _package('test.provider', 'provider', '''{
      search:()=>({items:[{id:42,title:'Owned'}],nextCursor:null}),
      media:{prepare:({entity,providerId,sourceId})=>({raw:entity.id,providerId,sourceId}),
      resolve:()=>{console.log('owner resolved');return {url:'https://example.test/owner.mp3'}}}
    }''');
    final first = _package('test.first', 'resolver', '''{media:{resolve:r=>{
      console.log('selected resolved');if(r.entity.fail)throw Error('selected resolver failed');
      if(r.providerId!=='test.provider'||r.sourceId!=='fixture.v1'||r.context.raw!==r.entity.id)throw Error('owner context lost');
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
    await bridge.bindResolver('test.provider', 'test.first');
    expect(bridge.resolverFor('test.provider')?.id, 'test.first');
    final result = await bridge.callProviderCapability(
      'test.provider',
      'media.resolve',
      {
        'entity': {'providerId': 'test.provider', 'kind': 'track', 'id': 42},
        'quality': '128k',
      },
    ) as Map;
    expect(result['url'], 'https://example.test/selected.mp3');
    expect(result['owner'], 'test.provider');
    expect(result['raw'], 42);
    final stringId = await bridge.callProviderCapability(
      'test.provider',
      'media.resolve',
      {
        'entity': {'providerId': 'test.provider', 'kind': 'track', 'id': '42'},
        'quality': '128k',
      },
    ) as Map;
    expect(stringId['raw'], '42');
    await expectLater(
      bridge.callProviderCapability('test.provider', 'media.resolve', {
        'entity': {
          'providerId': 'test.provider',
          'kind': 'track',
          'id': 42,
          'fail': true,
        },
      }),
      throwsA(isA<RustBridgeException>()),
    );
    expect(await bridge.callEntry('test.second', '__hostLogs', []), isEmpty);
    expect(await bridge.callEntry('test.provider', '__hostLogs', []), isEmpty);
    await expectLater(
      bridge.callProviderCapability('test.provider', 'media.resolve', {
        'entity': {'providerId': 'test.second', 'kind': 'track', 'id': 42},
      }),
      throwsA(isA<RustBridgeException>()),
    );
    final (tracks, cursor) = await bridge.search(
      'test.provider',
      'owned',
      null,
    );
    expect(tracks.single.platform, 'test.provider');
    expect(cursor, isNull);
    await bridge.setPluginEnabled('test.first', false);
    expect(bridge.resolverBindings, isEmpty);
    expect(bridge.resolverFor('test.provider'), isNull);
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
      bridge.bindResolver('test.provider', 'test.first'),
      throwsA(anything),
    );
    expect(bridge.resolverBindings, isEmpty);
    expect(bridge.pluginFor('test.provider')?.id, 'test.provider');
  });
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}
