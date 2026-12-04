import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/home/discovery_browse_page.dart';
import 'package:baka_music/features/home/discovery_widgets.dart';
import 'package:baka_music/features/home/home_page.dart';
import 'package:baka_music/widgets/baka_category_tab.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/ui/shell/workspace_page_scaffold.dart';
import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  late ControlledAudioPlayer audio;
  late RecommendationSession session;
  late Directory directory;
  const platform = 'test.discovery.redesign';
  late HttpServer delayServer;
  const capture = ValueKey('discovery-preview');
  final browser = find.byKey(const PageStorageKey('discovery-browser'));

  setUpAll(() async {
    activeLanguage = 'zh-Hans';
    SharedPreferences.setMockInitialValues({});
    if (const bool.fromEnvironment('HOME_PREVIEWS')) {
      final font = File('C:/Windows/Fonts/msyh.ttc');
      if (await font.exists()) {
        final loader = FontLoader('DiscoveryPreview');
        loader.addFont(font.readAsBytes().then(ByteData.sublistView));
        await loader.load();
      }
    }
    directory = await Directory.systemTemp.createTemp('baka-home-redesign-');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    delayServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    delayServer.listen((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      request.response.write('ready');
      await request.response.close();
    });
    bridge = await RustBridge.ensure({});
    await bridge.importPlugin('redesign.js', r'''
// @baka-provider 2
let calls=[],fail=false,slow=false,tagCalls=[];
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.discovery.redesign',sourceId:'discovery.v1',name:'Discovery redesign',author:'Fixture author',version:'2.0.0',supportedSearchType:['music'],capabilities:['search','discovery.playlistTags','discovery.playlists','discovery.charts']},handlers:{
search:async({query:q})=>{if(q==='fail')fail=true;if(q==='slow')slow=true;return {items:calls,nextCursor:null,tagCalls};},
discovery:{playlistTags:async({cursor})=>{tagCalls.push(cursor);return cursor===null?{items:[{id:42,title:'流行',group:'心情',pinned:true}],nextCursor:'more-tags'}:{items:[{id:'007',title:'静夜',category:'心情',extra:'opaque'}],nextCursor:null};},
playlists:async({tag,cursor},sdk)=>{
 const page=cursor===null?1:2;calls.push({id:calls.length,tag,page});
 if(slow){slow=false;await sdk.http.request({url:sdk.settings.delayUrl,responseType:'text'});}
 if(fail){fail=false;throw Error('fixture failure');}
 const key=String(tag.id);
 if(page===1)return {items:Array.from({length:16},(_,index)=>({id:key+'-'+index,title:key+' · 歌单 '+index,playCount:125000,worksNums:32,createAt:1730981418})),nextCursor:'next-page'};
 return {items:[{id:key+'-15',title:key+' · 歌单 15'},{id:key+'-next',title:'第二页歌单'}],nextCursor:null};
},charts:async()=>({items:[...Array.from({length:8},(_,index)=>({id:index,type:'chart',group:'官方榜',title:'官方榜 '+index,playCount:45000,updateTime:'2026-11-28'})),{id:'007',type:'chart',group:'特色榜',title:'独立音乐榜'}],nextCursor:null})}
}};
''');
    await bridge.setPluginVariables(platform, {
      'delayUrl': 'http://127.0.0.1:${delayServer.port}/delay',
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'home.randomTag.v2.${bridge.pluginFor(platform)!.id}',
      '42',
    );
    session = await PluginDiscovery(bridge).recommendationTags(platform);
    audio = ControlledAudioPlayer()
      ..loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
  });

  tearDownAll(() async {
    await delayServer.close(force: true);
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var attempt = 0; attempt < 12; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
    bool dark = false,
    Widget? page,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          theme: ThemeData(
            fontFamily: const bool.fromEnvironment('HOME_PREVIEWS')
                ? 'DiscoveryPreview'
                : null,
            brightness: dark ? Brightness.dark : Brightness.light,
            pageTransitionsTheme: appPageTransitionsTheme,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: capture,
            child: Scaffold(
              body: SafeArea(
                child: page ?? const HomePage(padding: EdgeInsets.zero),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> resetProvider(WidgetTester tester) async {
    // A new execution context keeps failure/race fixtures independent of the
    // native successful-read cache populated by earlier widget scenarios.
    await tester.runAsync(
      () => bridge.setPluginVariables(platform, {
        'delayUrl': 'http://127.0.0.1:${delayServer.port}/delay',
      }),
    );
    session = (await tester.runAsync(
      () => PluginDiscovery(bridge).recommendationTags(platform),
    ))!;
  }

  Future<void> snapshot(WidgetTester tester, String name) async {
    if (!const bool.fromEnvironment('HOME_PREVIEWS')) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(capture),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory('artifacts/home-redesign')
        ..createSync(recursive: true);
      await File('${directory.path}/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  test('native startup selection uses grouped tags and avoids last launch category', () async {
    expect(session.selected['id'], '007');
    expect(session.selected['extra'], 'opaque');
    expect(session.all.map((tag) => tag['id']), [42, '007']);
    expect(session.groups.map((group) => group.title), ['心情']);
    expect(session.groups.single.items.map((tag) => tag['id']), [42, '007']);
    expect(session.pinned.map((tag) => tag['id']), [42]);
    final tagStats = await bridge.callProviderCapability(platform, 'search', {
      'query': 'tag-stats',
      'kind': 'music',
      'cursor': null,
      'limit': 100,
    }, cachePolicy: CachePolicy.refresh) as Map;
    expect(tagStats['tagCalls'], [null, 'more-tags']);
    final second = await PluginDiscovery(bridge).recommendationTags(platform);
    expect(second, same(session));
    final firstPage = await PluginDiscovery(bridge)
        .recommendationPage(platform, session.selected, null);
    expect(firstPage.items, hasLength(16));
    expect(firstPage.isEnd, false);
    final groups = await PluginDiscovery(bridge).chartGroups(platform);
    expect(groups.map((group) => group.title), ['官方榜', '特色榜']);
    expect(groups.last.items.single['id'], '007');
  });

  for (final dark in [false, true]) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets('Miuix home refresh clears the header at $size dark=$dark', (
        tester,
      ) async {
        await mount(
          tester,
          dark: dark,
          size: size,
          page: WorkspacePageScaffold(
            title: 'Home',
            subtitle: 'Discover',
            content: (padding) => HomePage(padding: padding),
          ),
        );
        final refresh = find.byType(MiuixPullToRefresh);
        final feed = find.byKey(const PageStorageKey('discovery-home'));
        Future<int> requestCount() async {
          final result = await tester.runAsync(
            () => bridge.callProviderCapability(platform, 'search', {
              'query': 'stats',
              'kind': 'music',
              'cursor': null,
              'limit': 100,
            }, cachePolicy: CachePolicy.refresh),
          ) as Map;
          return (result['items'] as List).length;
        }

        final before = await requestCount();
        expect(find.byType(RefreshIndicator), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        // Releasing below the threshold must not issue a request.
        await tester.dragFrom(
          tester.getTopLeft(feed) + Offset(10, tester.getSize(feed).height / 2),
          const Offset(0, 20),
        );
        await tester.pumpAndSettle();
        expect(await requestCount(), before);
        await tester.runAsync(
          () => bridge.callProviderCapability(platform, 'search', {
            'query': 'slow',
            'kind': 'music',
            'cursor': null,
            'limit': 100,
          }, cachePolicy: CachePolicy.refresh),
        );
        await tester.dragFrom(
          tester.getTopLeft(feed) + Offset(10, tester.getSize(feed).height / 2),
          const Offset(0, 230),
        );
        for (var frame = 0; frame < 120; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (tester.widget<MiuixPullToRefresh>(refresh).isRefreshing) break;
        }
        expect(tester.widget<MiuixPullToRefresh>(refresh).isRefreshing, isTrue);
        if (size.height > 480) {
          expect(find.byType(DiscoveryHero), findsOneWidget);
        }
        expect(find.text('正在刷新'), findsOneWidget);
        final circle = find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter.runtimeType.toString() ==
                  '_RefreshIndicatorPainter',
        );
        final header = find.byType(WorkspaceTopAppBar);
        if (header.evaluate().isNotEmpty) {
          expect(
            tester.getTopLeft(circle).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(header).dy),
          );
        }
        expect(find.byType(LinearProgressIndicator), findsNothing);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 450)),
        );
        await settle(tester);
        expect(await requestCount(), before + 1);
        expect(
          tester.widget<MiuixPullToRefresh>(refresh).isRefreshing,
          isFalse,
        );
        expect(find.text('正在刷新'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets(
    'home category picker, more page pagination and return share selection',
    (tester) async {
      await mount(tester);
      expect(find.byType(DiscoveryHero), findsOneWidget);
      expect(find.byKey(const ValueKey('home-more-sheets')), findsOneWidget);
      expect(find.text('官方榜 7'), findsNothing);
      await tester.ensureVisible(find.text('全部分类'));
      await tester.tap(find.text('全部分类'));
      await tester.pumpAndSettle();
      expect(find.text('心情'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '流行').last);
      await settle(tester);
      expect(session.selected['id'], 42);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('home-more-sheets')),
        -250,
        scrollable: find
            .descendant(
              of: find.byKey(const PageStorageKey('discovery-home')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.byKey(const ValueKey('home-more-sheets')));
      await settle(tester);
      expect(find.byType(DiscoveryBrowsePage), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('discovery-platform-label')),
            )
            .data,
        'Discovery redesign',
      );
      expect(find.text(platform), findsNothing);
      expect(find.text('加载更多'), findsNothing);
      final cards = find.byType(DiscoverySheetCard);
      expect(
        tester.getTopLeft(cards.at(0)).dy,
        tester.getTopLeft(cards.at(2)).dy,
      );
      await tester.drag(browser, const Offset(0, -1200));
      await settle(tester);
      await tester.ensureVisible(find.text('第二页歌单'));
      expect(find.text('第二页歌单'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('已加载全部'),
        250,
        scrollable: find
            .descendant(of: browser, matching: find.byType(Scrollable))
            .first,
      );
      expect(find.text('已加载全部'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('全部分类'),
        -500,
        scrollable: find
            .descendant(of: browser, matching: find.byType(Scrollable))
            .first,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('全部分类')),
        alignment: .5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '静夜').last);
      await settle(tester);
      expect(session.selected['id'], '007');
      await tester.pageBack();
      await settle(tester);
      expect(find.text('007 · 歌单 0'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'all charts retains provider groups and every chart is reachable',
    (tester) async {
      await mount(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('home-more-charts')),
      );
      await tester.tap(find.byKey(const ValueKey('home-more-charts')));
      await settle(tester);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('discovery-platform-label')),
            )
            .data,
        'Discovery redesign',
      );
      expect(find.text(platform), findsNothing);
      await tester.tap(find.widgetWithText(BakaCategoryTab, '特色榜'));
      await tester.pumpAndSettle();
      expect(find.text('独立音乐榜'), findsOneWidget);
      expect(find.text('官方榜 0'), findsNothing);
      await tester.tap(find.widgetWithText(BakaCategoryTab, '官方榜'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('官方榜 7'),
        350,
        scrollable: find
            .descendant(of: browser, matching: find.byType(Scrollable))
            .first,
      );
      expect(find.text('官方榜 7'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('wallpaper browser header stays transparent after scrolling', (
    tester,
  ) async {
    final previous = WallpaperSettings.instance.value;
    WallpaperSettings.instance.value = WallpaperState(
      imagePath: File('assets/branding/logo.png').absolute.path,
      options: const WallpaperOptions(enabled: true),
    );
    addTearDown(() => WallpaperSettings.instance.value = previous);
    await mount(
      tester,
      page: DiscoveryBrowsePage(
        providerId: platform,
        session: session,
        isEnd: true,
        initialItems: [
          for (var i = 0; i < 30; i++)
            MusicEntity(
              providerId: platform,
              kind: SearchKind.sheet,
              raw: {'id': 'wallpaper-$i', 'title': 'Sheet $i'},
            ),
        ],
      ),
    );
    await tester.drag(browser, const Offset(0, -300));
    await tester.pumpAndSettle();
    final header = tester.widget<AppBar>(find.byType(AppBar));
    expect(header.backgroundColor, Colors.transparent);
    expect(header.scrolledUnderElevation, 0);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(WallpaperHeaderBlur),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed next page retains loaded cards and retries same page', (
    tester,
  ) async {
    await resetProvider(tester);
    final discovery = PluginDiscovery(bridge);
    final result = await tester.runAsync(
      () => discovery.recommendationPage(platform, session.selected, null),
    );
    await mount(
      tester,
      page: DiscoveryBrowsePage(
        providerId: platform,
        session: session,
        initialItems: [
          for (final raw in result!.items)
            MusicEntity(providerId: platform, kind: SearchKind.sheet, raw: raw),
        ],
      ),
    );
    await tester.runAsync(
      () => bridge.callProviderCapability(platform, 'search', {
        'query': 'fail',
        'kind': 'music',
        'cursor': null,
        'limit': 100,
      }, cachePolicy: CachePolicy.refresh),
    );
    await tester.drag(browser, const Offset(0, -1200));
    await settle(tester);
    expect(find.text('暂时没能加载，请重试'), findsOneWidget);
    await Scrollable.ensureVisible(
      tester.element(find.text('重试')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试'));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text('已加载全部'),
      250,
      scrollable: find
          .descendant(of: browser, matching: find.byType(Scrollable))
          .first,
    );
    expect(find.text('已加载全部'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed refresh retries page one while retaining loaded cards', (
    tester,
  ) async {
    await resetProvider(tester);
    final result = await tester.runAsync(
      () =>
          PluginDiscovery(bridge)
              .recommendationPage(platform, session.selected, null),
    );
    await mount(
      tester,
      page: DiscoveryBrowsePage(
        providerId: platform,
        session: session,
        initialItems: [
          for (final raw in result!.items)
            MusicEntity(providerId: platform, kind: SearchKind.sheet, raw: raw),
        ],
      ),
    );
    await tester.runAsync(
      () => bridge.callProviderCapability(platform, 'search', {
        'query': 'fail',
        'kind': 'music',
        'cursor': null,
        'limit': 100,
      }, cachePolicy: CachePolicy.refresh),
    );
    final refreshed = tester
        .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
        .show();
    await settle(tester);
    await refreshed;
    await tester.scrollUntilVisible(
      find.text('重试'),
      400,
      scrollable: find
          .descendant(of: browser, matching: find.byType(Scrollable))
          .first,
    );
    await Scrollable.ensureVisible(
      tester.element(find.text('重试')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试'));
    await settle(tester);
    final calls = await tester.runAsync(
      () => bridge.callProviderCapability(platform, 'search', {
        'query': 'stats',
        'kind': 'music',
        'cursor': null,
        'limit': 100,
      }, cachePolicy: CachePolicy.refresh),
    );
    final requests = (calls as Map)['items'] as List;
    expect(
      requests
          .sublist(requests.length - 3)
          .map((entry) => (entry as Map)['page']),
      [1, 1, 2],
    );
    expect(find.text('暂时没能加载，请重试'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a late category response cannot replace the latest selection', (
    tester,
  ) async {
    await resetProvider(tester);
    session.selected = {'id': '007', 'title': '静夜'};
    await mount(tester);
    await tester.runAsync(
      () => bridge.callProviderCapability(platform, 'search', {
        'query': 'slow',
        'kind': 'music',
        'cursor': null,
        'limit': 100,
      }, cachePolicy: CachePolicy.refresh),
    );
    await tester.ensureVisible(find.widgetWithText(BakaCategoryTab, '流行'));
    await tester.tap(find.widgetWithText(BakaCategoryTab, '流行'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('全部分类'),
      -160,
      scrollable: find
          .descendant(
            of: find.byKey(const PageStorageKey('discovery-home')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('全部分类'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '默认推荐'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 450)),
    );
    await settle(tester);
    expect(session.selected['id'], '');
    expect(find.text(' · 歌单 0'), findsWidgets);
    expect(find.text('42 · 歌单 0'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('browse page reads its own wallpaper scope outside the shell', (
    tester,
  ) async {
    final settings = WallpaperSettings.instance;
    final previous = settings.value;
    settings.value = WallpaperState(
      options: const WallpaperOptions(enabled: true, blur: 0),
      imagePath: File('assets/branding/logo.png').absolute.path,
    );
    addTearDown(() => settings.value = previous);
    await mount(
      tester,
      page: DiscoveryBrowsePage(
        providerId: platform,
        session: session,
        initialItems: [
          MusicEntity(
            providerId: platform,
            kind: SearchKind.sheet,
            raw: const {'id': 'wallpaper', 'title': 'Wallpaper fixture'},
          ),
        ],
      ),
    );
    final scaffold = find.descendant(
      of: find.byType(DiscoveryBrowsePage),
      matching: find.byType(Scaffold),
    );
    expect(
      tester.widget<Scaffold>(scaffold).backgroundColor,
      Colors.transparent,
    );
    expect(
      tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
      Colors.transparent,
    );
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets('portrait home preview dark=$dark', (tester) async {
      await mount(tester, dark: dark);
      await snapshot(tester, '${dark ? 'dark' : 'light'}-390');
      expect(tester.takeException(), isNull);
    });
    for (final size in [const Size(320, 740), const Size(844, 390)]) {
      testWidgets('discovery fits $size dark=$dark at large text', (
        tester,
      ) async {
        await mount(tester, size: size, dark: dark, scale: 2);
        await snapshot(
          tester,
          '${dark ? 'dark' : 'light'}-${size.width.toInt()}',
        );
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('全部分类'));
        await tester.tap(find.text('全部分类'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.widgetWithText(ChoiceChip, '静夜').last);
        expect(tester.takeException(), isNull);
      });
    }
  }
  for (final charts in [false, true]) {
    testWidgets('browser label follows manifest changes charts=$charts', (
      tester,
    ) async {
      const providerId = 'test.discovery.display-name';
      Future<void> install(String name) =>
          bridge.importPlugin('display-name.js', '''// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'$providerId',sourceId:'discovery.v1',name:'$name',author:'Tests',version:'2.0.0',capabilities:['search','discovery.playlistTags','discovery.playlists','discovery.charts']},handlers:{
search:()=>({items:[],nextCursor:null}),discovery:{
playlistTags:()=>({items:[],nextCursor:null}),
playlists:()=>({items:[{id:'playlist',title:'Provider playlist'}],nextCursor:null}),
charts:()=>({items:[{id:'chart',title:'Provider chart',type:'chart'}],nextCursor:null})
}}};''', expectedId: providerId);
      await tester.runAsync(() => install('Original provider name'));
      addTearDown(() async {
        if (bridge.installedPluginInfo(providerId) != null) {
          await bridge.removePlugin(providerId);
        }
      });
      await mount(
        tester,
        page: DiscoveryBrowsePage(providerId: providerId, charts: charts),
      );
      void expectLabel(String name) {
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey('discovery-platform-label')),
              )
              .data,
          name,
        );
        expect(find.text(providerId), findsNothing);
      }

      void expectChartSubtitle(String name) {
        if (!charts) return;
        expect(
          find.descendant(
            of: find.byType(DiscoveryChartTile),
            matching: find.text(name),
          ),
          findsOneWidget,
        );
      }

      expectLabel('Original provider name');
      expectChartSubtitle('Original provider name');
      final entity = charts
          ? tester
                .widget<DiscoveryChartTile>(find.byType(DiscoveryChartTile))
                .entity
          : tester
                .widget<DiscoverySheetCard>(find.byType(DiscoverySheetCard))
                .entity;
      expect(entity.providerId, providerId);
      expect(entity.id, charts ? 'chart' : 'playlist');

      await tester.runAsync(() => install('Renamed provider'));
      await settle(tester);
      expectLabel('Renamed provider');
      expectChartSubtitle('Renamed provider');
      expect(find.text('Original provider name'), findsNothing);
      expect(find.text(providerId), findsNothing);

      await tester.runAsync(() => bridge.setPluginEnabled(providerId, false));
      await settle(tester);
      expect(bridge.pluginFor(providerId), isNull);
      expectLabel('Renamed provider');

      await tester.runAsync(() => bridge.removePlugin(providerId));
      await settle(tester);
      expectLabel('音乐插件');
      expect(find.text('Renamed provider'), findsNothing);
      expect(find.text(providerId), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
    'chart automatic pagination stops duplicate pages and keeps cards',
    (tester) async {
      const id = 'test.discovery.cursor-guard';
      await tester.runAsync(
        () => bridge.importPlugin('cursor-guard.js', r'''// @baka-provider 2
let calls = 0;
module.exports = {manifest:{apiVersion:2,kind:'provider',id:'test.discovery.cursor-guard',sourceId:'discovery.v1',name:'Cursor guard',author:'Tests',version:'2.0.0',capabilities:['search','discovery.charts']},handlers:{
search:()=>({items:[{id:'stats',title:String(calls)}],nextCursor:null}),
discovery:{charts:({cursor})=>{calls++;return {items:[{id:'chart',title:'Retained chart',type:'chart'}],nextCursor:'page-'+calls};}}
}};
'''),
      );
      addTearDown(() => bridge.removePlugin(id));
      await mount(
        tester,
        page: const DiscoveryBrowsePage(providerId: id, charts: true),
      );
      await settle(tester);
      expect(find.text('Retained chart'), findsOneWidget);
      await tester.drag(browser, const Offset(0, -300));
      await settle(tester);
      expect(find.text('已加载全部'), findsOneWidget);
      final stats = await tester.runAsync(
        () => bridge.callProviderCapability(id, 'search', {
          'query': 'stats',
          'kind': 'music',
          'cursor': null,
          'limit': 1,
        }, cachePolicy: CachePolicy.refresh),
      );
      expect(((stats as Map)['items'] as List).single['title'], '2');
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
