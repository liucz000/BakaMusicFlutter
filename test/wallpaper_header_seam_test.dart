import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:baka_music/ui/shell/workspace_page_scaffold.dart';
import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/header_backdrop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('header blur has a constant two-layer rendering budget', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    for (final density in [1.0, 1.25, 2.75, 4.0]) {
      tester.view.devicePixelRatio = density;
      for (final height in [24.0, 100.0, 240.0]) {
        for (final sigma in [10.8, 67.5]) {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: Center(
                child: SizedBox(
                  width: 200,
                  height: height,
                  child: BackdropGroup(child: HeaderBackdrop(sigma: sigma)),
                ),
              ),
            ),
          );
          final filters = tester.layers
              .whereType<BackdropFilterLayer>()
              .toList();
          expect(
            filters,
            hasLength(2),
            reason: 'DPR=$density height=$height sigma=$sigma',
          );
          expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
          expect(tester.layers.whereType<OpacityLayer>(), isEmpty);
          for (final filter in filters) {
            expect(
              filter.backdropKey,
              isNull,
              reason: 'each stage must own its layer inside a backdrop group',
            );
          }
          final horizontalSigma = sigma / math.sqrt2;
          expect(
            filters.first.filter.toString(),
            contains('($horizontalSigma, 0.0,'),
          );
          expect(
            filters.last.filter.toString(),
            contains('($horizontalSigma, $sigma,'),
          );
        }
      }
    }
    await tester.pumpWidget(const HeaderBackdrop(sigma: 0));
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    await tester.pumpWidget(const HeaderBackdrop(sigma: 10.8, feather: false));
    expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(1));
  });
  for (final density in [1.0, 1.25, 2.75, 3.0]) {
    testWidgets(
      'patterned backdrop has no coarse horizontal blur steps DPR=$density',
      (tester) async {
        tester.view.devicePixelRatio = density;
        addTearDown(tester.view.reset);
        const capture = ValueKey('smooth-backdrop');
        await tester.pumpWidget(
          const Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: capture,
                child: SizedBox(
                  width: 200,
                  height: 200,
                  child: Stack(
                    children: [
                      Positioned.fill(child: ColoredBox(color: Colors.white)),
                      Positioned(
                        left: 100,
                        top: 0,
                        bottom: 0,
                        width: 20,
                        child: ColoredBox(color: Colors.black),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: 100,
                        child: HeaderBackdrop(sigma: 10.8),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: density);
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          var largestStep = 0;
          for (
            var y = (68 * density).ceil();
            y < (100 * density).floor();
            y++
          ) {
            for (var x = (85 * density).ceil(); x < (125 * density); x++) {
              final previous = bytes.getUint8(((y - 1) * image.width + x) * 4);
              final current = bytes.getUint8((y * image.width + x) * 4);
              final step = (current - previous).abs();
              if (step > largestStep) largestStep = step;
            }
          }
          image.dispose();
          expect(
            largestStep,
            lessThanOrEqualTo(18),
            reason: 'adjacent rows must not jump between coarse blur bands',
          );
        });
      },
    );
  }
  testWidgets(
    'backdrop stays blurred while its edge and foreground stay clear',
    (tester) async {
      const capture = ValueKey('backdrop-capture');
      for (final sigma in [0.0, 10.8]) {
        await tester.pumpWidget(
          const Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(),
          ),
        );
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: capture,
                child: SizedBox(
                  width: 200,
                  height: 200,
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: ColoredBox(color: Colors.white),
                      ),
                      const Positioned(
                        left: 100,
                        top: 0,
                        bottom: 0,
                        width: 20,
                        child: ColoredBox(color: Colors.black),
                      ),
                      const Positioned(
                        left: 0,
                        top: 50,
                        width: 80,
                        height: 20,
                        child: ColoredBox(color: Colors.black),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: 100,
                        child: HeaderBackdrop(sigma: sigma),
                      ),
                      const Positioned(
                        left: 5,
                        top: 85,
                        width: 10,
                        height: 10,
                        child: ColoredBox(color: Colors.red),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        await tester.runAsync(() async {
          final image = await render.toImage();
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int channel(int x, int y, int c) =>
              bytes.getUint8((y * image.width + x) * 4 + c);
          if (sigma > 0) {
            expect(
              channel(98, 30, 0),
              lessThan(220),
              reason: 'upper backdrop must still blur',
            );
            expect(channel(98, 30, 0), greaterThan(100));
            expect(
              channel(50, 48, 0),
              allOf(greaterThan(100), lessThan(220)),
              reason: 'the vertical axis must also retain real blur',
            );
          } else {
            expect(channel(98, 30, 0), 255);
            expect(channel(50, 48, 0), 255);
          }
          expect(
            255 - channel(98, 99, 0),
            closeTo((255 - channel(98, 30, 0)) / 16, 2),
            reason: 'last pixel center is half a pixel from the 8dp fade end',
          );
          expect(channel(98, 105, 0), 255);
          expect(channel(10, 90, 0), 244);
          expect(
            channel(10, 90, 1),
            67,
            reason: 'foreground must not be faded',
          );
          image.dispose();
        });
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets('adjacent dark content cannot leave a feather-edge band', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    const capture = ValueKey('adjacent-content');
    for (final density in [1.0, 1.25, 2.75, 3.0]) {
      tester.view.devicePixelRatio = density;
      for (final tint in [Colors.transparent, const Color(0x40808080)]) {
        for (final (height, sigma) in [
          (24.0, 10.8),
          (24.0, 67.5),
          (100.0, 10.8),
          (100.0, 67.5),
        ]) {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: Center(
                child: RepaintBoundary(
                  key: capture,
                  child: SizedBox(
                    width: 200,
                    height: 200,
                    child: Stack(
                      children: [
                        const Positioned.fill(
                          child: ColoredBox(color: Colors.white),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          top: height,
                          bottom: 0,
                          child: const ColoredBox(color: Colors.black),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: height,
                          child: HeaderBackdrop(sigma: sigma, tint: tint),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          final render = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(capture),
          );
          await tester.runAsync(() async {
            final image = await render.toImage(pixelRatio: density);
            try {
              final bytes = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              final expected = Color.alphaBlend(tint, Colors.white).r * 255;
              // Stay inside the clip; a fractional edge pixel legitimately
              // includes black content outside the header.
              for (var y = 0; y < (height * density).floor(); y++) {
                expect(
                  bytes.getUint8((y * image.width + image.width ~/ 2) * 4),
                  closeTo(expected, 2),
                  reason: 'DPR=$density y=$y tint=$tint h=$height sigma=$sigma',
                );
              }
            } finally {
              image.dispose();
            }
          });
        }
      }
    }
  });
  for (final dark in [false, true]) {
    for (final small in [false, true]) {
      for (final alpha in [1.0, .5]) {
        testWidgets('header boundary dark=$dark small=$small opacity=$alpha', (
          tester,
        ) async {
          tester.view.physicalSize = const Size(480, 900);
          tester.view.devicePixelRatio = 1.25;
          addTearDown(tester.view.reset);
          const background = Color(0xffdca573);
          const capture = ValueKey('capture');
          final behavior = MiuixExitUntilCollapsedScrollBehavior();
          addTearDown(behavior.state.dispose);
          await tester.pumpWidget(
            MiuixTheme(
              data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
              child: MaterialApp(
                home: RepaintBoundary(
                  key: capture,
                  child: ColoredBox(
                    color: background,
                    child: WallpaperScope(
                      active: true,
                      child: Opacity(
                        opacity: alpha,
                        child: WorkspacePageScaffold(
                          title: 'Music',
                          subtitle: 'Library',
                          compactHeader: small,
                          scrollBehavior: behavior,
                          content: (padding) => Padding(
                            padding: padding,
                            child: Column(
                              children: [
                                const SizedBox(height: 4),
                                Container(height: 20, color: Colors.black),
                                const Expanded(child: SizedBox()),
                              ],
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
          await tester.pumpAndSettle();
          for (final fraction in small ? [0.0] : [0.0, .5, 1.0]) {
            behavior.state.heightOffset =
                behavior.state.heightOffsetLimit * fraction;
            await tester.pumpAndSettle();
            final header = find.byType(
              small ? WallpaperSmallTopAppBar : WorkspaceTopAppBar,
            );
            final bottom = tester.getBottomLeft(header).dy;
            final render = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(capture),
            );
            await tester.runAsync(() async {
              final image = await render.toImage(pixelRatio: 1.25);
              final bytes = (await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              ))!;
              for (
                var y = (bottom * 1.25).floor() - 20;
                y < (bottom * 1.25).ceil() + 2;
                y++
              ) {
                for (final x in [2, image.width - 3]) {
                  final offset = (y * image.width + x) * 4;
                  for (final (channel, value) in [
                    (0, background.r),
                    (1, background.g),
                    (2, background.b),
                  ]) {
                    expect(
                      bytes.getUint8(offset + channel),
                      closeTo(value * 255, 2),
                      reason: 'edge x=$x y=$y bottom=$bottom',
                    );
                  }
                }
              }
              image.dispose();
            });
          }
        });
      }
    }
  }
}
