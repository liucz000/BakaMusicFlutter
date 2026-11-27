import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/widgets/glass_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('grouped discovery preserves opaque IDs and covers', () {
    final cards = parseDiscoveryCards([
      {
        'title': 'group',
        'items': [
          {'id': 42, 'coverImg': 'cover'},
          {'id': '007'},
        ],
      },
    ]);
    expect(cards.map((v) => v['id']), [42, '007']);
    expect(
      MusicEntity(
        providerId: 'p',
        kind: SearchKind.sheet,
        raw: cards.first,
      ).artwork,
      'cover',
    );
    expect(parseDiscoveryCards(null), isEmpty);
  });
  test('real plugin sheet search, recommendations and chart details', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('discovery-fixture.js', r"""
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.discovery.fixture',sourceId:'discovery.v1',name:'Discovery fixture',author:'Fixture author',version:'2.0.0',supportedSearchType:['music','sheet'],capabilities:['search','discovery.playlistTags','discovery.playlists','discovery.charts','collections.members']},handlers:{
search:async({query:q,kind})=>{if(kind!=='sheet')throw Error('wrong type');return {items:[{id:42,title:q}],nextCursor:null};},
discovery:{playlistTags:async()=>({items:[{id:'tag',title:'Tag'}],nextCursor:null}),playlists:async({tag,cursor})=>{if(tag.id!=='tag'||cursor!==null)throw Error('wrong tag');return {items:[{id:'sheet',title:'Recommended'}],nextCursor:null};},charts:async()=>({items:[{id:'top',type:'chart',group:'Group',title:'Chart'}],nextCursor:null})},
collections:{members:async({entity:t})=>{if(t.type!=='chart')throw Error('lost chart kind');return {items:[{id:99,title:t.title,artist:'Singer'}],nextCursor:null};}}
}};
""");
    final discovery = PluginDiscovery(bridge);
    final platform = bridge.platforms.single;
    expect(discovery.supportedKinds(platform), contains(SearchKind.sheet));
    expect(
      (await discovery.search(
        platform,
        'query',
        SearchKind.sheet,
        null,
      )).items.single['id'],
      42,
    );
    expect(
      (await discovery.recommendations(platform)).single.title,
      'Recommended',
    );
    final chart = (await discovery.charts(platform)).single;
    final (_, tracks, end, _) = await discovery.collection(chart, null);
    expect(tracks.single.id, 99);
    expect(end, isTrue);
  });
  test('tag traversal rejects repeated continuation instead of saving partial categories', () async {
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin(
      'repeated-tags.js',
      v2Fixture(
        id: 'test.discovery.repeated-tags',
        capabilities: ['discovery.playlistTags'],
        handlers: "discovery:{playlistTags:()=>({items:[{id:'tag',title:'Tag'}],nextCursor:'repeated'})}",
      ),
    );
    await expectLater(
      PluginDiscovery(bridge)
          .recommendationTags('test.discovery.repeated-tags'),
      throwsA(anything),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('home.randomTag.v2.test.discovery.repeated-tags'),
      isNull,
    );
  });
  for (final width in [288.0, 358.0, 520.0]) {
    testWidgets('four glass buttons remain bounded at $width', (tester) async {
      var selected = 0;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: StatefulBuilder(
                    builder: (context, setState) => GlassNavigationBar(
                      index: selected,
                      onSelected: (i) => setState(() => selected = i),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(GlassNavigationBar)).height, 64);
      await tester.tap(find.byTooltip('音乐库'));
      await tester.pumpAndSettle();
      expect(selected, 2);
      expect(tester.takeException(), isNull);
    });
  }
}
