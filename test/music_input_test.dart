import 'dart:convert';

import 'package:baka_music/features/library/music_input_page.dart';
import 'package:baka_music/rust/bridge.dart';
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
    await bridge.importPlugin('input.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.input.fixture',sourceId:'input.v1',name:'Input test',author:'Fixture author',version:'2.0.0',capabilities:['links.resolve','collections.members','entities.get','media.resolve'],hints:{importMusicSheet:[' Playlist link instructions ', '', null, 'Playlist link instructions'],getMusicInfo:['Song ID instructions']}},handlers:{
 links:{resolve:async({url:input,kind})=>{if(input==='fail')throw Error('provider failed');if(input.includes('https://'))return {id:'7212881424938960908',type:'music',opaque:'preserved'};return {id:input==='empty'?'empty':7,type:'sheet',title:'Imported playlist',description:'Provider description'};}},
 collections:{members:async({entity,cursor})=>({entity,items:entity.id==='empty'?[]:[{id:42,title:'Song',token:'private'},{id:42,title:'Duplicate'}],nextCursor:null})},
 entities:{get:async({entity:t})=>({id:t.id==='7212881424938960908'?t.id:42,title:'Song',songmid:t.id})},
 media:{resolve:async()=>({url:'https://example.test/song'})}
}};
''');
  });

  test(
    'FFI import and play-by-id preserve provider identity and metadata',
    () async {
      final plugin = bridge.pluginCatalog.single;
      expect(plugin.hints['importMusicSheet'], ['Playlist link instructions']);
      expect(plugin.hints['getMusicInfo'], ['Song ID instructions']);
      final sheet = await bridge.callEntry(plugin.id, '__importMusicSheet', [
        'url',
      ]) as Map;
      expect(sheet['ownerId'], plugin.id);
      expect(sheet['description'], 'Provider description');
      expect(sheet['musicList'], hasLength(1));
      expect(sheet['musicList'][0]['id'], 42);
      expect(sheet['musicList'][0]['token'], 'private');
      final resolved =
          await bridge.callEntry(plugin.id, '__playById', [' MID ', []]) as Map;
      expect(resolved['track']['id'], 42);
      expect(resolved['track']['songmid'], 'MID');
      expect(resolved['track']['providerId'], plugin.id);
      final reused = await bridge.callEntry(plugin.id, '__playById', [
        'MID',
        [resolved['track']],
      ]) as Map;
      expect(reused['queueIndex'], 0);
      expect(reused['track']['id'], 42);
      expect(reused['track']['providerId'], plugin.id);
      await expectLater(
        bridge.callEntry(plugin.id, '__importMusicSheet', ['empty']),
        throwsA(isA<RustBridgeException>()),
      );
    },
  );

  test('FFI ID playback publishes the resolved song ID and reuses canonical queue entries', () async {
    final plugin = bridge.pluginCatalog.single;
    const input = '《すずめ feat.十明》@汽水音乐 https://qishui.douyin.com/s/i4Rt66s2/';
    final resolved =
        await bridge.callEntry(plugin.id, '__playById', [input, []]) as Map;
    final track = resolved['track'] as Map;
    expect(track['id'], '7212881424938960908');
    expect(track['kind'], 'music');
    expect(track['providerId'], plugin.id);
    expect(track['opaque'], 'preserved');
    expect(track['title'], 'Song');
    final identity =
        await bridge.callEntry(plugin.id, '__musicIdentity', [track]) as Map;
    expect(jsonDecode(identity['song']['copy'])['id'], '7212881424938960908');
    final reused = await bridge.callEntry(plugin.id, '__playById', [
      input,
      [
        {
          'providerId': plugin.id,
          'kind': 'music',
          'id': input,
          'title': 'Old malformed entry',
        },
        track,
      ],
    ]) as Map;
    expect(reused['queueIndex'], 1);
    expect(reused['track']['id'], '7212881424938960908');
  });

  for (final width in [320.0, 600.0]) {
    testWidgets('import preview and retry at width $width', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: MiuixSystemTheme(child: MusicInputPage(importPlaylist: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Playlist link instructions'), findsOneWidget);
      expect(find.text('Song ID instructions'), findsNothing);
      await tester.tap(find.text('解析歌单'));
      await tester.pumpAndSettle();
      expect(find.text('请输入歌单链接或 ID'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'url');
      await tester.tap(find.text('解析歌单'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(find.text('Imported playlist'), findsOneWidget);
      expect(find.text('1 首歌曲'), findsOneWidget);
      expect(find.text('保存到音乐库'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('继续导入'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(
        (await SharedPreferences.getInstance()).getString(
          'musicInput.importProvider.v2',
        ),
        bridge.pluginCatalog.single.id,
      );
    });
  }

  testWidgets('ID hints follow the selected plugin', (tester) async {
    await tester.runAsync(
      () => bridge.importPlugin('second-input.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.input.second',sourceId:'input.v1',name:'Second',author:'Fixture author',version:'2.0.0',capabilities:['entities.get'],hints:{getMusicInfo:'Second ID instructions'}},handlers:{entities:{get:async({entity})=>entity}}};
'''),
    );
    final second = bridge.pluginCatalog.last;
    addTearDown(() => bridge.removePlugin(second.id));
    await tester.pumpWidget(
      const MaterialApp(
        home: MiuixSystemTheme(child: MusicInputPage(importPlaylist: false)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Song ID instructions'), findsOneWidget);
    expect(find.text('Playlist link instructions'), findsNothing);
    tester
        .widget<MiuixWindowDropdownPreference>(
          find.byType(MiuixWindowDropdownPreference),
        )
        .onSelectedIndexChange!(1);
    await tester.pumpAndSettle();
    expect(find.text('Second ID instructions'), findsOneWidget);
    expect(find.text('Song ID instructions'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(568, 320), const Size(844, 390)]) {
    testWidgets('input and preview actions stay above IME at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 160);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.6)),
            child: child!,
          ),
          home: const MiuixSystemTheme(
            child: MusicInputPage(importPlaylist: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(MusicInputPage));
      final scroll = find
          .descendant(
            of: find.byKey(const PageStorageKey('music-input-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byType(TextField),
        120,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'url');
      final controller = tester
          .widget<TextField>(find.byType(TextField))
          .controller;
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(MusicInputPage)), same(state));
      expect(controller!.text, 'url');
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      tester.state<ScrollableState>(scroll).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('解析歌单'),
        120,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.text('解析歌单')).dy,
        lessThanOrEqualTo(size.height - 160),
      );
      await tester.tap(find.text('解析歌单'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Imported playlist'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('import-continue')));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('import-continue'))).dy,
        lessThanOrEqualTo(size.height - 160),
      );
      await tester.tap(find.byKey(const ValueKey('import-continue')));
      await tester.pumpAndSettle();
      expect(controller.text, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
