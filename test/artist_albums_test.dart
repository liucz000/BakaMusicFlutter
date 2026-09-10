import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PluginDiscovery discovery;
  const artist = MusicEntity(
    platform: 'ArtistFixture',
    kind: SearchKind.artist,
    raw: {'id': 7, 'name': 'Singer', 'singermid': 'KEEP'},
  );
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('artist-albums.js', '''
module.exports={platform:'ArtistFixture',
getArtistWorks:async(a,p,t)=>{
  if(a.id!==7 || a.singermid!=='KEEP') throw Error('lost artist metadata');
  if(t==='music') return {isEnd:true,data:[{id:1,title:'Song'}]};
  if(t!=='album') throw Error('wrong type');
  return {isEnd:p>=2,data:[{id:p,title:'Album '+p,albumMid:'MID'+p,artist:'Singer'}]};
},
getAlbumInfo:async(a,p)=>{
  if(a.albumMid!=='MID1') throw Error('lost album metadata');
  return {isEnd:true,musicList:[{id:9,title:'Album song'}]};
}};
''');
    discovery = PluginDiscovery(bridge);
  });
  test(
    'native artist album contract, pagination and album drill-down',
    () async {
      final songs = await discovery.collection(artist, 1);
      expect(songs.$2.single.title, 'Song');
      final first = await discovery.artistAlbums(artist, 1);
      expect(first.$2, isFalse);
      expect(first.$1.single.kind, SearchKind.album);
      expect(first.$1.single.platform, artist.platform);
      expect(first.$1.single.id, 1);
      final second = await discovery.artistAlbums(artist, 2);
      expect(second.$2, isTrue);
      expect(second.$1.single.title, 'Album 2');
      expect(
        (await discovery.collection(first.$1.single, 1)).$2.single.title,
        'Album song',
      );
    },
  );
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
