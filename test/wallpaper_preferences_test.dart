import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/settings/wallpaper_preferences.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/rust/wallpaper.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wallpaper_settings_test.dart' show MemoryWallpaperStore, assetA;
import 'wallpaper_visual_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryWallpaperStore store;
  late WallpaperSettings settings;

  setUpAll(loadWallpaperQaFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    activeLanguage = 'zh-Hans';
    store = MemoryWallpaperStore()
      ..imagePath = File('assets/branding/logo.png').absolute.path;
    settings = WallpaperSettings(store: store);
  });

  tearDown(() {
    settings.dispose();
    activeLanguage = 'zh-Hans';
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

  Future<void> mount(
    WidgetTester tester, {
    Future<String?> Function()? pick,
    Size size = const Size(390, 844),
    double scale = 1,
    bool dark = false,
    Key? boundaryKey,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MiuixTheme(
        data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
        child: MaterialApp(
          theme: ThemeData(
            fontFamily: wallpaperQaFontFamily,
            brightness: dark ? Brightness.dark : Brightness.light,
          ),
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
            ),
            child: RepaintBoundary(
              key: boundaryKey,
              child: Material(
                type: MaterialType.transparency,
                child: MiuixScaffold(
                  content: (padding) => SingleChildScrollView(
                    padding: padding + const EdgeInsets.all(16),
                    child: BakaCard(
                      insideMargin: EdgeInsets.zero,
                      child: WallpaperPreferences(
                        settings: settings,
                        pickImage: pick ?? () async => 'first',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('choose, preview, disable and remove stay in the shared card', (
    tester,
  ) async {
    await mount(tester);
    expect(find.text('启用壁纸'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('wallpaper-picker')));
    await settle(tester);
    expect(settings.value.active, isTrue);
    expect(store.imports, 1);
    expect(find.byType(WallpaperImage), findsOneWidget);
    for (final title in ['自定义主题壁纸', '启用壁纸', '壁纸模糊', '壁纸遮罩', '壁纸适配', '移除壁纸']) {
      expect(
        find.ancestor(of: find.text(title), matching: find.byType(BakaCard)),
        findsOneWidget,
      );
    }
    await tester.tap(find.byType(MiuixSwitch));
    await settle(tester);
    expect(settings.value.active, isFalse);
    expect(store.files, contains(assetA));
    expect(
      find.byType(WallpaperImage),
      findsOneWidget,
      reason: 'preview remains when disabled',
    );
    await tester.ensureVisible(find.text('移除壁纸'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除壁纸'));
    await settle(tester);
    expect(settings.value.options.asset, isNull);
    expect(find.byType(WallpaperImage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'picker cancellation and an import error keep the saved wallpaper',
    (tester) async {
      await tester.runAsync(() => settings.importImage('first'));
      final previous = settings.value;
      var selected = false;
      await mount(tester, pick: () async => selected ? 'second' : null);
      await tester.tap(find.byKey(const ValueKey('wallpaper-picker')));
      await settle(tester);
      expect(settings.value, same(previous));
      expect(store.imports, 1);
      selected = true;
      store.importError = const WallpaperException('wallpaper_decode');
      await tester.tap(find.byKey(const ValueKey('wallpaper-picker')));
      await settle(tester);
      expect(settings.value, same(previous));
      expect(find.text('图片格式或内容异常，请选择有效的 JPG、PNG 或 WebP 图片'), findsOneWidget);
      activeLanguage = 'en';
      await mount(tester);
      expect(
        find.text('Invalid image. Choose a valid JPG, PNG or WebP file.'),
        findsOneWidget,
        reason: 'retained error follows a language change',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pending picker/import disables repeat actions and recovers after cancel',
    (tester) async {
      final selected = Completer<String?>();
      var calls = 0;
      await mount(
        tester,
        pick: () {
          calls++;
          return selected.future;
        },
      );
      await tester.tap(find.byKey(const ValueKey('wallpaper-picker')));
      await tester.pump();
      expect(find.text('正在处理壁纸…'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('wallpaper-picker')));
      await tester.pump();
      expect(calls, 1);
      selected.complete(null);
      await settle(tester);
      expect(store.imports, 0);
      expect(
        tester
            .widget<MiuixArrowPreference>(
              find.byKey(const ValueKey('wallpaper-picker')),
            )
            .enabled,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'blur previews during a real drag, then saves; fit selection applies',
    (tester) async {
      await tester.runAsync(() => settings.importImage('first'));
      await mount(tester);
      final slider = find.descendant(
        of: find.byKey(const ValueKey('wallpaper-blur')),
        matching: find.byType(MiuixSlider),
      );
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(slider);
      final gesture = await tester.startGesture(
        Offset(bounds.left + 40, bounds.center.dy),
      );
      await gesture.moveTo(Offset(bounds.right - 25, bounds.center.dy));
      await tester.pump();
      expect(
        settings.value.options.blur,
        8,
        reason: 'no persistence on each move',
      );
      expect(
        tester.widget<WallpaperImage>(find.byType(WallpaperImage)).options.blur,
        greaterThan(8),
      );
      await gesture.up();
      await settle(tester);
      expect(settings.value.options.blur, greaterThan(8));
      await tester.ensureVisible(find.text('壁纸适配'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('壁纸适配'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完整显示').last);
      await settle(tester);
      expect(settings.value.options.fit, WallpaperFit.contain);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'missing file offers replacement and removal, not an active preview',
    (tester) async {
      settings.value = WallpaperState(
        options: WallpaperOptions(asset: assetA, enabled: true),
      );
      await mount(tester);
      expect(find.text('壁纸文件已丢失，请重新选择图片'), findsOneWidget);
      expect(find.byType(WallpaperImage), findsNothing);
      expect(
        tester
            .widget<MiuixSwitchPreference>(find.byType(MiuixSwitchPreference))
            .enabled,
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('wallpaper-picker')));
      await settle(tester);
      expect(settings.value.active, isTrue);
      expect(find.text('壁纸文件已丢失，请重新选择图片'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in ['zh-Hans', 'zh-Hant', 'en']) {
    for (final size in [
      const Size(320, 640),
      const Size(568, 320),
      const Size(844, 390),
    ]) {
      testWidgets(
        'all wallpaper controls are reachable at $size, 2x text, $language',
        (tester) async {
          activeLanguage = language;
          await tester.runAsync(() => settings.importImage('first'));
          final boundary = GlobalKey();
          await mount(
            tester,
            size: size,
            scale: 2,
            dark: language == 'en',
            boundaryKey: boundary,
          );
          expect(tester.takeException(), isNull);
          for (final title in ['壁纸模糊', '壁纸遮罩', '壁纸适配', '移除壁纸']) {
            await tester.ensureVisible(find.text(tr(title)));
            await tester.pumpAndSettle();
            expect(find.text(tr(title)).hitTestable(), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
          const screenshots = String.fromEnvironment(
            'wallpaper.screenshotDirectory',
          );
          if (screenshots.isNotEmpty && size == const Size(320, 640)) {
            await tester.ensureVisible(
              find.byKey(const ValueKey('wallpaper-picker')),
            );
            await tester.pumpAndSettle();
            await tester.runAsync(() async {
              final render =
                  boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary;
              final image = await render.toImage();
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              image.dispose();
              final file = File('$screenshots/preferences-$language.png');
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
            });
          }
          await tester.ensureVisible(find.text(tr('移除壁纸')));
          await tester.pumpAndSettle();
          await tester.tap(find.text(tr('移除壁纸')));
          await settle(tester);
          expect(settings.value.options.asset, isNull);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
