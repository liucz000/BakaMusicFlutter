import 'dart:ui' as ui;

import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [false, true]) {
    for (final hasSubtitle in [false, true]) {
      testWidgets(
        'wallpaper blur covers title rows dark=$dark subtitle=$hasSubtitle',
        (tester) async {
          addTearDown(tester.view.reset);
          const capture = ValueKey('two-row-header');
          final behavior = MiuixExitUntilCollapsedScrollBehavior();
          addTearDown(behavior.state.dispose);

          Future<void> mount(bool wallpaper, double scale) async {
            await tester.pumpWidget(
              MiuixTheme(
                data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
                child: MaterialApp(
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(scale),
                      padding: const EdgeInsets.only(top: 24),
                    ),
                    child: child!,
                  ),
                  home: RepaintBoundary(
                    key: capture,
                    child: WallpaperScope(
                      active: wallpaper,
                      child: Stack(
                        children: [
                          const Positioned.fill(
                            child: ColoredBox(color: Colors.white),
                          ),
                          const Positioned(
                            left: 22,
                            top: 0,
                            bottom: 0,
                            width: 20,
                            child: ColoredBox(color: Colors.black),
                          ),
                          Align(
                            alignment: Alignment.topLeft,
                            child: WorkspaceTopAppBar(
                              title: 'Music',
                              subtitle: hasSubtitle ? 'Library subtitle' : '',
                              color: Colors.transparent,
                              // Preserve real text layout while exposing the
                              // backdrop pixels beneath every animation frame.
                              titleColor: Colors.transparent,
                              largeTitleColor: Colors.transparent,
                              subtitleColor: Colors.transparent,
                              blurTintAlpha: 0,
                              blurred: true,
                              scrollBehavior: behavior,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
          }

          Future<List<int>> titleBackdrop() async {
            final headerRect = tester.getRect(find.byType(WorkspaceTopAppBar));
            final rows = [
              for (final title in [
                'Music',
                if (hasSubtitle) 'Library subtitle',
              ])
                tester
                    .getRect(
                      find
                          .descendant(
                            of: find.byType(WorkspaceTopAppBar),
                            matching: find.text(title),
                          )
                          .last,
                    )
                    .intersect(headerRect),
            ];
            final origin = tester.getTopLeft(find.byKey(capture));
            final density = tester.view.devicePixelRatio;
            final image = await tester.runAsync(() async {
              final boundary = tester.renderObject<RenderRepaintBoundary>(
                find.byKey(capture),
              );
              return boundary.toImage(pixelRatio: density);
            });
            final bytes = await tester.runAsync(
              () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
            );
            try {
              // Probe inside each real laid-out title rectangle.
              final x = (20 * density).floor();
              return [
                for (final rect in rows)
                  for (
                    var y = ((rect.top - origin.dy + 1) * density).ceil();
                    y < ((rect.bottom - origin.dy - 1) * density).floor();
                    y++
                  )
                    bytes!.getUint8((y * image!.width + x) * 4),
              ];
            } finally {
              image!.dispose();
            }
          }

          for (final density in [1.0, 1.25, 2.75]) {
            tester.view.devicePixelRatio = density;
            tester.view.physicalSize = Size(400 * density, 600 * density);
            for (final scale in [1.0, 1.8]) {
              int? fullBlur;
              for (final fraction in [0.0, .5, 1.0]) {
                await mount(false, scale);
                behavior.state.heightOffset =
                    behavior.state.heightOffsetLimit * fraction;
                await tester.pumpAndSettle();
                final expected = await titleBackdrop();
                fullBlur ??= expected.first;
                await mount(true, scale);
                final actual = await titleBackdrop();
                expect(actual.length, expected.length);
                expect(actual, isNotEmpty);
                for (var row = 0; row < actual.length; row++) {
                  expect(
                    actual[row],
                    closeTo(expected[row], 3),
                    reason:
                        'title rows must retain full blur: DPR=$density '
                        'scale=$scale collapse=$fraction row=$row',
                  );
                }
              }
              for (final collapse in [true, false]) {
                behavior.state.heightOffset = collapse
                    ? 0
                    : behavior.state.heightOffsetLimit;
                await tester.pumpAndSettle();
                behavior.state.heightOffset = collapse
                    ? behavior.state.heightOffsetLimit
                    : 0;
                await tester.pump();
                var elapsed = 0;
                for (final delta in [16, 24, 40, 40, 80, 100]) {
                  elapsed += delta;
                  await tester.pump(Duration(milliseconds: delta));
                  final actual = await titleBackdrop();
                  expect(actual, isNotEmpty);
                  for (final value in actual) {
                    expect(
                      value,
                      closeTo(fullBlur!, 3),
                      reason:
                          'rising title must retain full blur: DPR=$density '
                          'scale=$scale collapse=$collapse elapsed=$elapsed',
                    );
                  }
                }
              }
            }
          }
        },
      );
    }
  }
}
