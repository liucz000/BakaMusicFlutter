import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
  });

  for (final grouped in [false, true]) {
    test(
      '${grouped ? 'grouped' : 'flat'} V2 pages retain complete categories and common tags',
      () async {
        final id = grouped ? 'test.tags.grouped' : 'test.tags.flat';
        await bridge.importPlugin(
          '$id.js',
          v2Fixture(
            id: id,
            capabilities: ['discovery.playlistTags', 'discovery.playlists'],
            prelude: 'let requests=[];',
            handlers:
                '''discovery:{
              playlistTags:async({cursor})=>cursor===null?{
                items:${grouped ? "[{title:'Style',data:[{id:42,title:'Pop',extra:'keep'}]}]" : "[{id:42,title:'Pop',group:'Style',pinned:true,extra:'keep'}]"},
                pinned:[{id:42,title:'Pop',extra:'keep'},{id:'common-only',title:'Common only'}],
                nextCursor:'page-two'
              }:{
                items:${grouped ? "[{title:'Style',data:[{id:'42',title:'Jazz'}]},{title:'Mood',data:[{id:'quiet',title:'Quiet'}]},{title:'Language',data:[{id:0,title:'Zero'}]}]" : "[{id:'42',title:'Jazz',group:'Style'},{id:'quiet',title:'Quiet',category:'Mood'},{id:0,title:'Zero',group:'Language'}]"},
                pinned:[{id:42,title:'Pop'},{id:'42',title:'Jazz'}],
                nextCursor:null
              },
              playlists:async({tag})=>{requests.push(tag);return {items:[{id:requests.length,title:JSON.stringify(tag)}],nextCursor:null}}
            }''',
          ),
        );
        final discovery = PluginDiscovery(bridge);
        final session = await discovery.recommendationTags(id);
        expect(session.groups.map((group) => group.title), [
          'Style',
          'Mood',
          'Language',
        ]);
        expect(session.groups.first.items.map((tag) => tag['id']), [42, '42']);
        expect(session.groups.first.items.first['extra'], 'keep');
        expect(session.pinned.map((tag) => tag['id']), [
          42,
          'common-only',
          '42',
        ]);
        expect(session.all.map((tag) => tag['id']).toSet(), {
          42,
          '42',
          'common-only',
          'quiet',
          0,
        });
        for (final group in session.groups) {
          for (final tag in group.items) {
            final page = await discovery.recommendationPage(id, tag, null);
            final echoed = jsonDecode(page.items.single['title'] as String);
            expect(echoed, tag);
          }
        }
        expect(await discovery.recommendationTags(id), same(session));
      },
    );
  }

  test(
    'common shortcuts retain their order independently of category pages',
    () async {
      const id = 'test.tags.independent-order';
      await bridge.importPlugin(
        '$id.js',
        v2Fixture(
          id: id,
          capabilities: ['discovery.playlistTags', 'discovery.playlists'],
          handlers: '''discovery:{
          playlistTags:async({cursor})=>cursor===null?{
            items:[{id:'jazz',title:'Jazz',group:'Style'},{id:42,title:'Pop',group:'Style'}],
            pinned:[{id:'quiet',title:'Quiet',group:'Mood',digest:'13'},{id:42,title:'Pop',group:'Style'}],
            nextCursor:'page-two'
          }:{
            items:[{id:'quiet',title:'Quiet',group:'Mood',digest:'13'}],
            nextCursor:null
          },
          playlists:async({tag})=>({items:[{id:tag.id,title:JSON.stringify(tag)}],nextCursor:null})
        }''',
        ),
      );
      final discovery = PluginDiscovery(bridge);
      final session = await discovery.recommendationTags(id);
      expect(session.groups.map((group) => group.title), ['Style', 'Mood']);
      expect(session.groups.first.items.map((tag) => tag['id']), ['jazz', 42]);
      expect(session.pinned.map((tag) => tag['id']), ['quiet', 42]);
      expect(session.all.map((tag) => tag['id']), ['quiet', 42, 'jazz']);
      for (final tag in session.pinned) {
        final page = await discovery.recommendationPage(id, tag, null);
        expect(jsonDecode(page.items.single['title'] as String), tag);
      }
    },
  );
  test('native tag reads govern derived identity and manual refresh', () async {
    const id = 'test.tags.refresh-policy';
    await bridge.importPlugin(
      '$id.js',
      v2Fixture(
        id: id,
        capabilities: ['discovery.playlistTags', 'auth.status'],
        prelude: 'let reads=0, revision=1, failing=false;',
        handlers: """auth:{status:async({action})=>{if(action==='change')revision++;if(action==='fail')failing=true;if(action==='recover')failing=false;return reads}},
        discovery:{playlistTags:async()=>{reads++;if(failing)throw new Error('offline');return {items:[{id:42,title:'Pop '+revision,group:'Style'},{id:'42',title:'Jazz '+revision,group:'Style'}],nextCursor:null}}}""",
      ),
    );
    final discovery = PluginDiscovery(bridge);
    final first = await discovery.recommendationTags(id);
    first.selected = first.all.firstWhere((tag) => tag['id'] == '42');
    expect(await discovery.recommendationTags(id), same(first));
    expect(await bridge.callEntry(id, 'auth.status', [{}]), 1);
    bridge.catalogRevision.value++;
    expect(await discovery.recommendationTags(id), same(first));
    await bridge.callEntry(id, 'auth.status', [
      {'action': 'change'},
    ]);
    expect(await discovery.recommendationTags(id), same(first));
    final refreshed = await Future.wait([
      discovery.recommendationTags(id, cachePolicy: CachePolicy.refresh),
      discovery.recommendationTags(id, cachePolicy: CachePolicy.refresh),
    ]);
    expect(refreshed.last, same(refreshed.first));
    expect(refreshed.first, isNot(same(first)));
    expect(refreshed.first.selected['id'], '42');
    expect(refreshed.first.selected['title'], 'Jazz 2');
    expect(await bridge.callEntry(id, 'auth.status', [{}]), 2);
    await bridge.callEntry(id, 'auth.status', [
      {'action': 'fail'},
    ]);
    await expectLater(
      discovery.recommendationTags(id, cachePolicy: CachePolicy.refresh),
      throwsA(anything),
    );
    expect(await discovery.recommendationTags(id), same(refreshed.first));
    await bridge.callEntry(id, 'auth.status', [
      {'action': 'recover'},
    ]);
    expect(
      await discovery.recommendationTags(id, cachePolicy: CachePolicy.refresh),
      same(refreshed.first),
    );
    expect(await bridge.callEntry(id, 'auth.status', [{}]), 4);
    await bridge.setPluginVariables(id, {'account': 'next'});
    final nextContext = await discovery.recommendationTags(id);
    expect(nextContext, isNot(same(refreshed.first)));
    expect(nextContext.selected['id'], '42');
    expect(nextContext.selected['title'], 'Jazz 1');
  });
  test('ordinary tag work cannot hide a concurrent explicit refresh', () async {
    const id = 'test.tags.refresh-race';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final arrived = Completer<HttpRequest>();
    server.listen(arrived.complete);
    await bridge.importPlugin(
      '$id.js',
      v2Fixture(
        id: id,
        capabilities: ['discovery.playlistTags', 'auth.status'],
        prelude: 'let reads=0;',
        handlers:
            """auth:{status:async()=>reads},discovery:{playlistTags:async(_,sdk)=>{const current=++reads;if(current===1)await sdk.http.request({url:'http://127.0.0.1:${server.port}/hold',responseType:'text'});return {items:[{id:'shared',title:'Tags '+current}],nextCursor:null}}}""",
      ),
    );
    final discovery = PluginDiscovery(bridge);
    final old = discovery.recommendationTags(id);
    final oldObserved = expectLater(
      old,
      throwsA(
        anyOf(
          isA<StateError>(),
          isA<RustBridgeException>().having(
            (error) => error.message,
            'message',
            'remote_read_superseded',
          ),
        ),
      ),
    );
    final request = await arrived.future.timeout(const Duration(seconds: 10));
    final refreshing = discovery.recommendationTags(
      id,
      cachePolicy: CachePolicy.refresh,
    );
    final ordinary = discovery.recommendationTags(id);
    final current = await refreshing;
    expect(await ordinary, same(current));
    expect(current.all.single['title'], 'Tags 2');
    request.response.contentLength = 4;
    request.response.write('done');
    await request.response.flush();
    await oldObserved;
    await request.response.close();
    expect(await discovery.recommendationTags(id), same(current));
    expect(await bridge.callEntry(id, 'auth.status', [{}]), 2);
  });
}
