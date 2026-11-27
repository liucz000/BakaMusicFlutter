import 'dart:io';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/features/plugins/plugins_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:baka_music/widgets/baka_menu.dart';

Future<ui.Image> _capture(WidgetTester tester, GlobalKey boundary) async {
  return (await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return render.toImage();
  }))!;
}

Future<Color> _pixel(
  WidgetTester tester,
  ui.Image image,
  Offset position,
) async {
  final bytes = (await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  ))!;
  final rgba = bytes.buffer.asUint8List();
  final offset = (position.dy.floor() * image.width + position.dx.floor()) * 4;
  return Color.fromARGB(
    rgba[offset + 3],
    rgba[offset],
    rgba[offset + 1],
    rgba[offset + 2],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
    for (final name in ['First', 'Second']) {
      await bridge.importPlugin(
        '$name.js',
        "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.${name.toLowerCase()}',name:'$name',author:'Tests',sourceId:'fixture.v1',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}",
      );
    }
  });
  testWidgets('drag handle commits plugin order globally', (tester) async {
    tester.view.physicalSize = const Size(400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
    );
    await tester.pumpAndSettle();
    final handles = find.byType(ReorderableDragStartListener);
    final listElement = tester.element(find.byType(SliverReorderableList));
    final revision = bridge.catalogRevision.value;
    for (final menu in tester.widgetList<BakaMenu<String>>(
      find.byType(BakaMenu<String>),
    )) {
      expect(menu.items.map((item) => item.value), isNot(contains('up')));
      expect(menu.items.map((item) => item.value), isNot(contains('down')));
    }
    expect(handles, findsNWidgets(2));
    final from = tester.getCenter(handles.first);
    final to = tester.getCenter(handles.last) + const Offset(0, 70);
    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(0, 10));
    await tester.pump(const Duration(milliseconds: 100));
    for (var step = 1; step <= 10; step++) {
      await gesture.moveTo(Offset.lerp(from, to, step / 10)!);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        tester.element(find.byType(SliverReorderableList)),
        same(listElement),
      );
    }
    await gesture.up();
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      bridge.platforms,
      ['test.second', 'test.first'],
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .join('|'),
    );
    expect(tester.takeException(), isNull);
    expect(bridge.catalogRevision.value, revision + 1);
  });

  for (final dark in [false, true]) {
    for (final highContrast in [false, true]) {
      testWidgets(
        'drag proxy paints wallpaper surface dark=$dark highContrast=$highContrast',
        (tester) async {
          final directory = (await tester.runAsync(
            () => Directory.systemTemp.createTemp('baka-plugin-drag-'),
          ))!;
          final file = File('${directory.path}/wallpaper.png');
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
            options: const WallpaperOptions(enabled: true, blur: 0, scrim: 0),
          );
          tester.view.physicalSize = const Size(400, 1100);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final boundary = GlobalKey();
          final theme = ThemeData(
            brightness: dark ? Brightness.dark : Brightness.light,
          );
          await tester.pumpWidget(
            MiuixSystemTheme(
              light: dark
                  ? MiuixThemeData.dark().colors
                  : MiuixThemeData.light().colors,
              child: MaterialApp(
                theme: theme,
                // The reorder proxy lives in the Navigator overlay, outside
                // the page's wallpaper scope and any page-only capture.
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(highContrast: highContrast),
                  child: RepaintBoundary(key: boundary, child: child),
                ),
                home: const PluginsPage(),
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
          final before = await _capture(tester, boundary);
          addTearDown(before.dispose);
          final revision = bridge.catalogRevision.value;
          final listElement = tester.element(
            find.byType(SliverReorderableList),
          );
          final handle = find.byType(ReorderableDragStartListener).first;
          final gesture = await tester.startGesture(tester.getCenter(handle));
          await gesture.moveBy(const Offset(0, 35));
          await tester.pump(const Duration(milliseconds: 100));

          final proxy = find.byWidgetPredicate(
            (widget) =>
                widget is Material &&
                widget.borderRadius == BorderRadius.circular(12),
          );
          expect(proxy, findsOneWidget);
          final rect = tester.getRect(proxy);
          // The empty left margin avoids text, switches, icons and dividers.
          final sample = Offset(rect.left + 8, rect.center.dy);
          final background = await _pixel(tester, before, sample);
          final during = await _capture(tester, boundary);
          final actual = await _pixel(tester, during, sample);
          during.dispose();
          final expected = Color.alphaBlend(
            theme.colorScheme.surfaceContainerLow.withValues(
              alpha: highContrast ? 1 : .45,
            ),
            background,
          );
          for (final channel in [
            (actual.r, expected.r),
            (actual.g, expected.g),
            (actual.b, expected.b),
          ]) {
            expect(
              channel.$1,
              closeTo(channel.$2, 2 / 255),
              reason: 'drag overlay must composite over the painted wallpaper',
            );
          }
          if (!highContrast) {
            expect(
              actual.b - actual.r,
              greaterThan(30 / 255),
              reason: 'cyan wallpaper must remain visible through the proxy',
            );
          }
          expect(find.byType(LinearProgressIndicator), findsNothing);
          expect(
            tester.element(find.byType(SliverReorderableList)),
            same(listElement),
          );
          expect(bridge.catalogRevision.value, revision);
          await gesture.up();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
}
