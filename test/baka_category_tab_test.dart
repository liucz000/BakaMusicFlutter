import 'dart:ui' as ui;

import 'package:baka_music/features/home/discovery_widgets.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/widgets/baka_category_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const boundary = ValueKey('selector-pixels');
  const background = Color(0xff417857);

  Future<void> mount(
    WidgetTester tester,
    Widget child, {
    bool dark = false,
    bool wallpaper = true,
    double scale = 1,
  }) => tester.pumpWidget(
    MiuixTheme(
      data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
      child: MaterialApp(
        theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: WallpaperScope(
            active: wallpaper,
            child: Scaffold(
              body: Center(
                child: RepaintBoundary(
                  key: boundary,
                  child: ColoredBox(color: background, child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  for (final dark in [false, true]) {
    for (final wallpaper in [false, true]) {
      testWidgets(
        'category paints no solid fill dark=$dark wallpaper=$wallpaper',
        (tester) async {
          await mount(
            tester,
            BakaCategoryTab(
              label: const Text('Pop'),
              selected: true,
              onSelected: (_) {},
            ),
            dark: dark,
            wallpaper: wallpaper,
          );
          final render = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(boundary),
          );
          await tester.runAsync(() async {
            final image = await render.toImage();
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            // Sample away from the label and underline. An opaque Material
            // backing can hide wallpaper even with a transparent fill.
            final offset = (image.width * (image.height ~/ 2) + 5) * 4;
            expect(bytes.getUint8(offset), 0x41);
            expect(bytes.getUint8(offset + 1), 0x78);
            expect(bytes.getUint8(offset + 2), 0x57);
            image.dispose();
          });
          expect(
            tester.getSize(find.byType(TextButton)).height,
            greaterThanOrEqualTo(48),
          );
        },
      );
    }
  }

  testWidgets('category exposes selection and disabled activation', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var calls = 0;
    await mount(
      tester,
      BakaCategoryTab(
        label: const Text('Pop'),
        selected: true,
        onSelected: (_) => calls++,
      ),
    );
    expect(
      tester.getSemantics(find.byType(TextButton)),
      matchesSemantics(
        isButton: true,
        isSelected: true,
        hasSelectedState: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
        label: 'Pop',
        textDirection: TextDirection.ltr,
      ),
    );
    await tester.tap(find.text('Pop'));
    expect(calls, 1);
    await mount(
      tester,
      const BakaCategoryTab(
        label: Text('Pop'),
        selected: true,
        onSelected: null,
      ),
    );
    await tester.tap(find.text('Pop'));
    expect(calls, 1);
    semantics.dispose();
  });

  for (final dark in [false, true]) {
    for (final selected in [false, true]) {
      testWidgets('filter preserves backdrop dark=$dark selected=$selected', (
        tester,
      ) async {
        await mount(
          tester,
          BakaFilterChip(
            label: const Text('Pop'),
            selected: selected,
            onSelected: (_) {},
          ),
          dark: dark,
        );
        final colors = MiuixTheme.of(tester.element(find.byType(ChoiceChip)))
            .colors;
        final expected = selected
            ? Color.alphaBlend(
                colors.primary.withValues(alpha: .12),
                background,
              )
            : background;
        final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundary),
        );
        await tester.runAsync(() async {
          final image = await render.toImage();
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          final offset = (image.width * (image.height ~/ 2) + 5) * 4;
          expect(bytes.getUint8(offset), closeTo(expected.r * 255, 1));
          expect(bytes.getUint8(offset + 1), closeTo(expected.g * 255, 1));
          expect(bytes.getUint8(offset + 2), closeTo(expected.b * 255, 1));
          image.dispose();
        });
      });
    }
  }

  testWidgets(
    'discovery categories scroll at large text and retain typed IDs',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final session = RecommendationSession(
        all: const [],
        pinned: [
          {'id': 42, 'title': 'Numeric'},
          {'id': '42', 'title': 'String'},
        ],
        groups: const [],
        selected: {'id': 42, 'title': 'Numeric'},
      );
      Object? selected;
      var choices = 0;
      await mount(
        tester,
        SizedBox(
          width: 280,
          child: DiscoveryTags(
            session: session,
            onSelected: (tag) => selected = tag['id'],
            onChoose: () => choices++,
          ),
        ),
        scale: 2,
      );
      await tester.tap(find.byIcon(Icons.tune_rounded));
      expect(choices, 1);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(-500, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('String'));
      expect(selected, '42');
      expect(tester.takeException(), isNull);
    },
  );
}
