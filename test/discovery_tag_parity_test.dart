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
}
