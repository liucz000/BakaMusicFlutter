import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/features/home/home_page.dart';
import 'package:baka_music/features/library/library_page.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/features/settings/settings_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/ui/shell/app_shell.dart';
import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const titles = ['首页', '搜索', '音乐库', '设置'];
  const pageTypes = [HomePage, SearchPage, LibraryPage, SettingsPage];
  late Directory directory;
  late ControlledAudioPlayer audio;

  setUpAll(() async {
    activeLanguage = 'zh-Hans';
    directory = await Directory.systemTemp.createTemp('baka-shell-top-bar-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
    SharedPreferences.setMockInitialValues({
      'download.directory': '${directory.path}/downloads',
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('header-fixture.js', '''
// @baka-provider 2
module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.header',name:'Header fixture',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['search'],supportedSearchType:['music']},handlers:{search:async({query:q})=>({nextCursor:null,items:[{id:q,title:'Result '+q}]})}};
''');
    audio = ControlledAudioPlayer()
      ..loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
    await DownloadService.open(QualityResolver(bridge), bridge);
  });

  tearDownAll(() async {
    await DownloadService.instance.closeForTesting();
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    // Tab mounting schedules database work across several frame callbacks.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() async {
        // Drain real SQLite work instead of assuming a fixed wall-clock delay
        // is enough under concurrent native builds and widget test files.
        await (await LibraryDb.open()).database.rawQuery('SELECT 1');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> mount(
    WidgetTester tester,
    Size size, {
    EdgeInsets safe = EdgeInsets.zero,
    double keyboard = 0,
    double scale = 1,
    Brightness brightness = Brightness.light,
    bool settleFrames = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              viewPadding: safe,
              padding: safe.copyWith(bottom: keyboard > 0 ? 0 : safe.bottom),
              viewInsets: EdgeInsets.only(bottom: keyboard),
              textScaler: TextScaler.linear(scale),
            ),
            child: const AppShell(),
          ),
        ),
      ),
    );
    if (settleFrames) await settle(tester);
  }

  Future<void> selectTab(WidgetTester tester, int index) async {
    final railItem = find.byKey(ValueKey('navigation-rail-$index'));
    final menu = find.byTooltip('导航');
    if (railItem.evaluate().isNotEmpty) {
      await tester.tap(railItem);
    } else if (menu.evaluate().isNotEmpty) {
      await tester.tap(menu);
      await settle(tester);
      await tester.tap(find.text(titles[index]).last);
    } else {
      await tester.tap(find.byTooltip(titles[index]));
    }
    await settle(tester);
  }

  EdgeInsets pagePadding(WidgetTester tester, int index) => switch (index) {
    0 => tester.widget<HomePage>(find.byType(HomePage)).padding,
    1 => tester.widget<SearchPage>(find.byType(SearchPage)).padding,
    2 => tester.widget<LibraryPage>(find.byType(LibraryPage)).padding,
    _ => tester.widget<SettingsPage>(find.byType(SettingsPage)).padding,
  };

  void expectNoTopBar(WidgetTester tester, int index, {double safeTop = 0}) {
    expect(find.byType(WorkspaceTopAppBar), findsNothing);
    expect(find.byType(MiuixSmallTopAppBar), findsNothing);
    expect(pagePadding(tester, index).top, safeTop);
    expect(tester.takeException(), isNull);
  }

  void expectRailDistribution(WidgetTester tester, {bool expandable = false}) {
    final rail = tester.getRect(
      find.byKey(const ValueKey('app-navigation-rail')),
    );
    final items = [
      for (var index = 0; index < titles.length; index++)
        tester.getRect(find.byKey(ValueKey('navigation-rail-$index'))),
    ];
    // The rail owns 24 dp at each edge; wide windows also have a 56 dp
    // collapse control and its 24 dp gap above the four destinations.
    expect(
      items.first.top,
      closeTo(rail.top + 24 + (expandable ? 80 : 0), .01),
    );
    expect(items.last.bottom, closeTo(rail.bottom - 24, .01));
    final gap = items[1].top - items[0].bottom;
    expect(gap, greaterThan(0));
    for (var index = 0; index < items.length; index++) {
      expect(items[index].height, greaterThanOrEqualTo(48));
      expect(items[index].center.dx, closeTo(rail.center.dx, .01));
      expect(
        find.byKey(ValueKey('navigation-rail-$index')).hitTestable(),
        findsOneWidget,
      );
      if (index > 0) {
        expect(items[index].top - items[index - 1].bottom, closeTo(gap, .01));
      }
    }
  }

  for (final size in [const Size(390, 844), const Size(900, 1200)]) {
    for (final brightness in Brightness.values) {
      testWidgets('portrait search header stays fixed $size $brightness', (
        tester,
      ) async {
        addTearDown(tester.view.reset);
        const safe = EdgeInsets.only(top: 24, bottom: 16);
        await mount(tester, size, safe: safe, brightness: brightness);
        await selectTab(tester, 1);
        final input = find.byKey(const ValueKey('search-input'));
        final top = tester.getTopLeft(input).dy;
        final inset = pagePadding(tester, 1).top;
        final state = tester.state(find.byType(SearchPage));
        void check() {
          expect(find.byType(WorkspaceTopAppBar), findsOneWidget);
          expect(find.byType(MiuixSmallTopAppBar), findsNothing);
          expect(pagePadding(tester, 1).top, inset);
          expect(tester.getTopLeft(input).dy, closeTo(top, .01));
          expect(tester.state(find.byType(SearchPage)), same(state));
          expect(tester.takeException(), isNull);
        }

        await tester.tap(input);
        await tester.pump();
        check();
        await tester.enterText(input, 'music');
        for (final keyboard in [120.0, 300.0]) {
          await mount(
            tester,
            size,
            safe: safe,
            keyboard: keyboard,
            brightness: brightness,
            settleFrames: false,
          );
          check();
          await tester.pump(const Duration(milliseconds: 16));
          check();
        }
        await tester.testTextInput.receiveAction(TextInputAction.search);
        for (final keyboard in [250.0, 120.0, 0.0]) {
          await mount(
            tester,
            size,
            safe: safe,
            keyboard: keyboard,
            brightness: brightness,
            settleFrames: false,
          );
          check();
          await tester.pump(const Duration(milliseconds: 16));
          check();
        }
        await settle(tester);
        expect(find.text('Result music'), findsOneWidget);
        check();
        await tester.tap(find.byTooltip('清除'));
        await tester.pumpAndSettle();
        check();
        await tester.tap(find.byTooltip('返回搜索'));
        await tester.pumpAndSettle();
        check();
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  for (final size in [
    const Size(568, 320),
    const Size(844, 390),
    const Size(1280, 720),
    const Size(1280, 800),
  ]) {
    testWidgets('landscape tabs remove the whole top bar and inset at $size', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      const safe = EdgeInsets.fromLTRB(24, 12, 24, 16);
      await mount(tester, size, safe: safe);
      expectRailDistribution(tester, expandable: size.width >= 1200);
      for (var index = 0; index < titles.length; index++) {
        await selectTab(tester, index);
        expectNoTopBar(tester, index, safeTop: safe.top);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('rotation restores portrait headers without recreating tabs', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    const safe = EdgeInsets.only(top: 24, bottom: 16);
    await mount(tester, const Size(390, 844), safe: safe);
    final states = <State>[];
    for (var index = 0; index < titles.length; index++) {
      await selectTab(tester, index);
      states.add(tester.state(find.byType(pageTypes[index])));
      expect(find.byType(WorkspaceTopAppBar), findsOneWidget);
      expect(pagePadding(tester, index).top, greaterThan(safe.top));
    }

    await mount(tester, const Size(844, 390), safe: safe);
    expectRailDistribution(tester);
    for (var index = 0; index < titles.length; index++) {
      await selectTab(tester, index);
      expect(tester.state(find.byType(pageTypes[index])), same(states[index]));
      expectNoTopBar(tester, index, safeTop: safe.top);
    }

    // Rotation to a wide portrait tablet restores the bottom dock and headers.
    await mount(tester, const Size(1200, 2000), safe: safe);
    expect(find.byKey(const ValueKey('app-navigation-rail')), findsNothing);
    for (var index = 0; index < titles.length; index++) {
      await selectTab(tester, index);
      expect(tester.state(find.byType(pageTypes[index])), same(states[index]));
      expect(find.byTooltip(titles[index]), findsOneWidget);
      expect(find.byType(WorkspaceTopAppBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await mount(tester, const Size(390, 844), safe: safe);
    for (var index = 0; index < titles.length; index++) {
      await selectTab(tester, index);
      expect(tester.state(find.byType(pageTypes[index])), same(states[index]));
      expect(find.byType(WorkspaceTopAppBar), findsOneWidget);
      expect(pagePadding(tester, index).top, greaterThan(safe.top));
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('wide rail stays distributed when collapsed and expanded', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await mount(tester, const Size(1280, 800));
    await selectTab(tester, 1);
    final searchState = tester.state(find.byType(SearchPage));
    final rail = tester.widget<MiuixNavigationRail>(
      find.byKey(const ValueKey('app-navigation-rail')),
    );
    for (final expanded in [false, true]) {
      await tester.tap(find.bySemanticsLabel(expanded ? '展开导航' : '收起导航'));
      await tester.pumpAndSettle();
      expect(rail.state!.isExpanded, expanded);
      expectRailDistribution(tester, expandable: true);
      expect(tester.state(find.byType(SearchPage)), same(searchState));
      expect(
        tester
            .widget<MiuixNavigationRailItem>(
              find.byKey(const ValueKey('navigation-rail-1')),
            )
            .selected,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('short rail scrolls large labels instead of shrinking targets', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    activeLanguage = 'en';
    addTearDown(() => activeLanguage = 'zh-Hans');
    await mount(
      tester,
      const Size(568, 320),
      safe: const EdgeInsets.fromLTRB(24, 12, 24, 16),
      scale: 2,
    );
    final rail = find.byKey(const ValueKey('app-navigation-rail'));
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: rail, matching: find.byType(Scrollable)),
    );
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    for (final index in [3, 2, 1, 0]) {
      final item = find.byKey(ValueKey('navigation-rail-$index'));
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      expect(item.hitTestable(), findsOneWidget);
      expect(tester.getSize(item).height, greaterThanOrEqualTo(48));
      await tester.tap(item);
      await settle(tester);
      expect(tester.widget<MiuixNavigationRailItem>(item).selected, isTrue);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('narrow and IME landscape keep navigation without a top bar', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    for (final keyboard in [false, true]) {
      await mount(
        tester,
        keyboard ? const Size(844, 390) : const Size(519, 360),
        keyboard: keyboard ? 180 : 0,
      );
      expect(find.byType(MiuixNavigationRail), findsNothing);
      for (var index = 0; index < titles.length; index++) {
        expect(find.byTooltip('导航'), findsOneWidget);
        await selectTab(tester, index);
        expectNoTopBar(tester, index);
        if (index != 1) {
          // The fallback menu sits beside content, not over its first row.
          expect(
            tester.getRect(find.byTooltip('导航')).right,
            lessThanOrEqualTo(
              tester.getRect(find.byType(pageTypes[index])).left,
            ),
          );
        }
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
