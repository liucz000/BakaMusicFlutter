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
module.exports={platform:'Input test',version:'1',
 hints:{importMusicSheet:[' Playlist link instructions ', '', null, 'Playlist link instructions'],getMusicInfo:['Song ID instructions']},
 importMusicSheet:async input=>{
   if(input==='empty') return [];
   if(input==='fail') throw Error('provider failed');
   return {id:7,title:'Imported playlist',description:'Provider description',
     musicList:[{id:42,title:'Song',token:'private'},{id:42,title:'Duplicate'}]};
 },getMusicInfo:async t=>({id:42,title:'Song',songmid:t.id}),
 getMediaSource:async()=>({url:'https://example.test/song'})};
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
      expect(sheet['platform'], plugin.id);
      expect(sheet['description'], 'Provider description');
      expect(sheet['musicList'], hasLength(1));
      expect(sheet['musicList'][0]['id'], 42);
      expect(sheet['musicList'][0]['token'], 'private');
      final resolved =
          await bridge.callEntry(plugin.id, '__playById', [' MID ', []]) as Map;
      expect(resolved['track']['id'], 42);
      expect(resolved['track']['songmid'], 'MID');
      final reused = await bridge.callEntry(plugin.id, '__playById', [
        'MID',
        [resolved['track']],
      ]) as Map;
      expect(reused['queueIndex'], 0);
      expect(reused['track']['id'], 42);
      await expectLater(
        bridge.callEntry(plugin.id, '__importMusicSheet', ['empty']),
        throwsA(isA<RustBridgeException>()),
      );
    },
  );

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
          'musicInput.importPlugin',
        ),
        bridge.pluginCatalog.single.id,
      );
    });
  }

  testWidgets('ID hints follow the selected plugin', (tester) async {
    await tester.runAsync(
      () => bridge.importPlugin('second-input.js', '''
module.exports={platform:'Second',version:'1',hints:{getMusicInfo:'Second ID instructions'},getMusicInfo:async t=>t};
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
        .widget<MiuixOverlayDropdownPreference>(
          find.byType(MiuixOverlayDropdownPreference),
        )
        .onSelectedIndexChange!(1);
    await tester.pumpAndSettle();
    expect(find.text('Second ID instructions'), findsOneWidget);
    expect(find.text('Song ID instructions'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
