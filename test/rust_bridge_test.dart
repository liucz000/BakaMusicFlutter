import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/rust/bridge.dart';

String _source(
  String id,
  String name,
  String version, {
  bool resolver = false,
}) {
  final manifest = {
    'apiVersion': 2,
    'kind': resolver ? 'resolver' : 'provider',
    'id': id,
    'name': name,
    'author': 'Tests',
    'version': version,
    'capabilities': resolver
        ? ['media.resolve']
        : ['search', 'media.prepare', 'media.resolve', 'lyrics.get'],
    'supportedQualities': ['128k', '320k', 'master'],
    'userVariables': [
      {'key': 'token', 'name': 'Token'},
    ],
    if (resolver) 'sources': ['fixture.v1'] else 'sourceId': 'fixture.v1',
  };
  final handlers = resolver
      ? "{media:{resolve:r=>({url:'https://example.test/resolver/'+r.quality})}}"
      : "{search:r=>({items:[{id:42,songmid:'MID',strMediaMid:'MEDIA',title:r.query,artist:'Singer'}],nextCursor:null}),media:{prepare:r=>({mid:r.entity.songmid}),resolve:r=>({url:'https://example.test/native/'+r.quality,headers:{Referer:'https://example.test'}})},lyrics:{get:(r,sdk)=>{console.info('lyric requested');return {rawLrc:'[00:00.00]hello'+(sdk.settings.token||'')}}}}";
  return '// @baka-provider 2\nmodule.exports={manifest:${jsonEncode(manifest)},handlers:$handlers};';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'real FFI strict providers and resolver binding, persistence and rollback',
    () async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      expect(await loadScriptSources(), isEmpty);
      final bridge = await RustBridge.ensure({});
      expect(bridge.platforms, isEmpty);
      await bridge.importPlugin(
        'custom.js',
        _source('test.music', 'Music', '1.0.0'),
      );
      final (tracks, next) = await bridge.search('test.music', 'Song', null);
      expect(next, isNull);
      expect(tracks.single.id, 42);
      expect(
        (await bridge.getMediaSource(tracks.single)).url,
        'https://example.test/native/128k',
      );
      expect((await bridge.getLyric(tracks.single)).rawLrc, contains('hello'));
      expect(bridge.pluginCatalog.single.userVariables.single['key'], 'token');
      await bridge.setPluginVariables('test.music', {'token': 'configured'});
      expect(
        (await bridge.getLyric(tracks.single)).rawLrc,
        contains('configured'),
      );
      expect(
        await bridge.callEntry('test.music', '__hostLogs', []),
        isNotEmpty,
      );
      await bridge.importPlugin(
        'resolver.js',
        _source('test.resolver', 'Resolver', '2.0.0', resolver: true),
      );
      expect(bridge.resolverBindings, isEmpty);
      expect(bridge.platforms, ['test.music']);
      await bridge.bindResolver('test.music', 'test.resolver');
      expect(
        (await bridge.getMediaSource(tracks.single, quality: 'master')).url,
        'https://example.test/resolver/master',
      );
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString('plugins.registry.v2')!) as Map;
      expect(saved['version'], 2);
      expect(saved['plugins'], hasLength(2));
      expect(saved['bindings'], [
        {'providerId': 'test.music', 'resolverId': 'test.resolver'},
      ]);
      await expectLater(
        bridge.importPlugin('bad.js', 'throw Error("bad script")'),
        throwsA(isA<RustBridgeException>()),
      );
      expect(bridge.pluginCatalog, hasLength(2));
      await bridge.setPluginEnabled('test.resolver', false);
      expect(bridge.resolverBindings, isEmpty);
      expect(
        bridge.installedPluginInfo('test.resolver')?.displayName,
        'Resolver',
      );
      expect(bridge.installedPluginInfo('test.resolver')?.version, '2.0.0');
      expect(
        (await bridge.getMediaSource(tracks.single)).url,
        'https://example.test/native/128k',
      );
      await bridge.restorePlugins();
      expect(bridge.pluginCatalog, hasLength(1));
      expect(bridge.installedPlugins, hasLength(2));
      expect(
        bridge.installedPluginInfo('test.resolver')?.displayName,
        'Resolver',
      );
      await bridge.setPluginEnabled('test.resolver', true);
      await bridge.bindResolver('test.music', 'test.resolver');
      expect(
        (await bridge.getMediaSource(tracks.single, quality: 'master')).url,
        'https://example.test/resolver/master',
      );
      await bridge.removePlugin('test.resolver');
      expect(bridge.resolverBindings, isEmpty);
      await bridge.removePlugin('test.music');
      expect(bridge.platforms, isEmpty);
      expect(bridge.pluginCatalog, isEmpty);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.write(
          request.uri.path == '/subscription.json'
              ? jsonEncode({
                  'plugins': [
                    {'url': 'arbitrary-name.js'},
                  ],
                })
              : _source('test.fixture', 'Fixture', '3.0.0'),
        );
        await request.response.close();
      });
      final imported = await bridge.reloadPluginsFromUrls([
        'http://127.0.0.1:${server.port}/subscription.json',
      ]);
      expect(imported.failures, isEmpty);
      expect(imported.restoredUrls.single, endsWith('/arbitrary-name.js'));
      expect(bridge.pluginCatalog.single.displayName, 'Fixture');
      await bridge.removePlugin('test.fixture');
      await bridge.importPlugin(
        'first.js',
        _source('test.replace', 'Replace Me', '1.0.0'),
      );
      await bridge.setPluginVariables('test.replace', {'token': 'keep'});
      await bridge.importPlugin(
        'renamed.js',
        _source('test.replace', 'Renamed', '2.0.0'),
      );
      expect(bridge.pluginCatalog, hasLength(1));
      expect(bridge.pluginCatalog.single.id, 'test.replace');
      expect(bridge.pluginCatalog.single.version, '2.0.0');
      expect(bridge.installedPlugins.single['variables'], contains('keep'));
      await bridge.removePlugin('test.replace');
      await bridge.importPlugin(
        'first-resolver.js',
        _source('test.replace-resolver', 'Resolver', '1.0.0', resolver: true),
      );
      await bridge.importPlugin(
        'renamed-resolver.js',
        _source(
          'test.replace-resolver',
          'Renamed resolver',
          '2.0.0',
          resolver: true,
        ),
      );
      expect(bridge.pluginCatalog, hasLength(1));
      expect(bridge.pluginCatalog.single.id, 'test.replace-resolver');
      expect(bridge.pluginCatalog.single.version, '2.0.0');
      await bridge.removePlugin('test.replace-resolver');
    },
  );
}
