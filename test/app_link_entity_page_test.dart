import 'package:baka_music/features/search/app_link_entity_page.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/app_link.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
    await bridge.importPlugin('app-link-fixture.js', r'''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.app-link',sourceId:'fixture.v1',name:'Link fixture',author:'Tests',version:'1.0.0',capabilities:['links.resolve','collections.members','media.prepare','entities.get']},handlers:{
links:{resolve:({url})=>url.includes('wrong-owner')?{providerId:'other.owner',kind:'music',id:7}:url.includes('bad-id')?{kind:'music',id:{bad:1}}:{kind:'music',id:'007',title:'Linked preview',opaque:{authorization:'preserved'}}},
entities:{get:({entity})=>({...entity,title:entity.title||'Hydrated title'})},
collections:{members:()=>({items:[],nextCursor:null})},media:{prepare:()=>{throw Error('MUST NOT AUTOPLAY')}}}};
''');
  });
  test('public decoder uses actual native normalization', () async {
    final link = await AppLink.decode(
      'bakamusic://search?providerId=test.app-link&type=album&keyword=hello%20world',
    );
    expect(link!.target, AppLinkTarget.search);
    expect(link.providerId, 'test.app-link');
    expect(link.kind, 'album');
    expect(link.keyword, 'hello world');
    expect(await AppLink.decode('https://example.com/music'), isNull);
    await expectLater(
      AppLink.decode('bakamusic://search?unknown=1'),
      throwsA(anything),
    );
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
  }

  Widget view(AppLink link) => MiuixSystemTheme(
    child: MaterialApp(home: AppLinkEntityPage(link: link)),
  );
  testWidgets(
    'selected provider resolves direct typed entity into preview without playback',
    (tester) async {
      await tester.pumpWidget(
        view(
          const AppLink(
            target: AppLinkTarget.link,
            providerId: 'test.app-link',
            url: 'https://example.com/song',
          ),
        ),
      );
      await settle(tester);
      expect(find.byType(MusicTrackTile), findsOneWidget);
      final track = tester
          .widget<MusicTrackTile>(find.byType(MusicTrackTile))
          .track;
      expect(track.id, '007');
      expect(track.providerId, 'test.app-link');
      expect(track.raw['opaque'], {'authorization': 'preserved'});
      expect(find.text('播放'), findsOneWidget);
      expect(find.byType(CollectionPage), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'reference-only music hydrates title without changing canonical ID',
    (tester) async {
      await tester.pumpWidget(
        view(
          const AppLink(
            target: AppLinkTarget.entity,
            entity: {
              'providerId': 'test.app-link',
              'kind': 'music',
              'type': 'music',
              'id': 7,
            },
          ),
        ),
      );
      await settle(tester);
      final track = tester
          .widget<MusicTrackTile>(find.byType(MusicTrackTile))
          .track;
      expect(track.title, 'Hydrated title');
      expect(track.id, 7);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final path in ['wrong-owner', 'bad-id']) {
    testWidgets('resolver rejects $path without publishing actions', (
      tester,
    ) async {
      await tester.pumpWidget(
        view(
          AppLink(
            target: AppLinkTarget.link,
            providerId: 'test.app-link',
            url: 'https://example.com/$path',
          ),
        ),
      );
      await settle(tester);
      expect(find.byType(MusicTrackTile), findsNothing);
      expect(find.text('重试'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('catalog disable retires existing preview and actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      view(
        const AppLink(
          target: AppLinkTarget.entity,
          entity: {
            'providerId': 'test.app-link',
            'kind': 'music',
            'type': 'music',
            'id': 7,
            'title': 'Direct preview',
          },
        ),
      ),
    );
    await settle(tester);
    expect(find.byType(MusicTrackTile), findsOneWidget);
    await tester.runAsync(
      () => bridge.setPluginEnabled('test.app-link', false),
    );
    await settle(tester);
    expect(find.byType(MusicTrackTile), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => bridge.setPluginEnabled('test.app-link', true));
  });
}
