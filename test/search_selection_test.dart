import 'dart:convert';
import 'dart:io';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/services/library_service.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/features/search/search_tabs.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:baka_music/widgets/baka_menu.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-search-actions-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
    bridge = await RustBridge.ensure({});
    PlayerService.init(BakaAudioHandler(), bridge);
    // Match application bootstrap: persistence stays gated until restoration
    // finishes, so early player events cannot overwrite saved state.
    await PlayerService.instance.restoreFromPrefs();
    for (final entry in {
      'Songs': ['music'],
      'Both': ['music', 'album'],
      'Albums': ['album'],
    }.entries) {
      await bridge.importPlugin('${entry.key}.js', '''
module.exports={platform:'${entry.key}',supportedSearchType:${jsonEncode(entry.value)},
search:async(q,p,type)=>({isEnd:true,data:[{id:q+type,title:q+':'+type+':${entry.key}'}]}),
getLyric:async(track)=>({rawLrc:'[00:01.00]'+track.title})};
''');
    }
  });
  Widget view({String? query, bool cover = false}) => MiuixSystemTheme(
    child: MaterialApp(
      home: SearchPage(
        padding: EdgeInsets.zero,
        snackbarHost: MiuixSnackbarHostState(),
        initialQuery: query,
        selectCover: cover,
      ),
    ),
  );
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.takeException(), isNull);
  }

  String selected(WidgetTester tester, bool secondary) => tester
      .widgetList<SearchTabs>(find.byType(SearchTabs))
      .singleWhere((w) => w.secondary == secondary)
      .selected;

  test(
    'associated lyrics and LRC export restore to the default source',
    () async {
      final original = Track(
        platform: 'Songs',
        id: 'original',
        title: 'Original lyric',
      );
      final source = Track(
        platform: 'Both',
        id: 'source',
        title: 'Replacement lyric',
      );
      final player = PlayerService.instance;
      final revision = player.lyricSourceRevision.value;
      await player.updateLyricSource(original, source);
      expect(player.lyricSourceRevision.value, revision + 1);
      final associated = await bridge.getLyric(original);
      expect(associated.rawLrc, contains('Replacement lyric'));
      expect(associated.downloadLrc, contains('Replacement lyric'));
      expect(associated.parsedLines, isNotEmpty);
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('player.state.v1');
      expect(saved, isNotNull, reason: 'Lyric association must be persisted');
      expect(jsonDecode(saved!)['lyricSources'], hasLength(1));
      await player.updateLyricSource(original, null);
      expect(player.lyricSourceRevision.value, revision + 2);
      final reset = await bridge.getLyric(original);
      expect(reset.rawLrc, contains('Original lyric'));
      expect(reset.downloadLrc, contains('Original lyric'));
      expect(
        jsonDecode(prefs.getString('player.state.v1')!)['lyricSources'],
        isEmpty,
        reason:
            'Restoring the default source must also clear its saved override',
      );
    },
  );

  testWidgets('cover search submits song query and restricts search to music', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(view(query: 'Cover song', cover: true));
    await settle(tester);
    expect(find.byType(SearchTabs), findsOneWidget);
    expect(find.textContaining('Cover song:music:'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('lyric selection returns a source without playing the result', (
    tester,
  ) async {
    Track? selectedTrack;
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final player = PlayerService.instance;
    final before = player.currentTrack.value;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selectedTrack = await Navigator.of(context).push<Track>(
                  MaterialPageRoute(
                    builder: (_) => SearchPage(
                      padding: EdgeInsets.zero,
                      snackbarHost: MiuixSnackbarHostState(),
                      initialQuery: 'Lyric song',
                      selectLyric: true,
                    ),
                  ),
                );
              },
              child: const Text('Open lyrics'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open lyrics'));
    await settle(tester);
    expect(find.byType(SearchTabs), findsOneWidget);
    expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
    expect(find.byType(TrackArtwork), findsOneWidget);
    await tester.tap(find.textContaining('Lyric song:music:'));
    await settle(tester);
    expect(selectedTrack?.id, 'Lyric songmusic');
    expect(player.currentTrack.value, same(before));
    expect(find.text('Open lyrics'), findsOneWidget);
  });

  testWidgets(
    'type wins over provider; last combination survives query and page changes',
    (tester) async {
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(view());
      await settle(tester);
      expect(find.byType(SearchTabs), findsNothing);
      await tester.tap(find.byKey(const ValueKey('search-input')));
      await settle(tester);
      expect(selected(tester, false), 'music');
      expect(selected(tester, true), 'Songs');
      expect(find.text('Albums'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('search-tab-album')));
      await settle(tester);
      expect(selected(tester, false), 'album');
      expect(selected(tester, true), 'Both');
      expect(find.text('Songs'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('search-tab-Albums')));
      await tester.enterText(find.byType(TextField), 'first');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      expect(find.text('first:album:Albums'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'second');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      expect(find.text('second:album:Albums'), findsOneWidget);
      expect(find.text('first:album:Albums'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString('search.selection.v1')!), {
        'kind': 'album',
        'pluginId': bridge.pluginFor('Albums')!.id,
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view());
      await settle(tester);
      expect(find.byType(SearchTabs), findsNothing);
      await tester.tap(find.byKey(const ValueKey('search-input')));
      await settle(tester);
      expect(selected(tester, false), 'album');
      expect(selected(tester, true), 'Albums');
      await tester.tap(find.byKey(const ValueKey('search-tab-artist')));
      await settle(tester);
      expect(selected(tester, false), 'artist');
      expect(find.text('暂无支持作者搜索的平台'), findsOneWidget);
      expect(
        tester.widgetList<SearchTabs>(find.byType(SearchTabs)),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'landscape source menu preserves the provider and music search contract',
    (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'search.selection.v1',
        jsonEncode({
          'kind': 'music',
          'pluginId': bridge.pluginFor('Songs')!.id,
        }),
      );
      await tester.pumpWidget(view(query: 'Wide song', cover: true));
      await settle(tester);
      expect(find.byType(SearchTabs), findsNothing);
      BakaMenu<String> menu() => tester
          .widgetList<BakaMenu<String>>(find.byType(BakaMenu<String>))
          .singleWhere((menu) => menu.tooltip == '搜索筛选');
      expect(menu().selected, 'platform:Songs');
      expect(menu().items.map((item) => item.value), [
        'platform:Songs',
        'platform:Both',
      ]);
      await tester.tap(find.byTooltip('搜索筛选'));
      await settle(tester);
      await tester.tap(find.text('Both').last);
      await settle(tester);
      expect(menu().selected, 'platform:Both');
      expect(find.text('Wide song:music:Both'), findsOneWidget);
    },
  );

  testWidgets(
    'selected provider survives global reorder and falls back on removal',
    (tester) async {
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'search.selection.v1',
        jsonEncode({'kind': 'album', 'pluginId': bridge.pluginFor('Both')!.id}),
      );
      await tester.pumpWidget(view());
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('search-input')));
      await settle(tester);
      await tester.runAsync(
        () => bridge.reorderPlugins(
          bridge.installedPlugins.reversed.map((p) => p['platform']!).toList(),
        ),
      );
      await settle(tester);
      expect(selected(tester, true), 'Both');
      final tabs = tester
          .widgetList<SearchTabs>(find.byType(SearchTabs))
          .singleWhere((w) => w.secondary);
      expect(tabs.labels.keys, ['Albums', 'Both']);
      await tester.runAsync(
        () => bridge.setPluginEnabled(bridge.pluginFor('Both')!.id, false),
      );
      await settle(tester);
      expect(selected(tester, false), 'album');
      expect(selected(tester, true), 'Albums');
    },
  );
}
