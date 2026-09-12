import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:baka_music/features/queue/queue_swipe_tile.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('handle reorders without triggering swipe removal', (
    tester,
  ) async {
    final entries = [0, 1, 2];
    var removed = 0;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => ReorderableListView.builder(
                buildDefaultDragHandles: false,
                proxyDecorator: queueDragProxy,
                itemCount: entries.length,
                onReorderItem: (from, to) => setState(() {
                  entries.insert(to, entries.removeAt(from));
                }),
                itemBuilder: (context, index) => QueueSwipeTile(
                  key: ValueKey(entries[index]),
                  onRemove: () => removed++,
                  child: BakaCard(
                    insideMargin: EdgeInsets.zero,
                    child: SizedBox(
                      height: 80,
                      child: Row(
                        children: [
                          Expanded(child: Text('Track ${entries[index]}')),
                          ReorderableDragStartListener(
                            index: index,
                            child: const Padding(
                              padding: EdgeInsets.all(20),
                              child: Icon(Icons.drag_handle),
                            ),
                          ),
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
    final gesture = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.drag_handle).first),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, 160));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(entries, [1, 2, 0]);
    expect(removed, 0);
    expect(tester.takeException(), isNull);
  });

  Future<void> mount(WidgetTester tester, VoidCallback onRemove) async {
    var visible = true;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: 320,
                  child: visible
                      ? QueueSwipeTile(
                          onRemove: () {
                            onRemove();
                            setState(() => visible = false);
                          },
                          child: const BakaCard(
                            insideMargin: EdgeInsets.zero,
                            child: SizedBox(
                              width: double.infinity,
                              height: 80,
                              child: Text('Track'),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  for (final direction in [-1.0, 1.0]) {
    testWidgets('swipe $direction retains the stationary rounded clip', (
      tester,
    ) async {
      var removed = 0;
      await mount(tester, () => removed++);
      final tile = find.byType(Dismissible);
      final boundary = find.ancestor(of: tile, matching: find.byType(ClipPath));
      expect(boundary, findsOneWidget);
      final clip = tester.widget<ClipPath>(boundary);
      expect(clip.clipBehavior, Clip.antiAlias);
      final clipper = clip.clipper! as ShapeBorderClipper;
      expect(clipper.shape, isA<MiuixSquircleBorder>());
      final size = tester.getSize(boundary);
      expect(size, const Size(320, 80)); // Excludes bottom row spacing.
      final path = clipper.getClip(size);
      for (final corner in [
        const Offset(1, 1),
        const Offset(319, 1),
        const Offset(1, 79),
        const Offset(319, 79),
      ]) {
        expect(path.contains(corner), isFalse);
      }
      expect(path.contains(size.center(Offset.zero)), isTrue);
      final rect = tester.getRect(boundary);
      final gesture = await tester.startGesture(tester.getCenter(tile));
      await gesture.moveBy(Offset(80 * direction, 0));
      await tester.pump();
      await gesture.moveBy(Offset(20 * direction, 0));
      await tester.pump();
      expect(tester.getRect(boundary), rect);
      expect(
        tester.getTopLeft(find.text('Track')).dx,
        direction > 0 ? greaterThan(rect.left) : lessThan(rect.left),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(removed, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('swipe $direction removes once after animation', (
      tester,
    ) async {
      var removed = 0;
      await mount(tester, () => removed++);
      await tester.drag(find.byType(Dismissible), Offset(280 * direction, 0));
      await tester.pumpAndSettle();
      expect(removed, 1);
      expect(find.text('Track'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in Brightness.values) {
    for (final textDirection in TextDirection.values) {
      for (final direction in [-1.0, 1.0]) {
        testWidgets('swipe $direction paints rounded reveal and foreground '
            '($brightness, $textDirection)', (tester) async {
          const pageColor = Colors.pink;
          final theme = brightness == Brightness.dark
              ? MiuixThemeData.dark()
              : MiuixThemeData.light();
          final cardColor = brightness == Brightness.dark
              ? Colors.black
              : Colors.white;
          final boundaryKey = GlobalKey();
          var removed = 0;
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MiuixTheme(
                data: theme,
                child: Directionality(
                  textDirection: textDirection,
                  child: child!,
                ),
              ),
              home: Scaffold(
                body: Center(
                  child: RepaintBoundary(
                    key: boundaryKey,
                    child: ColoredBox(
                      color: pageColor,
                      child: SizedBox(
                        width: 320,
                        child: QueueSwipeTile(
                          onRemove: () => removed++,
                          child: BakaCard(
                            key: const ValueKey('foreground-card'),
                            colors: MiuixCardColors(
                              color: cardColor,
                              contentColor: theme.colors.onSurfaceContainer,
                            ),
                            child: const SizedBox(
                              width: double.infinity,
                              height: 80,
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

          void expectColor(Uint8List data, int x, int y, Color color) {
            final offset = (y * 320 + x) * 4;
            final argb = color.toARGB32();
            expect(data.sublist(offset, offset + 4), [
              (argb >> 16) & 0xff,
              (argb >> 8) & 0xff,
              argb & 0xff,
              (argb >> 24) & 0xff,
            ], reason: 'Pixel ($x, $y)');
          }

          final before = await pixels();
          final tile = find.byType(Dismissible);
          final origin = tester.getTopLeft(tile);
          final card = find.byKey(const ValueKey('foreground-card'));
          Future<void> expectRoundedFrame(double sign, int revealWidth) async {
            final during = await pixels();
            final foreground = tester.getRect(card).shift(-origin);
            final seam = sign > 0
                ? foreground.left.round()
                : foreground.right.round();
            expect(seam, sign > 0 ? revealWidth : 320 - revealWidth);
            final revealLeft = sign > 0 ? 0 : seam;
            final revealRight = sign > 0 ? seam - 1 : 319;
            final foregroundLeft = sign > 0 ? seam : 0;
            final foregroundRight = sign > 0 ? 319 : seam - 1;

            // Sample actual painted pixels, including the newly exposed inner
            // corners that a stationary outer ClipPath alone does not protect.
            for (final y in [1, 78]) {
              for (final x in [
                revealLeft + 1,
                revealRight - 1,
                foregroundLeft + 1,
                foregroundRight - 1,
              ]) {
                expectColor(during, x, y, pageColor);
              }
            }
            expectColor(
              during,
              (revealLeft + revealRight) ~/ 2,
              6,
              theme.colors.error,
            );
            expectColor(
              during,
              (foregroundLeft + foregroundRight) ~/ 2,
              6,
              cardColor,
            );
            // The row's 8 dp spacing is never painted by either swipe layer.
            for (final x in [1, 160, 318]) {
              expectColor(during, x, 84, pageColor);
            }
          }

          final gesture = await tester.startGesture(tester.getCenter(tile));
          // With no competing tap handler, both moves contribute to the
          // 124 dp reveal, still below the 45% removal threshold.
          await gesture.moveBy(Offset(24 * direction, 0));
          await tester.pump();
          await expectRoundedFrame(direction, 24);
          await gesture.moveBy(Offset(100 * direction, 0));
          await tester.pump();
          await expectRoundedFrame(direction, 124);
          // Crossing the origin switches backgrounds without a stale clip.
          await gesture.moveBy(Offset(-248 * direction, 0));
          await tester.pump();
          await expectRoundedFrame(-direction, 124);
          await gesture.up();
          await tester.pumpAndSettle();
          expect(await pixels(), orderedEquals(before));
          expect(removed, 0);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('short horizontal and vertical drags keep the entry', (
    tester,
  ) async {
    var removed = 0;
    await mount(tester, () => removed++);
    await tester.drag(find.byType(Dismissible), const Offset(65, 0));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Dismissible), const Offset(0, 150));
    await tester.pumpAndSettle();
    expect(removed, 0);
    expect(find.text('Track'), findsOneWidget);
  });

  testWidgets('drag proxy keeps original card and transparent bottom gap', (
    tester,
  ) async {
    const child = Padding(
      padding: EdgeInsets.only(bottom: 8),
      child: BakaCard(child: SizedBox(height: 80)),
    );
    final proxy = queueDragProxy(child, 0, const AlwaysStoppedAnimation(1));
    expect(proxy, isA<Material>());
    expect((proxy as Material).type, MaterialType.transparency);
    expect(proxy.elevation, 0);
    expect(identical(proxy.child, child), isTrue);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(home: Center(child: proxy)),
      ),
    );
    expect(find.byType(BakaCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
