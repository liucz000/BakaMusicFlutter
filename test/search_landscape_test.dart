import 'dart:io';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/ui/shell/app_shell.dart';
import 'package:baka_music/widgets/glass_dock.dart';
import 'package:baka_music/widgets/mini_player_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ControlledAudioPlayer audio;

  setUpAll(() async {
    activeLanguage = 'zh-Hans';
    SharedPreferences.setMockInitialValues({
      'search.history.v1': [for (var i = 0; i < 20; i++) 'History $i'],
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp('baka-landscape-');
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('landscape-fixture.js', r'''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.landscape.fixture',sourceId:'landscape.v1',name:'Landscape fixture',author:'Fixture author',version:'2.0.0',supportedSearchType:['music','album'],capabilities:['search']},handlers:{search:async({query:q,cursor})=>{const p=cursor===null?1:2;return {nextCursor:p>=2?null:'page-two',items:Array.from({length:30},(_,i)=>({id:p*100+i,title:q+' '+p+'-'+i,artist:'Fixture artist'}))};}}};
''');
    audio = ControlledAudioPlayer();
    audio.loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
  });

  tearDownAll(() async {
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> mount(
    WidgetTester tester,
    Size size, {
    double keyboard = 0,
    double scale = 1,
    EdgeInsets safe = EdgeInsets.zero,
    List<DisplayFeature> features = const [],
    bool settleFrames = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              viewPadding: safe,
              padding: safe.copyWith(bottom: keyboard > 0 ? 0 : safe.bottom),
              viewInsets: EdgeInsets.only(bottom: keyboard),
              textScaler: TextScaler.linear(scale),
              displayFeatures: features,
            ),
            child: const AppShell(),
          ),
        ),
      ),
    );
    if (settleFrames) await settle(tester);
  }

  testWidgets('portrait search retains fixed dock through IME frames', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    PlayerService.instance.currentTrack.value = Track(
      providerId: 'test.landscape.fixture',
      id: 100,
      title: 'Keyboard playback',
    );
    addTearDown(() => PlayerService.instance.currentTrack.value = null);
    const size = Size(390, 844);
    const safe = EdgeInsets.only(bottom: 24);
    await mount(tester, size, safe: safe);
    await tester.tap(
      find.descendant(
        of: find.byType(GlassNavigationBar),
        matching: find.byIcon(GlassNavigationBar.icons[1]),
      ),
    );
    await settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('search-input')),
      'fixed draft',
    );
    final state = tester.state(find.byType(SearchPage));
    final dockRect = tester.getRect(find.byType(GlassNavigationBar));
    final playerRect = tester.getRect(find.byType(MiniPlayerBar));
    final scroll = find.byKey(const PageStorageKey('search-main-scroll'));
    expect(
      tester.getRect(scroll).bottom,
      closeTo(size.height - safe.bottom, .01),
    );
    expect(tester.getRect(scroll).overlaps(dockRect), isTrue);
    expect(tester.getRect(scroll).overlaps(playerRect), isTrue);
    for (final keyboard in [90.0, 300.0, 360.0, 0.0]) {
      await mount(
        tester,
        size,
        safe: safe,
        keyboard: keyboard,
        settleFrames: false,
      );
      expect(tester.getRect(find.byType(GlassNavigationBar)), dockRect);
      expect(tester.getRect(find.byType(MiniPlayerBar)), playerRect);
      await settle(tester);
      expect(tester.getRect(find.byType(GlassNavigationBar)), dockRect);
      expect(tester.getRect(find.byType(MiniPlayerBar)), playerRect);
      expect(tester.state(find.byType(SearchPage)), same(state));
      expect(
        tester.getRect(find.byKey(const ValueKey('app-retained-pages'))).bottom,
        closeTo(
          size.height - (keyboard > safe.bottom ? keyboard : safe.bottom),
          .01,
        ),
      );
      expect(
        tester.getRect(scroll).bottom,
        closeTo(
          size.height - (keyboard > safe.bottom ? keyboard : safe.bottom),
          .01,
        ),
      );
      expect(find.text('fixed draft'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [
    const Size(568, 320),
    const Size(667, 375),
    const Size(844, 390),
  ]) {
    testWidgets('whole shell search scrolls at $size, including the keyboard', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await mount(tester, size);
      expect(find.byType(MiuixNavigationRail), findsOneWidget);
      expect(find.byType(GlassNavigationBar), findsNothing);
      expect(find.byType(MiniPlayerBar), findsNothing);
      await tester.tap(find.byKey(const ValueKey('navigation-rail-1')));
      await settle(tester);
      final search = tester.state(find.byType(SearchPage));
      final scroll = find.byKey(const PageStorageKey('search-main-scroll'));
      final controller = tester.widget<CustomScrollView>(scroll).controller!;
      expect(tester.getSize(scroll).height, greaterThan(160));
      await tester.drag(scroll, const Offset(0, -220));
      await settle(tester);
      expect(controller.offset, greaterThan(0));
      await tester.enterText(
        find.byKey(const ValueKey('search-input')),
        'rotation',
      );
      await mount(tester, size, keyboard: 180);
      expect(tester.state(find.byType(SearchPage)), same(search));
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('search-input')))
            .controller!
            .text,
        'rotation',
        reason: 'query during IME',
      );
      expect(find.byType(MiuixNavigationRail), findsNothing);
      expect(tester.getSize(scroll).height, greaterThan(30));
      expect(find.byTooltip('搜索筛选'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('search-input')))
            .focusNode!
            .hasFocus,
        isTrue,
      );
      // pumpWidget resets TestTextInput's client; reconnect the simulated IME.
      await tester.showKeyboard(find.byKey(const ValueKey('search-input')));
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('search-input')))
            .controller!
            .text,
        'rotation',
        reason: 'query after action',
      );
      await mount(tester, size);
      expect(
        tester.state(find.byType(SearchPage)),
        same(search),
        reason: 'state after IME',
      );
      expect(
        find.text('rotation 1-0'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((w) => w.data)
            .join(' | '),
      );
      expect(tester.takeException(), isNull);
      await tester.drag(scroll, const Offset(0, -400));
      await settle(tester);
      final before = controller.offset;
      expect(before, greaterThan(0));
      await mount(tester, const Size(390, 844));
      expect(find.byType(GlassNavigationBar), findsOneWidget);
      expect(tester.state(find.byType(SearchPage)), same(search));
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('search-input')))
            .controller!
            .text,
        'rotation',
      );
      // Large-title reappearance may settle its own expansion; it must not
      // reset the search or return the list to the beginning.
      expect(controller.offset, greaterThan(0));
      await mount(tester, size);
      expect(tester.state(find.byType(SearchPage)), same(search));
      expect(controller.offset, closeTo(before, 1));
      controller.jumpTo(controller.position.maxScrollExtent);
      await settle(tester);
      controller.jumpTo(controller.position.maxScrollExtent);
      await settle(tester);
      expect(find.text('rotation 2-29'), findsOneWidget);
      expect(find.text('已经到底了'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('wide rail, narrow menu and bottom navigation retain pages', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await mount(tester, const Size(1280, 800));
    expect(
      tester.getSize(find.byType(MiuixNavigationRail)).width,
      greaterThanOrEqualTo(240),
    );
    await tester.tap(find.byKey(const ValueKey('navigation-rail-1')));
    await settle(tester);
    final search = tester.state(find.byType(SearchPage));
    await mount(tester, const Size(667, 375));
    expect(tester.getSize(find.byType(MiuixNavigationRail)).width, 80);
    expect(tester.state(find.byType(SearchPage)), same(search));
    await mount(tester, const Size(519, 360));
    expect(find.byType(MiuixNavigationRail), findsNothing);
    expect(find.byType(GlassNavigationBar), findsNothing);
    await tester.tap(find.byTooltip('导航'));
    await settle(tester);
    await tester.tap(find.text('首页').last);
    await settle(tester);
    await tester.tap(find.byTooltip('导航'));
    await settle(tester);
    await tester.tap(find.text('搜索').last);
    await settle(tester);
    expect(tester.state(find.byType(SearchPage)), same(search));
    await mount(tester, const Size(390, 844));
    expect(find.byType(GlassNavigationBar), findsOneWidget);
    expect(tester.state(find.byType(SearchPage)), same(search));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('folding preserves shell search and keeps chrome off the hinge', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    PlayerService.instance.currentTrack.value = Track(
      providerId: 'test.landscape.fixture',
      id: 100,
      title: 'Folded playback',
    );
    addTearDown(() => PlayerService.instance.currentTrack.value = null);
    DisplayFeature hinge(Rect rect) => DisplayFeature(
      bounds: rect,
      type: DisplayFeatureType.hinge,
      state: DisplayFeatureState.unknown,
    );
    const book = Rect.fromLTWH(700, 0, 40, 840);
    await mount(tester, const Size(1440, 840), features: [hinge(book)]);
    // Each 700 x 840 book pane is portrait and follows the bottom-dock policy.
    expect(find.byType(MiuixNavigationRail), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byType(GlassNavigationBar),
        matching: find.byIcon(GlassNavigationBar.icons[1]),
      ),
    );
    await settle(tester);
    final state = tester.state(find.byType(SearchPage));
    await tester.enterText(
      find.byKey(const ValueKey('search-input')),
      'fold draft',
    );
    for (final finder in [
      find.byType(MiniPlayerBar),
      find.byType(GlassNavigationBar),
      find.byKey(const ValueKey('search-input')),
    ]) {
      expect(tester.getRect(finder).right, lessThanOrEqualTo(book.left));
    }
    const tabletop = Rect.fromLTWH(0, 420, 900, 40);
    await mount(
      tester,
      const Size(900, 880),
      keyboard: 250,
      features: [hinge(tabletop)],
    );
    expect(tester.state(find.byType(SearchPage)), same(state));
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('search-input')))
          .controller!
          .text,
      'fold draft',
    );
    expect(
      tester.getRect(find.byType(MiniPlayerBar)).bottom,
      lessThanOrEqualTo(tabletop.top),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('search-input'))).bottom,
      lessThan(tabletop.top),
    );
    await mount(tester, const Size(390, 844));
    expect(tester.state(find.byType(SearchPage)), same(state));
    expect(PlayerService.instance.currentTrack.value!.id, 100);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('landscape cutouts and large text keep active playback bounded', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    PlayerService.instance.currentTrack.value = Track(
      providerId: 'test.landscape.fixture',
      id: 100,
      title: 'A long current track title / 当前曲目',
    );
    addTearDown(() => PlayerService.instance.currentTrack.value = null);
    await mount(
      tester,
      const Size(844, 390),
      scale: 1.6,
      safe: const EdgeInsets.fromLTRB(44, 0, 44, 21),
    );
    expect(
      tester.widget<MiniPlayerBar>(find.byType(MiniPlayerBar)).compact,
      isTrue,
    );
    final mini = tester.getRect(find.byType(MiniPlayerBar));
    expect(mini.right, lessThanOrEqualTo(800));
    expect(mini.bottom, lessThanOrEqualTo(369));
    await tester.tap(find.byKey(const ValueKey('navigation-rail-1')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('search-input')), 'wide');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
