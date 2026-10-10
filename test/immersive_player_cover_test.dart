import 'dart:ui' as ui;

import 'package:baka_music/player/immersive_player_cover.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final height in [180.0, 600.0]) {
    testWidgets('artwork fades before its actual lower edge at $height', (
      tester,
    ) async {
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: boundaryKey,
                child: SizedBox(
                  width: 300,
                  height: height,
                  child: const ColoredBox(
                    color: Colors.black,
                    child: ImmersivePlayerCover(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final boundary =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = (await tester.runAsync(() => boundary.toImage()))!;
      final pixels = await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      final edge = height < 300 ? height.toInt() : 300;
      int brightness(int row) => pixels!.getUint8((row * image.width + 10) * 4);
      expect(
        brightness((edge * .65).floor()),
        greaterThan(brightness(edge - 12)),
      );
      expect(brightness(edge - 1), lessThanOrEqualTo(3));
      if (height > 300) expect(brightness(edge), 0);
      image.dispose();
    });
  }
}
