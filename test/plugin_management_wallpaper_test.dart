import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/plugins/plugins_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final dark in [false, true]) {
    testWidgets(
      'plugin page paints shared wallpaper and retains selection on toggle dark=$dark',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await tester.runAsync(() => RustBridge.ensure({}));
        final directory = await tester.runAsync(
          () => Directory.systemTemp.createTemp('baka-plugin-wallpaper-'),
        );
        final file = File('${directory!.path}/wallpaper.png');
        final image = img.Image(width: 40, height: 40);
        img.fill(image, color: img.ColorRgb8(30, 170, 200));
        await tester.runAsync(() => file.writeAsBytes(img.encodePng(image)));
        final settings = WallpaperSettings.instance;
        final previous = settings.value;
        addTearDown(() async {
          settings.value = previous;
          PaintingBinding.instance.imageCache.clear();
          await directory.delete(recursive: true);
        });
        settings.value = WallpaperState(
          imagePath: file.path,
          options: const WallpaperOptions(enabled: true, blur: 0, scrim: .5),
        );
        tester.view.physicalSize = const Size(430, 840);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final boundary = GlobalKey();
        await tester.pumpWidget(
          MiuixSystemTheme(
            light: dark
                ? MiuixThemeData.dark().colors
                : MiuixThemeData.light().colors,
            child: MaterialApp(
              theme: ThemeData(
                brightness: dark ? Brightness.dark : Brightness.light,
              ),
              home: RepaintBoundary(key: boundary, child: const PluginsPage()),
            ),
          ),
        );
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.byType(ThemeWallpaper), findsOneWidget);
        final page = tester.state(find.byType(PluginsPage));
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).last);
        expect(scaffold.backgroundColor, Colors.transparent);
        final bytes = await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final capture = await render.toImage();
          final bytes = await capture.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          capture.dispose();
          return bytes!;
        });
        final rgba = bytes!.buffer.asUint8List();
        // Include the header: the lower body alone misses an opaque top bar.
        for (final y in [20, 48, 780]) {
          final offset = (y * 430 + 4) * 4;
          expect(
            rgba[offset + 2],
            greaterThan(rgba[offset] + 30),
            reason: 'wallpaper must remain visible at y=$y',
          );
        }

        await tester.tap(find.byTooltip('批量管理'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('plugin-batch-toolbar')),
          findsOneWidget,
        );
        settings.value = const WallpaperState();
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(PluginsPage)), same(page));
        expect(
          find.byKey(const ValueKey('plugin-batch-toolbar')),
          findsOneWidget,
        );
        settings.value = WallpaperState(
          imagePath: file.path,
          options: const WallpaperOptions(enabled: true, blur: 0),
        );
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(PluginsPage)), same(page));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
