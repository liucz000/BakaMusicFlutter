import 'dart:io';

import 'package:baka_music/features/home/home_page.dart';
import 'package:baka_music/features/home/discovery_widgets.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  const platform = 'test.daily.fixture';
  late HttpServer delayServer;
  late String delayUrl;
  late String id;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    delayServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    delayUrl = 'http://127.0.0.1:${delayServer.port}/delay';
    delayServer.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      request.response.write('ready');
      await request.response.close();
    });
    addTearDown(() => delayServer.close(force: true));
    bridge = await RustBridge.ensure({});
    await bridge.importPlugin('daily-fixture.js', r'''
// @baka-provider 2
let stableCalls=0;
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.daily.fixture',sourceId:'daily.v1',name:'Daily fixture',author:'Fixture author',version:'2.0.0',capabilities:['search','discovery.daily','collections.members','discovery.playlists'],supportedSearchType:['music'],userVariables:[{key:'account',name:'Account'},{key:'mode',name:'Mode'}]},handlers:{
 search:async()=>({items:[],nextCursor:null}),
 discovery:{daily:async(_,sdk)=>{
  const vars=sdk.settings;const wait=()=>sdk.http.request({url:vars.delayUrl,responseType:'text'});
  const meta={title:'Seven discoveries',accountName:'Fixture service',connectUrl:'https://fixture.example/connect',items:[],nextCursor:null};
  if(!vars.account)return {...meta,state:'unconfigured'};
  if(vars.mode==='expired')return {...meta,state:'ready',date:'provider calendar',refreshAt:Date.now()-1000,sheetItem:{id:'expired'}};
  const account=vars.account;
  if(account==='Stable'){stableCalls++;if(stableCalls>1)await wait();if(stableCalls===3)throw new Error('temporary network failure');if(stableCalls===4)return {...meta,state:'updating'};}
  if(vars.mode==='slow')await wait();
  return {...meta,state:'ready',date:'provider calendar',refreshAt:Date.now()+3600000,sheetItem:{id:'provider-daily',title:account+' discoveries',description:account+' daily description',artwork:'https://fixture.example/'+account+'.jpg',_providerDaily:true}};
 },playlists:async()=>({items:[{id:'curated',title:'Curated fixture'}],nextCursor:null})},
 collections:{members:async({entity:sheet,cursor})=>({items:cursor===null&&sheet._providerDaily?[{id:'detail',title:'Full daily detail'}]:[],nextCursor:null,entity:sheet})}
}};
''');
    id = bridge.pluginFor(platform)!.id;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('home.platform.v1', id);
  });

  Future<void> variables(Map<String, String> values) =>
      bridge.setPluginVariables(id, {...values, 'delayUrl': delayUrl});
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  Widget view() => const MiuixSystemTheme(
    child: MaterialApp(
      home: Scaffold(body: HomePage(padding: EdgeInsets.zero)),
    ),
  );

  test('daily recommendation resolves to a normal playlist', () async {
    await variables({'account': 'First'});
    final discovery = PluginDiscovery(bridge);
    final result = await discovery.dailyRecommendations(platform);
    expect(result.title, 'Seven discoveries');
    expect(result.date, 'provider calendar');
    expect(result.connectUrl, 'https://fixture.example/connect');
    expect(result.sheet!.raw['_providerDaily'], isTrue);
    expect(result.sheet!.artwork, 'https://fixture.example/First.jpg');
    expect(result.sheet!.description, 'First daily description');
    final detail = await discovery.collection(result.sheet!, null);
    expect(detail.$2.single.title, 'Full daily detail');
    expect(detail.$3, isTrue);
    await variables({'account': 'Second'});
    final changed = await discovery.dailyRecommendations(platform);
    expect(changed.sheet!.title, 'Second discoveries');
    expect(changed.sheet!.artwork, 'https://fixture.example/Second.jpg');
    await variables({'account': 'Second', 'mode': 'expired'});
    expect((await discovery.dailyRecommendations(platform)).state, 'updating');
    await variables({});
    expect(
      (await discovery.dailyRecommendations(platform)).state,
      'unconfigured',
    );
  });

  testWidgets('daily recommendation replaces the discovery hero', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => variables({'account': 'First'}));
    await tester.pumpWidget(view());
    await settle(tester);
    expect(find.byType(DiscoveryHero), findsOneWidget);
    expect(find.text('Seven discoveries'), findsOneWidget);
    expect(find.text('First discoveries'), findsOneWidget);
    expect(find.text('First daily description'), findsOneWidget);
    final artwork = find.descendant(
      of: find.byType(DiscoveryHero),
      matching: find.byType(TrackArtwork),
    );
    expect(
      tester.widget<TrackArtwork>(artwork).url,
      'https://fixture.example/First.jpg',
    );
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(find.text('First discoveries'), findsOneWidget);
    expect(find.text('First daily description'), findsOneWidget);
    await tester.runAsync(() => variables({'account': 'Second'}));
    await settle(tester);
    expect(find.text('First discoveries'), findsNothing);
    expect(find.text('Second discoveries'), findsOneWidget);
    expect(
      tester.widget<TrackArtwork>(artwork).url,
      'https://fixture.example/Second.jpg',
    );
    await tester.runAsync(() => variables({}));
    await settle(tester);
    expect(find.byType(DiscoveryHero), findsOneWidget);
    expect(find.text('Second discoveries'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('late daily response cannot overwrite changed plugin variables', (
    tester,
  ) async {
    await tester.runAsync(() => variables({'account': 'Old', 'mode': 'slow'}));
    await tester.pumpWidget(view());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.runAsync(() => variables({'account': 'New'}));
    await settle(tester);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await settle(tester);
    expect(find.text('Old discoveries'), findsNothing);
    expect(find.text('New discoveries'), findsOneWidget);
    expect(find.byType(DiscoveryHero), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'refresh keeps the daily hero during loading and transient failures',
    (tester) async {
      await tester.runAsync(() => variables({'account': 'Stable'}));
      await tester.pumpWidget(view());
      await settle(tester);
      for (var attempt = 0; attempt < 4; attempt++) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(find.text('Stable discoveries'), findsOneWidget);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        expect(find.text('Stable discoveries'), findsOneWidget);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 400)),
        );
        await settle(tester);
        expect(find.text('Stable discoveries'), findsOneWidget);
        final hero = tester.widget<DiscoveryHero>(find.byType(DiscoveryHero));
        expect(hero.entity!.artwork, 'https://fixture.example/Stable.jpg');
      }
      await tester.runAsync(() => variables({}));
      await settle(tester);
      expect(find.text('Stable discoveries'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
}
