import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/ui/shell/app_shell.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;
import 'wallpaper_settings_test.dart' show assetA;
import 'wallpaper_visual_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ControlledAudioPlayer audio;

  setUpAll(() async {
    await loadWallpaperQaFonts();
    activeLanguage = 'zh-Hans';
    directory = await Directory.systemTemp.createTemp('baka-wallpaper-shell-');
    SharedPreferences.setMockInitialValues({
      'download.directory': '${directory.path}/downloads',
      'search.history.v1': [for (var i = 0; i < 30; i++) 'History $i'],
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
    audio = ControlledAudioPlayer()
      ..loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
    await DownloadService.open(QualityResolver(bridge), bridge);
  });

  tearDownAll(() async {
    WallpaperSettings.instance.value = const WallpaperState();
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets(
    'actual four-tab shell shares one wallpaper and retains search through toggles and rotation',
    (tester) async {
      final boundary = GlobalKey();
      addTearDown(tester.view.reset);
      WallpaperSettings.instance.value = WallpaperState(
        options: WallpaperOptions(
          asset: assetA,
          enabled: true,
          blur: 4,
          scrim: .5,
        ),
        imagePath: File('assets/branding/logo.png').absolute.path,
      );

      Future<void> mount(Size size) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              theme: ThemeData(fontFamily: wallpaperQaFontFamily),
              home: RepaintBoundary(key: boundary, child: const AppShell()),
            ),
          ),
        );
        await settle(tester);
      }

      Future<void> tab(int index, bool landscape) async {
        await tester.tap(
          landscape
              ? find.byKey(ValueKey('navigation-rail-$index'))
              : find.byTooltip(['首页', '搜索', '音乐库', '设置'][index]),
        );
        await settle(tester);
      }

      Future<void> screenshot(String name) async {
        const target = String.fromEnvironment('wallpaper.screenshotDirectory');
        if (target.isEmpty) return;
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final file = File('$target/$name.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
        });
      }

      await mount(const Size(390, 844));
      for (var index = 0; index < 4; index++) {
        if (index != 0) await tab(index, false);
        expect(
          find.byKey(const ValueKey('theme-wallpaper-layer')),
          findsOneWidget,
        );
        for (final scaffold in tester.widgetList<MiuixScaffold>(
          find.byType(MiuixScaffold),
        )) {
          expect(scaffold.containerColor, Colors.transparent);
        }
        for (final bar in tester.widgetList<MiuixTopAppBar>(
          find.byType(MiuixTopAppBar),
        )) {
          expect(bar.color!.a, closeTo(.22, .005));
        }
        for (final card in tester.widgetList<MiuixCard>(
          find.byType(MiuixCard),
        )) {
          expect(card.colors!.color.a, closeTo(.45, .005));
        }
        if (index == 1) {
          final field = tester.widget<TextField>(
            find.byKey(const ValueKey('search-input')),
          );
          expect(field.decoration!.fillColor!.a, closeTo(.45, .005));
          expect(find.byType(InputChip), findsWidgets);
          expect(
            Theme.of(tester.element(find.byType(InputChip).first)).canvasColor,
            Colors.transparent,
          );
          for (final chip in tester.widgetList<InputChip>(
            find.byType(InputChip),
          )) {
            expect(chip.backgroundColor!.a, closeTo(.45, .005));
          }
        }
        await screenshot('shell-portrait-$index');
        expect(tester.takeException(), isNull);
      }

      await tab(1, false);
      final searchState = tester.state(find.byType(SearchPage));
      final input = find.byKey(const ValueKey('search-input'));
      await tester.enterText(input, 'retained wallpaper query');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final scroll = tester
          .widget<CustomScrollView>(
            find.byKey(const PageStorageKey('search-main-scroll')),
          )
          .controller!;
      await tester.drag(
        find.byKey(const PageStorageKey('search-main-scroll')),
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
      final offset = scroll.offset;
      await tester.runAsync(
        () => WallpaperSettings.instance.adjust(enabled: false),
      );
      await settle(tester);
      await tester.runAsync(
        () => WallpaperSettings.instance.adjust(enabled: true, blur: 18),
      );
      await settle(tester);
      expect(tester.state(find.byType(SearchPage)), same(searchState));
      expect(scroll.offset, offset);
      expect(
        tester.widget<TextField>(input).controller!.text,
        'retained wallpaper query',
      );

      await mount(const Size(844, 390));
      expect(tester.state(find.byType(SearchPage)), same(searchState));
      expect(
        tester.widget<TextField>(input).controller!.text,
        'retained wallpaper query',
      );
      for (var index = 0; index < 4; index++) {
        await tab(index, true);
        expect(find.byType(ThemeWallpaper), findsOneWidget);
        expect(
          tester
              .widget<MiuixNavigationRail>(find.byType(MiuixNavigationRail))
              .colors!
              .background
              .a,
          lessThan(1),
        );
        await screenshot('shell-landscape-$index');
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
}
