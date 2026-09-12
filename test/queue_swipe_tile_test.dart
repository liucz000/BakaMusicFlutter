import 'package:baka_music/features/queue/queue_swipe_tile.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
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
                            child: SizedBox(height: 80, child: Text('Track')),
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
