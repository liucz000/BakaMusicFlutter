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
import 'package:baka_music/ui/shell/retained_tab_view.dart';
import 'package:baka_music/widgets/glass_dock.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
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
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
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
    await DownloadService.instance.closeForTesting();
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

  Future<Uint8List> renderBytes(
    WidgetTester tester,
    Finder finder, {
    ui.ImageByteFormat format = ui.ImageByteFormat.rawRgba,
  }) async => (await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(finder);
    final image = await render.toImage();
    final bytes = await image.toByteData(format: format);
    image.dispose();
    return Uint8List.fromList(bytes!.buffer.asUint8List());
  }))!;

  Future<void> screenshot(
    WidgetTester tester,
    GlobalKey boundary,
    String name,
  ) async {
    const target = String.fromEnvironment('wallpaper.screenshotDirectory');
    if (target.isEmpty) return;
    final bytes = await renderBytes(
      tester,
      find.byKey(boundary),
      format: ui.ImageByteFormat.png,
    );
    await tester.runAsync(() async {
      final file = File('$target/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    });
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
        for (final bar in tester.widgetList<WorkspaceTopAppBar>(
          find.byType(WorkspaceTopAppBar),
        )) {
          expect(bar.color, Colors.transparent);
          expect(bar.blurred, isTrue);
          expect(bar.blurTintAlpha, 0);
          final tint = find.descendant(
            of: find.byWidget(bar),
            matching: find.byType(ColoredBox),
          );
          expect(tint, findsWidgets);
          expect(
            tester
                .widgetList<ColoredBox>(tint)
                .every((box) => box.color.a == 0),
            isTrue,
          );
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
        await screenshot(tester, boundary, 'shell-portrait-$index');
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
              .background,
          Colors.transparent,
        );
        await screenshot(tester, boundary, 'shell-landscape-$index');
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final dark in [false, true]) {
      testWidgets('online bottom safe area $platform dark=$dark', (
        tester,
      ) async {
        final boundary = GlobalKey();
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.view.viewPadding = const FakeViewPadding(bottom: 34);
        addTearDown(tester.view.reset);
        WallpaperSettings.instance.value = WallpaperState(
          options: WallpaperOptions(asset: assetA, enabled: true, scrim: .45),
          imagePath: File('assets/branding/logo.png').absolute.path,
        );
        await tester.pumpWidget(
          MiuixTheme(
            data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
            child: MaterialApp(
              theme: ThemeData(
                platform: platform,
                brightness: dark ? Brightness.dark : Brightness.light,
                fontFamily: wallpaperQaFontFamily,
              ),
              home: RepaintBoundary(key: boundary, child: const AppShell()),
            ),
          ),
        );
        await settle(tester);
        final dock = tester.getRect(find.byType(GlassNavigationBar));
        expect(dock.bottom, closeTo(844 - 34 - 12, .01));
        final pages = find.byType(RetainedTabView);
        expect(
          tester.getRect(pages).bottom,
          closeTo(platform == TargetPlatform.iOS ? 844 : 810, .01),
        );
        await screenshot(tester, boundary, 'bottom-safe-area-$platform-$dark');
        await tester.tap(find.byTooltip('搜索'));
        await settle(tester);
        final state = tester.state(find.byType(SearchPage));
        for (final keyboard in [90.0, 300.0, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await tester.pumpAndSettle();
          expect(tester.getRect(find.byType(GlassNavigationBar)), dock);
          final bottom = platform == TargetPlatform.iOS
              ? keyboard
              : (keyboard > 34 ? keyboard : 34.0);
          expect(tester.getRect(pages).bottom, closeTo(844 - bottom, .01));
          expect(tester.state(find.byType(SearchPage)), same(state));
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  for (final dark in [false, true]) {
    for (final highContrast in [false, true]) {
      testWidgets(
        'rail has rounded selection and no wallpaper slab: dark=$dark, contrast=$highContrast',
        (tester) async {
          addTearDown(tester.view.reset);
          final boundary = GlobalKey();
          WallpaperSettings.instance.value = WallpaperState(
            options: WallpaperOptions(
              asset: assetA,
              enabled: true,
              blur: 4,
              scrim: .45,
            ),
            imagePath: File('assets/branding/logo.png').absolute.path,
          );
          for (final size in [
            const Size(568, 320),
            const Size(844, 390),
            const Size(1280, 800),
          ]) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            const safe = EdgeInsets.fromLTRB(24, 12, 24, 16);
            await tester.pumpWidget(
              MiuixTheme(
                data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
                child: MaterialApp(
                  theme: ThemeData(
                    brightness: dark ? Brightness.dark : Brightness.light,
                    fontFamily: wallpaperQaFontFamily,
                  ),
                  home: MediaQuery(
                    data: MediaQueryData(
                      size: size,
                      padding: safe,
                      viewPadding: safe,
                      highContrast: highContrast,
                    ),
                    child: RepaintBoundary(
                      key: boundary,
                      child: const AppShell(),
                    ),
                  ),
                ),
              ),
            );
            await settle(tester);

            final rail = find.byKey(const ValueKey('app-navigation-rail'));
            final widget = tester.widget<MiuixNavigationRail>(rail);
            expect(widget.colors!.background, Colors.transparent);
            expect(widget.colors!.indicator.a, highContrast ? 1 : .45);
            final indicators = tester
                .widgetList<DecoratedBox>(
                  find.descendant(
                    of: rail,
                    matching: find.byType(DecoratedBox),
                  ),
                )
                .map((box) => box.decoration)
                .whereType<ShapeDecoration>()
                .where(
                  (decoration) =>
                      decoration.shape is MiuixSquircleBorder &&
                      (decoration.color?.a ?? 0) > 0,
                );
            expect(indicators, hasLength(1));
            expect(indicators.single.color, widget.colors!.indicator);

            // Compare actual composition, not merely a translucent color
            // property: both rail edges and all gaps must be bare wallpaper.
            final backdrop = find.byKey(
              const ValueKey('theme-wallpaper-layer'),
            );
            expect(
              tester.getRect(backdrop),
              tester.getRect(find.byKey(boundary)),
            );
            final actual = await renderBytes(tester, find.byKey(boundary));
            final wallpaper = await renderBytes(tester, backdrop);
            final rect = tester.getRect(rail);
            final items = [
              for (var i = 0; i < 4; i++)
                tester.getRect(find.byKey(ValueKey('navigation-rail-$i'))),
            ];
            final probes = [
              for (final fraction in [.1, .5, .9])
                for (final x in [rect.left + 2, rect.right - 2])
                  Offset(x, rect.top + rect.height * fraction),
              for (var i = 1; i < items.length; i++)
                Offset(
                  rect.center.dx,
                  (items[i - 1].bottom + items[i].top) / 2,
                ),
              items.first.topLeft + const Offset(1, 1),
            ];
            for (final point in probes) {
              final offset =
                  (point.dy.floor() * size.width.toInt() + point.dx.floor()) *
                  4;
              expect(
                actual.sublist(offset, offset + 4),
                wallpaper.sublist(offset, offset + 4),
                reason:
                    'Rail painted over the shared wallpaper at $point ($size)',
              );
            }
            await screenshot(
              tester,
              boundary,
              'rail-${dark ? 'dark' : 'light'}-${highContrast ? 'contrast' : 'normal'}-${size.width.toInt()}',
            );
            expect(tester.takeException(), isNull);
          }

          final current = WallpaperSettings.instance.value;
          WallpaperSettings.instance.value = WallpaperState(
            options: current.options.copyWith(enabled: false),
            imagePath: current.imagePath,
          );
          await settle(tester);
          final rail = find.byKey(const ValueKey('app-navigation-rail'));
          final colors = MiuixTheme.of(tester.element(rail)).colors;
          final widget = tester.widget<MiuixNavigationRail>(rail);
          expect(widget.colors!.background, colors.surface);
          expect(widget.colors!.indicator, colors.surfaceContainerHigh);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
