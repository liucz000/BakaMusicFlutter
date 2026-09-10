import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [false, true]) {
    for (final kind in ['single', 'first', 'middle', 'last', 'ink', 'card']) {
      testWidgets('$kind feedback stays inside squircle (dark=$dark)', (
        tester,
      ) async {
        final boundaryKey = GlobalKey();
        var taps = 0;
        final index = kind == 'last'
            ? 2
            : kind == 'middle'
            ? 1
            : 0;
        final multiple = ['first', 'middle', 'last'].contains(kind);
        final height = multiple ? 180.0 : 60.0;
        Widget row(int i) => SizedBox(
          height: 60,
          child: MiuixBasicComponent(title: 'row $i', onClick: () => taps++),
        );
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MiuixTheme(
              data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
              child: child!,
            ),
            theme: ThemeData(
              brightness: dark ? Brightness.dark : Brightness.light,
            ),
            home: Scaffold(
              body: Center(
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: ColoredBox(
                    color: Colors.pink,
                    child: SizedBox(
                      width: 240,
                      height: height,
                      child: BakaCard(
                        cornerRadius: 24,
                        colors: MiuixCardColors(
                          color: dark ? Colors.black : Colors.white,
                          contentColor: dark ? Colors.white : Colors.black,
                        ),
                        onPressed: kind == 'card' ? () => taps++ : null,
                        child: kind == 'ink'
                            ? InkWell(
                                onTap: () => taps++,
                                child: const SizedBox.expand(),
                              )
                            : kind == 'card'
                            ? const SizedBox.expand()
                            : Column(
                                children: [
                                  for (var i = 0; i < (multiple ? 3 : 1); i++)
                                    row(i),
                                ],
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
        Future<Uint8List> pixels() async {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          return (await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 1);
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            image.dispose();
            return Uint8List.fromList(data!.buffer.asUint8List());
          }))!;
        }

        final before = await pixels();
        final origin = tester.getTopLeft(find.byKey(boundaryKey));
        final gesture = await tester.startGesture(
          origin + Offset(120, index * 60 + 30),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 150));
        final during = await pixels();
        // All four exterior corners must remain the page color while held down.
        for (final x in [0, 1, 238, 239]) {
          for (final y in [0, 1, height.toInt() - 2, height.toInt() - 1]) {
            final offset = (y * 240 + x) * 4;
            expect(
              during.sublist(offset, offset + 4),
              before.sublist(offset, offset + 4),
            );
          }
        }
        expect(
          during,
          isNot(orderedEquals(before)),
          reason: 'Press feedback must remain visible',
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(taps, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
