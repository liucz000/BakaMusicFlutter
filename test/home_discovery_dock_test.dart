import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/widgets/glass_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('grouped discovery preserves opaque IDs and covers', () {
    final cards = parseDiscoveryCards([
      {
        'title': 'group',
        'data': [
          {'id': 42, 'coverImg': 'cover'},
          {'id': '007'},
        ],
      },
    ]);
    expect(cards.map((v) => v['id']), [42, '007']);
    expect(
      MusicEntity(
        platform: 'p',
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
module.exports={platform:'Discovery fixture',supportedSearchType:['music','sheet'],
search:async(q,p,type)=>{if(type!=='sheet')throw Error('wrong type');return {isEnd:true,data:[{id:42,title:q}]};},
getRecommendSheetTags:async()=>({pinned:[{id:'tag'}]}),
getRecommendSheetsByTag:async(t,p)=>{if(t.id!=='tag'||p!==1)throw Error('wrong tag');return {data:[{id:'sheet',title:'Recommended'}]};},
getTopLists:async()=>[{title:'Group',data:[{id:'top',title:'Chart'}]}],
getTopListDetail:async(t)=>({musicList:[{id:99,title:t.title,artist:'Singer'}]})};
""");
    final discovery = PluginDiscovery(bridge);
    final platform = bridge.platforms.single;
    expect(discovery.supportedKinds(platform), contains(SearchKind.sheet));
    expect(
      (await discovery.search(
        platform,
        'query',
        SearchKind.sheet,
        1,
      )).items.single['id'],
      42,
    );
    expect(
      (await discovery.recommendations(platform)).single.title,
      'Recommended',
    );
    final chart = (await discovery.charts(platform)).single;
    final (_, tracks, end) = await discovery.collection(chart, 1);
    expect(tracks.single.id, 99);
    expect(end, isTrue);
    expect((await discovery.collection(chart, 2)).$2, isEmpty);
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
