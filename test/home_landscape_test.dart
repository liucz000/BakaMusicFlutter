import 'package:baka_music/features/home/discovery_widgets.dart';
import 'package:baka_music/features/home/home_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/widgets/track_artwork.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  const first = 'test.landscape';
  const second = 'test.second';
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
    for (final platform in [first, second]) {
      await bridge.importPlugin('$platform.js', '''
// @baka-provider 2
let sheets=0,charts=0,failNext=false;
module.exports={manifest:{apiVersion:2,kind:'provider',id:'$platform',name:'$platform',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['search','auth.status','discovery.playlists','discovery.charts']},handlers:{
search:()=>({items:[],nextCursor:null}),auth:{status:r=>{if(r.query==='failNext')failNext=true;return {sheets,charts};}},
discovery:{playlists:()=>{sheets++;if(failNext){failNext=false;throw Error('fixture retry');}return {items:Array.from({length:30},(_,i)=>({id:i,title:'Sheet '+i+' / 推荐歌单'})),nextCursor:null};},
charts:()=>{charts++;return {items:Array.from({length:30},(_,i)=>({id:i,title:'Chart '+i,description:'Chart description / 热榜'})),nextCursor:null};}}}};
''');
    }
  });
  setUp(() {
    activeLanguage = 'zh-Hans';
    SharedPreferences.setMockInitialValues({
      'home.platform.v1': bridge.pluginFor(first)!.id,
    });
  });

  final home = find.byKey(const PageStorageKey('discovery-home'));
  final carousel = find.byKey(const PageStorageKey('home-recommendations'));
  Finder mainScroll() =>
      find.descendant(of: home, matching: find.byType(Scrollable)).first;
  ScrollController carouselController(WidgetTester tester) =>
      tester.widget<ListView>(carousel).controller!;
  String? selected(WidgetTester tester) =>
      tester.widget<BakaMenu<String>>(find.byType(BakaMenu<String>)).selected;
  Future<(int, int)> counts(WidgetTester tester, String platform) async =>
      (await tester.runAsync(() async {
        final result = await bridge.callEntry(platform, 'auth.status', [
          {'query': 'stats'},
        ]) as Map;
        return (
          (result['sheets'] as num).toInt(),
          (result['charts'] as num).toInt(),
        );
      }))!;
  Future<void> settle(WidgetTester tester) async {
    for (var attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
      if (find.byType(LinearProgressIndicator).evaluate().isEmpty &&
          (carousel.evaluate().isNotEmpty ||
              find.text('重新加载').evaluate().isNotEmpty)) {
        break;
      }
    }
    await tester.pumpAndSettle();
  }

  Future<void> mount(WidgetTester tester, Size size, {double scale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    final safe = size.width > size.height
        ? const EdgeInsets.fromLTRB(44, 0, 0, 21)
        : const EdgeInsets.only(top: 24, bottom: 21);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              padding: safe,
              viewPadding: safe,
            ),
            child: child!,
          ),
          home: Scaffold(
            appBar: AppBar(title: const Text('首页')),
            body: const SafeArea(
              top: false,
              child: HomePage(padding: EdgeInsets.zero),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  for (final size in [
    const Size(568, 320),
    const Size(667, 375),
    const Size(844, 390),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('populated home scrolls both axes at $size / $scale', (
        tester,
      ) async {
        addTearDown(tester.view.reset);
        await mount(tester, size, scale: scale);
        expect(selected(tester), first);
        expect(find.text('为今天，找到一段旋律。'), findsNothing);
        final art = find.descendant(
          of: carousel,
          matching: find.byType(TrackArtwork),
        );
        expect(tester.widget<TrackArtwork>(art.first).size, 112);
        expect(tester.getRect(art.first).left, greaterThanOrEqualTo(44));
        if (scale == 1) {
          expect(find.text('Sheet 0 / 推荐歌单').hitTestable(), findsOneWidget);
        }
        await tester.ensureVisible(carousel);
        final vertical = tester.state<ScrollableState>(mainScroll()).position;
        final before = vertical.pixels;
        await tester.drag(carousel, const Offset(-600, 0));
        await tester.pumpAndSettle();
        expect(carouselController(tester).offset, greaterThan(0));
        expect(vertical.pixels, closeTo(before, 1));
        await tester.scrollUntilVisible(
          find.text('Chart 5'),
          220,
          scrollable: mainScroll(),
        );
        await tester.pumpAndSettle();
        expect(find.text('Chart 5').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('1280x720 landscape widens the shelf and pairs chart columns', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await mount(tester, const Size(1280, 720));
    final art = find.descendant(
      of: carousel,
      matching: find.byType(TrackArtwork),
    );
    expect(tester.widget<TrackArtwork>(art.first).size, greaterThan(164));
    final cards = find.byType(DiscoverySheetCard);
    expect(cards.evaluate().length, greaterThanOrEqualTo(5));
    final first = tester.getRect(cards.at(0));
    final fifth = tester.getRect(cards.at(4));
    expect(fifth.top, closeTo(first.top, .01));
    await tester.scrollUntilVisible(
      find.text('Chart 5'),
      220,
      scrollable: mainScroll(),
    );
    await tester.pumpAndSettle();
    Rect chart(String title) => tester.getRect(
      find.ancestor(
        of: find.text(title),
        matching: find.byType(DiscoveryChartTile),
      ),
    );
    final topLeft = chart('Chart 0');
    final topRight = chart('Chart 1');
    final nextLeft = chart('Chart 2');
    expect(topRight.top, closeTo(topLeft.top, .01));
    expect(topRight.left, greaterThan(topLeft.right));
    expect(nextLeft.left, closeTo(topLeft.left, .01));
    expect(nextLeft.top, greaterThanOrEqualTo(topLeft.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'rotation keeps discovery requests, platform and horizontal card anchor',
    (tester) async {
      addTearDown(tester.view.reset);
      final before = await counts(tester, first);
      await mount(tester, const Size(844, 390));
      final state = tester.state(find.byType(HomePage));
      final controller = carouselController(tester);
      await tester.drag(carousel, const Offset(-700, 0));
      await tester.pumpAndSettle();
      final anchor = controller.offset / 126;
      expect(anchor, greaterThan(1));
      for (final size in [
        const Size(390, 844),
        const Size(568, 320),
        const Size(844, 390),
      ]) {
        await mount(tester, size);
        expect(tester.state(find.byType(HomePage)), same(state));
        expect(carouselController(tester), same(controller));
        expect(selected(tester), first);
        final extent =
            tester
                .widget<TrackArtwork>(
                  find
                      .descendant(
                        of: carousel,
                        matching: find.byType(TrackArtwork),
                      )
                      .first,
                )
                .size +
            14;
        expect(controller.offset / extent, closeTo(anchor, .02));
        expect(tester.takeException(), isNull);
      }
      await tester.scrollUntilVisible(
        find.text('Chart 5'),
        220,
        scrollable: mainScroll(),
      );
      await tester.pumpAndSettle();
      await mount(tester, const Size(390, 844));
      tester.state<ScrollableState>(mainScroll()).position.jumpTo(0);
      await tester.pumpAndSettle();
      final portraitExtent =
          tester
              .widget<TrackArtwork>(
                find
                    .descendant(
                      of: carousel,
                      matching: find.byType(TrackArtwork),
                    )
                    .first,
              )
              .size +
          14;
      expect(
        carouselController(tester).offset / portraitExtent,
        closeTo(anchor, .02),
      );
      expect(await counts(tester, first), (before.$1 + 1, before.$2 + 1));
      await tester.tap(find.byTooltip('切换推荐平台'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(second).last);
      await settle(tester);
      expect(selected(tester), second);
      expect(
        (await SharedPreferences.getInstance()).getString('home.provider.v2'),
        bridge.pluginFor(second)!.id,
      );
    },
  );

  testWidgets('short home can scroll to a failed section and retry it', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => bridge.callEntry(first, 'auth.status', [
        {'query': 'failNext'},
      ]),
    );
    await mount(tester, const Size(568, 320), scale: 2);
    await tester.ensureVisible(find.text('重新加载'));
    await tester.tap(find.text('重新加载'));
    await settle(tester);
    expect(carousel, findsOneWidget);
    expect(find.text('重新加载'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
