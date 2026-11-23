import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/core/app_log.dart';
import 'package:baka_music/features/settings/log_page.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final dark in [false, true]) {
      for (final size in [const Size(390, 844), const Size(844, 390)]) {
        testWidgets(
          'logs paint wallpaper during push/pop $platform $dark $size',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final previous = WallpaperSettings.instance.value;
            WallpaperSettings.instance.value = WallpaperState(
              options: const WallpaperOptions(enabled: true, blur: 0),
              imagePath: File('assets/branding/logo.png').absolute.path,
            );
            addTearDown(() => WallpaperSettings.instance.value = previous);
            // Keep the initial read pending, then finish it during the push.
            final read = Completer<Map<String, dynamic>>();
            final log = AppLog(command: (_) => read.future);
            final navigator = GlobalKey<NavigatorState>();
            const capture = ValueKey('log-wallpaper-frame');
            const window = ValueKey('log-window-frame');
            await tester.pumpWidget(
              RepaintBoundary(
                key: window,
                child: MiuixTheme(
                  data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
                  child: MaterialApp(
                    navigatorKey: navigator,
                    theme: ThemeData(
                      platform: platform,
                      pageTransitionsTheme: appPageTransitionsTheme,
                    ),
                    // Reproduce the active scope inherited from the workspace.
                    builder: (_, child) =>
                        WallpaperScope(active: true, child: child!),
                    home: const ColoredBox(color: Color(0xffff00ff)),
                  ),
                ),
              ),
            );
            navigator.currentState!.push(
              AdaptivePageRoute<void>(
                builder: (_) => RepaintBoundary(
                  key: capture,
                  child: LogPage(service: log),
                ),
              ),
            );
            await tester.pump();

            Future<void> checkBackground(String phase) async {
              // Inspect the route's own pixels, independently of the retained
              // outgoing page and the route animation's intentional opacity.
              final boundary = tester.renderObject<RenderRepaintBoundary>(
                find.byKey(phase == 'push frame zero' ? window : capture),
              );
              await tester.runAsync(() async {
                final image = await boundary.toImage();
                try {
                  final bytes = (await image.toByteData(
                    format: ui.ImageByteFormat.rawRgba,
                  ))!;
                  for (final x in [2, image.width ~/ 2, image.width - 3]) {
                    final offset = ((image.height - 3) * image.width + x) * 4;
                    expect(
                      bytes.getUint8(offset + 3),
                      255,
                      reason: '$phase: logs must cover outgoing content',
                    );
                    if (phase == 'push frame zero') {
                      expect(
                        List.generate(3, (i) => bytes.getUint8(offset + i)),
                        [255, 0, 255],
                        reason: 'frame zero retains the outgoing page',
                      );
                    }
                  }
                } finally {
                  image.dispose();
                }
              });
            }

            // Frame zero intentionally paints only the outgoing route.
            expect(find.byType(LogPage, skipOffstage: false), findsOneWidget);
            await checkBackground('push frame zero');
            for (var frame = 0; frame < 8; frame++) {
              if (frame == 2) {
                read.complete({
                  'persistent': true,
                  'total': 0,
                  'matched': 0,
                  'entries': <Map<String, dynamic>>[],
                });
              }
              await tester.pump(const Duration(milliseconds: 32));
              await checkBackground('push frame $frame');
            }
            await tester.pumpAndSettle();
            await checkBackground('settled');
            navigator.currentState!.pop();
            await tester.pump();
            await checkBackground('pop frame zero');
            for (var frame = 0; frame < 4; frame++) {
              await tester.pump(const Duration(milliseconds: 32));
              await checkBackground('pop frame $frame');
            }
            await tester.pumpAndSettle();
            expect(find.byType(LogPage), findsNothing);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            await log.dispose();
          },
        );
      }
    }
  }
}
