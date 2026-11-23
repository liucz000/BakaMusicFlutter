import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'wallpaper_settings_test.dart' show MemoryWallpaperStore, assetA;

class _Content extends StatefulWidget {
  const _Content({super.key});

  @override
  State<_Content> createState() => _ContentState();
}

class _ContentState extends State<_Content> {
  final text = TextEditingController();
  final scroll = ScrollController();
  int taps = 0;

  @override
  void dispose() {
    text.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: Column(
      children: [
        TextField(controller: text),
        TextButton(
          onPressed: () => setState(() => taps++),
          child: const Text('tap content'),
        ),
        Expanded(
          child: ListView.builder(
            controller: scroll,
            itemExtent: 50,
            itemCount: 100,
            itemBuilder: (_, index) => Text('row $index'),
          ),
        ),
      ],
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late WallpaperSettings settings;
  late Directory directory;
  late File file;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('baka-wallpaper-render-');
    file = File('${directory.path}/fixture.png');
    final image = img.Image(width: 80, height: 40);
    img.fill(image, color: img.ColorRgb8(230, 50, 70));
    await file.writeAsBytes(img.encodePng(image));
    settings = WallpaperSettings(store: MemoryWallpaperStore());
  });

  tearDown(() async {
    settings.dispose();
    PaintingBinding.instance.imageCache.clear();
    await directory.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    // FileImage performs several asynchronous I/O and codec steps. Drain both
    // the real event loop and the widget test's fake microtask queue, rather
    // than capturing a blank frame after only the first file operation.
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
    required Widget child,
    bool dark = false,
    bool highContrast = false,
    Key? boundary,
  }) async {
    await tester.pumpWidget(
      MiuixTheme(
        data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(highContrast: highContrast),
            child: RepaintBoundary(
              key: boundary,
              child: ThemeWallpaper(settings: settings, child: child),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<Uint8List> pixels(WidgetTester tester, GlobalKey key) async =>
      (await tester.runAsync(() async {
        final render =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await render.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return Uint8List.fromList(data!.buffer.asUint8List());
      }))!;

  testWidgets(
    'wallpaper is visible, uses theme-colored overlay, and high contrast strengthens it',
    (tester) async {
      final boundary = GlobalKey();
      settings.value = WallpaperState(
        imagePath: file.path,
        options: WallpaperOptions(
          asset: assetA,
          enabled: true,
          blur: 0,
          scrim: .5,
        ),
      );
      await mount(tester, child: const SizedBox.expand(), boundary: boundary);
      final light = await pixels(tester, boundary);
      final base = MiuixThemeData.light().colors.surface;
      final expected = Color.alphaBlend(
        base.withValues(alpha: .5),
        const Color(0xffe63246),
      );
      expect(light[0], closeTo((expected.r * 255).round(), 2));
      expect(light[1], closeTo((expected.g * 255).round(), 2));
      expect(light[2], closeTo((expected.b * 255).round(), 2));
      expect(
        tester.widget<ImageFiltered>(find.byType(ImageFiltered)).enabled,
        isFalse,
      );

      await mount(
        tester,
        child: const SizedBox.expand(),
        dark: true,
        highContrast: true,
        boundary: boundary,
      );
      final overlay = tester
          .widget<ColoredBox>(find.byKey(const ValueKey('wallpaper-scrim')))
          .color;
      expect(overlay.a, closeTo(.9, .005));
      expect(overlay.r, MiuixThemeData.dark().colors.surface.r);
      final dark = await pixels(tester, boundary);
      expect(dark[0], lessThan(light[0]));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('small headers retain wallpaper and contrast policy on toggles', (
    tester,
  ) async {
    for (final dark in [false, true]) {
      for (final highContrast in [false, true]) {
        settings.value = WallpaperState(
          imagePath: file.path,
          options: const WallpaperOptions(enabled: true, blur: 0),
        );
        const header = WallpaperSmallTopAppBar(title: 'Header');
        await mount(
          tester,
          dark: dark,
          highContrast: highContrast,
          child: MiuixScaffold(
            containerColor: Colors.transparent,
            topBar: header,
            content: (_) => const SizedBox.expand(),
          ),
        );
        final element = tester.element(find.byType(MiuixSmallTopAppBar));
        final surface = (dark ? MiuixThemeData.dark() : MiuixThemeData.light())
            .colors
            .surface;
        expect(
          tester
              .widget<MiuixSmallTopAppBar>(find.byType(MiuixSmallTopAppBar))
              .color,
          highContrast ? surface : Colors.transparent,
        );
        expect(
          tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
          !highContrast,
        );
        settings.value = const WallpaperState();
        await tester.pumpAndSettle();
        expect(tester.element(find.byType(MiuixSmallTopAppBar)), same(element));
        expect(
          tester
              .widget<MiuixSmallTopAppBar>(find.byType(MiuixSmallTopAppBar))
              .color,
          surface,
        );
        expect(
          tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
          isFalse,
        );
      }
    }
  });

  testWidgets(
    'contain adds a blurred fill and blur never wraps foreground controls',
    (tester) async {
      settings.value = WallpaperState(
        imagePath: file.path,
        options: WallpaperOptions(
          asset: assetA,
          enabled: true,
          fit: WallpaperFit.contain,
        ),
      );
      final content = GlobalKey<_ContentState>();
      await mount(tester, child: _Content(key: content));
      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(images.map((image) => image.fit), [BoxFit.cover, BoxFit.contain]);
      expect(images.first.image, images.last.image);
      expect(
        find.ancestor(
          of: find.byType(TextField),
          matching: find.byType(ImageFiltered),
        ),
        findsNothing,
      );
      expect(find.byType(BackdropFilter), findsNothing);
      final ignored = find.ancestor(
        of: find.byType(WallpaperImage),
        matching: find.byType(IgnorePointer),
      );
      expect(
        tester
            .widgetList<IgnorePointer>(ignored)
            .any((widget) => widget.ignoring),
        isTrue,
      );
      await tester.tap(find.text('tap content'));
      await tester.pump();
      expect(content.currentState!.taps, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    for (final fit in WallpaperFit.values) {
      testWidgets(
        'portrait wallpaper fills edges across rotation dark=$dark fit=$fit',
        (tester) async {
          final portrait = img.Image(width: 40, height: 80);
          img.fill(portrait, color: img.ColorRgb8(230, 50, 70));
          await tester.runAsync(
            () => file.writeAsBytes(img.encodePng(portrait)),
          );
          final boundary = GlobalKey();
          settings.value = WallpaperState(
            imagePath: file.path,
            options: WallpaperOptions(
              asset: assetA,
              enabled: true,
              fit: fit,
              blur: 0,
              scrim: .5,
            ),
          );
          addTearDown(() => tester.binding.setSurfaceSize(null));
          for (final size in [
            const Size(400, 800),
            const Size(960, 440),
            const Size(400, 800),
          ]) {
            await tester.binding.setSurfaceSize(size);
            await mount(
              tester,
              child: const SizedBox.expand(),
              dark: dark,
              boundary: boundary,
            );
            final rendered = await pixels(tester, boundary);
            final base = (dark ? MiuixThemeData.dark() : MiuixThemeData.light())
                .colors
                .surface;
            final expected = Color.alphaBlend(
              base.withValues(alpha: .5),
              const Color(0xffe63246),
            );
            for (final point in [
              Offset(1, size.height / 2),
              Offset(size.width - 2, size.height / 2),
              Offset(size.width / 2, 1),
              Offset(size.width / 2, size.height - 2),
              size.center(Offset.zero),
            ]) {
              final offset =
                  (point.dy.toInt() * size.width.toInt() + point.dx.toInt()) *
                  4;
              expect(rendered[offset], closeTo((expected.r * 255).round(), 2));
              expect(
                rendered[offset + 1],
                closeTo((expected.g * 255).round(), 2),
              );
              expect(
                rendered[offset + 2],
                closeTo((expected.b * 255).round(), 2),
              );
            }
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }

  testWidgets(
    'enable, adjust, disable and remove preserve input, scroll and child State',
    (tester) async {
      final content = GlobalKey<_ContentState>();
      await mount(tester, child: _Content(key: content));
      final original = content.currentState!;
      await tester.enterText(find.byType(TextField), 'retained query');
      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pumpAndSettle();
      final offset = original.scroll.offset;
      expect(offset, greaterThan(0));
      settings.value = WallpaperState(
        imagePath: file.path,
        options: WallpaperOptions(asset: assetA, enabled: true),
      );
      await settle(tester);
      await tester.runAsync(() => settings.adjust(blur: 20, scrim: .8));
      await settle(tester);
      await tester.runAsync(() => settings.adjust(enabled: false));
      await settle(tester);
      await tester.runAsync(settings.remove);
      await settle(tester);
      expect(content.currentState, same(original));
      expect(original.text.text, 'retained query');
      expect(original.scroll.offset, offset);
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'corrupt file renders solid, then the same image can be reimported',
    (tester) async {
      final original = await tester.runAsync(file.readAsBytes);
      await tester.runAsync(() => file.writeAsString('broken image'));
      final boundary = GlobalKey();
      final options = WallpaperOptions(
        asset: assetA,
        enabled: true,
        blur: 0,
        scrim: .5,
      );
      settings.value = WallpaperState(options: options, imagePath: file.path);
      await mount(tester, child: const SizedBox.expand(), boundary: boundary);
      expect(tester.takeException(), isNull);
      final fallback = await pixels(tester, boundary);
      await tester.runAsync(() => file.writeAsBytes(original!));
      settings.value = WallpaperState(
        options: options,
        imagePath: file.path,
        imageRevision: 1,
      );
      await settle(tester);
      final repaired = await pixels(tester, boundary);
      expect(repaired, isNot(orderedEquals(fallback)));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wallpaper scope does not leak into pushed routes or their surface colors',
    (tester) async {
      settings.value = WallpaperState(
        imagePath: file.path,
        options: WallpaperOptions(asset: assetA, enabled: true),
      );
      bool? routeHasWallpaper;
      await mount(
        tester,
        child: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) {
                    routeHasWallpaper = WallpaperScope.activeOf(context);
                    return MiuixScaffold(
                      content: (_) => const Text('detail content'),
                    );
                  },
                ),
              ),
              child: const Text('open detail'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open detail'));
      await tester.pumpAndSettle();
      expect(routeHasWallpaper, isFalse);
      expect(find.byType(ThemeWallpaper), findsNothing);
      expect(
        tester.widget<MiuixScaffold>(find.byType(MiuixScaffold)).containerColor,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
