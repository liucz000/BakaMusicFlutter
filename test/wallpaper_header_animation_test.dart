import 'dart:ui' as ui;

import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
import 'package:baka_music/ui/wallpaper/header_backdrop.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'reused blur keeps sampling live content and refreshed settings',
    (tester) async {
      const capture = ValueKey('live-header');
      final stripeLeft = ValueNotifier<double>(22);
      addTearDown(stripeLeft.dispose);
      Future<void> mount({Color tint = Colors.transparent}) async {
        await tester.pumpWidget(
          MiuixTheme(
            data: MiuixThemeData.light(),
            child: MaterialApp(
              home: RepaintBoundary(
                key: capture,
                child: WallpaperScope(
                  active: true,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ValueListenableBuilder<double>(
                          valueListenable: stripeLeft,
                          builder: (_, left, _) => Stack(
                            fit: StackFit.expand,
                            children: [
                              const ColoredBox(color: Colors.white),
                              Positioned(
                                left: left,
                                top: 0,
                                bottom: 0,
                                width: 20,
                                child: const ColoredBox(color: Colors.black),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.topLeft,
                        child: WorkspaceTopAppBar(
                          title: 'Music',
                          blurred: true,
                          color: tint,
                          blurTintAlpha: tint.a,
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

      Future<int> redAtTitle() async => (await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          return bytes.getUint8((30 * image.width + 20) * 4);
        } finally {
          image.dispose();
        }
      }))!;

      await mount();
      final headerState = tester.state(find.byType(WorkspaceTopAppBar));
      final backdrop = tester.widget<HeaderBackdrop>(
        find.byType(HeaderBackdrop),
      );
      final original = await redAtTitle();
      expect(original, allOf(greaterThan(100), lessThan(220)));
      stripeLeft.value = 100;
      await tester.pump();
      expect(
        tester.widget<HeaderBackdrop>(find.byType(HeaderBackdrop)),
        same(backdrop),
      );
      expect(await redAtTitle(), greaterThan(250));
      stripeLeft.value = 22;
      await tester.pump();
      expect(await redAtTitle(), closeTo(original, 1));

      await mount(tint: const Color(0x80000000));
      expect(tester.state(find.byType(WorkspaceTopAppBar)), same(headerState));
      expect(await redAtTitle(), closeTo(original / 2, 2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('scroll and title handoff reuse shaped foreground widgets', (
    tester,
  ) async {
    final behavior = MiuixExitUntilCollapsedScrollBehavior();
    addTearDown(behavior.state.dispose);
    await tester.pumpWidget(
      MiuixTheme(
        data: MiuixThemeData.light(),
        child: MaterialApp(
          home: WallpaperScope(
            active: true,
            child: Align(
              alignment: Alignment.topCenter,
              child: WorkspaceTopAppBar(
                title: 'Music',
                subtitle: 'Library',
                blurred: true,
                scrollBehavior: behavior,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    var titleRebuilds = 0;
    var backdropRebuilds = 0;
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previous?.call(element, builtOnce);
      if (element.widget is Text) titleRebuilds++;
      if (element.widget is HeaderBackdrop) backdropRebuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    // All four title rows are mounted once the small title starts appearing.
    behavior.state.heightOffset = behavior.state.heightOffsetLimit;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    titleRebuilds = 0;
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final handoffRebuilds = titleRebuilds;
    titleRebuilds = 0;
    for (var frame = 1; frame <= 12; frame++) {
      behavior.state.heightOffset =
          behavior.state.heightOffsetLimit * (1 - frame / 24);
      await tester.pump(const Duration(milliseconds: 16));
    }
    // Counts isolate UI work; backdrop rasterization still follows live content.
    expect(
      [handoffRebuilds, titleRebuilds],
      [0, 0],
      reason: 'title rebuilds during 12 handoff / 12 scrolling frames',
    );
    // Below the handoff threshold the explicit bottom gap stays constant.
    behavior.state.heightOffset = behavior.state.heightOffsetLimit * .1;
    await tester.pumpAndSettle();
    backdropRebuilds = 0;
    for (var frame = 1; frame <= 12; frame++) {
      behavior.state.heightOffset =
          behavior.state.heightOffsetLimit * (.1 + frame / 120);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      backdropRebuilds,
      0,
      reason: 'unchanged blur inputs across 12 frames',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom content retains full blur to its last row', (
    tester,
  ) async {
    const capture = ValueKey('bottom-content-backdrop');
    final samples = <int>[];
    for (final wallpaper in [false, true]) {
      await tester.pumpWidget(
        MiuixTheme(
          data: MiuixThemeData.light(),
          child: MaterialApp(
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
                    const Align(
                      alignment: Alignment.topLeft,
                      child: WorkspaceTopAppBar(
                        title: 'Music',
                        color: Colors.transparent,
                        blurred: true,
                        blurTintAlpha: 0,
                        bottomContent: SizedBox(height: 32),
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
      final bottom = tester.getBottomLeft(find.byType(WorkspaceTopAppBar)).dy;
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(capture),
      );
      samples.add(
        (await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            return bytes.getUint8(
              ((bottom.floor() - 2) * image.width + 20) * 4,
            );
          } finally {
            image.dispose();
          }
        }))!,
      );
    }
    expect(
      samples.first,
      lessThan(220),
      reason: 'reference must have real blur',
    );
    expect(samples.last, closeTo(samples.first, 3));
  });
}
