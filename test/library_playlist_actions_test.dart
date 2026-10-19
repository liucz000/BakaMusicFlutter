import 'package:baka_music/widgets/alphabetic_rail.dart';
import 'package:baka_music/widgets/alphabetic_list_view.dart';

import 'dart:io';

import 'package:flutter/gestures.dart';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/features/library/library_page.dart';
import 'package:baka_music/features/library/music_input_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    activeLanguage = 'zh-Hans';
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-library-actions-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final db = await LibraryDb.open();
    addTearDown(() async {
      await db.database.close();
      await databaseFactory.deleteDatabase(db.database.path);
      await directory.delete();
    });
    final bridge = await RustBridge.ensure({});
    final handler = BakaAudioHandler();
    PlayerService.init(handler, bridge);
    addTearDown(handler.player.dispose);
  });

  Future<void> settleLibrary(WidgetTester tester) async {
    // SQLite work runs outside the widget test's fake clock.
    for (var i = 0; i < 40 && find.text('我的歌单').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    // Retained content stays visible during refresh, so visibility alone is
    // no longer a read-completion signal. Drain the real SQLite query queue
    // before disposing the page or its database.
    await tester.runAsync(() async {
      await (await LibraryDb.open()).database.rawQuery('SELECT 1');
    });
    await tester.pump();
    expect(find.text('我的歌单'), findsOneWidget);
    await tester.ensureVisible(find.text('我的歌单'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> mount(
    WidgetTester tester, {
    double width = 390,
    Brightness brightness = Brightness.light,
  }) async {
    final tabs = ValueNotifier(2);
    final snackbar = MiuixSnackbarHostState();
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tabs.dispose();
      tester.view.reset();
      tester.platformDispatcher.clearPlatformBrightnessTestValue();
    });
    await tester.pumpWidget(
      MiuixSystemTheme(
        light: lightColorScheme().copy(primary: const Color(0xff315b43)),
        dark: darkColorScheme().copy(primary: const Color(0xffb0d2b8)),
        child: MaterialApp(
          home: MiuixScaffold(
            snackbarHost: MiuixSnackbarHost(state: snackbar),
            content: (padding) => LibraryPage(
              padding: padding,
              tabNotifier: tabs,
              snackbarHost: snackbar,
            ),
          ),
        ),
      ),
    );
    await settleLibrary(tester);
  }

  Finder action(IconData icon) => find.ancestor(
    of: find.byIcon(icon),
    matching: find.byType(MiuixIconButton),
  );

  testWidgets(
    'existing lazy playlists hide the empty hint and retain spacing',
    (tester) async {
      late String id;
      await tester.runAsync(() async {
        id = await LibraryService.instance.createPlaylist('已有歌单间距验证');
      });
      await mount(tester);
      expect(find.text('在歌曲菜单中选择加入歌单，慢慢整理自己的收藏。'), findsNothing);
      final card = find.byKey(ValueKey(('library-playlist', id)));
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      final heading = find
          .ancestor(of: find.text('我的歌单'), matching: find.byType(Row))
          .first;
      expect(
        tester.getTopLeft(card).dy - tester.getBottomLeft(heading).dy,
        greaterThanOrEqualTo(10),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => LibraryService.instance.deletePlaylist(id));
    },
  );

  const icons = [Icons.playlist_add, Icons.pin_outlined, Icons.add_rounded];
  for (final brightness in Brightness.values) {
    for (final width in [320.0, 390.0]) {
      testWidgets('playlist actions have no backplates at $brightness/$width', (
        tester,
      ) async {
        await mount(tester, width: width, brightness: brightness);
        expect(find.text('在歌曲菜单中选择加入歌单，慢慢整理自己的收藏。'), findsOneWidget);
        expect(find.byType(AlphabeticRail), findsNothing);
        expect(find.byType(AlphabeticListView), findsNothing);
        expect(find.byTooltip('按名称 A–Z 排序'), findsNothing);
        final theme = MiuixTheme.of(tester.element(find.byType(LibraryPage)));
        expect(theme.brightness, brightness);
        final rects = <Rect>[];
        for (final icon in icons) {
          final finder = action(icon);
          final button = tester.widget<MiuixIconButton>(finder);
          expect(button.backgroundColor, isNull);
          expect(button.enabled, isTrue);
          expect(button.onPressed, isNotNull);
          expect(
            tester
                .widget<Icon>(
                  find.descendant(of: finder, matching: find.byIcon(icon)),
                )
                .color,
            theme.colors.primary,
          );
          // Removing the plate must preserve the original hit area.
          expect(tester.getSize(finder), const Size(40, 40));
          rects.add(tester.getRect(finder));
          final decoration = find.descendant(
            of: finder,
            matching: find.byType(DecoratedBox),
          );
          expect(decoration, findsNothing);

          // A transient press overlay remains, but no resting background.
          final gesture = await tester.startGesture(tester.getCenter(finder));
          await tester.pump(const Duration(milliseconds: 120));
          await tester.pump(const Duration(milliseconds: 80));
          expect(decoration, findsOneWidget);
          final overlay =
              tester.widget<DecoratedBox>(decoration).decoration
                  as BoxDecoration;
          expect(overlay.color!.a, greaterThan(0));
          await gesture.cancel();
          await tester.pumpAndSettle();
          // The spring can settle with a negligible alpha instead of exact zero.
          expect(
            tester
                .widgetList<DecoratedBox>(decoration)
                .map((box) => (box.decoration as BoxDecoration).color!.a),
            everyElement(lessThan(.001)),
          );
        }
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i].center.dy, closeTo(rects[0].center.dy, .01));
          expect(rects[i].left - rects[i - 1].right, closeTo(8, .01));
        }
        expect(find.byTooltip('导入歌单'), findsOneWidget);
        expect(find.byTooltip('通过 ID 播放'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final importing in [true, false]) {
    testWidgets('playlist action opens the correct input mode: $importing', (
      tester,
    ) async {
      await mount(tester);
      await tester.tap(
        action(importing ? Icons.playlist_add : Icons.pin_outlined),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<MusicInputPage>(find.byType(MusicInputPage))
            .importPlaylist,
        importing,
      );
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      await settleLibrary(tester);
    });
  }

  testWidgets('add playlist action still opens the editor', (tester) async {
    await mount(tester);
    await tester.tap(action(Icons.add_rounded));
    await tester.pumpAndSettle();
    expect(find.text('新建歌单'), findsOneWidget);
    expect(find.byType(MiuixTextField), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('新建歌单'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  for (final rightClick in [true, false]) {
    testWidgets('imported playlist sync menu: rightClick=$rightClick', (
      tester,
    ) async {
      late String id;
      await tester.runAsync(() async {
        id = await LibraryService.instance.saveImportedPlaylist({
          'id': 'menu',
          'platform': 'missing-plugin',
          'title': 'Sync menu fixture',
          'importSources': [
            {
              'pluginHash': 'missing-plugin',
              'platform': 'missing-plugin',
              'input': 'link',
            },
          ],
          'musicList': [
            {'id': 1, 'platform': 'missing-plugin'},
          ],
        });
      });
      await mount(
        tester,
        width: rightClick ? 900 : 390,
        brightness: rightClick ? Brightness.dark : Brightness.light,
      );
      final card = find.byKey(ValueKey(('library-playlist', id)));
      for (var i = 0; i < 20 && card.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      if (rightClick) {
        await tester.tapAt(
          tester.getCenter(card),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
      } else {
        await tester.longPress(card);
      }
      await tester.pumpAndSettle();
      expect(find.text('同步歌单'), findsOneWidget);
      await tester.tap(find.text('同步歌单'));
      await tester.pumpAndSettle();
      // Native admission and SQLite run outside the widget test's fake clock.
      final failure = find.textContaining('导入插件未安装或已停用');
      for (var i = 0; i < 80 && failure.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(failure, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => LibraryService.instance.deletePlaylist(id));
    });
  }
}
