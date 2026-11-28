import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/widgets/track_identity_menu.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'native FFI preserves raw singer fallback without a loaded plugin',
    () async {
      SharedPreferences.setMockInitialValues({});
      await RustBridge.ensure({});
      final menu = await TrackIdentityMenu.load(
        Track.fromJson({
          'id': 42,
          'title': 'Song',
          'ar': [
            {'id': 1, 'name': 'A'},
            {'id': 2, 'name': 'B'},
          ],
          'album': {'id': 3, 'name': 'Album'},
        }, providerId: 'missing-plugin'),
      );
      expect(menu.data['artist']['title'], '作者: A, B (id: 1)');
      expect(menu.artists.length, 2);
      expect(jsonDecode(menu.data['song']['copy'] as String), {
        'providerId': 'missing-plugin',
        'providerName': '音乐插件',
        'name': 'Song',
        'id': '42',
      });
      expect(menu.items.first.label, 'ID: 音乐插件 (id: 42)');
      expect(menu.providerId, 'missing-plugin');
      expect(menu.items.length, 3);
    },
  );

  test(
    'imported identities display plugin names and retain routing IDs',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'identity-wy.js',
        '''// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.identity',name:'网易云音乐',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['links.resolve','collections.members']},handlers:{links:{resolve:()=>({id:7,title:'Playlist',type:'sheet'})},collections:{members:()=>({items:[{id:287398,title:'我不难过',platformName:'stale provider name',singerList:[{id:8326,name:'孙燕姿'}],album:'未完成',albumId:100}],nextCursor:null})}}};''',
        srcUrl: 'https://plugins.example.test/wy.js?source=fixture',
      );
      final plugin = bridge.pluginCatalog.single;
      addTearDown(() => bridge.removePlugin(plugin.id));
      final sheet = await bridge.callEntry(plugin.id, '__importMusicSheet', [
        '5021087445',
      ]) as Map;
      final track = Track.fromJson(
        Map<String, dynamic>.from((sheet['musicList'] as List).single as Map),
        providerId: plugin.id,
      );
      final original = jsonEncode(track.toPluginJson());
      for (final enabled in [true, false]) {
        if (!enabled) {
          await bridge.setPluginEnabled(plugin.id, false);
          await bridge.restorePlugins();
          expect(bridge.pluginFor(plugin.id), isNull);
        }
        final menu = await TrackIdentityMenu.load(track);
        expect(menu.items.first.label, 'ID: 网易云音乐 (id: 287398)');
        expect(jsonDecode(menu.data['song']['copy'] as String), {
          'providerId': plugin.id,
          'providerName': '网易云音乐',
          'name': '我不难过',
          'id': '287398',
        });
        for (final payload in [
          menu.data['artist']['copy'],
          menu.artists.single['copy'],
          menu.data['album']['copy'],
        ]) {
          expect(jsonDecode(payload as String)['providerName'], '网易云音乐');
          expect(jsonDecode(payload)['providerId'], plugin.id);
        }
        expect(menu.providerId, plugin.id);
        expect(menu.artists.single['entity']['providerId'], plugin.id);
        expect(menu.data['album']['entity']['providerId'], plugin.id);
        expect(jsonEncode(track.toPluginJson()), original);
        expect(track.id, 287398);
      }
    },
  );

  for (final gesture in ['tap', 'long', 'right']) {
    testWidgets('identity sheet $gesture chooses correct action', (
      tester,
    ) async {
      String? chosen;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  child: const Text('Open'),
                  onPressed: () async {
                    chosen = await showBakaChoices<String>(
                      context,
                      title: 'Song',
                      items: const [
                        BakaMenuItem(
                          'open',
                          '作者: A (id: 1)',
                          copyValue: 'copy',
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      switch (gesture) {
        case 'tap':
          await tester.tap(find.text('作者: A (id: 1)'));
        case 'long':
          await tester.longPress(find.text('作者: A (id: 1)'));
        case 'right':
          await tester.tap(find.text('作者: A (id: 1)'), buttons: 2);
      }
      await tester.pumpAndSettle();
      expect(chosen, gesture == 'tap' ? 'open' : 'copy');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('copy sends exact JSON and reports empty/failure', (
    tester,
  ) async {
    String? clipboard;
    var fail = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          if (fail) throw PlatformException(code: 'clipboard');
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final menu = TrackIdentityMenu({}, 'p');
    await menu.copy(context, '{"platform":"p","id":"42"}');
    await tester.pump();
    expect(clipboard, '{"platform":"p","id":"42"}');
    expect(find.text('已复制到剪贴板'), findsOneWidget);
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    fail = true;
    await menu.copy(context, 'failure');
    await tester.pumpAndSettle();
    expect(find.text('复制到剪贴板失败'), findsOneWidget);
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    await menu.copy(context, '');
    await tester.pumpAndSettle();
    expect(clipboard, '{"platform":"p","id":"42"}');
    expect(find.text('复制到剪贴板失败'), findsOneWidget);
  });
}
