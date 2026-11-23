import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/home/discovery_browse_page.dart';
import 'package:baka_music/features/home/discovery_widgets.dart';
import 'package:baka_music/features/home/home_page.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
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
  const platform = 'Discovery redesign';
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
    bridge = await RustBridge.ensure({});
    await bridge.importPlugin('redesign.js', r'''
let calls=[],fail=false,slow=false;
module.exports={platform:'Discovery redesign',
search:async(q)=>{if(q==='fail')fail=true;if(q==='slow')slow=true;return {data:calls};},
getRecommendSheetTags:async()=>({pinned:[{id:42,title:'流行'}],data:[
 {title:'心情',data:[{id:42,title:'流行'},{id:'007',title:'静夜',extra:'opaque'}]}
]}),
getRecommendSheetsByTag:async(tag,page)=>{
 calls.push({tag,page});
 if(slow){slow=false;await new Promise(resolve=>setTimeout(resolve,350));}
 if(fail){fail=false;throw Error('fixture failure');}
 const key=String(tag.id);
 if(page===1)return {isEnd:false,data:Array.from({length:16},(_,index)=>({id:key+'-'+index,title:key+' · 歌单 '+index}))};
 return {isEnd:true,data:[{id:key+'-15',title:key+' · 歌单 15'},{id:key+'-next',title:'第二页歌单'}]};
},
getTopLists:async()=>[
 {title:'官方榜',data:Array.from({length:8},(_,index)=>({id:index,title:'官方榜 '+index}))},
 {title:'特色榜',data:[{id:'007',title:'独立音乐榜'}]}
]};
''');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'home.randomTag.v1.${bridge.pluginFor(platform)!.id}',
      '42',
    );
    session = await PluginDiscovery(bridge).recommendationTags(platform);
    audio = ControlledAudioPlayer()
      ..loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
  });

  tearDownAll(() async {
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
    expect(session.groups.single.title, '心情');
    final second = await PluginDiscovery(bridge).recommendationTags(platform);
    expect(second, same(session));
    final firstPage = await PluginDiscovery(bridge)
        .recommendationPage(platform, session.selected, 1);
    expect(firstPage.items, hasLength(16));
    expect(firstPage.isEnd, false);
    final groups = await PluginDiscovery(bridge).chartGroups(platform);
    expect(groups.map((group) => group.title), ['官方榜', '特色榜']);
    expect(groups.last.items.single['id'], '007');
  });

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
      await tester.scrollUntilVisible(
        find.text('加载更多'),
        400,
        scrollable: find
            .descendant(of: browser, matching: find.byType(Scrollable))
            .first,
      );
      await tester.tap(find.text('加载更多'));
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
      await tester.tap(find.widgetWithText(ChoiceChip, '特色榜'));
      await tester.pumpAndSettle();
      expect(find.text('独立音乐榜'), findsOneWidget);
      expect(find.text('官方榜 0'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, '官方榜'));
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
        platform: platform,
        session: session,
        isEnd: true,
        initialItems: [
          for (var i = 0; i < 30; i++)
            MusicEntity(
              platform: platform,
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
    final discovery = PluginDiscovery(bridge);
    final result = await tester.runAsync(
      () => discovery.recommendationPage(platform, session.selected, 1),
    );
    await mount(
      tester,
      page: DiscoveryBrowsePage(
        platform: platform,
        session: session,
        initialItems: [
          for (final raw in result!.items)
            MusicEntity(platform: platform, kind: SearchKind.sheet, raw: raw),
        ],
      ),
    );
    await tester.runAsync(() => bridge.callEntry(platform, 'search', ['fail']));
    await tester.scrollUntilVisible(
      find.text('加载更多'),
      400,
      scrollable: find
          .descendant(of: browser, matching: find.byType(Scrollable))
          .first,
    );
    await tester.tap(find.text('加载更多'));
    await settle(tester);
    expect(find.text('暂时没能加载，请重试'), findsOneWidget);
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
    final result = await tester.runAsync(
      () =>
          PluginDiscovery(bridge)
              .recommendationPage(platform, session.selected, 1),
    );
    await mount(
      tester,
      page: DiscoveryBrowsePage(
        platform: platform,
        session: session,
        initialItems: [
          for (final raw in result!.items)
            MusicEntity(platform: platform, kind: SearchKind.sheet, raw: raw),
        ],
      ),
    );
    await tester.runAsync(() => bridge.callEntry(platform, 'search', ['fail']));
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
    await tester.tap(find.text('重试'));
    await settle(tester);
    final calls = await tester.runAsync(
      () => bridge.callEntry(platform, 'search', ['stats']),
    );
    final requests = (calls as Map)['data'] as List;
    expect(
      requests
          .sublist(requests.length - 2)
          .map((entry) => (entry as Map)['page']),
      [1, 1],
    );
    expect(find.text('暂时没能加载，请重试'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a late category response cannot replace the latest selection', (
    tester,
  ) async {
    session.selected = {'id': '007', 'title': '静夜'};
    await mount(tester);
    await tester.runAsync(() => bridge.callEntry(platform, 'search', ['slow']));
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, '流行'));
    await tester.tap(find.widgetWithText(ChoiceChip, '流行'));
    await tester.pump();
    await tester.ensureVisible(find.text('全部分类'));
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
        platform: platform,
        session: session,
        initialItems: [
          MusicEntity(
            platform: platform,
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
}
