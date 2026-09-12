import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/rust/bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('real FFI: empty bootstrap, native and LX import, routing, persistence, rollback', () async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    expect(await loadScriptSources(), isEmpty);
    final bridge = await RustBridge.ensure({});
    expect(bridge.platforms, isEmpty);
    await bridge.importPlugin('custom.js', '''
module.exports={platform:'QQ音乐',version:'1.0',userVariables:[{key:'token',name:'Token'}],supportedQualities:['128k','320k','master'],
 search:async(q,p,type)=>({isEnd:true,data:[{id:42,songmid:'MID',strMediaMid:'MEDIA',title:q,artist:'Singer'}]}),
 getMediaSource:async(t,q)=>({url:'https://example.test/native/'+q,headers:{Referer:'https://example.test'}}),
 getLyric:async(t)=>{console.info('lyric requested');return {rawLrc:'[00:00.00]hello'+(env.getUserVariables().token || '')}}};
''');
    expect(bridge.platforms, hasLength(1));
    final id = bridge.platforms.single;
    final installedId = bridge.pluginCatalog.single.id;
    final (tracks, end) = await bridge.search(id, 'Song', 1);
    expect(end, isTrue);
    expect(tracks.single.id, 42);
    expect(
      (await bridge.getMediaSource(tracks.single)).url,
      'https://example.test/native/128k',
    );
    expect((await bridge.getLyric(tracks.single)).rawLrc, contains('hello'));
    expect(bridge.pluginCatalog.single.userVariables.single['key'], 'token');
    await bridge.setPluginVariables(installedId, {'token': 'configured'});
    expect(
      (await bridge.getLyric(tracks.single)).rawLrc,
      contains('configured'),
    );
    expect(await bridge.callEntry(id, '__hostLogs', []), isNotEmpty);
    await bridge.importPlugin('test-lx.js', '''
/**
 * @name Test LX
 * @version 2.0
 */
lx.on(lx.EVENT_NAMES.request,async({source,info})=>{
 if(source!=='tx'||info.musicInfo.songmid!=='MID'||info.musicInfo.meta.strMediaMid!=='MEDIA')throw Error('bad adapter');
 return {url:'https://example.test/lx/'+info.type,headers:{Referer:'https://example.test/lx'}};
});
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{actions:['musicUrl'],qualitys:['320k','master']}}});
''');
    final lx = bridge.installedPluginInfo(
      bridge.installedPlugins.singleWhere(
        (p) => p['kind'] == 'lx',
      )['platform']!,
    )!;
    expect(bridge.selectedLxId, isNull);
    expect(bridge.pluginCatalog, hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    final persistedAfterLx =
        jsonDecode(prefs.getString('plugins.sources.v1')!) as List;
    expect(
      persistedAfterLx.cast<Map>().singleWhere(
        (plugin) => plugin['platform'] == lx.id,
      )['kind'],
      'lx',
      reason: 'Rust runtime detection is persisted for the next startup',
    );
    expect(bridge.platforms, [id], reason: 'LX is not a search provider');
    await bridge.setPluginEnabled(lx.id, true);
    expect(bridge.qualitiesFor(tracks.single), isEmpty);
    expect(
      (await bridge.getMediaSource(tracks.single, quality: 'master')).url,
      'https://example.test/lx/master',
    );
    expect(jsonDecode(prefs.getString('plugins.sources.v1')!), hasLength(2));
    await expectLater(
      bridge.importPlugin('bad.js', 'throw Error("bad script")'),
      throwsA(isA<PluginKindDetectionException>()),
    );
    expect(bridge.pluginCatalog, hasLength(2));
    await bridge.setPluginEnabled(lx.id, false);
    expect(bridge.selectedLxId, isNull);
    expect(bridge.installedPluginInfo(lx.id)?.platform, 'Test LX');
    expect(bridge.installedPluginInfo(lx.id)?.version, '2.0');
    final disabledRegistry =
        jsonDecode(prefs.getString('plugins.sources.v1')!) as List;
    final disabledLx = disabledRegistry.cast<Map>().singleWhere(
      (plugin) => plugin['platform'] == lx.id,
    );
    expect(jsonDecode(disabledLx['metadata'] as String)['platform'], 'Test LX');
    expect(
      (await bridge.getMediaSource(tracks.single)).url,
      'https://example.test/native/128k',
    );
    await bridge.restorePlugins();
    expect(bridge.pluginCatalog, hasLength(1));
    expect(bridge.installedPlugins, hasLength(2));
    expect(bridge.installedPluginInfo(lx.id)?.platform, 'Test LX');
    expect(bridge.installedPluginInfo(lx.id)?.version, '2.0');
    await bridge.setPluginEnabled(lx.id, true);
    expect(
      (await bridge.getMediaSource(tracks.single, quality: 'master')).url,
      'https://example.test/lx/master',
    );
    await bridge.removePlugin(lx.id);
    expect(bridge.selectedLxId, isNull);
    await bridge.removePlugin(installedId);
    expect(bridge.platforms, isEmpty);
    expect(bridge.pluginCatalog, isEmpty);

    // Arbitrary filenames and relative subscription URLs, served locally.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.uri.path == '/subscription.json') {
        request.response.write(
          jsonEncode({
            'plugins': [
              {'url': 'arbitrary-name.js'},
            ],
          }),
        );
      } else {
        request.response.write(
          "module.exports={platform:'Fixture',version:'3',search:async()=>({data:[],isEnd:true})}",
        );
      }
      await request.response.close();
    });
    final result = await bridge.reloadPluginsFromUrls([
      'http://127.0.0.1:${server.port}/subscription.json',
    ]);
    expect(result.failures, isEmpty);
    expect(result.restoredUrls.single, endsWith('/arbitrary-name.js'));
    expect(bridge.pluginCatalog.single.platform, 'Fixture');
    await bridge.removePlugin(bridge.pluginCatalog.single.id);

    await bridge.importPlugin(
      'first-name.js',
      "module.exports={platform:'Replace Me',version:'1',search:async()=>({data:[],isEnd:true})}",
    );
    final replaceId = bridge.pluginCatalog.single.id;
    await bridge.setPluginVariables(replaceId, {'token': 'keep'});
    await bridge.importPlugin(
      'different-name.js',
      "module.exports={platform:'Replace Me',version:'2',search:async()=>({data:[],isEnd:true})}",
    );
    expect(bridge.pluginCatalog, hasLength(1));
    expect(bridge.pluginCatalog.single.id, replaceId);
    expect(bridge.pluginCatalog.single.version, '2');
    expect(bridge.installedPlugins.single['variables'], contains('keep'));
    await bridge.removePlugin(replaceId);

    await bridge.importPlugin('lx-v1.js', '''
/**
 * @name Replace LX
 * @version 1
 */
lx.on(lx.EVENT_NAMES.request,async()=> 'https://example.test/v1');
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});
''');
    final lxReplaceId = bridge.installedPlugins.single['platform']!;
    await bridge.setPluginEnabled(lxReplaceId, true);
    await bridge.importPlugin('renamed-lx-v2.js', '''
/**
 * @name Replace LX
 * @version 2
 */
lx.on(lx.EVENT_NAMES.request,async()=> 'https://example.test/v2');
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});
''');
    expect(bridge.pluginCatalog, hasLength(1));
    expect(bridge.pluginCatalog.single.id, lxReplaceId);
    expect(bridge.pluginCatalog.single.version, '2');
    expect(bridge.selectedLxId, lxReplaceId);
    await bridge.removePlugin(lxReplaceId);
  });
}
