import 'dart:async';
import 'dart:io';

import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/baka_category_tab.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/player/player_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/local_collection_setup.dart';

Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(
    ready(),
    isTrue,
    reason:
        'native artist operation must finish: ${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).toList()}',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const provider = 'test.artist.navigation';
  late RustBridge bridge;
  late HttpServer server;
  late Completer<void> release;
  var detailCalls = 0;
  setUpAll(() async {
    await initializeLocalCollectionPlayer();
    bridge = RustBridge.instance;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      detailCalls++;
      await release.future;
      request.response.write('ready');
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    await bridge.importPlugin('artist-navigation.js', '''// @baka-provider 2
const singer={id:7,name:'Singer',artwork:'https://example.test/seed.png',token:{artist:'keep'},type:'music'};
module.exports={manifest:{apiVersion:2,kind:'provider',id:'$provider',sourceId:'fixture.v1',name:'Artist navigation',author:'Tests',version:'1.0.0',supportedSearchType:['music','artist'],capabilities:['search','entities.get','collections.members']},handlers:{
 search:async({kind})=>({items:kind==='artist'?[{...singer,type:'artist'}]:[{id:99,title:'Fixture song',artists:[singer]}],nextCursor:null}),
 entities:{get:async({entity:a},sdk)=>{
  if(a.kind==='music')return {artists:[singer]};
  if(a.id!==7||a.kind!=='artist'||a.providerId!=='$provider'||a.token.artist!=='keep'||a.type!=='artist')throw Error('lost artist identity');
  await sdk.http.request({url:'http://127.0.0.1:${server.port}/detail',responseType:'text'});
  return {id:999,providerId:'other',kind:'music',type:'music',name:'Hydrated singer',artwork:'https://example.test/detail.png'};
 }},
 collections:{members:async({entity:a,kind,cursor})=>{
  if(a.id!==7||a.kind!=='artist'||a.providerId!=='$provider'||a.token.artist!=='keep'||a.type!=='artist')throw Error('lost artist reference');
  return kind==='album'?{items:[{id:12,title:'Album'}],nextCursor:null,entity:{artwork:'https://example.test/album.png'}}:
   {items:[{id:cursor===null?1:2,title:'Member song',artwork:'https://example.test/song-cover.png'}],nextCursor:cursor===null?'next':null,entity:{name:'',artwork:'',avatar:null}};
 }}
}};
''');
  });
  setUp(() {
    release = Completer<void>();
    detailCalls = 0;
  });
  tearDown(() {
    if (!release.isCompleted) release.complete();
  });

  test(
    'empty hydration preserves avatar and immutable artist routing identity',
    () {
      const entity = MusicEntity(
        providerId: provider,
        kind: SearchKind.artist,
        raw: {
          'id': 7,
          'type': 'artist',
          'avatar': 'https://example.test/avatar.png',
          'name': 'Singer',
        },
      );
      final updated = entity.merged({
        'id': 999,
        'providerId': 'other',
        'kind': 'music',
        'type': 'music',
        'name': '',
        'artwork': '',
        'avatar': null,
      });
      expect(updated.artwork, entity.artwork);
      expect(updated.title, 'Singer');
      expect(updated.toPluginJson(), entity.toPluginJson());
    },
  );

  for (final entry in ['search', 'player', 'artist search']) {
    testWidgets(
      '$entry opens the same artist and hydrates both collection tabs',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final result = await tester.runAsync(
          () => bridge.search(provider, 'fixture', null),
        );
        final source = result!.$1.single;
        if (entry == 'player') {
          PlayerService.instance.currentTrack.value = await tester.runAsync(
            () => bridge.getMusicInfo(source),
          );
        }
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: entry != 'player'
                  ? SearchPage(
                      padding: EdgeInsets.zero,
                      snackbarHost: MiuixSnackbarHostState(),
                      initialQuery: 'fixture',
                    )
                  : const PlayerPage(),
            ),
          ),
        );
        if (entry == 'artist search') {
          await waitFor(
            tester,
            () => find
                .byKey(const ValueKey('search-tab-artist'))
                .evaluate()
                .isNotEmpty,
          );
          await tester.tap(find.byKey(const ValueKey('search-tab-artist')));
          final artistRow = find.ancestor(
            of: find.text('Singer'),
            matching: find.byType(InkWell),
          );
          await waitFor(
            tester,
            () =>
                find.byType(MusicTrackTile).evaluate().isEmpty &&
                artistRow.evaluate().isNotEmpty,
          );
          tester.widget<InkWell>(artistRow.first).onTap!();
        } else if (entry == 'search') {
          await waitFor(
            tester,
            () => find.byType(MusicTrackTile).evaluate().isNotEmpty,
          );
          tester
              .widget<MusicTrackTile>(find.byType(MusicTrackTile).first)
              .onMore!();
        } else {
          await waitFor(
            tester,
            () => find.byIcon(Icons.more_vert_rounded).evaluate().isNotEmpty,
          );
          await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
        }
        if (entry != 'artist search') {
          await waitFor(
            tester,
            () => find.textContaining('Singer (id: 7)').evaluate().isNotEmpty,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Singer (id: 7)'));
        }
        CollectionView view() =>
            tester.widget<CollectionView>(find.byType(CollectionView));
        await waitFor(
          tester,
          () =>
              find.byType(CollectionView).evaluate().isNotEmpty &&
              view().itemCount == 1 &&
              detailCalls == 1,
        );
        final page = tester.widget<CollectionPage>(find.byType(CollectionPage));
        expect(
          ModalRoute.of(tester.element(find.byType(CollectionPage))),
          isA<AdaptivePageRoute<void>>(),
        );
        expect(page.entity.id, 7);
        expect(page.entity.providerId, provider);
        expect(page.entity.raw['token'], {'artist': 'keep'});
        expect(view().artwork, 'https://example.test/seed.png');
        release.complete();
        await waitFor(tester, () => view().title == 'Hydrated singer');
        expect(view().artwork, 'https://example.test/detail.png');
        await tester.tap(find.byKey(const ValueKey('artist-tab-albums')));
        await waitFor(
          tester,
          () => view().artwork == 'https://example.test/album.png',
        );
        await tester.tap(find.byKey(const ValueKey('artist-tab-songs')));
        await tester.pump();
        expect(
          tester
              .widget<BakaCategoryTab>(
                find.byKey(const ValueKey('artist-tab-songs')),
              )
              .selected,
          isTrue,
        );
        final loadMore = tester.widget<TextButton>(
          find.widgetWithText(TextButton, '加载更多'),
        );
        loadMore.onPressed!();
        await waitFor(tester, () => view().itemCount == 2);
        expect(view().artwork, 'https://example.test/album.png');
        expect(view().title, 'Hydrated singer');
        expect(detailCalls, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        PlayerService.instance.currentTrack.value = null;
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('late artist details do not update a replacement page', (
    tester,
  ) async {
    const artist = MusicEntity(
      providerId: provider,
      kind: SearchKind.artist,
      raw: {
        'id': 7,
        'name': 'Singer',
        'type': 'artist',
        'token': {'artist': 'keep'},
      },
    );
    await tester.pumpWidget(
      const MaterialApp(home: CollectionPage(entity: artist)),
    );
    await waitFor(
      tester,
      () =>
          detailCalls == 1 &&
          tester
                  .widget<CollectionView>(find.byType(CollectionView))
                  .itemCount ==
              1,
    );
    expect(
      tester.widget<CollectionView>(find.byType(CollectionView)).artwork,
      isNull,
      reason: 'a member album cover must not impersonate the artist',
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('Replacement'))),
    );
    release.complete();
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.text('Replacement'), findsOneWidget);
    expect(find.text('Hydrated singer'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
