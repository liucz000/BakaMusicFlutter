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
import 'package:baka_music/services/plugin_discovery.dart';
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
      'Lyrics': ['lyric'],
    }.entries) {
      await bridge.importPlugin('${entry.key}.js', '''
// @baka-provider 2
let lastContext;
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.search.${entry.key.toLowerCase()}',sourceId:'search.v1',name:'${entry.key}',author:'Fixture author',version:'2.0.0',supportedSearchType:${jsonEncode(entry.value)},capabilities:['search','entities.get','lyrics.get']},handlers:{
search:async({query:q,kind:type,context})=>{lastContext=context;return {items:[{id:q+type,title:q+':'+type+':${entry.key}',searchContext:context}],nextCursor:null};},
entities:{get:async()=>({context:lastContext})},
lyrics:{get:async({entity:track})=>({rawLrc:'[00:01.00]'+track.title})}}};
''');
    }
    await bridge.importPlugin('NoGetter.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.search.no-getter',sourceId:'search.v1',name:'NoGetter',author:'Fixture author',version:'2.0.0',supportedSearchType:['lyric'],capabilities:['search']},handlers:{search:async()=>({items:[],nextCursor:null})}};
''');
    await bridge.importPlugin('NoSearch.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.search.no-search',sourceId:'search.v1',name:'NoSearch',author:'Fixture author',version:'2.0.0',supportedSearchType:['lyric'],capabilities:['lyrics.get']},handlers:{lyrics:{get:async()=>({rawLrc:'[00:01.00]fixture'})}}};
''');
    await bridge.importPlugin('NoSearchTypes.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.search.no-types',sourceId:'search.v1',name:'NoSearchTypes',author:'Fixture author',version:'2.0.0',supportedSearchType:[],capabilities:['search','lyrics.get']},handlers:{search:async()=>({items:[],nextCursor:null}),lyrics:{get:async()=>({rawLrc:'[00:01.00]fixture'})}}};
''');
  });
  Widget view({
    String? query,
    String? providerId,
    SearchKind? kind,
    bool cover = false,
    bool lyrics = false,
    Track? target,
  }) => MiuixSystemTheme(
    child: MaterialApp(
      home: SearchPage(
        padding: EdgeInsets.zero,
        snackbarHost: MiuixSnackbarHostState(),
        initialQuery: query,
        initialProviderId: providerId,
        initialKind: kind,
        selectCover: cover,
        selectLyric: lyrics,
        lyricTarget: target,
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

  BakaMenu<String> filterMenu(WidgetTester tester) => tester
      .widgetList<BakaMenu<String>>(find.byType(BakaMenu<String>))
      .singleWhere((menu) => menu.tooltip == '搜索筛选');

  testWidgets(
    'deep link chooses exact provider and album before saved defaults',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'search.selection.v2',
        jsonEncode({'providerId': 'test.search.songs', 'kind': 'music'}),
      );
      await tester.pumpWidget(
        view(
          query: 'linked',
          providerId: 'test.search.albums',
          kind: SearchKind.album,
        ),
      );
      await settle(tester);
      expect(find.text('linked:album:Albums'), findsOneWidget);
      expect(find.text('linked:music:Songs'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('deep link rejects a unique display name', (tester) async {
    await tester.pumpWidget(
      view(query: 'named', providerId: 'Albums', kind: SearchKind.album),
    );
    await settle(tester);
    expect(find.text('named:album:Albums'), findsNothing);
    expect(find.text('named:album:Both'), findsNothing);
    expect(find.text('管理插件'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('disabled deep link provider does not use another album source', (
    tester,
  ) async {
    await tester.runAsync(
      () => bridge.setPluginEnabled('test.search.albums', false),
    );
    try {
      await tester.pumpWidget(
        view(
          query: 'disabled',
          providerId: 'test.search.albums',
          kind: SearchKind.album,
        ),
      );
      await settle(tester);
      expect(find.text('disabled:album:Both'), findsNothing);
      expect(find.text('管理插件'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    } finally {
      await tester.runAsync(
        () => bridge.setPluginEnabled('test.search.albums', true),
      );
    }
  });

  testWidgets(
    'ambiguous display name does not choose the first eligible provider',
    (tester) async {
      await tester.runAsync(
        () => bridge.importPlugin('DuplicateAlbums.js', r'''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.search.duplicate',sourceId:'search.v1',name:'Albums',author:'Tests',version:'1.0.0',supportedSearchType:['album'],capabilities:['search']},handlers:{search:()=>({items:[{id:1,title:'Must not select duplicate'}],nextCursor:null})}};
'''),
      );
      try {
        await tester.pumpWidget(
          view(
            query: 'ambiguous',
            providerId: 'Albums',
            kind: SearchKind.album,
          ),
        );
        await settle(tester);
        expect(find.text('ambiguous:album:Albums'), findsNothing);
        expect(find.text('Must not select duplicate'), findsNothing);
        expect(find.text('管理插件'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      } finally {
        await tester.runAsync(
          () => bridge.setPluginEnabled('test.search.duplicate', false),
        );
      }
    },
  );

  testWidgets(
    'missing package ID does not select a provider with the same display name',
    (tester) async {
      await tester.runAsync(
        () => bridge.importPlugin('MisleadingName.js', r'''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.search.misleading',sourceId:'search.v1',name:'missing.provider',author:'Tests',version:'1.0.0',supportedSearchType:['album'],capabilities:['search']},handlers:{search:()=>({items:[{id:1,title:'Must not select misleading name'}],nextCursor:null})}};
'''),
      );
      try {
        await tester.pumpWidget(
          view(
            query: 'missing-id',
            providerId: 'missing.provider',
            kind: SearchKind.album,
          ),
        );
        await settle(tester);
        expect(find.text('Must not select misleading name'), findsNothing);
        expect(find.text('missing-id:album:Albums'), findsNothing);
        expect(find.text('missing-id:album:Both'), findsNothing);
        expect(find.text('管理插件'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      } finally {
        await tester.runAsync(
          () => bridge.setPluginEnabled('test.search.misleading', false),
        );
      }
    },
  );

  for (final providerId in ['missing.provider', 'test.search.songs']) {
    testWidgets(
      'unavailable deep link provider does not fallback: $providerId',
      (tester) async {
        await tester.pumpWidget(
          view(
            query: 'keep-me',
            providerId: providerId,
            kind: SearchKind.album,
          ),
        );
        await settle(tester);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'keep-me',
        );
        expect(find.text('keep-me:album:Albums'), findsNothing);
        expect(find.text('keep-me:album:Both'), findsNothing);
        expect(find.text('管理插件'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  test(
    'lyric providers are separate from ordinary search capabilities',
    () async {
      final discovery = PluginDiscovery(bridge);
      expect(discovery.searchablePlatforms(SearchKind.music), [
        'test.search.songs',
        'test.search.both',
      ]);
      expect(discovery.searchablePlatforms(SearchKind.music, forLyrics: true), [
        'test.search.songs',
        'test.search.both',
        'test.search.lyrics',
      ]);
      final lyric = await discovery.search(
        'test.search.lyrics',
        'fixture',
        SearchKind.music,
        null,
        forLyrics: true,
      );
      expect(lyric.items.single['title'], 'fixture:lyric:Lyrics');
      final song = await discovery.search(
        'test.search.songs',
        'fixture',
        SearchKind.music,
        null,
        forLyrics: true,
      );
      expect(song.items.single['title'], 'fixture:music:Songs');
      final legacy = await discovery.search(
        'test.search.songs',
        'fixture',
        SearchKind.album,
        null,
        forLyrics: true,
      );
      expect(legacy.items.single['title'], 'fixture:album:Songs');
    },
  );

  test(
    'multi-artist lyric keyword and context use the same separator',
    () async {
      final target = Track(
        providerId: 'test.search.lyrics',
        id: '123',
        title: '测试歌曲',
        artists: ['测试歌手甲', '测试歌手乙'],
        durationMs: 292000,
      );
      final result = await PluginDiscovery(bridge).search(
        'test.search.lyrics',
        target.lyricSearchKeyword,
        SearchKind.music,
        null,
        forLyrics: true,
        lyricTarget: target,
      );
      expect(result.items.single['id'], '测试歌手甲、测试歌手乙 - 测试歌曲lyric');
      final context = result.items.single['searchContext'] as Map;
      expect(context['artist'], '测试歌手甲、测试歌手乙');
      expect(context['durationMs'], 292000);
    },
  );

  test('lyric search carries milliseconds and only same-platform song identity through the runtime', () async {
    final discovery = PluginDiscovery(bridge);
    final target = Track(
      providerId: 'test.search.lyrics',
      id: '123',
      title: 'My Heart Will Go On',
      artists: ['Celine Dion'],
      durationMs: 273456,
      raw: {
        'hash': 'ABCDEF',
        'album_audio_id': '123',
        'privateToken': 'hidden',
      },
    );
    expect(target.lyricSearchKeyword, 'Celine Dion - My Heart Will Go On');
    final same = await discovery.search(
      'test.search.lyrics',
      target.lyricSearchKeyword,
      SearchKind.music,
      null,
      forLyrics: true,
      lyricTarget: target,
    );
    final context = same.items.single['searchContext'] as Map;
    expect(context['durationMs'], 273456);
    expect(context['artist'], 'Celine Dion');
    expect(context['musicItem'], {
      'id': '123',
      'hash': 'ABCDEF',
      'album_audio_id': '123',
    });
    final other = Track(
      providerId: 'test.search.songs',
      id: '999',
      title: target.title,
      artists: target.artists,
      durationMs: target.durationMs,
      raw: target.raw,
    );
    final cross = await discovery.search(
      'test.search.lyrics',
      other.lyricSearchKeyword,
      SearchKind.music,
      null,
      forLyrics: true,
      lyricTarget: other,
    );
    expect(cross.items.single['searchContext'], {
      'title': target.title,
      'artist': 'Celine Dion',
      'durationMs': 273456,
    });
    final legacy = await discovery.search(
      'test.search.songs',
      other.lyricSearchKeyword,
      SearchKind.music,
      null,
      forLyrics: true,
      lyricTarget: other,
    );
    expect(legacy.items.single['searchContext'], {
      ...context,
      'musicItem': {'id': '999', 'hash': 'ABCDEF', 'album_audio_id': '123'},
    });
  });

  test(
    'associated lyrics and LRC export restore to the default source',
    () async {
      final original = Track(
        providerId: 'test.search.songs',
        id: 'original',
        title: 'Original lyric',
      );
      final source = Track(
        providerId: 'test.search.both',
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

  testWidgets(
    'lyric target initializes artist - title and forwards context from the page',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final previous = prefs.getString('search.lyricSelection.v2');
      addTearDown(() async {
        if (previous == null) {
          await prefs.remove('search.lyricSelection.v2');
        } else {
          await prefs.setString('search.lyricSelection.v2', previous);
        }
      });
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final target = Track(
        providerId: 'test.search.lyrics',
        id: '123',
        title: 'My Heart Will Go On',
        artists: ['Celine Dion'],
        durationMs: 273456,
      );
      await tester.pumpWidget(view(lyrics: true, target: target));
      await settle(tester);
      final inputs = tester.widgetList<EditableText>(find.byType(EditableText));
      expect(
        inputs.any(
          (input) => input.controller.text == target.lyricSearchKeyword,
        ),
        isTrue,
      );
      // Lyrics is the third source; switch through the same platform tabs as users.
      await tester.tap(
        find.byKey(const ValueKey('search-tab-test.search.lyrics')),
      );
      await settle(tester);
      expect(
        find.textContaining('Celine Dion - My Heart Will Go On:lyric:Lyrics'),
        findsOneWidget,
      );
      final captured = await tester.runAsync(
        () => bridge.callProviderCapability(
          'test.search.lyrics',
          'entities.get',
          {
            'entity': {'id': 'capture'},
          },
        ),
      );
      expect((captured as Map)['context'], {
        'title': target.title,
        'artist': 'Celine Dion',
        'durationMs': 273456,
        'musicItem': {'id': '123'},
      });
      await tester.pumpWidget(const SizedBox());
    },
  );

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
    'lyric-only picker uses lyric requests and preserves ordinary search selection',
    (tester) async {
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      final ordinary = jsonEncode({
        'kind': 'music',
        'providerId': bridge.pluginFor('test.search.songs')!.id,
      });
      await prefs.setString('search.selection.v2', ordinary);
      await prefs.setString(
        'search.lyricSelection.v2',
        jsonEncode({
          'kind': 'music',
          'providerId': bridge.pluginFor('test.search.lyrics')!.id,
        }),
      );
      await tester.pumpWidget(view(query: 'Only lyrics', lyrics: true));
      await settle(tester);
      expect(find.byType(SearchTabs), findsOneWidget);
      expect(selected(tester, true), 'test.search.lyrics');
      expect(find.text('Only lyrics:lyric:Lyrics'), findsOneWidget);
      expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
      expect(prefs.getString('search.selection.v2'), ordinary);

      await tester.tap(
        find.byKey(const ValueKey('search-tab-test.search.songs')),
      );
      await settle(tester);
      expect(find.text('Only lyrics:music:Songs'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('search-tab-test.search.lyrics')),
      );
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view(query: 'Restored lyrics', lyrics: true));
      await settle(tester);
      expect(selected(tester, true), 'test.search.lyrics');
      expect(find.text('Restored lyrics:lyric:Lyrics'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view(query: 'Ordinary'));
      await settle(tester);
      expect(selected(tester, true), 'test.search.songs');
      expect(
        find.byKey(const ValueKey('search-tab-test.search.lyrics')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'landscape lyric menu includes lyric-only sources and uses their contract',
    (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'search.lyricSelection.v2',
        jsonEncode({
          'kind': 'music',
          'providerId': bridge.pluginFor('test.search.lyrics')!.id,
        }),
      );
      await tester.pumpWidget(view(query: 'Wide lyrics', lyrics: true));
      await settle(tester);
      final menu = tester
          .widgetList<BakaMenu<String>>(find.byType(BakaMenu<String>))
          .singleWhere((menu) => menu.tooltip == '搜索筛选');
      expect(menu.selected, 'platform:test.search.lyrics');
      expect(menu.items.map((item) => item.value), [
        'platform:test.search.songs',
        'platform:test.search.both',
        'platform:test.search.lyrics',
      ]);
      expect(find.text('Wide lyrics:lyric:Lyrics'), findsOneWidget);
      await tester.tap(find.byTooltip('搜索筛选'));
      await settle(tester);
      await tester.tap(find.text('Songs').last);
      await settle(tester);
      expect(find.text('Wide lyrics:music:Songs'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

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
      expect(selected(tester, true), 'test.search.songs');
      expect(find.text('Albums'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('search-tab-album')));
      await settle(tester);
      expect(selected(tester, false), 'album');
      expect(selected(tester, true), 'test.search.both');
      expect(find.text('Songs'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('search-tab-test.search.albums')),
      );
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
      expect(jsonDecode(prefs.getString('search.selection.v2')!), {
        'kind': 'album',
        'providerId': bridge.pluginFor('test.search.albums')!.id,
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(view());
      await settle(tester);
      expect(find.byType(SearchTabs), findsNothing);
      await tester.tap(find.byKey(const ValueKey('search-input')));
      await settle(tester);
      expect(selected(tester, false), 'album');
      expect(selected(tester, true), 'test.search.albums');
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
        'search.selection.v2',
        jsonEncode({
          'kind': 'music',
          'providerId': bridge.pluginFor('test.search.songs')!.id,
        }),
      );
      await tester.pumpWidget(view(query: 'Wide song', cover: true));
      await settle(tester);
      expect(find.byType(SearchTabs), findsNothing);
      BakaMenu<String> menu() => tester
          .widgetList<BakaMenu<String>>(find.byType(BakaMenu<String>))
          .singleWhere((menu) => menu.tooltip == '搜索筛选');
      expect(menu().selected, 'platform:test.search.songs');
      expect(menu().items.map((item) => item.value), [
        'platform:test.search.songs',
        'platform:test.search.both',
      ]);
      await tester.tap(find.byTooltip('搜索筛选'));
      await settle(tester);
      await tester.tap(find.text('Both').last);
      await settle(tester);
      expect(menu().selected, 'platform:test.search.both');
      expect(find.text('Wide song:music:Both'), findsOneWidget);
    },
  );

  for (final size in [
    const Size(568, 320),
    const Size(844, 390),
    const Size(1280, 800),
  ]) {
    testWidgets(
      'visible type tabs keep the source menu platform-only at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'search.selection.v2',
          jsonEncode({
            'kind': 'music',
            'providerId': bridge.pluginFor('test.search.songs')!.id,
          }),
        );
        await tester.pumpWidget(view(query: 'Wide filters'));
        await settle(tester);
        expect(find.byType(SearchTabs), findsOneWidget);
        expect(selected(tester, false), 'music');
        expect(filterMenu(tester).selected, 'platform:test.search.songs');
        expect(filterMenu(tester).items.map((item) => item.value), [
          'platform:test.search.songs',
          'platform:test.search.both',
        ]);

        await tester.tap(find.byTooltip('搜索筛选'));
        await settle(tester);
        for (final kind in SearchKind.values) {
          expect(find.text(kind.label), findsOneWidget);
        }
        await tester.tap(find.text('Both').last);
        await settle(tester);
        expect(selected(tester, false), 'music');
        expect(filterMenu(tester).selected, 'platform:test.search.both');
        expect(find.text('Wide filters:music:Both'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('search-tab-album')));
        await settle(tester);
        expect(selected(tester, false), 'album');
        expect(filterMenu(tester).items.map((item) => item.value), [
          'platform:test.search.both',
          'platform:test.search.albums',
        ]);
        await tester.tap(find.byTooltip('搜索筛选'));
        await settle(tester);
        await tester.tap(find.text('Albums').last);
        await settle(tester);
        expect(selected(tester, false), 'album');
        expect(filterMenu(tester).selected, 'platform:test.search.albums');
        expect(find.text('Wide filters:album:Albums'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('search-tab-artist')));
        await settle(tester);
        expect(selected(tester, false), 'artist');
        expect(filterMenu(tester).items, isEmpty);
        expect(find.text('暂无支持作者搜索的平台'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('source menu exposes types only while the keyboard hides tabs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'search.selection.v2',
      jsonEncode({
        'kind': 'music',
        'providerId': bridge.pluginFor('test.search.songs')!.id,
      }),
    );
    await tester.pumpWidget(view(query: 'Keyboard filters'));
    await settle(tester);
    final search = tester.state(find.byType(SearchPage));
    await tester.tap(find.byKey(const ValueKey('search-input')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await settle(tester);
    expect(find.byType(SearchTabs), findsNothing);
    expect(filterMenu(tester).items.map((item) => item.value), [
      for (final kind in SearchKind.values) 'kind:${kind.key}',
      'platform:test.search.songs',
      'platform:test.search.both',
    ]);
    await tester.tap(find.byTooltip('搜索筛选'));
    await settle(tester);
    await tester.tap(find.text(SearchKind.album.label));
    await settle(tester);
    expect(filterMenu(tester).selected, 'platform:test.search.both');
    expect(find.text('Keyboard filters:album:Both'), findsOneWidget);

    // Portrait keeps both selector rows even while the keyboard is open.
    tester.view.physicalSize = const Size(390, 844);
    await settle(tester);
    expect(tester.state(find.byType(SearchPage)), same(search));
    expect(find.byType(SearchTabs), findsNWidgets(2));
    expect(selected(tester, false), 'album');
    expect(selected(tester, true), 'test.search.both');
    expect(find.byTooltip('搜索筛选'), findsNothing);
    tester.view.viewInsets = FakeViewPadding.zero;
    await settle(tester);
    expect(find.byType(SearchTabs), findsNWidgets(2));
    expect(selected(tester, false), 'album');
    expect(selected(tester, true), 'test.search.both');
    expect(find.byTooltip('搜索筛选'), findsNothing);

    tester.view.physicalSize = const Size(844, 390);
    await settle(tester);
    expect(tester.state(find.byType(SearchPage)), same(search));
    expect(find.byType(SearchTabs), findsOneWidget);
    expect(selected(tester, false), 'album');
    expect(filterMenu(tester).selected, 'platform:test.search.both');
    expect(filterMenu(tester).items.map((item) => item.value), [
      'platform:test.search.both',
      'platform:test.search.albums',
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('portrait keyboard and repeated queries retain platform scroll', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => bridge.importPlugin(
          'Scroll$i.js',
          "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.search.scroll$i',sourceId:'scroll.v1',name:'Scroll$i',author:'Fixture author',version:'2.0.0',supportedSearchType:['music'],capabilities:['search']},handlers:{search:async()=>({items:[],nextCursor:null})}};",
        ),
      );
    }
    addTearDown(() async {
      for (var i = 0; i < 10; i++) {
        await bridge.setPluginEnabled(
          bridge.pluginFor('test.search.scroll$i')!.id,
          false,
        );
      }
    });
    await tester.pumpWidget(view(query: 'first'));
    await settle(tester);
    SearchTabs platforms() => tester
        .widgetList<SearchTabs>(find.byType(SearchTabs))
        .singleWhere((tabs) => tabs.secondary);
    final controller = platforms().controller!;
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('search-tab-test.search.scroll9')),
    );
    await settle(tester);
    final offset = controller.offset;
    expect(offset, greaterThan(0));
    await tester.tap(find.byKey(const ValueKey('search-input')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await settle(tester);
    expect(find.byType(SearchTabs), findsNWidgets(2));
    expect(find.byTooltip('搜索筛选'), findsNothing);
    expect(platforms().scrollable, isFalse);
    expect(controller.offset, closeTo(offset, .1));
    await tester.enterText(find.byType(TextField), 'second');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    tester.view.viewInsets = FakeViewPadding.zero;
    await settle(tester);
    expect(selected(tester, true), 'test.search.scroll9');
    expect(controller.offset, closeTo(offset, .1));
    tester.view.physicalSize = const Size(844, 390);
    await settle(tester);
    expect(find.byTooltip('搜索筛选'), findsOneWidget);
    tester.view.physicalSize = const Size(390, 844);
    await settle(tester);
    expect(controller.offset, closeTo(offset, .1));
    // Leaving and re-entering search temporarily unmounts the selectors.
    await tester.tap(find.byTooltip('返回搜索'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('search-input')));
    await settle(tester);
    expect(controller.offset, closeTo(offset, .1));
    expect(selected(tester, true), 'test.search.scroll9');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'selected provider survives global reorder and falls back on removal',
    (tester) async {
      tester.view.physicalSize = const Size(390, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'search.selection.v2',
        jsonEncode({
          'kind': 'album',
          'providerId': bridge.pluginFor('test.search.both')!.id,
        }),
      );
      await tester.pumpWidget(view());
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('search-input')));
      await settle(tester);
      await tester.runAsync(
        () => bridge.reorderPlugins(
          bridge.installedPlugins.reversed.map((p) => p['id']!).toList(),
        ),
      );
      await settle(tester);
      expect(selected(tester, true), 'test.search.both');
      final tabs = tester
          .widgetList<SearchTabs>(find.byType(SearchTabs))
          .singleWhere((w) => w.secondary);
      expect(tabs.labels.keys, ['test.search.albums', 'test.search.both']);
      await tester.runAsync(
        () => bridge.setPluginEnabled(
          bridge.pluginFor('test.search.both')!.id,
          false,
        ),
      );
      await settle(tester);
      expect(selected(tester, false), 'album');
      expect(selected(tester, true), 'test.search.albums');
    },
  );
}
