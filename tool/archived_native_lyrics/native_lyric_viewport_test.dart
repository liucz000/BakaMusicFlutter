import 'dart:ui' as ui;

// Requires cargo build -p baka-ffi --features native-lyric-renderer.
import 'package:baka_music/lyric/native_lyric_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> decode(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 40)),
  );
  await tester.pump();
}

void main() {
  test('texture warmup survives RenderOpacity 8-bit quantization', () {
    expect(Color.getAlphaFromOpacity(.001), 0);
    expect(Color.getAlphaFromOpacity(nativeLyricWarmupOpacity), 1);
  });
  testWidgets(
    'one surface survives rows, roles, song and viewport size changes',
    (tester) async {
      Widget view(int index) => MaterialApp(
        home: Center(
          child: SizedBox(
            width: index.isEven ? 240 : 280,
            height: 160,
            child: NativeLyricViewport(
              child: Column(
                children: [
                  NativePlainLyric(
                    'Original $index',
                    style: const TextStyle(fontSize: 28, color: Colors.white),
                  ),
                  if (index.isEven)
                    const NativePlainLyric(
                      'translation',
                      style: TextStyle(fontSize: 20, color: Colors.white60),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(view(0));
      await decode(tester);
      final dynamic owner = tester.state(find.byType(NativeLyricViewport));
      final id = owner.debugSceneId;
      expect(id, isNotNull);
      expect(owner.debugLayerCount, 2);
      expect(find.byType(RawImage), findsOneWidget);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      for (var i = 1; i <= 20; i++) {
        await tester.pumpWidget(view(i));
        expect(owner.debugSceneId, id);
        expect(find.byType(RawImage), findsOneWidget);
        // Last complete image remains present while the next whole frame decodes.
        expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
        expect(owner.debugLayerCount, i.isEven ? 2 : 1);
      }
      await decode(tester);
      await decode(tester);
      final count = owner.debugSubmissionCount;
      for (var i = 0; i < 10; i++) {
        await tester.pump();
      }
      expect(
        owner.debugSubmissionCount,
        count,
        reason: 'idle frames are deduplicated',
      );
      await tester.pumpWidget(const SizedBox());
      await decode(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'viewport samples fractional transforms below repaint boundaries',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      Widget view(double y) => MaterialApp(
        home: Center(
          child: SizedBox(
            width: 240,
            height: 120,
            child: NativeLyricViewport(
              child: ClipRect(
                child: Transform.translate(
                  offset: Offset(0, y),
                  child: const RepaintBoundary(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: NativePlainLyric(
                        'Ag',
                        style: TextStyle(fontSize: 32, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<double> center() async {
        await decode(tester);
        await decode(tester);
        final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
        final bytes = await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        var mass = 0.0, moment = 0.0;
        for (var y = 0; y < image.height; y++) {
          for (var x = 0; x < image.width; x++) {
            final alpha = bytes!.getUint8((y * image.width + x) * 4 + 3);
            mass += alpha;
            moment += alpha * y;
          }
        }
        expect(mass, greaterThan(0));
        return moment / mass;
      }

      await tester.pumpWidget(view(10));
      final before = await center();
      await tester.pumpWidget(view(10.5));
      expect(await center() - before, closeTo(.5, .03));
      await tester.pumpWidget(const SizedBox());
      await decode(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('scroll clips cached rows and retains the same viewport', (
    tester,
  ) async {
    final scroll = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 240,
            height: 100,
            child: NativeLyricViewport(
              child: ListView.builder(
                controller: scroll,
                itemExtent: 50,
                itemCount: 80,
                itemBuilder: (_, i) => NativePlainLyric(
                  'Line $i',
                  style: const TextStyle(fontSize: 28, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await decode(tester);
    final dynamic owner = tester.state(find.byType(NativeLyricViewport));
    final id = owner.debugSceneId;
    expect(owner.debugLayerCount, inInclusiveRange(2, 3));
    scroll.jumpTo(1000.5);
    await tester.pump();
    await decode(tester);
    expect(owner.debugSceneId, id);
    expect(owner.debugLayerCount, inInclusiveRange(2, 4));
    expect(find.byType(RawImage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await decode(tester);
    scroll.dispose();
    expect(tester.takeException(), isNull);
  });
}
