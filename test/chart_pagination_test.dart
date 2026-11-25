import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/local_collection_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PluginDiscovery discovery;
  const chart = MusicEntity(
    platform: 'ChartPaginationFixture',
    kind: SearchKind.sheet,
    raw: {'id': 'top500', '_discoveryTopList': true, 'providerToken': 'keep'},
  );

  setUpAll(() async {
    await initializeLocalCollectionPlayer();
    final bridge = RustBridge.instance;
    await bridge.importPlugin('chart-pagination.js', '''
let calls=[];
module.exports={platform:'ChartPaginationFixture',
getTopListDetail:async(item,page)=>{
  if(item.providerToken!=='keep') throw Error('lost provider metadata');
  if(!Number.isInteger(page)||page<1) throw Error('missing page');
  calls.push(page);
  if(item.id==='legacy') return {musicList:[{id:'legacy',title:'Legacy song'}]};
  if(item.id==='empty') return {isEnd:true,musicList:[]};
  if(page>5) throw Error('requested past final page');
  return {isEnd:page===5,sheetItem:{title:'TOP500',worksNum:500},
    musicList:Array.from({length:100},(_,i)=>({id:(page-1)*100+i,
      title:'Song '+((page-1)*100+i),providerToken:item.providerToken}))};
},
getMusicSheetInfo:async(item,page)=>({musicList:[{id:page,title:'Sheet song'}]}),
search:async()=>({isEnd:true,data:calls.map((page,i)=>({id:i,page}))}),
getTopLists:async()=>{calls=[];return []}
};
''');
    discovery = PluginDiscovery(bridge);
  });

  test(
    'chart pages preserve metadata, rank order and explicit completion',
    () async {
      var entity = chart;
      final ids = <Object?>[];
      for (var page = 1; page <= 5; page++) {
        final result = await discovery.collection(entity, page);
        entity = result.$1;
        expect(entity.title, 'TOP500');
        expect(entity.trackCount, 500);
        expect(entity.raw['_discoveryTopList'], isTrue);
        expect(result.$2, hasLength(100));
        expect(result.$2.first.raw['providerToken'], 'keep');
        expect(result.$3, page == 5);
        ids.addAll(result.$2.map((track) => track.id));
      }
      expect(ids, List.generate(500, (i) => i));
    },
  );

  test(
    'legacy charts default to complete without changing sheet pagination',
    () async {
      MusicEntity variant(String id) => MusicEntity(
        platform: chart.platform,
        kind: chart.kind,
        raw: {...chart.raw, 'id': id},
      );
      final result = await discovery.collection(variant('legacy'), 1);
      expect(result.$2.single.id, 'legacy');
      expect(result.$3, isTrue);
      final empty = await discovery.collection(variant('empty'), 1);
      expect(empty.$2, isEmpty);
      expect(empty.$3, isTrue);
      final sheet = MusicEntity(
        platform: chart.platform,
        kind: SearchKind.sheet,
        raw: const {'id': 'sheet'},
      );
      final sheetPage = await discovery.collection(sheet, 2);
      expect(sheetPage.$2.single.id, 2);
      expect(sheetPage.$3, isFalse);
    },
  );

  testWidgets('scrolling TOP500 loads all five pages and stops at isEnd', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => RustBridge.instance.callEntry(chart.platform, 'getTopLists', []),
    );
    CollectionView view() =>
        tester.widget<CollectionView>(find.byType(CollectionView));
    Future<void> waitForCount(int count) async {
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.byType(CollectionView).evaluate().isNotEmpty &&
            view().tracks.length == count) {
          await tester.pump(const Duration(milliseconds: 100));
          return;
        }
      }
      fail('Chart did not finish loading $count songs');
    }

    await tester.pumpWidget(
      const MaterialApp(home: CollectionPage(entity: chart)),
    );
    await waitForCount(100);
    expect(view().count, 500);
    for (var page = 2; page <= 5; page++) {
      final position = view().controller!.position;
      position.jumpTo(position.maxScrollExtent);
      await waitForCount(page * 100);
    }
    expect(
      view().tracks.map((track) => track.id),
      List.generate(500, (i) => i),
    );
    final position = view().controller!.position;
    position.jumpTo(0);
    position.jumpTo(position.maxScrollExtent);
    await tester.pump(const Duration(milliseconds: 100));
    final calls = await tester.runAsync(
      () => discovery.search(chart.platform, '', SearchKind.music, 1),
    );
    expect(calls!.items.map((item) => item['page']), [1, 2, 3, 4, 5]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
