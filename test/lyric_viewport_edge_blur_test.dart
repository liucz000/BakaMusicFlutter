import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:baka_music/lyric/lyric_viewport_edge_blur.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'edge profile is symmetric continuous and restricted to short bands',
    () {
      for (final height in [100.0, 400.0, 800.0]) {
        final band = NativeLyricMath.edgeBlur(0, height, 1);
        expect(band, lessThanOrEqualTo(48));
        expect(NativeLyricMath.edgeBlur(height / 2, height, 0), 0);
        var previous = 1.4;
        for (var index = 0; index <= 100; index++) {
          final position = band * index / 100;
          final blur = NativeLyricMath.edgeBlur(position, height, 0);
          expect(blur, lessThanOrEqualTo(previous + 1e-9));
          expect((blur - previous).abs(), lessThan(.025));
          expect(
            blur,
            closeTo(
              NativeLyricMath.edgeBlur(height - position, height, 0),
              1e-9,
            ),
          );
          previous = blur;
        }
      }
    },
  );

  testWidgets('native Gaussian pixels keep the viewport middle sharp', (
    tester,
  ) async {
    final captureKey = GlobalKey();
    final topKey = GlobalKey();
    final middleKey = GlobalKey();
    final bottomKey = GlobalKey();
    Widget stripe(GlobalKey key) => LyricEdgeBlurLine(
      key: key,
      child: const ColoredBox(
        color: Colors.white,
        child: Center(
          child: SizedBox(
            width: 2,
            height: 16,
            child: ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: captureKey,
            child: SizedBox(
              width: 160,
              height: 400,
              child: LyricViewportEdgeBlur(
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: 16,
                      child: stripe(topKey),
                    ),
                    Positioned(
                      top: 200,
                      left: 0,
                      right: 0,
                      height: 16,
                      child: stripe(middleKey),
                    ),
                    Positioned(
                      top: 384,
                      left: 0,
                      right: 0,
                      height: 16,
                      child: stripe(bottomKey),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final top =
        topKey.currentContext!.findRenderObject()! as RenderLyricEdgeBlurLine;
    final middle =
        middleKey.currentContext!.findRenderObject()!
            as RenderLyricEdgeBlurLine;
    expect(top.blur, greaterThan(0));
    expect(top.debugLayer, isA<ImageFilterLayer>());
    expect(
      (top.debugLayer! as ImageFilterLayer).imageFilter.toString(),
      contains('blur'),
    );
    expect(middle.blur, 0);
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    late ByteData pixels;
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      image.dispose();
    });
    int red(int y) => pixels.getUint8((y * 160 + 80) * 4);
    expect(red(208), 0);
    expect(red(8), greaterThan(0));
    expect(red(392), closeTo(red(8), 1));
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'first lyric stays sharp until real scroll reaches an edge: $brightness',
      (tester) async {
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        final lineKey = GlobalKey();
        var taps = 0;
        final line = LyricEdgeBlurLine(
          key: lineKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox(height: 16, child: Text('first lyric')),
          ),
        );
        Future<void> show({
          bool enabled = true,
          bool highContrast = false,
          Size size = const Size(200, 400),
        }) => tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: MediaQuery(
              data: MediaQueryData(
                devicePixelRatio: 3,
                highContrast: highContrast,
              ),
              child: Center(
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: LyricViewportEdgeBlur(
                    enabled: enabled,
                    child: ListView(
                      controller: scroll,
                      addRepaintBoundaries: false,
                      padding: const EdgeInsets.only(top: 200, bottom: 400),
                      children: [
                        line,
                        for (var index = 0; index < 20; index++)
                          const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await show();
        final original = lineKey.currentContext;
        RenderLyricEdgeBlurLine render() =>
            lineKey.currentContext!.findRenderObject()!
                as RenderLyricEdgeBlurLine;
        expect(render().blur, 0);
        scroll.jumpTo(192);
        await tester.pump();
        expect(
          render().blur,
          closeTo(NativeLyricMath.edgeBlur(16, 400, 0), 1e-9),
        );
        expect(render().blur, greaterThan(0));
        scroll.jumpTo(160);
        await tester.pump();
        expect(render().blur, 0);
        scroll.jumpTo(200);
        await tester.pump();
        expect(render().blur, greaterThan(0));
        await show(highContrast: true);
        expect(render().blur, 0);
        await show(size: const Size(200, 600));
        expect(
          render().blur,
          closeTo(NativeLyricMath.edgeBlur(8, 600, 0), 1e-9),
        );
        await show(enabled: false, size: const Size(400, 200));
        expect(lineKey.currentContext, same(original));
        expect(render().blur, 0);
        await tester.tap(find.text('first lyric'));
        expect(taps, 1);
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'paint transforms update natural edge strength without a polling ticker',
    (tester) async {
      final position = ValueNotifier(0.0);
      addTearDown(position.dispose);
      final lineKey = GlobalKey();
      final line = LyricEdgeBlurLine(
        key: lineKey,
        child: const SizedBox(height: 16, width: 120),
      );
      Future<void> show(bool active) => tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 200,
              height: 400,
              child: LyricViewportEdgeBlur(
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      child: AnimatedBuilder(
                        animation: position,
                        child: active
                            ? LyricEdgeBlurLine(
                                key: lineKey,
                                active: true,
                                child: const SizedBox(height: 16, width: 120),
                              )
                            : line,
                        builder: (context, child) => Transform.translate(
                          offset: Offset(0, position.value),
                          child: child,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await show(false);
      RenderLyricEdgeBlurLine render() =>
          lineKey.currentContext!.findRenderObject()!
              as RenderLyricEdgeBlurLine;
      var previous = render().blur;
      for (var step = 1; step <= 32; step++) {
        position.value = step.toDouble();
        await tester.pump();
        expect(render().blur, lessThanOrEqualTo(previous));
        expect(
          render().blur,
          closeTo(NativeLyricMath.edgeBlur(step + 8, 400, 0), 1e-9),
        );
        previous = render().blur;
      }
      expect(render().blur, 0);
      position.value = 0;
      await show(true);
      expect(render().blur, 0);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );
}
