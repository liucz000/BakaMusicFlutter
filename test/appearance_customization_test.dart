import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:baka_music/features/settings/appearance_customization_page.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/rust/wallpaper.dart';
import 'package:baka_music/ui/branding/app_icon_desktop.dart';
import 'package:baka_music/ui/branding/app_icon_settings.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_icon_test_support.dart';
import 'wallpaper_settings_test.dart' show MemoryWallpaperStore;
import 'wallpaper_visual_test_support.dart';

class RecordingDesktop extends AppIconDesktop {
  RecordingDesktop({super.platform});
  DesktopIconResult result = DesktopIconResult.requested;
  Object? error;
  Uint8List? bytes;
  int calls = 0;

  @override
  Future<DesktopIconResult> apply(Uint8List png) async {
    calls++;
    bytes = png;
    if (error != null) throw error!;
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late MemoryAppIconStore startupStore;
  late MemoryAppIconStore desktopStore;
  late AppIconSettings startup;
  late AppIconSettings desktop;
  late WallpaperSettings wallpaper;
  late RecordingDesktop system;
  const boundary = ValueKey('customization-qa');
  setUpAll(loadWallpaperQaFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    activeLanguage = 'zh-Hans';
    temp = await Directory.systemTemp.createTemp('baka-icons-ui-');
    for (final pair in [
      ('startup', img.ColorRgb8(170, 80, 200)),
      ('desktop', img.ColorRgb8(30, 140, 210)),
    ]) {
      final image = img.Image(width: 32, height: 32);
      img.fill(image, color: pair.$2);
      await File('${temp.path}/${pair.$1}.png')
          .writeAsBytes(img.encodePng(image));
    }
    startupStore = MemoryAppIconStore()..imagePath = '${temp.path}/startup.png';
    desktopStore = MemoryAppIconStore()..imagePath = '${temp.path}/desktop.png';
    startup = AppIconSettings(store: startupStore);
    desktop = AppIconSettings(
      target: AppIconTarget.desktop,
      store: desktopStore,
    );
    wallpaper = WallpaperSettings(
      store: MemoryWallpaperStore()..imagePath = startupStore.imagePath,
    );
    system = RecordingDesktop(platform: TargetPlatform.android);
  });
  tearDown(() async {
    startup.dispose();
    desktop.dispose();
    wallpaper.dispose();
    activeLanguage = 'zh-Hans';
    await temp.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> mount(
    WidgetTester tester, {
    Future<String?> Function(AppIconTarget)? pick,
    Size size = const Size(390, 844),
    double scale = 1,
    bool dark = false,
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
              padding: const EdgeInsets.fromLTRB(12, 24, 12, 18),
              textScaler: TextScaler.linear(scale),
            ),
            child: RepaintBoundary(
              key: boundary,
              child: AppearanceCustomizationPage(
                startupSettings: startup,
                desktopSettings: desktop,
                wallpaperSettings: wallpaper,
                desktop: system,
                pickIcon:
                    pick ??
                    (target) async =>
                        target == AppIconTarget.startup ? 'first' : 'second',
                pickWallpaper: () async => 'wallpaper',
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final control = find.byKey(ValueKey(key));
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    await tester.tap(control);
    await settle(tester);
  }

  Future<void> capture(WidgetTester tester, String key, String name) async {
    if (!const bool.fromEnvironment('appIcon.screenshots')) return;
    final card = find.ancestor(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(BakaCard),
    );
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    // Rendering/encoding and filesystem futures must all run outside fake async.
    await tester.runAsync(() async {
      final image = await tester
          .renderObject<RenderRepaintBoundary>(find.byKey(boundary))
          .toImage();
      try {
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!
            .buffer
            .asUint8List();
        final folder = await Directory('artifacts/app-icon')
            .create(recursive: true);
        await File('${folder.path}/$name.png').writeAsBytes(bytes);
      } finally {
        image.dispose();
      }
    });
    await tester.pump();
  }

  testWidgets(
    'one page has three cards; changing either icon leaves the other and wallpaper alone',
    (tester) async {
      await mount(tester);
      expect(find.byType(BakaCard), findsNWidgets(3));
      expect(find.text('桌面图标'), findsOneWidget);
      expect(find.text('启动图案'), findsOneWidget);
      expect(find.text('自定义壁纸'), findsOneWidget);
      expect(find.text('默认图案'), findsNWidgets(2));
      expect(find.textContaining('Flutter'), findsNothing);
      expect(find.textContaining('Logo'), findsNothing);
      expect(find.textContaining('独立保存'), findsNothing);
      for (final (index, key) in [
        'wallpaper-picker',
        'desktop-icon-picker',
        'startup-icon-picker',
      ].indexed) {
        expect(
          find.descendant(
            of: find.byType(BakaCard).at(index),
            matching: find.byKey(ValueKey(key)),
          ),
          findsOneWidget,
          reason:
              'Cards must be ordered wallpaper, desktop icon, startup image',
        );
      }
      await capture(tester, 'wallpaper-picker', 'normal-order');
      await tap(tester, 'desktop-icon-picker');
      expect(find.text('自选图片'), findsOneWidget);
      expect(find.text('图片已选好，请继续添加或更新桌面图标'), findsOneWidget);
      expect(
        find.text('选中的照片会成为新的桌面图标，原来的应用图标仍会保留'),
        findsOneWidget,
      );
      expect(desktop.value.asset, iconAssetB);
      expect(startup.value.asset, isNull);
      expect(
        system.calls,
        0,
        reason: 'choosing a photo is not system pin confirmation',
      );
      await tap(tester, 'startup-icon-picker');
      expect(startup.value.asset, iconAssetA);
      expect(desktop.value.asset, iconAssetB);
      expect(wallpaper.value.options.asset, isNull);
      await capture(tester, 'desktop-icon-picker', 'normal-desktop');
      await capture(tester, 'startup-icon-picker', 'normal-startup');
      await tap(tester, 'app-icon-desktop');
      expect(
        system.bytes,
        await tester.runAsync(
          () => File(desktopStore.imagePath!).readAsBytes(),
        ),
      );
      expect(find.textContaining('已发送添加请求'), findsWidgets);
      await tap(tester, 'startup-icon-reset');
      expect(startup.value.asset, isNull);
      expect(desktop.value.asset, iconAssetB);
      await tap(tester, 'wallpaper-picker');
      expect(wallpaper.value.active, isTrue);
      expect(find.text('模糊程度'), findsOneWidget);
      expect(find.text('背景淡化'), findsOneWidget);
      expect(find.text('显示方式'), findsOneWidget);
      await capture(tester, 'wallpaper-picker', 'normal-wallpaper');
      expect(desktop.value.asset, iconAssetB);
      expect(startup.value.asset, isNull);
      await tap(tester, 'desktop-icon-reset');
      expect(desktop.value.asset, isNull);
      expect(wallpaper.value.active, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Android permission denial is visible in the snackbar and keeps the image',
    (tester) async {
      await mount(tester);
      final before = desktop.value;
      system.result = DesktopIconResult.permissionDenied;
      await tap(tester, 'app-icon-desktop');
      expect(system.calls, 1);
      expect(desktop.value, same(before));
      expect(
        find.descendant(
          of: find.byType(MiuixSnackbarHost),
          matching: find.textContaining('桌面快捷方式权限已关闭'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('已发送添加请求'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'explicit copy does not create an ongoing linkage between icon choices',
    (tester) async {
      await mount(tester);
      expect(find.byKey(const ValueKey('desktop-icon-copy')), findsNothing);
      await tap(tester, 'startup-icon-picker');
      await tap(tester, 'desktop-icon-copy');
      expect(desktopStore.imports, 1);
      expect(startupStore.imports, 1);
      final savedDesktop = desktop.value;
      await tap(tester, 'startup-icon-reset');
      expect(desktop.value, same(savedDesktop));
      expect(desktopStore.files, isNotEmpty);
      expect(find.byKey(const ValueKey('startup-icon-copy')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cancel, corrupt input and desktop failure retain both independent settings',
    (tester) async {
      await tester.runAsync(() async {
        await startup.importImage('first');
        await desktop.importImage('second');
      });
      var cancel = true;
      await mount(tester, pick: (_) async => cancel ? null : 'broken');
      final startupBefore = startup.value;
      final desktopBefore = desktop.value;
      await tap(tester, 'startup-icon-picker');
      expect(startup.value, same(startupBefore));
      cancel = false;
      startupStore.importError = const WallpaperException('wallpaper_decode');
      await tap(tester, 'startup-icon-picker');
      expect(find.text('图片格式或内容异常，请选择有效的 JPG、PNG 或 WebP 图片'), findsOneWidget);
      expect(startup.value, same(startupBefore));
      system.error = StateError('export failed');
      await tap(tester, 'app-icon-desktop');
      expect(desktop.value, same(desktopBefore));
      expect(find.text('桌面图标操作未完成，已选图片保持不变，请重试'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pending selection disables only its own actions and handles page disposal',
    (tester) async {
      final gate = Completer<String?>();
      await mount(tester, pick: (_) => gate.future);
      await tap(tester, 'startup-icon-picker');
      expect(
        tester
            .widget<MiuixArrowPreference>(
              find.byKey(const ValueKey('startup-icon-picker')),
            )
            .enabled,
        isFalse,
      );
      expect(
        tester
            .widget<MiuixArrowPreference>(
              find.byKey(const ValueKey('desktop-icon-picker')),
            )
            .enabled,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      gate.complete('first');
      await settle(tester);
      expect(startupStore.imports, 1);
      expect(desktopStore.imports, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'iOS saves only the desktop image and cancel never reports a saved export',
    (tester) async {
      system = RecordingDesktop(platform: TargetPlatform.iOS)
        ..result = DesktopIconResult.cancelled;
      await mount(tester);
      await tap(tester, 'desktop-icon-picker');
      expect(find.text('图片已选好，请继续导出桌面图标'), findsOneWidget);
      expect(find.text('图片已选好，请继续添加或更新桌面图标'), findsNothing);
      await tap(tester, 'app-icon-desktop');
      expect(find.text('图标已导出，请按下方步骤添加到主屏幕'), findsNothing);
      expect(find.textContaining('新建“打开 App”'), findsOneWidget);
      expect(startup.value.asset, isNull);
      system.result = DesktopIconResult.saved;
      await tap(tester, 'app-icon-desktop');
      expect(find.text('图标已导出，请按下方步骤添加到主屏幕'), findsOneWidget);
      expect(startup.value.asset, isNull);
      await tap(tester, 'desktop-icon-reset');
      expect(find.text('已恢复默认图片，请重新导出桌面图标'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in ['zh-Hans', 'zh-Hant', 'en']) {
    for (final size in [const Size(390, 844), const Size(568, 320)]) {
      testWidgets(
        'all cards stay reachable in $language at $size with 2x text',
        (tester) async {
          activeLanguage = language;
          system = RecordingDesktop(platform: TargetPlatform.iOS);
          await tester.runAsync(() async {
            await startup.importImage('first');
            await desktop.importImage('second');
            await wallpaper.importImage('wallpaper');
          });
          await mount(tester, size: size, scale: 2, dark: language == 'en');
          expect(find.text(tr('启动图案')), findsOneWidget);
          expect(find.text(tr('自定义壁纸')), findsOneWidget);
          expect(find.text(tr('背景淡化')), findsOneWidget);
          expect(find.textContaining('Flutter'), findsNothing);
          expect(find.textContaining('Logo'), findsNothing);
          expect(
            tester.getRect(find.text(tr('图标与壁纸'))).left,
            greaterThanOrEqualTo(tester.getRect(find.byType(IconButton)).right),
          );
          if (size.width == 390) {
            final description = find.text(tr('打开应用时显示你喜欢的图案；最先出现的系统启动画面保持原样。'));
            expect(tester.getSize(description).width, greaterThan(240));
          }
          for (final key in [
            'desktop-icon-picker',
            'app-icon-desktop',
            'startup-icon-picker',
            'startup-icon-reset',
            'wallpaper-picker',
            'wallpaper-blur',
            'wallpaper-scrim-control',
            'wallpaper-remove',
          ]) {
            final control = find.byKey(ValueKey(key));
            await tester.ensureVisible(control);
            await tester.pumpAndSettle();
            expect(
              find.ancestor(of: control, matching: find.byType(BakaCard)),
              findsOneWidget,
            );
            expect(
              tester.getRect(control).overlaps(Offset.zero & size),
              isTrue,
            );
            expect(tester.takeException(), isNull);
          }
          if (const bool.fromEnvironment('appIcon.screenshots')) {
            for (final key in [
              'desktop-icon-picker',
              'startup-icon-picker',
              'wallpaper-picker',
            ]) {
              await capture(
                tester,
                key,
                '$language-${size.width.toInt()}-$key',
              );
            }
          }
        },
      );
    }
  }
}
