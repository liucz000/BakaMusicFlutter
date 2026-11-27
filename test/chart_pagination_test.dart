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
    providerId: 'test.chart.pagination',
    kind: SearchKind.sheet,
    raw: {'id': 'top500', 'type': 'chart', 'providerToken': 'keep'},
  );

  setUpAll(() async {
    await initializeLocalCollectionPlayer();
    final bridge = RustBridge.instance;
    await bridge.importPlugin('chart-pagination.js', '''
// @baka-provider 2
let calls=[];
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.chart.pagination',sourceId:'chart.v1',name:'ChartPaginationFixture',author:'Fixture author',version:'2.0.0',supportedSearchType:['music'],capabilities:['collections.members','search','discovery.charts']},handlers:{
collections:{members:async({entity:item,cursor})=>{
 const page=cursor==null?1:Number(cursor.slice('page-'.length));
 if(item.type!=='chart')return {items:[{id:page,title:'Sheet song'}],nextCursor:'page-'+(page+1)};
 if(item.providerToken!=='keep')throw Error('lost provider metadata');calls.push(page);
 if(item.id==='single')return {items:[{id:'single',title:'Single song'}],nextCursor:null};
 if(item.id==='empty')return {items:[],nextCursor:null};
 if(page>5)throw Error('requested past final page');
 return {items:Array.from({length:100},(_,i)=>({id:(page-1)*100+i,title:'Song '+((page-1)*100+i),providerToken:item.providerToken})),nextCursor:page===5?null:'page-'+(page+1),entity:{title:'TOP500',worksNum:500},total:500};
}},
search:async()=>({items:calls.map((page,i)=>({id:i,page})),nextCursor:null}),
discovery:{charts:async()=>{calls=[];return {items:[],nextCursor:null};}}
}};
''');
    discovery = PluginDiscovery(bridge);
  });

  test(
    'chart pages preserve metadata, rank order and explicit completion',
    () async {
      var entity = chart;
      String? cursor;
      final ids = <Object?>[];
      for (var page = 1; page <= 5; page++) {
        final result = await discovery.collection(entity, cursor);
        entity = result.$1;
        cursor = result.$4;
        expect(entity.title, 'TOP500');
        expect(entity.trackCount, 500);
        expect(entity.raw['type'], 'chart');
        expect(result.$2, hasLength(100));
        expect(result.$2.first.raw['providerToken'], 'keep');
        expect(result.$3, page == 5);
        ids.addAll(result.$2.map((track) => track.id));
      }
      expect(ids, List.generate(500, (i) => i));
    },
  );

  test(
    'single-page charts complete without changing sheet pagination',
    () async {
      MusicEntity variant(String id) => MusicEntity(
        providerId: chart.providerId,
        kind: chart.kind,
        raw: {...chart.raw, 'id': id},
      );
      final result = await discovery.collection(variant('single'), null);
      expect(result.$2.single.id, 'single');
      expect(result.$3, isTrue);
      final empty = await discovery.collection(variant('empty'), null);
      expect(empty.$2, isEmpty);
      expect(empty.$3, isTrue);
      final sheet = MusicEntity(
        providerId: chart.providerId,
        kind: SearchKind.sheet,
        raw: const {'id': 'sheet'},
      );
      final sheetPage = await discovery.collection(sheet, 'page-2');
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
      () => RustBridge.instance.callProviderCapability(
        chart.providerId,
        'discovery.charts',
        {'cursor': null, 'limit': 30},
      ),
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
      () => discovery.search(chart.providerId, '', SearchKind.music, null),
    );
    expect(calls!.items.map((item) => item['page']), [1, 2, 3, 4, 5]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
