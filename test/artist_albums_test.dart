import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/baka_category_tab.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PluginDiscovery discovery;
  const artist = MusicEntity(
    providerId: 'test.artist.fixture',
    kind: SearchKind.artist,
    raw: {'id': 7, 'name': 'Singer', 'singermid': 'KEEP'},
  );
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-artist-totals-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
    final bridge = await RustBridge.ensure({});
    PlayerService.init(BakaAudioHandler(), bridge);
    await bridge.importPlugin('artist-albums.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.artist.fixture',sourceId:'artist.v1',name:'ArtistFixture',author:'Fixture author',version:'2.0.0',capabilities:['collections.members']},handlers:{collections:{members:async({entity:a,cursor,kind:t})=>{
 const p=cursor==null?1:2;
 if(a.type==='album'){
  if(a.albumMid!=='MID1')throw Error('lost album metadata');
  return {items:[{id:9,title:'Album song'}],nextCursor:null,entity:a};
 }
 if(a.id!==7||a.singermid!=='KEEP')throw Error('lost artist metadata');
 if(t==='music')return {items:[{id:p,title:'Song'}],nextCursor:p===1?'songs-next':null,entity:p===1&&!a.noSongTotal?{songCount:603,albumCount:125}:{}};
 if(t!=='album')throw Error('wrong type');
 return {items:[{id:p,title:'Album '+p,albumMid:'MID'+p,artist:'Singer'}],nextCursor:p===1?'albums-next':null,entity:p===1?{songCount:603,albumCount:125}:{}};
}}}};
''');
    discovery = PluginDiscovery(bridge);
  });
  test(
    'native artist album contract, pagination and album drill-down',
    () async {
      final songs = await discovery.collection(artist, null);
      expect(songs.$2.single.title, 'Song');
      expect(songs.$1.artistSongCount, 603);
      expect(songs.$1.albumCount, 125);
      final moreSongs = await discovery.collection(songs.$1, songs.$4);
      expect(moreSongs.$1.artistSongCount, 603);
      expect(moreSongs.$1.albumCount, 125);
      final first = await discovery.artistAlbums(artist, null);
      expect(first.$2, isFalse);
      expect(first.$3.albumCount, 125);
      expect(first.$3.artistSongCount, 603);
      expect(first.$1.single.kind, SearchKind.album);
      expect(first.$1.single.providerId, artist.providerId);
      expect(first.$1.single.id, 1);
      final second = await discovery.artistAlbums(songs.$1, first.$4);
      expect(second.$3.albumCount, 125);
      expect(second.$2, isTrue);
      expect(second.$1.single.title, 'Album 2');
      expect(
        (await discovery.collection(first.$1.single, null)).$2.single.title,
        'Album song',
      );
    },
  );
  test(
    'artist totals stay distinct and reject ambiguous generic works counts',
    () {
      MusicEntity entity(Map<String, dynamic> raw) =>
          MusicEntity(providerId: 'fixture', kind: SearchKind.artist, raw: raw);
      expect(entity({'worksNum': 45}).artistSongCount, isNull);
      expect(entity({'albumCount': 45}).trackCount, isNull);
      expect(entity({'songCount': '603', 'albumCount': '45'}).trackCount, 603);
      expect(entity({'songCount': 0, 'albumCount': 0}).albumCount, 0);
      for (final bad in [-1, 1.5, '', false, 'bad']) {
        expect(entity({'songCount': bad}).trackCount, isNull);
      }
    },
  );
  testWidgets(
    'real artist page preserves independent totals while paging and switching tabs',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
      }

      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      await tester.pumpWidget(
        const MaterialApp(home: CollectionPage(entity: artist)),
      );
      await settle();
      expect(view().subtitle, 'ArtistFixture · ${SearchKind.artist.label}');
      expect(find.text(artist.providerId), findsNothing);
      expect(view().count, 603);
      expect(view().countKnown, isTrue);
      expect(view().itemCount, 1);
      view().onSelectionStart!();
      await tester.pump();
      expect(view().selecting, isTrue);
      view().onSelectAll!();
      await tester.pump();
      expect(view().selectedCount, 1);
      await tester.tap(find.byKey(const ValueKey('artist-tab-songs')));
      await tester.pump();
      expect(view().selecting, isTrue);
      expect(view().selectedCount, 1);
      await tester.tap(find.byKey(const ValueKey('artist-tab-albums')));
      await settle();
      expect(
        tester
            .widget<BakaCategoryTab>(
              find.byKey(const ValueKey('artist-tab-albums')),
            )
            .selected,
        isTrue,
      );
      expect(view().count, 125);
      expect(view().itemCount, 1);
      expect(view().selecting, isFalse);
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Album 1'))
            .subtitle,
        isA<Text>().having((text) => text.data, 'creator', 'Singer'),
      );
      final loadMore = tester
          .widget<TextButton>(find.widgetWithText(TextButton, '加载更多'))
          .onPressed!;
      await tester.runAsync(() async {
        await (loadMore as dynamic)();
      });
      await settle();
      expect(view().itemCount, 2);
      expect(
        tester
            .widget<BakaCategoryTab>(
              find.byKey(const ValueKey('artist-tab-albums')),
            )
            .selected,
        isTrue,
      );
      expect(view().count, 125);
      expect(find.text('已加载 2 张专辑'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('artist-tab-songs')));
      await settle();
      expect(
        tester
            .widget<BakaCategoryTab>(
              find.byKey(const ValueKey('artist-tab-songs')),
            )
            .selected,
        isTrue,
      );
      expect(view().count, 603);
      expect(view().itemCount, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          home: CollectionPage(
            entity: MusicEntity(
              providerId: artist.providerId,
              kind: artist.kind,
              raw: {...artist.raw, 'noSongTotal': true},
            ),
          ),
        ),
      );
      await settle();
      expect(view().countKnown, isFalse);
      await tester.tap(find.byKey(const ValueKey('artist-tab-albums')));
      await settle();
      await tester.tap(find.byKey(const ValueKey('artist-tab-songs')));
      await settle();
      expect(
        view().count,
        603,
        reason: 'album response can provide both artist totals',
      );
      expect(view().countKnown, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('unknown author totals are labelled as loaded counts', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CollectionView(
            title: 'Singer',
            subtitle: '',
            count: 3,
            countKnown: false,
            loadedCount: 0,
            itemCount: 3,
            albumMode: true,
            itemBuilder: (_, i) => Text('Album $i'),
            onBack: () {},
            onRefresh: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('已加载 3 张专辑'), findsOneWidget);
    expect(find.text('3 张专辑'), findsNothing);
  });
  testWidgets('album view uses album labels and hides song playback', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CollectionView(
            title: 'Singer',
            subtitle: '歌手',
            count: 2,
            loadedCount: 0,
            albumMode: true,
            itemCount: 2,
            sectionHeader: const Text('歌曲 / 专辑'),
            itemBuilder: (_, i) => ListTile(title: Text('Album $i')),
            onBack: () {},
            onRefresh: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 张专辑'), findsOneWidget);
    expect(find.text('专辑列表 (2)'), findsOneWidget);
    expect(find.textContaining('播放全部'), findsNothing);
    expect(find.text('Album 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
